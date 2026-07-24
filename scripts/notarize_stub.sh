#!/usr/bin/env bash
# Deprecated stub — use the real packaging script.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
echo "Use: $ROOT/scripts/make_dmg.sh"
echo "  (builds Release app, Developer ID codesign, DMG, optional notarytool)"
echo "See header comments in make_dmg.sh for Developer ID + notarization prerequisites."
exit 1
