#!/usr/bin/env python3
"""Static site generator for the Nexus PC website (EN/RU).

Standard library only. Usage:

    python3 -I site/build.py --config release.json [--out site/dist] [--artifacts DIR]

The config is a JSON object with the release placeholders:
VERSION, SIZE_MB, SHA256, DOWNLOAD_URL, RELEASE_DATE, THIRD_PARTY_SOURCES_PATH,
YEAR (required) and CONTACT_EMAIL (optional; empty hides the privacy "Contact" block).

The build fails (exit code 1) if a required value is missing/invalid, if any
{PLACEHOLDER} is left in the output, if an internal link does not resolve, if a
page loads anything from another origin, or if a page has inline script/style.
"""
from __future__ import annotations

import argparse
import html
import json
import re
import shutil
import sys
from html.parser import HTMLParser
from pathlib import Path

SITE = Path(__file__).resolve().parent
REPO = SITE.parent
THIRD_PARTY_README = REPO / "windows" / "ThirdParty" / "README.md"

REPO_URL = "https://github.com/Narek814/nexus-pc"
GITHUB_PRIVACY_URL = "https://docs.github.com/site-policy/privacy-policies/github-general-privacy-statement"
# The only external links allowed (navigation, never resource loads).
PAWNIO_URL = "https://pawnio.eu/"
APPLE_EULA_URL ="https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
GOOGLE_PERMISSIONS_URL = "https://myaccount.google.com/permissions"
GOOGLE_PRIVACY_URL = "https://policies.google.com/privacy"
GOOGLE_PARTNER_URL = "https://policies.google.com/technologies/partner-sites"
# Revision date of the privacy policy text (independent of RELEASE_DATE).
PRIVACY_REVISION = "2026-12-31"
REPO_SECURITY_URL = REPO_URL + "/security"
ALLOWED_EXTERNAL = {REPO_URL, GITHUB_PRIVACY_URL, APPLE_EULA_URL, REPO_SECURITY_URL, PAWNIO_URL,
                    GOOGLE_PERMISSIONS_URL, GOOGLE_PRIVACY_URL, GOOGLE_PARTNER_URL}
# Footer links on every page (spec §2.2 + SITE-LEGAL-1): (slug, i18n key).
FOOTER_PAGES = [("terms", "footerTerms"), ("privacy", "footerPrivacy"), ("security", "footerSecurity"),
                ("support", "footerSupport"), ("licenses", "footerLicenses")]

REQUIRED = ["VERSION", "SIZE_MB", "SHA256", "DOWNLOAD_URL", "RELEASE_DATE",
            "THIRD_PARTY_SOURCES_PATH", "YEAR"]
OPTIONAL = ["CONTACT_EMAIL", "DOWNLOADS_PAUSED"]
# Not required while downloads are paused (DOWNLOADS_PAUSED = "true").
PAUSE_OPTIONAL = ("SIZE_MB", "SHA256", "DOWNLOAD_URL")

CSP = ("default-src 'self'; img-src 'self' data:; style-src 'self'; script-src 'self'; "
       "object-src 'none'; base-uri 'self'; form-action 'none'")

# The installer lives in GitHub Releases of this repository (tag made by pages.yml).
DOWNLOAD_URL_RE = re.compile(re.escape(REPO_URL) + r"/releases/download/installer-v[0-9]+(\.[0-9]+){2}-[0-9]+/NexusPC-Setup\.exe")

PLACEHOLDER_RE = re.compile(r"\{[A-Z][A-Z0-9_]*\}")


class BuildError(Exception):
    pass


# ---------------------------------------------------------------- config

def validate_config(cfg: dict) -> dict:
    out = {}
    paused = str(cfg.get("DOWNLOADS_PAUSED", "") or "").strip().lower()
    if paused not in ("", "true", "false"):
        raise BuildError('DOWNLOADS_PAUSED must be "true" or empty')
    paused = paused == "true"
    for key in REQUIRED:
        val = str(cfg.get(key, "") or "").strip()
        if paused and key in PAUSE_OPTIONAL:
            out[key] = ""  # never rendered while paused
            continue
        if not val:
            raise BuildError(f"required placeholder {{{key}}} is empty or missing in config")
        out[key] = val
    out["CONTACT_EMAIL"] = str(cfg.get("CONTACT_EMAIL", "") or "").strip()
    out["DOWNLOADS_PAUSED"] = "true" if paused else ""
    if not paused and not re.fullmatch(r"[0-9a-fA-F]{64}", out["SHA256"]):
        raise BuildError("SHA256 must be 64 hex characters")
    out["SHA256"] = out["SHA256"].upper()
    if out["DOWNLOAD_URL"] and not DOWNLOAD_URL_RE.fullmatch(out["DOWNLOAD_URL"]):
        raise BuildError("DOWNLOAD_URL must be the installer in this repository's GitHub Releases")
    for key in ("THIRD_PARTY_SOURCES_PATH",):
        p = out[key]
        if not p:
            continue
        if "://" in p or p.startswith(("/", "\\")) or ".." in p.split("/") or "\\" in p:
            raise BuildError(f"{key} must be a relative path from the site root, e.g. downloads/file.exe")
    if out["CONTACT_EMAIL"] and not re.fullmatch(r"[^@\s<>\"']+@[^@\s<>\"']+\.[^@\s<>\"']+", out["CONTACT_EMAIL"]):
        raise BuildError("CONTACT_EMAIL is not a valid address")
    for key, val in out.items():
        if PLACEHOLDER_RE.search(val):
            raise BuildError(f"{key} value contains a placeholder")
    return out


def third_party_versions() -> dict:
    """Versions from windows/ThirdParty/README.md (single source)."""
    text = THIRD_PARTY_README.read_text(encoding="utf-8")
    versions = {}
    # PawnIO driver is no longer bundled (installed by the user from pawnio.eu);
    # PawnIOLib / PawnIO.Modules versions are fixed in licenses_page (sources.lock).
    for name, pattern in (("OpenRGB", r"^\|\s*OpenRGB\s*\|\s*([0-9][^\s|(]*)"),):
        m = re.search(pattern, text, re.M)
        if not m:
            raise BuildError(f"version of {name} not found in {THIRD_PARTY_README}")
        versions[name] = m.group(1)
    return versions


# ---------------------------------------------------------------- helpers

def esc(s: str) -> str:
    return html.escape(s, quote=True)


def rich(s: str) -> str:
    """Escape text and turn `code` spans into <code>."""
    parts = esc(s).split("`")
    return "".join(f"<code>{p}</code>" if i % 2 else p for i, p in enumerate(parts))


def fill(s: str, values: dict) -> str:
    for k, v in values.items():
        s = s.replace("{" + k + "}", v)
    return s


ICONS = {
    "power": '<path d="M12 3v8"/><path d="M6.3 7a8 8 0 1 0 11.4 0"/>',
    "apps": '<rect x="4" y="4" width="6" height="6" rx="1.5"/><rect x="14" y="4" width="6" height="6" rx="1.5"/>'
            '<rect x="4" y="14" width="6" height="6" rx="1.5"/><rect x="14" y="14" width="6" height="6" rx="1.5"/>',
    "monitor": '<path d="M3 12h4l3-7 4 14 3-7h4"/>',
    "rgb": '<circle cx="12" cy="8" r="4.5"/><circle cx="8" cy="15" r="4.5"/><circle cx="16" cy="15" r="4.5"/>',
    "touch": '<rect x="3" y="6" width="18" height="12" rx="2"/><path d="M7 10h1M11 10h1M15 10h2M7 14h10"/>',
    "screen": '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
    "files": '<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4"/>',
    "auto": '<circle cx="12" cy="12" r="8"/><path d="M12 7v5l3 2"/>',
    "siri": '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3"/>',
    "home": '<path d="M3 11l9-7 9 7"/><path d="M5 10v10h14V10"/>',
    "qr": '<rect x="4" y="4" width="6" height="6"/><rect x="14" y="4" width="6" height="6"/>'
          '<rect x="4" y="14" width="6" height="6"/><path d="M14 14h2v2h-2zM18 18h2v2h-2zM14 18h2"/>',
    "lock": '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
    "check": '<path d="M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
    "tick": '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
    "download":'<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',
}


def icon(name: str, cls: str = "icon") -> str:
    return (f'<svg class="{cls}" viewBox="0 0 24 24" width="24" height="24" aria-hidden="true" '
            f'focusable="false" fill="none" stroke="currentColor" stroke-width="1.8" '
            f'stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</svg>')


# ---------------------------------------------------------------- page parts
# Pages: (lang, slug) -> output path relative to dist. slug "" = home.

def page_path(lang: str, slug: str) -> str:
    base = "" if lang == "en" else "ru/"
    return base + (slug + "/" if slug else "") + "index.html"


def rel_root(path: str) -> str:
    return "../" * path.count("/")


def link_to(from_path: str, to_path: str) -> str:
    """Relative URL from one output file to another (directory form)."""
    target = to_path[:-len("index.html")] if to_path.endswith("index.html") else to_path
    return (rel_root(from_path) + target) or "./"


def head(t: dict, lang: str, slug: str, title: str, description: str, root: str,
         alternates: bool = True) -> str:
    me = page_path(lang, slug)
    alt = ""
    if alternates:
        en, ru = link_to(me, page_path("en", slug)), link_to(me, page_path("ru", slug))
        alt = (f'<link rel="alternate" hreflang="en" href="{en}">\n'
               f'<link rel="alternate" hreflang="ru" href="{ru}">\n'
               f'<link rel="alternate" hreflang="x-default" href="{en}">\n')
    desc = f'<meta name="description" content="{esc(description)}">\n' if description else ""
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="{CSP}">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="dark">
<title>{esc(title)}</title>
{desc}{alt}<link rel="icon" href="{root}favicon.ico" sizes="any">
<link rel="apple-touch-icon" href="{root}apple-touch-icon.png">
<link rel="stylesheet" href="{root}assets/style.css">
<script src="{root}assets/site.js" defer></script>
</head>
"""


def header(t: dict, lang: str, slug: str) -> str:
    me = page_path(lang, slug)
    home = link_to(me, page_path(lang, ""))
    anchor_base = "" if slug == "" else home
    items = [("features", t["navFeatures"]), ("pricing", t["navPricing"]), ("security", t["navSecurity"]),
             ("start", t["navStart"]), ("faq", t["navFaq"])]
    def nav_link(a: str, label: str) -> str:
        if a == "security":  # owner decision: header Security -> dedicated page
            cur_attr = ' aria-current="page"' if slug == "security" else ""
            return f'<li><a href="{link_to(me, page_path(lang, "security"))}"{cur_attr}>{esc(label)}</a></li>'
        return f'<li><a href="{anchor_base}#{a}">{esc(label)}</a></li>'
    links = "".join(nav_link(a, label) for a, label in items)
    root = rel_root(me)
    other = "ru" if lang == "en" else "en"
    other_href = link_to(me, page_path(other, slug))
    cur = f'<span aria-current="page" lang="{lang}">{lang.upper()}</span>'
    oth = f'<a href="{other_href}" hreflang="{other}" lang="{other}" data-keep-hash>{other.upper()}</a>'
    switch = cur + oth if lang == "en" else oth + cur
    return f"""<a class="skip" href="#content">{esc(t["skipToContent"])}</a>
<header class="site-header">
<div class="wrap header-row">
<a class="brand" href="{home}"><img src="{root}assets/logo.png" width="40" height="40" alt="{esc(t["logoAlt"])}"><span aria-hidden="true">Nexus PC</span></a>
<nav class="nav-desktop" aria-label="{esc(t["navMainLabel"])}"><ul>{links}</ul></nav>
<nav class="lang" aria-label="{esc(t["langSwitchLabel"])}">{switch}</nav>
<details class="nav-mobile">
<summary><svg class="icon" viewBox="0 0 24 24" width="24" height="24" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 7h16M4 12h16M4 17h16"/></svg><span class="sr-only">{esc(t["navMenu"])}</span></summary>
<nav aria-label="{esc(t["navMainLabel"])}"><ul>{links}</ul></nav>
</details>
</div>
</header>
"""


def footer(t: dict, lang: str, slug: str, values: dict) -> str:
    me = page_path(lang, slug)
    links = "\n".join(
        f'<li><a href="{link_to(me, page_path(lang, s))}"'
        + (' aria-current="page"' if s == slug else "") + f'>{esc(t[k])}</a></li>'
        for s, k in FOOTER_PAGES)
    return f"""<footer class="site-footer">
<div class="wrap">
<ul class="footer-links">
{links}
<li><a href="{REPO_URL}">{esc(t["footerSource"])}</a></li>
</ul>
<p>© {esc(values["YEAR"])} Nexus PC. {esc(t["footerTrademarks"])}</p>
</div>
</footer>
</body>
</html>
"""


def features_note(t: dict) -> str:
    """featuresNote with the word Pricing/Тарифы linked to #pricing (spec §4.3)."""
    note = esc(t["featuresNote"])
    word = esc(t["navPricing"])
    i = note.rfind(word)
    if i < 0:
        raise BuildError("navPricing word not found in featuresNote")
    return note[:i] + f'<a href="#pricing">{word}</a>' + note[i + len(word):]


def pricing_section(t: dict, root: str, values: dict) -> str:
    """Free / Pro plan cards (spec §4.11). No purchase on the site."""
    dl = esc(values["DOWNLOAD_URL"])
    if values["DOWNLOADS_PAUSED"]:
        free_cta = pro_cta = f'<p class="download-paused">{esc(t["downloadPaused"])}</p>'
    else:
        free_cta = (f'<a class="btn-plan" href="{dl}" download aria-label="{esc(t["prFreeCtaA11y"])}">'
                    f'{esc(t["prFreeCta"])}</a>')
        pro_cta = (f'<a class="btn-primary btn-plan-pro" href="{dl}" download aria-label="{esc(t["prProCtaA11y"])}">'
                   f'{esc(t["prProCta"])}</a>')

    def items(keys, first_strong=False):
        out = ""
        for n, k in enumerate(keys):
            cls = ' class="plan-strong"' if first_strong and n == 0 else ""
            out += f'<li{cls}>{icon("tick", "tick")}<span>{esc(t[k])}</span></li>'
        return out

    free = items(["prFreePower", "prFreeStatus", "prFreeApps", "prFreeKeyboard", "prFreeTouchpad",
                  "prFreeScreen", "prFreeMonitor", "prFreeFiles"])
    pro = items(["prProAllFree", "prProProfiles", "prProRgb", "prProAuto", "prProMonitor",
                 "prProFiles", "prProVideo", "prProNoAds"], first_strong=True)
    return f"""<section id="pricing" aria-labelledby="pricing-title">
<div class="wrap">
<h2 id="pricing-title">{esc(t["prTitle"])}</h2>
<p class="section-sub">{esc(t["prSubtitle"])}</p>
<ul class="plans">
<li><article class="plan" aria-labelledby="plan-free">
<h3 id="plan-free">{esc(t["prFreeName"])}</h3>
<p class="plan-tagline">{esc(t["prFreeTagline"])}</p>
<p class="plan-price"><span class="price">{esc(t["prFreePrice"])}</span></p>
<p class="plan-sub">{esc(t["prFreePriceNote"])}</p>
<div class="plan-cta">{free_cta}</div>
<ul class="plan-list" aria-label="{esc(t["prFreeListLabel"])}">{free}</ul>
</article></li>
<li><article class="plan plan-pro" aria-labelledby="plan-pro">
<p class="plan-badge">{esc(t["prBadge"])}</p>
<h3 id="plan-pro">{esc(t["prProName"])}</h3>
<p class="plan-tagline">{esc(t["prProTagline"])}</p>
<p class="plan-price"><span class="sr-only">{esc(t["prProPriceA11y"])}</span><span aria-hidden="true"><span class="price">{esc(t["prProPrice"])}</span> <span class="per">{esc(t["prProPer"])}</span></span></p>
<p class="plan-sub" aria-hidden="true">{esc(t["prProYearly"])}</p>
<div class="plan-cta">{pro_cta}
<p class="plan-note">{esc(t["prProNote"])}</p></div>
<ul class="plan-list" aria-label="{esc(t["prProListLabel"])}">{pro}</ul>
</article></li>
</ul>
<p class="note price-note">{esc(t["prPriceNote"])}</p>
</div>
</section>
"""


def home_page(t: dict, lang: str, values: dict) -> str:
    me = page_path(lang, "")
    root = rel_root(me)
    v = lambda key: esc(fill(t[key], values))  # noqa: E731
    features = [("power", "fPower"), ("apps", "fApps"), ("monitor", "fMonitor"), ("rgb", "fRgb"),
                ("touch", "fTouch"), ("screen", "fScreen"), ("files", "fFiles"), ("auto", "fAuto"),
                ("siri", "fSiri")]
    fcards = "".join(f'<li class="card">{icon(i)}<h3>{esc(t[k + "Title"])}</h3><p>{esc(t[k + "Text"])}</p></li>'
                     for i, k in features)
    sec = [("home", "secLocal"), ("qr", "secPair"), ("lock", "secTls"), ("check", "secPerm")]
    scards = "".join(f'<li class="card">{icon(i)}<h3>{esc(t[k + "Title"])}</h3><p>{esc(t[k + "Text"])}</p></li>'
                     for i, k in sec)
    steps = ""
    for n, note in ((1, None), (2, "step2Note"), (3, "step3Note")):
        note_html = ""
        step_key = "downloadPaused" if n == 1 and values["DOWNLOADS_PAUSED"] else f"step{n}Text"
        if note == "step2Note":
            note_html = f'<p class="note"><a href="#faq-smartscreen">{esc(t[note])}</a></p>'
            # Shown in paused mode too: it links only to the driver author's site.
            note_html += ('<p class="note" id="pawnio-note">'
                          + esc(t["pawnioNote"]).replace("pawnio.eu", f'<a href="{PAWNIO_URL}" rel="noopener">pawnio.eu</a>', 1)
                          + '</p>')
        elif note:
            note_html = f'<p class="note badge-soon">{esc(t[note])}</p>'
        steps += (f'<li class="card step"><span class="step-num" aria-hidden="true">{n}</span>'
                  f'<h3>{esc(t[f"step{n}Title"])}</h3><p>{esc(t[step_key])}</p>{note_html}</li>')
    reqs = "".join(f'<tr><th scope="row">{esc(t[k + "Label"])}</th><td>{esc(t[k + "Value"])}</td></tr>'
                   for k in ("reqPc", "reqIphone", "reqNet", "reqHw"))
    faq_ids = [("smartscreen", "faqSmartScreen"), ("verify", "faqVerify"), ("free", "faqFree"),
               ("internet", "faqInternet"), ("away", "faqAway"), ("iphone", "faqIphone"),
               ("installs", "faqInstalls"), ("update", "faqUpdate"), ("uninstall", "faqUninstall")]
    faq = ""
    if values["DOWNLOADS_PAUSED"]:
        faq_ids = [x for x in faq_ids if x[0] != "verify"]
    for fid, k in faq_ids:
        answer = rich(t[k + "A"])
        if fid == "installs":
            lic = esc(t["footerLicenses"])
            href = link_to(me, page_path(lang, "licenses"))
            if lic in answer:
                answer = answer.replace(lic, f'<a href="{href}">{lic}</a>', 1)
            else:  # EN wording: "the Third-party licenses page"
                answer = answer.replace("Third-party licenses", f'<a href="{href}">Third-party licenses</a>', 1)
        faq += (f'<details class="faq" id="faq-{fid}"><summary><h3>{esc(t[k + "Q"])}</h3></summary>'
                f'<div class="faq-a"><p>{answer}</p></div></details>')
    paused_card = (f'<div class="download-card">\n<p class="download-paused" role="status">{esc(t["downloadPaused"])}</p>\n'
                   f'<p class="not-windows">{esc(t["heroNotWindows"])}</p>\n</div>\n')
    return head(t, lang, "", t["siteTitle"], t["metaDescription"], root) + "<body>\n" + header(t, lang, "") + f"""<main id="content" tabindex="-1">
<section class="hero" id="download" aria-labelledby="hero-title">
<div class="wrap hero-inner">
<img class="hero-logo" src="{root}assets/logo.png" width="96" height="96" alt="">
<h1 id="hero-title">{esc(t["heroTitle"])}</h1>
<p class="lead">{esc(t["heroSubtitle"])}</p>
""" + (paused_card if values["DOWNLOADS_PAUSED"] else f"""<div class="download-card">
<a class="btn-primary" href="{esc(values["DOWNLOAD_URL"])}" download aria-label="{v("downloadButtonA11y")}">{icon("download")}<span>{esc(t["downloadButton"])}</span></a>
<p class="meta">{v("downloadMeta")}</p>
<p class="not-windows">{esc(t["heroNotWindows"])}</p>
<div class="sha">
<p class="meta" id="sha-label">{esc(t["sha256Label"])}</p>
<code id="sha-value" aria-labelledby="sha-label">{esc(values["SHA256"])}</code>
<div class="sha-actions">
<button type="button" class="btn-secondary" id="copy-sha" hidden aria-label="{esc(t["copyA11y"])}" data-copy="{esc(t["copy"])}" data-copied="{esc(t["copied"])}" data-failed="{esc(t["copyFailed"])}">{esc(t["copy"])}</button>
<a class="link-btn" href="#faq-verify">{esc(t["howToVerify"])} <span aria-hidden="true">›</span></a>
</div>
<p class="sr-status" id="copy-status" aria-live="polite"></p>
</div>
</div>
""") + f"""<div class="soon">
<p class="soon-title">{esc(t["appStoreTitle"])}</p>
<p class="soon-text">{esc(t["appStoreSoon"])}</p>
</div>
</div>
</section>
<section id="features" aria-labelledby="features-title">
<div class="wrap">
<h2 id="features-title">{esc(t["featuresTitle"])}</h2>
<ul class="grid grid-3">{fcards}</ul>
<p class="note">{features_note(t)}</p>
</div>
</section>
{pricing_section(t, root, values)}<section id="security" aria-labelledby="security-title">
<div class="wrap">
<h2 id="security-title">{esc(t["securityTitle"])}</h2>
<ul class="grid grid-2">{scards}</ul>
</div>
</section>
<section id="start" aria-labelledby="start-title">
<div class="wrap">
<h2 id="start-title">{esc(t["startTitle"])}</h2>
<ol class="grid grid-steps">{steps}</ol>
</div>
</section>
<section id="requirements" aria-labelledby="req-title">
<div class="wrap">
<h2 id="req-title">{esc(t["reqTitle"])}</h2>
<table class="req"><tbody>{reqs}</tbody></table>
</div>
</section>
<section id="faq" aria-labelledby="faq-title">
<div class="wrap">
<h2 id="faq-title">{esc(t["faqTitle"])}</h2>
{faq}
</div>
</section>
</main>
""" + footer(t, lang, "", values)


def privacy_page(t: dict, lang: str, values: dict) -> str:
    me = page_path(lang, "privacy")
    root = rel_root(me)
    site_p = esc(t["privSiteP"])
    link_text = esc(t["privGithubLink"])
    if link_text not in site_p:
        raise BuildError(f"[{lang}] privGithubLink text not found in privSiteP")
    site_p = site_p.replace(link_text, f'<a href="{GITHUB_PRIVACY_URL}">{link_text}</a>', 1)
    contact = ""
    rights_how = f'<p>{esc(t["docContactPending"])}</p>'
    if values["CONTACT_EMAIL"]:
        rights_how = f'<p>{linkify(t["privRightsHow"], me, lang, values)}</p>'
        mail = esc(values["CONTACT_EMAIL"])
        p = esc(t["privContactP"]).replace("{CONTACT_EMAIL}", f'<a href="mailto:{mail}">{mail}</a>')
        contact = f'<h2>{esc(t["privContactH"])}</h2>\n<p>{p}</p>\n'
    body = f"""<main id="content" tabindex="-1">
<div class="wrap prose">
<h1>{esc(t["privacyTitle"])}</h1>
<p class="draft" role="note">{esc(t["privacyDraftBanner"])}</p>
<p class="meta">{esc(fill(t["privacyUpdated"], dict(values, RELEASE_DATE=PRIVACY_REVISION)))}</p>
<h2>{esc(t["privControllerH"])}</h2>
<p>{esc(t["privControllerP"])}</p>
<h2>{esc(t["privSiteH"])}</h2>
<p>{site_p}</p>
<h2>{esc(t["privAppH"])}</h2>
<p>{esc(t["privAppP"])}</p>
<h2>{esc(t["privAccountH"])}</h2>
<p>{linkify(t["privAccountP1"], me, lang, values)}</p>
<p>{esc(t["privAccountP2"])}</p>
<p>{esc(t["privAccountP3"])}</p>
<h2>{esc(t["privProcH"])}</h2>
<p>{esc(t["privProcP"])}</p>
<h2>{esc(t["privBuyH"])}</h2>
<p>{esc(t["privBuyP"])}</p>
<h2>{esc(t["privAdsH"])}</h2>
<p>{esc(t["privAdsP1"])}</p>
<p>{esc(t["privAdsP2"])}</p>
<p>{linkify(t["privAdsP3"], me, lang, values)}</p>
<h2>{esc(t["privPermH"])}</h2>
<p>{esc(t["privPermP"])}</p>
<h2>{esc(t["privBasisH"])}</h2>
<p>{esc(t["privBasisContract"])}</p>
<p>{esc(t["privBasisAbuse"])}</p>
<p>{esc(t["privBasisAds"])}</p>
<h2>{esc(t["privTransferH"])}</h2>
<p>{esc(t["privTransferP"])}</p>
<h2>{esc(t["privDeleteH"])}</h2>
<p>{esc(t["privDeleteAccountP"])}</p>
<p>{esc(t["privDeleteP"])}</p>
<h2>{esc(t["privRightsH"])}</h2>
<p>{esc(t["privRightsP"])}</p>
{rights_how}
<p>{esc(t["privRightsComplaint"])}</p>
{contact}</div>
</main>
"""
    return (head(t, lang, "privacy", f'{t["privacyTitle"]} — Nexus PC', "", root) + "<body>\n"
            + header(t, lang, "privacy") + body + footer(t, lang, "privacy", values))


# ---------------------------------------------------------------- text pages (SITE-LEGAL-1)
# i18n text may contain [label](@target) links; targets are resolved here only.
LINK_RE = re.compile(r"\[([^\]]+)\]\((@[a-zA-Z]+)\)")


def linkify(s: str, me: str, lang: str, values: dict) -> str:
    """Escape text, fill placeholders, `code` -> <code>, [x](@target) -> link."""
    targets = {"@" + p: link_to(me, page_path(lang, p))
               for p in ("terms", "privacy", "security", "support", "licenses")}
    targets.update({"@download": link_to(me, page_path(lang, "")) + "#download",
                    "@repoSecurity": REPO_SECURITY_URL, "@eula": APPLE_EULA_URL,
                    "@googlePerms": GOOGLE_PERMISSIONS_URL,
                    "@googlePrivacy": GOOGLE_PRIVACY_URL,
                    "@googlePartners": GOOGLE_PARTNER_URL})
    google = ("@googlePerms", "@googlePrivacy", "@googlePartners")

    def repl(m):
        if m.group(2) not in targets:
            raise BuildError(f"[{lang}] unknown link target {m.group(2)}")
        rel = ' rel="noopener"' if m.group(2) in google else ""
        return f'<a href="{targets[m.group(2)]}"{rel}>{m.group(1)}</a>'

    out = LINK_RE.sub(repl, rich(s))
    mail = esc(values["CONTACT_EMAIL"])
    out = out.replace("{CONTACT_EMAIL}", f'<a href="mailto:{mail}">{mail}</a>')
    return fill(out, {k: esc(v) for k, v in values.items() if k != "CONTACT_EMAIL"})


# slug -> (title key, draft banner key or None, [(heading, [paragraph keys])]).
# Heading "@key" = <h3> (question), None = no heading; paragraph "@contact" = contact
# sentence, or a "not published yet" sentence when CONTACT_EMAIL is empty.
DOC_PAGES = {
    "terms": ("termsTitle", "termsDraftBanner", [
        (None, ["termsIntro"]),
        ("termsServiceH", ["termsServiceP1", "termsServiceP2"]),
        ("termsAccountH", ["termsAccountP1", "termsAccountP2", "termsAccountP3"]),
        ("termsPlansH", ["termsPlansFree", "termsPlansPro", "termsPlansRenew", "termsPlansRefund"]),
        ("termsUseH", ["termsUseP"]),
        ("termsThirdH", ["termsThirdP"]),
        ("termsAppleH", ["termsAppleP"]),
        ("termsWarrantyH", ["termsWarrantyP"]),
        ("termsLiabilityH", ["termsLiabilityP"]),
        ("termsChangesH", ["termsChangesP"]),
        ("termsContactH", ["@contact"]),
    ]),
    "support": ("supTitle", None, [
        (None, ["supIntro"]),
        ("supContactH", ["@contact", "supContactTip"]),
        ("supFaqH", []),
        ("@supNotFoundQ", ["supNotFoundA1", "supNotFoundA2"]),
        ("@supPairQ", ["supPairA"]),
        ("@supPcLoginQ", ["supPcLoginA"]),
        ("@supResetQ", ["supResetA"]),
        ("@supDeleteQ", ["supDeleteA1", "supDeleteA2"]),
        ("@supSubQ", ["supSubA"]),
        ("supDownloadH", ["supDownloadP"]),
        ("supVulnH", ["supVulnP"]),
    ]),
    "security": ("secPageTitle", None, [
        (None, ["secPageIntro"]),
        ("secReportH", ["secReportP1", "secReportP2"]),
        ("secConnH", ["secConnP1", "secConnP2"]),
        ("secKeysH", ["secKeysP"]),
        ("secPermsH", ["secPermsP"]),
        ("secServerH", ["secServerP1", "secServerP2"]),
        ("secAccountH", ["secAccountP"]),
        ("secLimitsH", ["secLimitsP"]),
    ]),
}


def doc_page(t: dict, lang: str, values: dict, slug: str) -> str:
    me = page_path(lang, slug)
    root = rel_root(me)
    title_key, banner_key, sections = DOC_PAGES[slug]
    parts = [f'<h1>{esc(t[title_key])}</h1>']
    if banner_key:
        parts.append(f'<p class="draft" role="note">{esc(t[banner_key])}</p>')
        parts.append(f'<p class="meta">{esc(fill(t["privacyUpdated"], values))}</p>')
    for h, ps in sections:
        if h and h.startswith("@"):
            parts.append(f'<h3>{esc(t[h[1:]])}</h3>')
        elif h:
            parts.append(f'<h2>{esc(t[h])}</h2>')
        for k in ps:
            if k == "@contact":
                k = "docContactP" if values["CONTACT_EMAIL"] else "docContactPending"
            if k == "supDownloadP" and values["DOWNLOADS_PAUSED"]:
                k = "downloadPaused"
            parts.append(f'<p>{linkify(t[k], me, lang, values)}</p>')
    body = ('<main id="content" tabindex="-1">\n<div class="wrap prose">\n'
            + "\n".join(parts) + "\n</div>\n</main>\n")
    return (head(t, lang, slug, f'{t[title_key]} — Nexus PC', "", root) + "<body>\n"
            + header(t, lang, slug) + body + footer(t, lang, slug, values))


def licenses_page(t: dict, lang: str, values: dict, versions: dict) -> str:
    me = page_path(lang, "licenses")
    root = rel_root(me)
    sources = root + esc(values["THIRD_PARTY_SOURCES_PATH"])
    # (name, version, license, license text path or None); "@key" = text from i18n
    comps = [("OpenRGB", versions["OpenRGB"], "GPL-2.0", "assets/licenses/OpenRGB-LICENSE.txt"),
             ("Qt", "6.8.3", "LGPL-3.0", None),
             ("PawnIOLib", "commit aef64eb", "LGPL-2.1", None),
             ("PawnIO.Modules", "0.2.11", "LGPL-2.1", None),
             ("libusb", "1.0.27", "LGPL-2.1", None),
             ("hidapi", "", "@licHidapiLic", None),
             ("DirectX Shader Compiler: dxcompiler.dll", "", "NCSA / MIT", None),
             ("DirectX Shader Compiler: dxil.dll", "", "@licDxilLic", None)]
    rows = ""
    for name, ver, lic, lic_path in comps:
        lic = t[lic[1:]] if lic.startswith("@") else lic
        a_src = esc(fill(t["licSourceA11y"], {"COMPONENT": name, "VERSION": ver}).strip())
        a_lic = esc(fill(t["licTextA11y"], {"COMPONENT": name}))
        if name.endswith("dxil.dll"):  # Microsoft binary: the link leads to its license, not source
            links = f'<a href="{sources}" aria-label="{a_lic}">{esc(t["licLicenseLink"])}</a>'
        else:
            links = f'<a href="{sources}" aria-label="{a_src}">{esc(t["licSource"])}</a>'
        if lic_path:
            links += f'<span class="lic-sep" aria-hidden="true"> · </span><a href="{root}{lic_path}" aria-label="{a_lic}">{esc(t["licText"])}</a>'
        rows += (f'<tr><th scope="row" data-label="{esc(t["licColComponent"])}">{esc(name)}</th>'
                 f'<td data-label="{esc(t["licColVersion"])}">{esc(ver or "—")}</td>'
                 f'<td data-label="{esc(t["licColLicense"])}">{esc(lic)}</td>'
                 f'<td data-label="{esc(t["licColLinks"])}">{links}</td></tr>')
    body = f"""<main id="content" tabindex="-1">
<div class="wrap prose">
<h1>{esc(t["licTitle"])}</h1>
<p>{esc(t["licIntro"])}</p>
<table class="lic">
<thead><tr><th scope="col">{esc(t["licColComponent"])}</th><th scope="col">{esc(t["licColVersion"])}</th><th scope="col">{esc(t["licColLicense"])}</th><th scope="col">{esc(t["licColLinks"])}</th></tr></thead>
<tbody>{rows}</tbody>
</table>
<p>{esc(t["licGplNote"])} <a href="{sources}" id="third-party-sources">{esc(t["licSourcesLink"])}</a></p>
<p>{esc(t["licRightsNote"])}</p>
<p>{esc(t["licTrademarks"])}</p>
</div>
</main>
"""
    return (head(t, lang, "licenses", f'{t["licTitle"]} — Nexus PC', "", root) + "<body>\n"
            + header(t, lang, "licenses") + body + footer(t, lang, "licenses", values))


def not_found_page(en: dict, ru: dict) -> str:
    # Served by GitHub Pages for any missing URL; links are root-relative to the
    # site root only when the 404 is hit at the top level (see docs/SITE.md).
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="{CSP}">
<meta name="referrer" content="no-referrer">
<meta name="color-scheme" content="dark">
<meta name="robots" content="noindex">
<title>{esc(en["notFoundTitle"])} — Nexus PC</title>
<link rel="icon" href="favicon.ico" sizes="any">
<link rel="stylesheet" href="assets/style.css">
</head>
<body>
<main id="content" class="wrap prose notfound">
<img src="assets/logo.png" width="64" height="64" alt="">
<h1>{esc(en["notFoundTitle"])}</h1>
<p><a href="./">{esc(en["notFoundHome"])}</a></p>
<h2 lang="ru">{esc(ru["notFoundTitle"])}</h2>
<p lang="ru"><a href="ru/" hreflang="ru">{esc(ru["notFoundHome"])}</a></p>
</main>
</body>
</html>
"""


# ---------------------------------------------------------------- checks

class LinkCollector(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.refs = []      # (tag, attr, value)
        self.ids = set()
        self.inline = []    # problems

    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if "id" in d:
            self.ids.add(d["id"])
        if "style" in d:
            self.inline.append(f"inline style attribute on <{tag}>")
        for a in d:
            if a.startswith("on"):
                self.inline.append(f"inline event handler {a} on <{tag}>")
        if tag == "script" and not d.get("src"):
            self.inline.append("inline <script>")
        if tag == "style":
            self.inline.append("inline <style>")
        if tag in ("iframe", "object", "embed", "form"):
            self.inline.append(f"forbidden element <{tag}>")
        for attr in ("href", "src", "srcset", "action", "poster", "data"):
            if attr in d and d[attr] is not None:
                self.refs.append((tag, attr, d[attr]))


def check_output(out: Path, values: dict, artifacts: Path | None) -> list[str]:
    errors, warnings = [], []
    release_files = {values["THIRD_PARTY_SOURCES_PATH"]}
    download_url = "" if values.get("DOWNLOADS_PAUSED") else values["DOWNLOAD_URL"]
    pages = sorted(out.rglob("*.html"))
    parsed = {}
    for p in pages:
        text = p.read_text(encoding="utf-8")
        for m in PLACEHOLDER_RE.finditer(text):
            errors.append(f"{p.relative_to(out)}: unreplaced placeholder {m.group(0)}")
        lc = LinkCollector()
        lc.feed(text)
        parsed[p] = lc
        for problem in lc.inline:
            errors.append(f"{p.relative_to(out)}: {problem}")
        if CSP not in text:
            errors.append(f"{p.relative_to(out)}: CSP meta missing")
    for p, lc in parsed.items():
        rel = p.relative_to(out)
        for tag, attr, val in lc.refs:
            if val.startswith("mailto:"):
                continue
            if "://" in val or val.startswith("//"):
                if tag == "a" and attr == "href" and (val in ALLOWED_EXTERNAL or val == download_url):
                    continue
                errors.append(f"{rel}: external reference not allowed: <{tag} {attr}={val}>")
                continue
            if val.startswith("/"):
                errors.append(f"{rel}: absolute path (must be relative): {val}")
                continue
            path_part, _, frag = val.partition("#")
            if path_part:
                try:
                    raw = (p.parent / path_part).resolve().relative_to(out.resolve()).as_posix()
                except ValueError:
                    errors.append(f"{rel}: link leaves the site: {val}")
                    continue
                if raw in {r.rstrip("/") for r in release_files}:
                    if artifacts is None:
                        warnings.append(f"{rel}: release file not checked (no --artifacts): {raw}")
                    elif not (artifacts / raw).exists():
                        errors.append(f"{rel}: release file missing in --artifacts: {raw}")
                    continue
            if path_part == "":
                target = p
            else:
                target = (p.parent / path_part).resolve()
                if target.is_dir() or path_part.endswith("/"):
                    target = target / "index.html"
            try:
                site_rel = target.resolve().relative_to(out.resolve()).as_posix()
            except ValueError:
                errors.append(f"{rel}: link leaves the site: {val}")
                continue
            if not target.exists():
                errors.append(f"{rel}: broken link {val}")
                continue
            if frag and target.suffix == ".html":
                tlc = parsed.get(target)
                if tlc is not None and frag not in tlc.ids:
                    errors.append(f"{rel}: missing anchor #{frag} in {site_rel}")
    for w in sorted(set(warnings)):
        print("warning:", w)
    return errors


# ---------------------------------------------------------------- main

def build(cfg: dict, out: Path, artifacts: Path | None = None) -> None:
    values = validate_config(cfg)
    versions = third_party_versions()
    en = json.loads((SITE / "i18n" / "en.json").read_text(encoding="utf-8"))
    ru = json.loads((SITE / "i18n" / "ru.json").read_text(encoding="utf-8"))
    if set(en) != set(ru):
        raise BuildError(f"i18n keys differ: {sorted(set(en) ^ set(ru))}")
    if out.exists():
        shutil.rmtree(out)
    shutil.copytree(SITE / "static", out)
    pages = {}
    for lang, t in (("en", en), ("ru", ru)):
        pages[page_path(lang, "")] = home_page(t, lang, values)
        pages[page_path(lang, "privacy")] = privacy_page(t, lang, values)
        pages[page_path(lang, "licenses")] = licenses_page(t, lang, values, versions)
        for slug in DOC_PAGES:
            pages[page_path(lang, slug)] = doc_page(t, lang, values, slug)
    pages["404.html"] = not_found_page(en, ru)
    for rel, text in pages.items():
        dest = out / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(text, encoding="utf-8")
    (out / ".nojekyll").write_text("", encoding="utf-8")
    errors = check_output(out, values, artifacts)
    if errors:
        raise BuildError("site checks failed:\n  " + "\n  ".join(errors))


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config", required=True, type=Path, help="JSON file with placeholder values")
    ap.add_argument("--out", type=Path, default=SITE / "dist")
    ap.add_argument("--artifacts", type=Path, default=None,
                    help="directory laid out like the site root that holds the installer and source archives")
    args = ap.parse_args(argv)
    try:
        cfg = json.loads(args.config.read_text(encoding="utf-8"))
        build(cfg, args.out, args.artifacts)
    except (BuildError, OSError, json.JSONDecodeError) as e:
        print(f"build failed: {e}", file=sys.stderr)
        return 1
    print(f"site built in {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
