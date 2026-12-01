#!/usr/bin/env python3
"""Write an SPDX 2.3 JSON SBOM for the third-party source copies of NexusPC-Setup.exe.

Used by .github/workflows/third-party-sources.yml. Standard library only; reads nothing it downloads
except to hash it (files are never unpacked or run).

    python3 -I tools/pages/third-party-sources/make_sbom.py --dir DIR --tag TAG --repo OWNER/REPO \
        --out DIR/sbom.spdx.json [--pawnio-commit SHA] [--modules-tag TAG] [--modules-commit SHA]
"""
import argparse
import datetime
import hashlib
import json
import sys
import uuid
from pathlib import Path


def sha256(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", type=Path, required=True)
    ap.add_argument("--tag", required=True)
    ap.add_argument("--repo", required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--pawnio-commit", default="")
    ap.add_argument("--modules-tag", default="")
    ap.add_argument("--modules-commit", default="")
    a = ap.parse_args()

    rel = f"https://github.com/{a.repo}/releases/download/{a.tag}/"
    mt = a.modules_tag
    # (spdx id, name, version, file in --dir or None, upstream, declared license, comment)
    comps = [
        ("OpenRGB", "OpenRGB", "1.1", "OpenRGB-release_1.1.tar.gz",
         "https://codeberg.org/OpenRGB/OpenRGB/archive/release_1.1.tar.gz", "GPL-2.0-only",
         "Binary shipped: OpenRGB_1.1_Windows_64_8e16de2.zip (OpenRGB.exe, Qt 6.8.3, libusb 1.0.27, hidapi, "
         "PawnIOLib.dll + PawnIO modules, dxcompiler.dll, dxil.dll). libusb, hidapi, mbedtls are vendored "
         "inside this source archive."),
        ("qtbase", "Qt Base", "6.8.3", "qtbase-everywhere-src-6.8.3.tar.xz",
         "https://download.qt.io/archive/qt/6.8/6.8.3/submodules/qtbase-everywhere-src-6.8.3.tar.xz",
         "LGPL-3.0-only", "Qt6Core, Qt6Gui, Qt6Widgets, Qt6OpenGL and plugins qwindows, qmodernwindowsstyle, "
         "qgif, qico, qjpeg inside the OpenRGB archive."),
        ("qt5compat", "Qt 5 Core Compat", "6.8.3", "qt5compat-everywhere-src-6.8.3.tar.xz",
         "https://download.qt.io/archive/qt/6.8/6.8.3/submodules/qt5compat-everywhere-src-6.8.3.tar.xz",
         "LGPL-3.0-only", "Qt6Core5Compat inside the OpenRGB archive."),
        ("PawnIO", "PawnIO driver", "2.2.0", "PawnIO-2.2.0-src.tar.gz",
         "https://github.com/namazso/PawnIO/tree/2.2.0", "GPL-2.0-or-later WITH LicenseRef-PawnIO-exception",
         f"git clone --recursive --branch 2.2.0, including submodules (PawnPP). Commit: {a.pawnio_commit or 'unknown'}. "
         "Installed by PawnIO_setup.exe 2.2.0 (author's signed installer, shipped unmodified; "
         "PawnIO.Setup sources are not published by the author)."),
        ("PawnIO-Modules", "PawnIO.Modules", mt or "NOASSERTION",
         f"PawnIO.Modules-{mt}-src.tar.gz" if mt else None,
         "https://github.com/namazso/PawnIO.Modules", "LGPL-2.1-only",
         ("PawnIOLib.dll and *.bin modules (LpcIO, LedsValve, SmbusI801, SmbusIntelSkylakeIMC, SmbusNCT6793, "
          "SmbusPIIX4) inside the OpenRGB archive. ")
         + (f"Commit: {a.modules_commit or 'unknown'}." if mt else
            "PENDING: the tag matching the shipped binaries is not known yet; no source copy in this release.")),
        ("DXC", "DirectX Shader Compiler", "NOASSERTION", None,
         "https://github.com/microsoft/DirectXShaderCompiler", "NCSA AND MIT AND LicenseRef-Microsoft-DXIL",
         "dxcompiler.dll (NCSA/MIT), dxil.dll (Microsoft license) inside the OpenRGB archive. Source copy not "
         "required by these licenses; license texts provided. dxil.dll license text: PENDING."),
    ]

    pkgs, rels = [], []
    for sid, name, ver, fname, upstream, lic, comment in comps:
        pkg = {
            "SPDXID": f"SPDXRef-Package-{sid}",
            "name": name,
            "versionInfo": ver,
            "supplier": "NOASSERTION",
            "filesAnalyzed": False,
            "licenseConcluded": "NOASSERTION",
            "licenseDeclared": lic,
            "copyrightText": "NOASSERTION",
            "comment": comment,
            "externalRefs": [],
        }
        if fname:
            p = a.dir / fname
            if not p.is_file():
                print(f"missing file: {p}", file=sys.stderr)
                return 1
            pkg["packageFileName"] = fname
            pkg["downloadLocation"] = rel + fname
            pkg["checksums"] = [{"algorithm": "SHA256", "checksumValue": sha256(p)}]
            pkg["sourceInfo"] = f"Upstream: {upstream}"
        else:
            pkg["downloadLocation"] = upstream if sid == "DXC" else "NOASSERTION"
            pkg["sourceInfo"] = f"Upstream: {upstream}"
        if not pkg["externalRefs"]:
            del pkg["externalRefs"]
        pkgs.append(pkg)
        rels.append({"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES",
                     "relatedSpdxElement": pkg["SPDXID"]})

    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    doc = {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": f"NexusPC-Setup third-party sources {a.tag}",
        "documentNamespace": f"https://github.com/{a.repo}/spdx/{a.tag}/{uuid.uuid4()}",
        "creationInfo": {"created": now, "creators": ["Tool: nexus-pc make_sbom.py"]},
        "hasExtractedLicensingInfos": [
            {"licenseId": "LicenseRef-PawnIO-exception", "name": "PawnIO special exception",
             "extractedText": "See PawnIO-exception.txt (README.md of PawnIO 2.2.0, section License)."},
            {"licenseId": "LicenseRef-Microsoft-DXIL", "name": "Microsoft license for dxil.dll",
             "extractedText": "LICENSE-MS.txt of the DirectXShaderCompiler release (pending)."},
        ],
        "packages": pkgs,
        "relationships": rels,
    }
    a.out.write_text(json.dumps(doc, indent=2) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
