#!/usr/bin/env bash
# Build Go c-archive for embedding into PacketTunnel.appex.
#
# Usage:
#   ./scripts/build_carchive.sh           # darwin/arm64 (Apple Silicon default)
#   ARCH=amd64 ./scripts/build_carchive.sh
#   ARCH=arm64,amd64 ./scripts/build_carchive.sh   # lipo universal (requires both)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT/build}"
ARCH="${ARCH:-arm64}"
mkdir -p "$OUT_DIR"

export CGO_ENABLED=1
# Match Xcode MACOSX_DEPLOYMENT_TARGET to avoid "built for newer macOS" linker warnings.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"
export CGO_CFLAGS="${CGO_CFLAGS:--mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}}"
export CGO_LDFLAGS="${CGO_LDFLAGS:--mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}}"

build_one() {
  local goarch="$1"
  local suffix="$2"
  echo "==> building libscepter_core${suffix}.a (darwin/${goarch})"
  (
    cd "$ROOT"
    GOOS=darwin GOARCH="$goarch" go build -buildmode=c-archive \
      -o "${OUT_DIR}/libscepter_core${suffix}.a" ./cgo
  )
}

IFS=',' read -r -a archs <<< "$ARCH"
if [[ ${#archs[@]} -eq 1 ]]; then
  build_one "${archs[0]}" ""
  # go also emits libscepter_core.h next to the .a
  echo "OK: ${OUT_DIR}/libscepter_core.a"
  echo "    ${OUT_DIR}/libscepter_core.h"
  exit 0
fi

# Multi-arch → lipo
objs=()
for a in "${archs[@]}"; do
  build_one "$a" "_${a}"
  objs+=("${OUT_DIR}/libscepter_core_${a}.a")
done
lipo -create -output "${OUT_DIR}/libscepter_core.a" "${objs[@]}"
# Prefer arm64-generated header (identical ABI)
cp "${OUT_DIR}/libscepter_core_${archs[0]}.h" "${OUT_DIR}/libscepter_core.h"
echo "OK (universal): ${OUT_DIR}/libscepter_core.a"
