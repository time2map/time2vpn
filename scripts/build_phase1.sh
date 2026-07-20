#!/usr/bin/env bash
# Phase 1 build order helper.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:${PATH:-}"

echo "==> 1/3 Go c-archive"
(cd "$ROOT/daemon/core" && ./scripts/build_carchive.sh)

echo "==> 2/3 XcodeGen"
(cd "$ROOT/apps/macos-tunnel" && xcodegen generate)

echo "==> 3/3 Open Xcode (set Team ID, then Product → Build)"
echo "    open $ROOT/apps/macos-tunnel/Scepter.xcodeproj"
echo ""
echo "Optional desktop stub:"
echo "  cmake -S $ROOT/apps/desktop -B $ROOT/build/desktop && cmake --build $ROOT/build/desktop"
