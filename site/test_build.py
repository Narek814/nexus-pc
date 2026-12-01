"""Tests for site/build.py (stdlib unittest): python3 -I site/test_build.py"""
import json, sys, tempfile, unittest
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

    def test_absolute_download_path_rejected(self):
        with self.assertRaises(build.BuildError):
            self.run_build(DOWNLOAD_PATH="https://x.example/a.exe")

    def test_leftover_placeholder_detected(self):
        out = self.run_build()
        (out / "index.html").write_text("{VERSION}", encoding="utf-8")
        errs = build.check_output(out, build.validate_config(CFG), None)
        self.assertTrue(any("{VERSION}" in e for e in errs))

    def test_draft_banner_and_csp(self):
        out = self.run_build()
        for p in ["privacy/index.html", "ru/privacy/index.html"]:
            self.assertIn('class="draft"', (out / p).read_text(encoding="utf-8"))

    def test_licenses_link_to_sources(self):
        out = self.run_build()
        href = CFG["THIRD_PARTY_SOURCES_PATH"]
        for p in ["licenses/index.html", "ru/licenses/index.html"]:
            html = (out / p).read_text(encoding="utf-8")
            with self.subTest(page=p):
                self.assertIn('id="third-party-sources"', html)
                self.assertIn(href, html)
                for comp in ("Qt", "libusb", "hidapi", "dxil.dll", "PawnIO_setup.exe"):
                    self.assertIn(comp, html)

    def test_pricing_section(self):
        out = self.run_build()
        dl = CFG["DOWNLOAD_PATH"]
        for p, lang in (("index.html", "en"), ("ru/index.html", "ru")):
            t = json.loads((Path(build.__file__).parent / "i18n" / f"{lang}.json").read_text(encoding="utf-8"))
            html = (out / p).read_text(encoding="utf-8")
            with self.subTest(page=p):
                i_f, i_p, i_s = (html.index(f'<section id="{s}"') for s in ("features", "pricing", "security"))
                self.assertTrue(i_f < i_p < i_s)
                self.assertEqual(html.count('href="#pricing"'), 3)  # desktop nav, menu, featuresNote
                root = build.rel_root(p)
                self.assertEqual(html.count(f'href="{root}{dl}" download'), 3)  # hero + two plans
                for k in ("prFreeCtaA11y", "prProCtaA11y", "prProPriceA11y", "prBadge", "prPriceNote",
                          "prFreeListLabel", "prProListLabel", "faqFreeA"):
                    self.assertIn(build.esc(t[k]), html, k)
                sec = html[i_p:i_s]
                self.assertNotIn("http", sec)
            for sub in ("privacy", "licenses"):
                page = (out / p).parent / sub / "index.html"
                home = build.link_to(build.page_path(lang, sub), build.page_path(lang, ""))
                self.assertEqual(page.read_text(encoding="utf-8").count(f'href="{home}#pricing"'), 2)


if __name__ == "__main__":
    unittest.main()
