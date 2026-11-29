#!/usr/bin/env bash
# ProtonDesk: build GameNative's proton-wine (Proton 11.0-3, bionic) for ARM64EC in WSL2.
# Mirrors the "aarch64" job of GameNative/proton-wine .github/workflows/build-proton.yml
# so the output matches their official proton-11.0-3-arm64ec.wcp.
#
# Usage: bash build-proton-wine.sh [setup|configure|build|package|all]   (default: all)
# Output: ~/compiled-files-aarch64/ and ~/proton-11.0-3-arm64ec.wcp
set -euo pipefail

# ---- pinned inputs (from upstream CI) ---------------------------------------
WINE_REPO="https://github.com/GameNative/proton-wine.git"
WINE_BRANCH="${WINE_BRANCH:-proton_11.0-3}"
NTSYNC_REPO="https://github.com/GameNative/ntsync-android.git"
NTSYNC_TAG="v0.2.0"
TERMUXFS_URL="https://github.com/GameNative/termux-on-gha/releases/download/build-20260218/termuxfs-aarch64.tar"
BYLAWS_LLVM_MINGW="llvm-mingw-20250920-ucrt-ubuntu-22.04-x86_64"
BYLAWS_LLVM_MINGW_URL="https://github.com/bylaws/llvm-mingw/releases/download/20250920/$BYLAWS_LLVM_MINGW.tar.xz"
NDK_LINK="$HOME/Android/Sdk/ndk/27.3.13750724"     # path the upstream build script expects
NDK_REAL="$HOME/toolchains/android-ndk-r27d"       # installed by wsl-bootstrap.sh

SRC="$HOME/src"
WINE_DIR="$SRC/proton-wine"
NTSYNC_DIR="$SRC/ntsync-android"
STEP="${1:-all}"

log() { echo; echo "==> [$(date +%H:%M:%S)] $*"; }

setup() {
  log "apt: i386 multilib + libs used by upstream CI"
  sudo dpkg --add-architecture i386
  sudo apt-get update
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    build-essential git wget curl unzip flex bison gettext autoconf automake libtool \
    pkg-config ccache zstd xz-utils mingw-w64 gcc-multilib g++-multilib \
    libfreetype6-dev libfreetype6-dev:i386 libpng-dev libpng-dev:i386 zlib1g-dev zlib1g-dev:i386

  log "Rust toolchain + Android targets (for ntsync-android)"
  if ! command -v rustup >/dev/null 2>&1 && [ ! -x "$HOME/.cargo/bin/rustup" ]; then
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
  fi
  # shellcheck disable=SC1091
  . "$HOME/.cargo/env"
  rustup target add aarch64-linux-android x86_64-linux-android

  log "NDK at the path upstream expects"
  mkdir -p "$(dirname "$NDK_LINK")"
  [ -e "$NDK_LINK" ] || ln -s "$NDK_REAL" "$NDK_LINK"
  test -x "$NDK_LINK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android28-clang"

  log "bylaws llvm-mingw 20250920 (ARM64EC-patched)"
  mkdir -p "$HOME/toolchains"
  if [ ! -d "$HOME/toolchains/$BYLAWS_LLVM_MINGW" ]; then
    curl -fL --retry 3 -o "/tmp/$BYLAWS_LLVM_MINGW.tar.xz" "$BYLAWS_LLVM_MINGW_URL"
    tar -xf "/tmp/$BYLAWS_LLVM_MINGW.tar.xz" -C "$HOME/toolchains"
    rm -f "/tmp/$BYLAWS_LLVM_MINGW.tar.xz"
  fi

  log "termuxfs aarch64 sysroot (Android-side libs: X11, freetype, pulse, SDL2, gstreamer...)"
  if [ ! -d "$HOME/termuxfs/aarch64/data" ]; then
    mkdir -p "$HOME/termuxfs/aarch64"
    curl -fL --retry 3 -o /tmp/termuxfs-aarch64.tar "$TERMUXFS_URL"
    tar -xf /tmp/termuxfs-aarch64.tar -C "$HOME/termuxfs/aarch64"
    rm -f /tmp/termuxfs-aarch64.tar
  fi

  log "sources"
  mkdir -p "$SRC"
  if [ ! -d "$WINE_DIR/.git" ]; then
    git clone --depth 1 --branch "$WINE_BRANCH" --recurse-submodules --shallow-submodules "$WINE_REPO" "$WINE_DIR"
  fi
  if [ ! -d "$NTSYNC_DIR/.git" ]; then
    git clone --depth 1 --branch "$NTSYNC_TAG" "$NTSYNC_REPO" "$NTSYNC_DIR"
  fi
  git -C "$WINE_DIR" log -1 --format='proton-wine commit: %H (%cd)'
}

configure() {
  . "$HOME/.cargo/env"
  cd "$WINE_DIR"
  log "autogen"
  bash autogen.sh
  if [ ! -x wine-tools/tools/winebuild/winebuild ]; then
    log "wine-tools (step 0, host build)"
    bash build-scripts/build-step0.sh
  fi
  log "android_sysvshm"
  bash build-scripts/build-step-arm64ec.sh --build-sysvshm
  log "ntsync-android"
  NTSYNC_ANDROID_DIR="$NTSYNC_DIR" bash build-scripts/build-step-arm64ec.sh --build-ntsync-android
  log "configure (arm64ec,aarch64,i386) + Android patches"
  bash build-scripts/build-step-arm64ec.sh --configure
  grep 'define SERVER_PROTOCOL_VERSION' include/wine/server_protocol.h
}

build() {
  cd "$WINE_DIR"
  log "make -j$(nproc)"
  bash build-scripts/build-step-arm64ec.sh --build
  log "install + strip"
  bash build-scripts/build-step-arm64ec.sh --install
}

package() {
  cd "$WINE_DIR"
  log "package .wcp"
  git -C "$WINE_DIR" rev-parse HEAD > "$HOME/compiled-files-aarch64/share/wine/build-commit"
  bash build-scripts/build-step-arm64ec.sh --package-wcp
  ls -la "$HOME"/proton-*.wcp
}

case "$STEP" in
  setup) setup ;;
  configure) configure ;;
  build) build ;;
  package) package ;;
  all) setup; configure; build; package ;;
  *) echo "unknown step: $STEP"; exit 2 ;;
esac
log "finished: $STEP"
