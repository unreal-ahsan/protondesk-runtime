#!/usr/bin/env bash
# ProtonDesk: build DXVK (D3D8-11 -> Vulkan) and VKD3D-Proton (D3D12 -> Vulkan) in WSL2,
# matching the packages GameNative ships:
#   DXVK 2.7.1-gn3      = GameNative/dxvk tag gn-2.7.1-gn3 (upstream v2.7.1 + 3 Adreno storage-format fixes)
#   VKD3D-Proton 3.1-gn1 = upstream v3.1 + cherry-pick 563eb6ca (Turnip OpenExistingHeapFromAddress fix)
# Both produce x86_64 (system32) + i686 (syswow64) PE DLLs; under ARM64EC Wine they run in the
# game's emulated x86 process via FEX. Packaged as GameNative .wcp (profile.json + system32/ + syswow64/).
#
# Usage: bash build-dxwrappers.sh [setup|dxvk|vkd3d|all]   (default: all)
set -euo pipefail

DXVK_REPO="https://github.com/GameNative/dxvk.git"
DXVK_REF="${DXVK_REF:-gn-2.7.1-gn3}"
DXVK_VERSION="${DXVK_VERSION:-2.7.1-gn3}"
VKD3D_REPO="https://github.com/HansKristian-Work/vkd3d-proton.git"
VKD3D_REF="${VKD3D_REF:-v3.1}"
VKD3D_PICKS="${VKD3D_PICKS:-563eb6caaa8fb1386cbc629e7527c6522f5bfde8}"
VKD3D_VERSION="${VKD3D_VERSION:-3.1-gn1}"
LLVM_MINGW="${LLVM_MINGW:-$HOME/toolchains/llvm-mingw-20260922-ucrt-ubuntu-22.04-x86_64}"

SRC="$HOME/src"
OUT="$HOME/dxwrappers-out"
STEP="${1:-all}"
log() { echo; echo "==> [$(date +%H:%M:%S)] $*"; }

setup() {
  log "packages (mingw-w64 posix threads, meson, glslang, widl)"
  sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y \
    mingw-w64 mingw-w64-tools g++-mingw-w64 gcc-mingw-w64 meson ninja-build glslang-tools git python3 zstd xz-utils
  # DXVK / vkd3d-proton need the POSIX thread model (std::thread / std::mutex).
  for t in x86_64 i686; do
    for c in gcc g++; do
      sudo update-alternatives --set "$t-w64-mingw32-$c" "/usr/bin/$t-w64-mingw32-$c-posix"
    done
  done
  x86_64-w64-mingw32-g++ -v 2>&1 | grep -E "Thread model|gcc version"
  glslangValidator --version | head -1
  mkdir -p "$SRC" "$OUT"
}

# make_wcp <type> <versionName> <description> <stage dir with system32/ syswow64/> <out file>
make_wcp() {
  local type="$1" ver="$2" desc="$3" stage="$4" out="$5"
  python3 - "$stage" "$type" "$ver" "$desc" <<'PY'
import json, os, sys
stage, typ, ver, desc = sys.argv[1:5]
files = []
for sub, var in (("system32", "${system32}"), ("syswow64", "${syswow64}")):
    d = os.path.join(stage, sub)
    for name in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        files.append({"source": f"{sub}/{name}", "target": f"{var}/{name}"})
json.dump({"type": typ, "versionName": ver, "versionCode": 0, "description": desc, "files": files},
          open(os.path.join(stage, "profile.json"), "w"), indent=2)
PY
  tar -C "$stage" -cJf "$out" profile.json system32 syswow64
  echo "package: $out ($(du -h "$out" | cut -f1))"
}

dxvk() {
  log "DXVK $DXVK_REF"
  rm -rf "$SRC/dxvk"
  git clone --depth 1 --branch "$DXVK_REF" --recurse-submodules --shallow-submodules "$DXVK_REPO" "$SRC/dxvk"
  cd "$SRC/dxvk"
  git log -1 --format='DXVK source: %H %s'
  rm -rf "$OUT/dxvk-build"
  ./package-release.sh "$DXVK_VERSION" "$OUT/dxvk-build" --no-package
  local built="$OUT/dxvk-build/dxvk-$DXVK_VERSION" stage="$OUT/dxvk-stage"
  rm -rf "$stage" && mkdir -p "$stage/system32" "$stage/syswow64"
  cp "$built"/x64/*.dll "$stage/system32/"
  cp "$built"/x32/*.dll "$stage/syswow64/"
  make_wcp DXVK "$DXVK_VERSION" "DXVK $DXVK_VERSION ($DXVK_REF $(git rev-parse --short HEAD)), ProtonDesk local build" \
    "$stage" "$OUT/dxvk-$DXVK_VERSION.wcp"
}

vkd3d() {
  log "VKD3D-Proton $VKD3D_REF + $VKD3D_PICKS"
  rm -rf "$SRC/vkd3d-proton"
  git clone --branch "$VKD3D_REF" --recurse-submodules "$VKD3D_REPO" "$SRC/vkd3d-proton"
  cd "$SRC/vkd3d-proton"
  git config user.name protondesk-build; git config user.email build@localhost
  for c in $VKD3D_PICKS; do
    git fetch -q origin "$c" || true
    git cherry-pick -x "$c"
  done
  git log -3 --format='VKD3D source: %h %s'
  rm -rf "$OUT/vkd3d-build"
  # vkd3d-proton 3.x needs newer mingw-w64 headers (e.g. PATHCCH_NONE) than Ubuntu 24.04 ships;
  # llvm-mingw provides current headers and drop-in x86_64/i686-w64-mingw32-gcc names.
  if [ ! -d "$LLVM_MINGW" ]; then
    local tag; tag="$(basename "$LLVM_MINGW" | sed -E 's/^llvm-mingw-([0-9]+)-.*/\1/')"
    mkdir -p "$LLVM_MINGW"
    curl -fL --retry 3 "https://github.com/mstorsjo/llvm-mingw/releases/download/$tag/llvm-mingw-$tag-ucrt-ubuntu-22.04-x86_64.tar.xz" \
      | tar -xJ --strip-components=1 -C "$LLVM_MINGW"
  fi
  PATH="$LLVM_MINGW/bin:$PATH" ./package-release.sh "$VKD3D_VERSION" "$OUT/vkd3d-build" --no-package
  local built="$OUT/vkd3d-build/vkd3d-proton-$VKD3D_VERSION" stage="$OUT/vkd3d-stage"
  rm -rf "$stage" && mkdir -p "$stage/system32" "$stage/syswow64"
  cp "$built"/x64/*.dll "$stage/system32/"
  cp "$built"/x86/*.dll "$stage/syswow64/"
  make_wcp VKD3D "$VKD3D_VERSION" "vkd3d-proton $VKD3D_REF + $(echo "$VKD3D_PICKS" | cut -c1-8) (Turnip OpenExistingHeapFromAddress fix), ProtonDesk local build" \
    "$stage" "$OUT/vkd3d-proton-$VKD3D_VERSION.wcp"
}

case "$STEP" in
  setup) setup ;;
  dxvk) dxvk ;;
  vkd3d) vkd3d ;;
  all) setup; dxvk; vkd3d ;;
  *) echo "unknown step: $STEP"; exit 2 ;;
esac
log "finished: $STEP"
