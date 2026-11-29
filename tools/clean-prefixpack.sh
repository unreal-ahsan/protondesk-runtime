#!/usr/bin/env bash
# ProtonDesk: clean the Wine prefix (prefixPack.txz) inside a Proton/Wine .wcp before publishing.
#
# The proton-wine packaging step downloads GameNative/bionic-prefix-files' prefixPack. Audit
# (2026-11-29): it is a Wine-generated prefix (Wine builtin DLLs/EXEs, placeholders, registry),
# plus two things we do not republish:
#   - drive_c/windows/notepad.exe: actually AkelPad (third-party editor), not Wine's notepad;
#     Wine's own notepad is in the Wine package itself
#   - macOS AppleDouble "._*" metadata files left over from packaging
# Everything else is kept unchanged.
#
# Usage: clean-prefixpack.sh <in.wcp> <out.wcp>
set -euo pipefail
in="$(realpath "$1")"; out="$(realpath -m "$2")"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$work/wcp" "$work/prefix" "$(dirname "$out")"
tar -xJf "$in" -C "$work/wcp" 2>/dev/null || tar --zstd -xf "$in" -C "$work/wcp"
[ -f "$work/wcp/prefixPack.txz" ] || { echo "no prefixPack.txz in $in"; exit 1; }
tar -xJf "$work/wcp/prefixPack.txz" -C "$work/prefix"

removed=0
n="$(find "$work/prefix" -name '._*' | wc -l)"; find "$work/prefix" -name '._*' -delete; removed=$((removed + n))
np="$work/prefix/.wine/drive_c/windows/notepad.exe"
if [ -f "$np" ] && ! grep -aqE "Wine (builtin|placeholder)" "$np"; then
  akel="$(strings -el "$np" | grep -c AkelPad || true)"   # no `grep -q` under pipefail (SIGPIPE)
  if [ "${akel:-0}" -gt 0 ]; then rm -f "$np"; removed=$((removed + 1)); echo "removed AkelPad notepad.exe"; fi
fi
echo "removed $removed file(s) from the prefix"

# Anything left that is a PE file without Wine's builtin marker gets reported (and fails the build).
leftover="$(find "$work/prefix" -type f \( -iname '*.dll' -o -iname '*.exe' \) -size +4k \
  -exec sh -c 'grep -aqE "Wine (builtin|placeholder)" "$1" || echo "$1"' _ {} \;)"
if [ -n "$leftover" ]; then echo "unexpected non-Wine binaries:"; echo "$leftover"; exit 1; fi

( cd "$work/prefix" && tar -cJf "$work/wcp/prefixPack.txz" $(ls -A) )
( cd "$work/wcp" && tar -cJf "$out.tmp" $(ls -A) )
mv "$out.tmp" "$out"
echo "cleaned: $out ($(du -h "$out" | cut -f1))"
