#!/usr/bin/env bash
# ProtonDesk: build Turnip (Mesa freedreno Vulkan driver for Adreno) as AdrenoTools zips, in WSL2.
# Uses GameNative's own GameNative/turnip-ci build.sh unchanged (NDK r28c, SDK 36, kgsl).
#
# Variants (default: both):
#   main  - upstream Mesa main
#   gen8  - whitebelyash/mesa-unified turnip/gen8 (A8xx / Snapdragon 8 Elite work, what "Turnip Gen8" drivers use)
#
# Usage: bash build-turnip.sh [setup|main|gen8|all]
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TURNIP_CI="$HOME/src/turnip-ci"
VENV="$HOME/venv-mesa"
OUT="$HOME/turnip-out"
STEP="${1:-all}"
log() { echo; echo "==> [$(date +%H:%M:%S)] $*"; }

setup() {
  log "packages + recent meson (Mesa needs a newer meson than Ubuntu 24.04 ships)"
  sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y --no-install-recommends \
    ninja-build flex bison glslang-tools pkg-config zip unzip git curl python3-venv perl
  [ -d "$VENV" ] || python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q --upgrade pip meson mako pyyaml packaging
  "$VENV/bin/meson" --version
  if [ ! -d "$TURNIP_CI/.git" ]; then
    git clone --depth 1 https://github.com/GameNative/turnip-ci.git "$TURNIP_CI"
  fi
  git -C "$TURNIP_CI" log -1 --format='turnip-ci: %H %cd'
  mkdir -p "$OUT"
}

build_variant() {
  local name="$1" repo="$2" ref="$3"
  log "Turnip $name: $repo @ $ref"
  # Shared NDK download across variants; separate Mesa work trees.
  mkdir -p "$HOME/turnip-work"
  PATH="$VENV/bin:$PATH" \
  MESA_REPO="$repo" MESA_REF="$ref" VARIANT_NAME="protondesk-turnip-$name" \
  NDK_VERSION=r28c PACKAGE_VERSION=1 \
  WORKDIR="$HOME/turnip-work" OUT_DIR="$OUT" \
    bash "$TURNIP_CI/build.sh"
  # protondesk: unique versioned meta.json name = the app's driver id (see set-driver-name.py)
  python3 "$HERE/set-driver-name.py" "$OUT"/protondesk-turnip-"$name"-*.zip
}

case "$STEP" in
  setup) setup ;;
  main) build_variant main https://gitlab.freedesktop.org/mesa/mesa.git main ;;
  gen8) build_variant gen8 https://github.com/whitebelyash/mesa-unified.git turnip/gen8 ;;
  all)
    setup
    build_variant gen8 https://github.com/whitebelyash/mesa-unified.git turnip/gen8
    build_variant main https://gitlab.freedesktop.org/mesa/mesa.git main
    ;;
  *) echo "unknown step: $STEP"; exit 2 ;;
esac
ls -la "$OUT"
log "finished: $STEP"
