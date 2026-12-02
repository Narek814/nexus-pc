# Third-party programs in NexusPC-Setup.exe

CI (`.github/workflows/ci.yml`, job "installer") downloads these exact files, checks their SHA-256 and puts
them into the installer unmodified. Nothing here is compiled into Nexus PC.

| Program | Version | File | SHA-256 | License |
|---------|---------|------|---------|---------|
| OpenRGB | 1.1 (8e16de2) | https://codeberg.org/OpenRGB/OpenRGB/releases/download/release_1.1/OpenRGB_1.1_Windows_64_8e16de2.zip | `63291726c6fc84eb479ef2ee752e97e1187f6ce9c49fd27eee40ded588a8172a` | GPL-2.0 ([OpenRGB/LICENSE](OpenRGB/LICENSE)) |

**OpenRGB** runs as a separate program (Program Files\NexusPC\OpenRGB), started by the Nexus PC service as
its SDK server on 127.0.0.1. Source code of this exact version:
https://codeberg.org/OpenRGB/OpenRGB/src/tag/release_1.1 (archive:
https://codeberg.org/OpenRGB/OpenRGB/archive/release_1.1.tar.gz). A copy of this file and the license is
installed next to OpenRGB.exe.

**PawnIO driver is not included; install it from https://pawnio.eu.** The installer only reads the registry key
HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO and, if it is missing, shows the user a link to
pawnio.eu. A PawnIO installed earlier (also by Nexus PC 0.3.0–0.3.2) stays installed on update and removal.

**OpenRGB.exe** inside that archive has SHA-256
`e26ae71162795a8abcfb90c05c1572a00ba06ca63b886aca57392a0138963b1e` (pinned). CI checks it after unpacking
(ci.yml), and the agent starts only an OpenRGB.exe with this hash (`OpenRgbHost.PinnedSha256`).

**Contents of the OpenRGB archive** (26 files, shipped unmodified): OpenRGB.exe (GPL-2.0); Qt 6.8.3 —
Qt6Core, Qt6Gui, Qt6Widgets, Qt6OpenGL, Qt6Core5Compat and plugins qwindows, qmodernwindowsstyle, qgif, qico,
qjpeg (LGPL-3.0); libusb-1.0.dll 1.0.27 (LGPL-2.1), hidapi-hotplug.dll; PawnIOLib.dll (namazso/PawnIOLib,
commit aef64eb) - LGPL-2.1-or-later; PawnIO modules LpcIO, LedsValve, SmbusI801, SmbusIntelSkylakeIMC, SmbusNCT6793,
SmbusPIIX4 (*.bin, PawnIO.Modules 0.2.11, LGPL-2.1-or-later (include/pawnio.inc: 0BSD));
dxcompiler.dll (NCSA/MIT) and dxil.dll (Microsoft license) from the DirectX Shader Compiler.

**Source copies** of these components (OpenRGB, Qt, PawnIOLib aef64eb, PawnIO.Modules 0.2.11) are kept in
a GitHub Release of this repository and published on the site under `downloads/third-party-sources/`. File
names, SHA-256 and URLs: `tools/pages/third-party-sources/sources.lock`.

To update a version: change the URL and SHA-256 here and in ci.yml together. For OpenRGB also update the
OpenRGB.exe hash in three places: ci.yml, `OpenRgbHost.PinnedSha256` and the test
`OpenRgbIdentityTests.Pinned_hash_is_the_one_of_openrgb_1_1`.
