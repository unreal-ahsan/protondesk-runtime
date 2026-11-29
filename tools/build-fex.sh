#!/usr/bin/env bash
# ProtonDesk: build FEX (x86/x64 -> ARM64 translator) as Wine emulator DLLs, in WSL2.
# Mirrors GameNative/FEX branch "gamenative" .github/workflows/gamenative-fexcore.yml:
#   upstream FEX-Emu/FEX tag + GameNative patch series -> libarm64ecfex.dll (x64 code, ARM64EC)
#   and libwow64fex.dll (32-bit x86 code, WoW64), plus FEXOfflineCompiler{64,32}.exe,
#   packaged as a GameNative "FEXCore" .wcp.
# Upstream CI runs on an arm64 Linux host; here we cross-compile from x86_64 with the
# same llvm-mingw version (x86_64 host build).
#
# Usage: bash build-fex.sh [setup|build|package|all]   (default: all)
set -euo pipefail

FEX_UPSTREAM="https://github.com/FEX-Emu/FEX.git"
FEX_TAG="${FEX_TAG:-FEX-2611.1}"                   # gn-9 release = FEX-2611.1 (4f9c1f1e)
GN_REPO="https://github.com/GameNative/FEX.git"
GN_BRANCH="${GN_BRANCH:-gamenative}"               # patch series lives in gamenative/
LLVM_MINGW_VERSION="${LLVM_MINGW_VERSION:-20260922}"
LLVM_MINGW_DIR="$HOME/toolchains/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-ubuntu-22.04-x86_64"

SRC="$HOME/src"
GN_DIR="$SRC/fex-gamenative"
FEX_DIR="$SRC/fex"
OUT="$HOME/fex-out"
STEP="${1:-all}"

log() { echo; echo "==> [$(date +%H:%M:%S)] $*"; }

setup() {
  log "packages"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y ninja-build ccache cmake python3 git curl xz-utils

  log "llvm-mingw $LLVM_MINGW_VERSION (stock mstorsjo, as in GameNative FEX CI)"
  if [ ! -d "$LLVM_MINGW_DIR" ]; then
    mkdir -p "$LLVM_MINGW_DIR"
    curl -fL --retry 3 "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW_VERSION/llvm-mingw-$LLVM_MINGW_VERSION-ucrt-ubuntu-22.04-x86_64.tar.xz" \
      | tar -xJ --strip-components=1 -C "$LLVM_MINGW_DIR"
  fi

  log "GameNative patch series ($GN_BRANCH)"
  mkdir -p "$SRC"
  if [ ! -d "$GN_DIR/.git" ]; then
    git clone --depth 1 --branch "$GN_BRANCH" "$GN_REPO" "$GN_DIR"
  fi
  git -C "$GN_DIR" log -1 --format='gamenative patches commit: %H (%cd)'

  log "upstream FEX $FEX_TAG + patches"
  if [ ! -d "$FEX_DIR/.git" ]; then
    # apply.sh uses git (am/cherry-pick), so we need a real repo at the tag
    git clone --branch "$FEX_TAG" "$FEX_UPSTREAM" "$FEX_DIR"
    cd "$FEX_DIR"
    git config user.name protondesk-build
    git config user.email build@localhost
    bash "$GN_DIR/gamenative/apply.sh" "$GN_DIR/gamenative"
    git log --oneline "$FEX_TAG..HEAD"
    git submodule sync --recursive
    for m in External/fex-posixtest-bins External/fex-gvisor-tests-bins External/fex-gcc-target-tests-bins; do
      git config submodule.$m.update none
    done
    git submodule update --init --depth 1
  fi
  git -C "$FEX_DIR" log -1 --format='FEX source HEAD: %H'
}

build_target() {
  local target="$1" cc
  case "$target" in
    wow64) cc=aarch64 ;;
    arm64ec) cc=arm64ec ;;
  esac
  log "configure $target ($cc-w64-mingw32)"
  cd "$FEX_DIR"
  rm -rf "build_$target"
  PATH="$LLVM_MINGW_DIR/bin:$PATH" \
  CMAKE_C_COMPILER_LAUNCHER=ccache CMAKE_CXX_COMPILER_LAUNCHER=ccache \
  cmake -S . -B "build_$target" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE=Data/CMake/toolchain_mingw.cmake \
    -DMINGW_TRIPLE=$cc-w64-mingw32 -DCMAKE_INSTALL_LIBDIR=/usr/lib/wine/aarch64-windows -G Ninja \
    -DENABLE_LTO=False -DENABLE_ASSERTIONS=False -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
    -DBUILD_TESTING=False -DCMAKE_INSTALL_PREFIX=/usr -DTUNE_ARCH=generic -DTUNE_CPU=none -DRANGES_NATIVE=OFF
  log "build $target"
  PATH="$LLVM_MINGW_DIR/bin:$PATH" cmake --build "build_$target"
  log "install $target"
  PATH="$LLVM_MINGW_DIR/bin:$PATH" DESTDIR="$FEX_DIR/install" cmake --build "build_$target" -t install
  cp "build_$target"/Bin/FEXOfflineCompiler*.exe install/usr/lib/wine/aarch64-windows/
}

build() {
  rm -rf "$FEX_DIR/install"
  build_target wow64
  build_target arm64ec
}

package() {
  log "package FEXCore .wcp"
  local base series code name patches dlls="$FEX_DIR/install/usr/lib/wine/aarch64-windows"
  base="${FEX_TAG#FEX-}"
  series=$(cat "$GN_DIR/gamenative/SERIES_VERSION")
  code="$series"
  name="$base-gn"
  patches=$(grep -c -v -e '^#' -e '^$' "$GN_DIR/gamenative/series")
  rm -rf "$OUT" && mkdir -p "$OUT/pkg/system32"
  cp "$dlls/libarm64ecfex.dll" "$dlls/libwow64fex.dll" "$OUT/pkg/system32/"
  cp "$dlls/FEXOfflineCompiler64.exe" "$dlls/FEXOfflineCompiler32.exe" "$OUT/pkg/system32/"
  cat > "$OUT/pkg/profile.json" <<JSON
{
  "type": "FEXCore",
  "versionName": "$name",
  "versionCode": $code,
  "description": "FEXCore $FEX_TAG $(git -C "$FEX_DIR" rev-parse "$FEX_TAG^{commit}") + $patches GameNative patches (ProtonDesk local build)",
  "files": [
    { "source": "system32/libarm64ecfex.dll", "target": "\${system32}/libarm64ecfex.dll" },
    { "source": "system32/libwow64fex.dll", "target": "\${system32}/libwow64fex.dll" },
    { "source": "system32/FEXOfflineCompiler64.exe", "target": "\${system32}/FEXOfflineCompiler64.exe" },
    { "source": "system32/FEXOfflineCompiler32.exe", "target": "\${system32}/FEXOfflineCompiler32.exe" }
  ]
}
JSON
  python3 -m json.tool "$OUT/pkg/profile.json" >/dev/null
  tar -cJf "$OUT/FEXCore-$name-$code.wcp" -C "$OUT/pkg" .
  tar -tvJf "$OUT/FEXCore-$name-$code.wcp"
}

case "$STEP" in
  setup) setup ;;
  build) build ;;
  package) package ;;
  all) setup; build; package ;;
  *) echo "unknown step: $STEP"; exit 2 ;;
esac
log "finished: $STEP"
