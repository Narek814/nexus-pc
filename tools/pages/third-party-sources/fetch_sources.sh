#!/usr/bin/env bash
# Download the third-party source copies listed in sources.lock into DEST and check SHA-256.
# Used by .github/workflows/pages.yml (job "site"). Files are only hashed, never unpacked or run.
#   bash tools/pages/third-party-sources/fetch_sources.sh LOCKFILE DEST
set -euo pipefail
lock="$1"
dest="$2"
mkdir -p "$dest"
: > "$dest/SHA256SUMS"
sums=() names=() urls=()
pending=0
# Pass 1: validate every line before downloading anything.
while read -r sum name url extra || [[ -n "${sum:-}" ]]; do
  [[ -z "${sum:-}" || "$sum" == \#* ]] && continue
  if [[ -n "${extra:-}" || -z "${url:-}" ]]; then echo "sources.lock: bad line for '${name:-}'"; exit 1; fi
  if [[ "$sum" == "PENDING" ]]; then
    echo "::error::sources.lock: hash for $name is not filled. The site cannot be published without the third-party source copies. Run 'Third-party sources (GitHub Release)' and fill sources.lock (docs/RELEASE_CHECKLIST.md)."
    pending=1
    continue
  fi
  [[ "$sum" =~ ^[0-9a-f]{64}$ ]] || { echo "sources.lock: bad SHA-256 for $name"; exit 1; }
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || { echo "sources.lock: bad file name $name"; exit 1; }
  [[ "$url" == https://* ]] || { echo "sources.lock: URL must be https: $url"; exit 1; }
  sums+=("$sum") names+=("$name") urls+=("$url")
done < "$lock"
if [[ "$pending" -ne 0 ]]; then exit 1; fi
if [[ "${#names[@]}" -eq 0 ]]; then echo "sources.lock lists no files"; exit 1; fi
# Pass 2: download.
for i in "${!names[@]}"; do
  curl -fsSL --proto '=https' --tlsv1.2 --retry 3 -o "$dest/${names[$i]}" "${urls[$i]}"
  printf '%s  %s\n' "${sums[$i]}" "${names[$i]}" >> "$dest/SHA256SUMS"
done
(cd "$dest" && sha256sum -c --strict SHA256SUMS)
