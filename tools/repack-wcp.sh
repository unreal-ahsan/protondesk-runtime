#!/usr/bin/env bash
# ProtonDesk: give a .wcp a distinct identity inside GameNative without rebuilding it.
# GameNative installs content to <type>/<versionName>-<versionCode> and refuses ERROR_EXIST on a
# clash, and WineInfo parses Proton names with a strict regex
#   ^(wine|proton)-<ver>(-<sub>)?-(x86|x86_64|arm64ec)(-<n>)?$
# so we keep versionName unchanged and bump versionCode (official + 100) instead.
#
# Usage: bash repack-wcp.sh <in.wcp> <out.wcp> <versionCode> [description-suffix]
set -euo pipefail
in="$(realpath "$1")"; out="$(realpath -m "$2")"; code="$3"; suffix="${4:- [ProtonDesk local build]}"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$(dirname "$out")"
tar -xJf "$in" -C "$work" 2>/dev/null || tar --zstd -xf "$in" -C "$work"
python3 - "$work/profile.json" "$code" "$suffix" <<'PY'
import json, sys
p, code, suffix = sys.argv[1], int(sys.argv[2]), sys.argv[3]
d = json.load(open(p))
d["versionCode"] = code
if suffix not in d.get("description", ""):
    d["description"] = d.get("description", "") + suffix
json.dump(d, open(p, "w"), indent=2)
print(f'{d["type"]} {d["versionName"]} code={d["versionCode"]}')
PY
( cd "$work" && tar -cJf "$out.tmp" $(ls -A) )
mv "$out.tmp" "$out"
echo "repacked: $out ($(du -h "$out" | cut -f1))"
