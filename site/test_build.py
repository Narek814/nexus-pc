"""Tests for site/build.py (stdlib unittest): python3 -I site/test_build.py"""
import json, re, sys, tempfile, unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import build  # noqa: E402

CFG = json.loads((Path(__file__).resolve().parent / "config.example.json").read_text(encoding="utf-8"))


class BuildTests(unittest.TestCase):
    def run_build(self, **over):
        cfg = dict(CFG, **over)
        out = Path(tempfile.mkdtemp()) / "dist"
        build.build(cfg, out)
        return out

    def test_builds_all_pages(self):
        out = self.run_build()
        for p in ["index.html", "ru/index.html", "privacy/index.html", "ru/privacy/index.html",
                  "licenses/index.html", "ru/licenses/index.html", "404.html"]:
            self.assertTrue((out / p).exists(), p)
        self.assertIn('<html lang="ru">', (out / "ru/index.html").read_text(encoding="utf-8"))

    def test_missing_required_fails(self):
        for key in build.REQUIRED:
            with self.subTest(key=key), self.assertRaises(build.BuildError):
                self.run_build(**{key: ""})

    def test_contact_hidden_when_empty(self):
        out = self.run_build(CONTACT_EMAIL="")
        self.assertNotIn("Contact", (out / "privacy/index.html").read_text(encoding="utf-8"))
        self.assertNotIn("Связь", (out / "ru/privacy/index.html").read_text(encoding="utf-8"))

    def test_contact_shown(self):
        out = self.run_build(CONTACT_EMAIL="a@example.org")
        self.assertIn("mailto:a@example.org", (out / "ru/privacy/index.html").read_text(encoding="utf-8"))

    def test_foreign_download_url_rejected(self):
        good = CFG["DOWNLOAD_URL"]
        for url in ("https://x.example/a.exe", "downloads/NexusPC-Setup.exe", good + "?x=1",
                    good.replace("Narek814/nexus-pc", "someone/else"), good.replace("https://", "http://")):
            with self.subTest(url=url), self.assertRaises(build.BuildError):
                self.run_build(DOWNLOAD_URL=url)

    def test_leftover_placeholder_detected(self):
        out = self.run_build()
        (out / "index.html").write_text("{VERSION}", encoding="utf-8")
        errs = build.check_output(out, build.validate_config(CFG), None)
        self.assertTrue(any("{VERSION}" in e for e in errs))

    def test_no_draft_banner_and_revision_date(self):
        out = self.run_build()
        for p, rev in (("privacy/index.html", build.PRIVACY_REVISION), ("ru/privacy/index.html", build.PRIVACY_REVISION),
                       ("terms/index.html", build.TERMS_REVISION), ("ru/terms/index.html", build.TERMS_REVISION)):
            html = (out / p).read_text(encoding="utf-8")
            with self.subTest(page=p):
                self.assertNotIn('class="draft"', html)
                meta = re.search(r'<p class="meta">([^<]*)</p>', html)
                self.assertIsNotNone(meta)
                self.assertIn(rev, meta.group(1))

    def test_licenses_link_to_sources(self):
        out = self.run_build()
        href = CFG["THIRD_PARTY_SOURCES_PATH"]
        for p in ["licenses/index.html", "ru/licenses/index.html"]:
            html = (out / p).read_text(encoding="utf-8")
            with self.subTest(page=p):
                self.assertIn('id="third-party-sources"', html)
                self.assertIn(href, html)
                for comp in ("Qt", "libusb", "hidapi", "dxil.dll"):
                    self.assertIn(comp, html)

    def test_licenses_no_pawnio_setup(self):
        for over in ({}, {"DOWNLOADS_PAUSED": "true"}):
            out = self.run_build(**over)
            for f in out.rglob("*"):
                if f.is_file():
                    with self.subTest(file=str(f.relative_to(out)), **over):
                        self.assertNotIn(b"PawnIO_setup", f.read_bytes())
            self.assertFalse((out / "assets/licenses/PawnIO-LICENSE.txt").exists())

    def test_licenses_pawnio_sources(self):
        out = self.run_build()
        href = CFG["THIRD_PARTY_SOURCES_PATH"]
        for p in ["licenses/index.html", "ru/licenses/index.html"]:
            html = (out / p).read_text(encoding="utf-8")
            for name, ver in (("PawnIOLib", "commit aef64eb"), ("PawnIO.Modules", "0.2.11")):
                with self.subTest(page=p, comp=name):
                    row = re.search(rf'<tr><th scope="row"[^>]*>{re.escape(name)}</th>(.*?)</tr>', html)
                    self.assertIsNotNone(row)
                    self.assertIn(ver, row.group(1))
                    self.assertIn("LGPL-2.1", row.group(1))
                    self.assertIn(href, row.group(1))
            self.assertNotIn("PawnIO driver", html)
            self.assertNotIn("Драйвер PawnIO", html)

    def test_pawnio_hint_on_download_and_faq(self):
        for over in ({}, {"DOWNLOADS_PAUSED": "true"}):
            out = self.run_build(**over)
            for p in ("index.html", "ru/index.html"):
                html = (out / p).read_text(encoding="utf-8")
                with self.subTest(page=p, **over):
                    self.assertIn('id="pawnio-note"', html)
                    self.assertIn('href="https://pawnio.eu/"', html)
                    self.assertIn("pawnio.eu", html[html.index('id="faq'):])

    def test_pricing_section(self):
        out = self.run_build()
        dl = CFG["DOWNLOAD_URL"]
        for p, lang in (("index.html", "en"), ("ru/index.html", "ru")):
            t = json.loads((Path(build.__file__).parent / "i18n" / f"{lang}.json").read_text(encoding="utf-8"))
            html = (out / p).read_text(encoding="utf-8")
            with self.subTest(page=p):
                i_f, i_p, i_s = (html.index(f'<section id="{s}"') for s in ("features", "pricing", "security"))
                self.assertTrue(i_f < i_p < i_s)
                self.assertEqual(html.count('href="#pricing"'), 3)  # desktop nav, menu, featuresNote
                self.assertEqual(html.count(f'href="{dl}" download'), 3)  # hero + two plans
                for k in ("prFreeCtaA11y", "prProCtaA11y", "prProPriceA11y", "prBadge", "prPriceNote",
                          "prFreeListLabel", "prProListLabel", "faqFreeA"):
                    self.assertIn(build.esc(t[k]), html, k)
                sec = html[i_p:i_s]
                self.assertNotIn("http", sec.replace(dl, ""))  # only the installer link
            for sub in ("privacy", "licenses"):
                page = (out / p).parent / sub / "index.html"
                home = build.link_to(build.page_path(lang, sub), build.page_path(lang, ""))
                self.assertEqual(page.read_text(encoding="utf-8").count(f'href="{home}#pricing"'), 2)


    # ------------------------------------------------ SITE-LEGAL-1
    NEW = ("terms", "support", "security")

    def test_i18n_keys_match(self):
        d = Path(build.__file__).parent / "i18n"
        en = json.loads((d / "en.json").read_text(encoding="utf-8"))
        ru = json.loads((d / "ru.json").read_text(encoding="utf-8"))
        self.assertEqual(set(en), set(ru))
        for k in en:
            self.assertTrue(en[k].strip() and ru[k].strip(), k)

    def test_new_pages_both_languages(self):
        out = self.run_build()
        for slug in self.NEW:
            for lang in ("en", "ru"):
                p = build.page_path(lang, slug)
                with self.subTest(page=p):
                    html = (out / p).read_text(encoding="utf-8")
                    self.assertIn(f'<html lang="{lang}">', html)
                    other = "ru" if lang == "en" else "en"
                    self.assertIn(f'href="{build.link_to(p, build.page_path(other, slug))}" hreflang="{other}"', html)
                    self.assertIn(build.CSP, html)
        for p in ("terms/index.html", "ru/terms/index.html"):
            html = (out / p).read_text(encoding="utf-8")
            self.assertIn(f'href="{build.APPLE_EULA_URL}"', html)
            lang = "ru" if p.startswith("ru/") else "en"
            self.assertIn(f'href="{build.link_to(p, build.page_path(lang, "licenses"))}"', html)
        for p in ("security/index.html", "ru/security/index.html"):
            self.assertIn(build.REPO_SECURITY_URL, (out / p).read_text(encoding="utf-8"))

    def test_header_security_links_to_page(self):
        out = self.run_build()
        import re
        for page in out.rglob("index.html"):
            rel = page.relative_to(out).as_posix()
            lang = "ru" if rel.startswith("ru/") else "en"
            html = page.read_text(encoding="utf-8")
            start = html.index('<nav class="nav-desktop"')
            nav = html[start:html.index("</nav>", start)]
            with self.subTest(page=rel):
                target = build.link_to(rel, build.page_path(lang, "security"))
                m = re.search(r'<li><a href="([^"]+)"([^>]*)>[^<]*</a></li><li><a href="[^"]*#start"', nav)
                self.assertIsNotNone(m)
                self.assertEqual(m.group(1), target)
                self.assertNotIn("#security", nav)
                dest = (page.parent / target).resolve()
                self.assertTrue((dest / "index.html").is_file() or dest.is_file())
                self.assertEqual('aria-current="page"' in m.group(2), rel.endswith("security/index.html"))

    def test_footer_links_resolve_on_every_page(self):
        out = self.run_build()
        import re
        for page in out.rglob("index.html"):
            html = page.read_text(encoding="utf-8")
            foot = html[html.index('<ul class="footer-links">'):html.index("</ul>", html.index('<ul class="footer-links">'))]
            hrefs = re.findall(r'href="([^"]+)"', foot)
            with self.subTest(page=str(page.relative_to(out))):
                self.assertEqual(len(hrefs), len(build.FOOTER_PAGES) + 1)
                for h in hrefs:
                    if h.startswith("https://"):
                        continue
                    target = (page.parent / h).resolve()
                    self.assertTrue((target / "index.html").exists(), h)

    def test_contact_on_new_pages(self):
        out = self.run_build(CONTACT_EMAIL="a@example.org")
        for p in ("support/index.html", "ru/support/index.html", "terms/index.html", "ru/terms/index.html"):
            self.assertIn('href="mailto:a@example.org"', (out / p).read_text(encoding="utf-8"), p)
        out = self.run_build(CONTACT_EMAIL="")
        self.assertNotIn("mailto:", (out / "support/index.html").read_text(encoding="utf-8"))

    def test_privacy_google_permissions_link(self):
        out = self.run_build()
        for p in ("privacy/index.html", "ru/privacy/index.html"):
            self.assertIn('href="https://myaccount.google.com/permissions" rel="noopener"',
                          (out / p).read_text(encoding="utf-8"), p)
        for f in out.rglob("*.html"):
            self.assertNotIn("](@", f.read_text(encoding="utf-8"), str(f))

    def test_privacy_account_sections(self):
        out = self.run_build()
        for p, words in (("privacy/index.html", ("Supabase", "Ireland", "TOTP", "App Store")),
                         ("ru/privacy/index.html", ("Supabase", "Ирландия", "TOTP", "App Store"))):
            html = (out / p).read_text(encoding="utf-8")
            for w in words:
                self.assertIn(w, html)

    def test_privacy_advertising_section(self):
        out = self.run_build()
        for p, h in (("privacy/index.html", "<h2>Advertising in the iPhone app</h2>"),
                     ("ru/privacy/index.html", "<h2>Реклама в приложении для iPhone</h2>")):
            html = (out / p).read_text(encoding="utf-8")
            self.assertIn(h, html)
            for w in ("AdMob", "IDFA", "Pro", build.PRIVACY_REVISION):
                self.assertIn(w, html)
            for url in ("https://policies.google.com/privacy",
                        "https://policies.google.com/technologies/partner-sites"):
                self.assertIn(f'href="{url}" rel="noopener"', html)
        # No ads/trackers on the site itself.
        self.assertIn("no trackers", (out / "privacy/index.html").read_text(encoding="utf-8"))
        self.assertIn("трекеров", (out / "ru/privacy/index.html").read_text(encoding="utf-8"))

    def test_privacy_gdpr_sections(self):
        for email in ("a@example.org", ""):
            out = self.run_build(CONTACT_EMAIL=email)
            for lang in ("en", "ru"):
                t = json.loads((Path(build.__file__).parent / "i18n" / f"{lang}.json").read_text(encoding="utf-8"))
                html = (out / build.page_path(lang, "privacy")).read_text(encoding="utf-8")
                with self.subTest(lang=lang, email=email):
                    self.assertIn("Lusine Vardanyan", html)
                    for k in ("privBasisH", "privBasisAbuse", "privTransferP", "privRightsP", "privRightsComplaint"):
                        self.assertIn(build.esc(t[k]), html, k)
                    self.assertEqual('href="mailto:a@example.org"' in html, bool(email))
                    self.assertEqual(build.esc(t["docContactPending"]) in html, not email)

    def test_dxil_license_label(self):
        out = self.run_build()
        for p, label, src in (("licenses/index.html", ">License<", "Source code"),
                              ("ru/licenses/index.html", ">Лицензия<", "Исходный код")):
            html = (out / p).read_text(encoding="utf-8")
            row = html[html.index("dxil.dll"):]
            row = row[:row.index("</tr>")]
            self.assertIn(label, row)
            self.assertNotIn(">" + src + "<", row)
            self.assertIn('class="lic-sep"', html)

    PAUSE = {"en": "Download temporarily unavailable — a new version is coming soon.",
             "ru": "Скачивание временно недоступно — скоро выйдет новая версия."}

    def _hrefs(self, out):
        res = {}
        for p in out.rglob("*.html"):
            lc = build.LinkCollector()
            lc.feed(p.read_text(encoding="utf-8"))
            res[p.relative_to(out).as_posix()] = [v for _, _, v in lc.refs]
        return res

    def test_downloads_paused(self):
        out = self.run_build(DOWNLOADS_PAUSED="true", DOWNLOAD_URL="", SIZE_MB="", SHA256="")
        for page, refs in self._hrefs(out).items():
            with self.subTest(page=page):
                self.assertFalse([r for r in refs if "Setup.exe" in r or "downloads/NexusPC" in r])
                self.assertNotIn('" download ', (out / page).read_text(encoding="utf-8"))
        for lang, pre in (("en", ""), ("ru", "ru/")):
            home = (out / pre / "index.html").read_text(encoding="utf-8")
            self.assertEqual(home.count(self.PAUSE[lang]), 4)  # hero + Free + Pro + step 1
            self.assertNotIn('id="sha-value"', home)
            self.assertNotIn('id="copy-sha"', home)
            self.assertIn(self.PAUSE[lang], (out / pre / "support/index.html").read_text(encoding="utf-8"))
            lic = (out / pre / "licenses/index.html").read_text(encoding="utf-8")
            self.assertIn(CFG["THIRD_PARTY_SOURCES_PATH"], lic)
            self.assertIn('id="third-party-sources"', lic)
        self.assertTrue(any("licenses/" in r for r in self._hrefs(out)["index.html"]))
        for p in out.rglob("*.html"):
            with self.subTest(text=p.relative_to(out).as_posix()):
                html = p.read_text(encoding="utf-8")
                self.assertNotIn("NexusPC-Setup.exe", html)
                self.assertNotIn('id="faq-verify"', html)
                self.assertNotIn("Get-FileHash", html)
        for pre in ("", "ru/"):
            self.assertEqual((out / pre / "index.html").read_text(encoding="utf-8").count("step-num"), 3)

    def test_downloads_paused_keeps_full_config_valid(self):
        out = self.run_build(DOWNLOADS_PAUSED="true")
        self.assertNotIn("NexusPC-Setup.exe", " ".join(sum(self._hrefs(out).values(), [])))

    def test_normal_mode_unchanged(self):
        for flag in ("", "false"):
            out = self.run_build(DOWNLOADS_PAUSED=flag)
            home = (out / "index.html").read_text(encoding="utf-8")
            self.assertEqual(home.count('href="' + CFG["DOWNLOAD_URL"] + '"'), 3)
            self.assertIn('id="sha-value"', home)
            self.assertIn('id="faq-verify"', home)
            self.assertIn("Download NexusPC-Setup.exe", home)
            self.assertNotIn(self.PAUSE["en"], home)

    def test_downloads_paused_invalid_value(self):
        with self.assertRaises(build.BuildError):
            self.run_build(DOWNLOADS_PAUSED="yes")


if __name__ == "__main__":
    unittest.main()
