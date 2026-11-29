#!/usr/bin/env bash
# ProtonDesk: one-time WSL2 (Ubuntu 24.04) build-environment setup.
# Installs what's needed to build the runtime pieces on Linux:
# proton-wine (ARM64EC), FEX, DXVK, VKD3D-Proton and Mesa Turnip for Android.
# Safe to re-run. Run as the normal user (uses sudo).
set -euo pipefail

LLVM_MINGW_TAG="${LLVM_MINGW_TAG:-20261117}"
NDK_VERSION="${NDK_VERSION:-r27d}"          # matches NDK 27.3.13750724 used by the Android app
TOOLS_DIR="$HOME/toolchains"
SRC_DIR="$HOME/src"

echo "==> apt packages"
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  build-essential git curl wget ca-certificates unzip zip xz-utils zstd pkg-config \
  cmake ninja-build meson python3 python3-pip python3-venv python3-mako python3-yaml python3-packaging \
  clang lld llvm libclang-dev bison flex gettext autoconf automake libtool \
  glslang-tools spirv-tools libvulkan-dev \
  mingw-w64 gcc-mingw-w64 g++-mingw-w64 \
  ccache rsync file patchelf

mkdir -p "$TOOLS_DIR" "$SRC_DIR"

echo "==> llvm-mingw $LLVM_MINGW_TAG (ARM64EC / PE cross compiler)"
LM_DIR="$TOOLS_DIR/llvm-mingw-$LLVM_MINGW_TAG"
if [ ! -d "$LM_DIR" ]; then
  LM_TAR="llvm-mingw-$LLVM_MINGW_TAG-ucrt-ubuntu-22.04-x86_64.tar.xz"
  curl -fL --retry 3 -o "/tmp/$LM_TAR" \
    "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW_TAG/$LM_TAR"
  mkdir -p "$LM_DIR"
  tar -xf "/tmp/$LM_TAR" -C "$LM_DIR" --strip-components=1
  rm -f "/tmp/$LM_TAR"
fi

echo "==> Android NDK $NDK_VERSION (Linux) for Turnip / native builds"
NDK_DIR="$TOOLS_DIR/android-ndk-$NDK_VERSION"
if [ ! -d "$NDK_DIR" ]; then
  NDK_ZIP="android-ndk-$NDK_VERSION-linux.zip"
  curl -fL --retry 3 -o "/tmp/$NDK_ZIP" "https://dl.google.com/android/repository/$NDK_ZIP"
  unzip -q "/tmp/$NDK_ZIP" -d "$TOOLS_DIR"
  rm -f "/tmp/$NDK_ZIP"
fi

echo "==> environment file"
cat > "$HOME/.protondesk-env" <<EOF
export LLVM_MINGW="$LM_DIR"
export ANDROID_NDK_HOME="$NDK_DIR"
export ANDROID_NDK_ROOT="$NDK_DIR"
# Appended (not prepended) so Ubuntu's own clang stays the default for Linux builds;
# the Windows cross tools are prefixed (aarch64-w64-mingw32-*, arm64ec-w64-mingw32-*).
export PATH="\$PATH:\$LLVM_MINGW/bin"
export CCACHE_DIR="\$HOME/.ccache"
EOF
grep -q protondesk-env "$HOME/.bashrc" || echo '[ -f "$HOME/.protondesk-env" ] && . "$HOME/.protondesk-env"' >> "$HOME/.bashrc"

echo "==> versions"
. "$HOME/.protondesk-env"
gcc --version | head -1
clang --version | head -1
meson --version
cmake --version | head -1
aarch64-w64-mingw32-clang --version | head -1
arm64ec-w64-mingw32-clang --version 2>/dev/null | head -1 || echo "arm64ec-w64-mingw32-clang: not found (check llvm-mingw release)"
"$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/clang" --version | head -1
echo "==> done. Source checkouts go in $SRC_DIR (Linux filesystem, much faster than /mnt/g)."
