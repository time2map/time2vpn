#!/usr/bin/env bash
# =============================================================================
# Time2VPN — build Release .app + package a shareable .dmg
#
# Usage (from repo root):
#   ./scripts/make_dmg.sh
#   SIGN_IDENTITY="Developer ID Application: …" ./scripts/make_dmg.sh
#   NOTARY_PROFILE=AC_NOTARY ./scripts/make_dmg.sh   # notarize + staple
#   SKIP_NOTARIZE=1 ./scripts/make_dmg.sh             # sign only
#   SKIP_SIGN=1 ./scripts/make_dmg.sh                 # unsigned DMG (dev only)
#
# ---------------------------------------------------------------------------
# Will colleagues be able to run the VPN from this DMG?
# ---------------------------------------------------------------------------
#
# EN — Honest answer:
#   WITHOUT a "Developer ID Application" certificate + Apple notarization
#   (notarytool) + staple: the DMG is convenient to share, but Gatekeeper and
#   Network Extension will often refuse to load on other Macs. This is NOT
#   "works for everyone". Apple Development / ad-hoc signing is for your Mac
#   (and sometimes your Team’s devices), not for random colleagues.
#
#   WITH Developer ID Application signing + `xcrun notarytool submit --wait`
#   + `xcrun stapler staple`: colleagues typically do NOT need their own Apple
#   Developer Team. VPN can work if App IDs / App Group / NE entitlements and
#   bundle IDs match what was provisioned on developer.apple.com
#   (com.time2map.vpn + com.time2map.vpn.tunnel + group.com.time2map.vpn).
#
# RU — Честный ответ:
#   БЕЗ сертификата «Developer ID Application» + нотаризации Apple (notarytool)
#   + staple: DMG удобно передавать, но Gatekeeper и Network Extension на чужих
#   Mac часто не дадут запустить VPN. Это НЕ «заработает у всех».
#
#   С Developer ID Application + нотаризацией + staple: коллегам обычно НЕ
#   нужна своя Apple Team. VPN может работать, если entitlements / bundle ID /
#   App Group совпадают с тем, что зарегистрировано на developer.apple.com.
#
# Prerequisites:
#   - Xcode + xcodegen + Go
#   - Paid Apple Developer Program team (NE cannot use Personal Team)
#   - For distribution: Developer ID Application cert in login keychain
#   - For notarization: notarytool keychain profile OR App Store Connect API key
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

MACOS_DIR="$ROOT/apps/macos-tunnel"
DAEMON_DIR="$ROOT/daemon/core"
ENT_APP="$MACOS_DIR/ScepterTunnel/ScepterTunnel.entitlements"
ENT_APPEX="$MACOS_DIR/PacketTunnel/PacketTunnel.entitlements"
SCHEME="${SCHEME:-Scepter}"
CONFIGURATION="${CONFIGURATION:-Release}"
PRODUCT_NAME="${PRODUCT_NAME:-Time2VPN}"
GO_BUILD_TAGS="${GO_BUILD_TAGS:-with_quic,with_gvisor,with_utls}"
DERIVED_DATA="${DERIVED_DATA:-$ROOT/build/macos-tunnel-derived}"
DIST_DIR="${DIST_DIR:-$ROOT/dist}"
SKIP_SIGN="${SKIP_SIGN:-0}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"
SKIP_CARCHIVE="${SKIP_CARCHIVE:-0}"
# Paid Apple Developer Team (Membership → Team ID). Override if needed.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-6U423BBFNH}"
# Default universal for shareable DMG (must match Go c-archive + xcodebuild ARCHS).
# Override: ARCH=arm64  or  ARCH=amd64  or  ARCH=arm64,amd64
ARCH="${ARCH:-arm64,amd64}"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

die() { echo "ERROR: $*" >&2; exit 1; }

info() { echo "==> $*"; }

warn() { echo "WARN: $*" >&2; }

have_cmd() { command -v "$1" >/dev/null 2>&1; }

read_marketing_version() {
  local v
  v="$(sed -n 's/.*MARKETING_VERSION: *"\([^"]*\)".*/\1/p' "$MACOS_DIR/project.yml" | head -1)"
  if [[ -z "$v" ]]; then
    v="0.0.0"
  fi
  echo "$v"
}

detect_sign_identity() {
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "$SIGN_IDENTITY"
    return 0
  fi
  local identities line
  identities="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -F 'Developer ID Application:' \
    || true)"
  if [[ -z "$identities" ]]; then
    return 1
  fi
  # Prefer Developer ID Application for DEVELOPMENT_TEAM when set.
  line=""
  if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
    line="$(grep -F "($DEVELOPMENT_TEAM)" <<<"$identities" | head -1 || true)"
  fi
  if [[ -z "$line" ]]; then
    line="$(head -1 <<<"$identities")"
  fi
  # Extract quoted identity name
  sed -n 's/.*"\(Developer ID Application: .*\)".*/\1/p' <<<"$line"
}

print_signing_next_steps() {
  cat <<'EOF'

----------------------------------------------------------------------
EN — Signing / notarization missing or incomplete
----------------------------------------------------------------------
  1. Join / use a paid Apple Developer Program team (not Personal Team).
  2. Create a "Developer ID Application" certificate on developer.apple.com
     → Certificates, Identifiers & Profiles → Certificates → +
     Install the .cer into your login keychain.
  3. Confirm:
       security find-identity -v -p codesigning | grep "Developer ID Application"
  4. Optional override:
       export SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
  5. Notarization (pick one):
       a) Keychain profile (once):
            xcrun notarytool store-credentials AC_NOTARY \
              --apple-id "you@example.com" --team-id TEAMID --password app-specific-password
            export NOTARY_PROFILE=AC_NOTARY
       b) App Store Connect API key:
            export APPLE_API_KEY=XXXXXXXXXX
            export APPLE_API_ISSUER=<issuer-uuid>
            export APPLE_API_KEY_PATH=/path/to/AuthKey_XXXXXXXXXX.p8
  6. Re-run: ./scripts/make_dmg.sh

RU — Нет сертификата / нотаризации
----------------------------------------------------------------------
  1. Нужна платная команда Apple Developer Program (не Personal Team).
  2. Создайте сертификат «Developer ID Application» на developer.apple.com
     и установите .cer в login keychain.
  3. Проверка:
       security find-identity -v -p codesigning | grep "Developer ID Application"
  4. При необходимости:
       export SIGN_IDENTITY="Developer ID Application: Имя (TEAMID)"
  5. Нотаризация (один из вариантов):
       a) Профиль в связке ключей:
            xcrun notarytool store-credentials AC_NOTARY \
              --apple-id "you@example.com" --team-id TEAMID --password app-specific-password
            export NOTARY_PROFILE=AC_NOTARY
       b) API-ключ App Store Connect:
            export APPLE_API_KEY=XXXXXXXXXX
            export APPLE_API_ISSUER=<issuer-uuid>
            export APPLE_API_KEY_PATH=/path/to/AuthKey_XXXXXXXXXX.p8
  6. Снова: ./scripts/make_dmg.sh

  Без Developer ID + notarize коллеги / чужие Mac обычно НЕ смогут нормально
  запустить VPN (Gatekeeper / Network Extension). DMG всё равно соберётся
  для удобной передачи, но это не «работает у всех».
----------------------------------------------------------------------
EOF
}

print_colleague_checklist() {
  local dmg="$1"
  local signed="$2"
  local notarized="$3"
  cat <<EOF

======================================================================
DONE — Time2VPN DMG
======================================================================
  Path: $dmg

Colleague checklist / Чеклист для коллеги:
  1. Copy the .dmg, open it, drag Time2VPN.app → Applications (or run in place).
  2. First launch: right-click → Open if Gatekeeper warns (notarized builds
     usually open with a normal double-click after Gatekeeper checks online).
  3. Grant VPN / Network Extension permission when macOS prompts.
  4. They do NOT need an Apple Developer Team of their own — IF this build
     was Developer ID–signed AND notarized.
     / Своя Apple Team коллеге НЕ нужна — ЕСЛИ сборка подписана Developer ID
     И нотаризована.

Status this run:
  Signed (Developer ID):  $signed
  Notarized + stapled:    $notarized

EOF
  if [[ "$signed" != "yes" || "$notarized" != "yes" ]]; then
    cat <<'EOF'
  ⚠  This DMG is NOT fully distribution-ready for arbitrary Macs.
     Expect Gatekeeper / NE failures for colleagues until Developer ID +
     notarization succeed on the build machine.
     / Этот DMG НЕ готов для произвольных Mac: без Developer ID + нотаризации
     у коллег VPN часто не поднимется.
EOF
    print_signing_next_steps
  else
    cat <<'EOF'
  ✓  Signed + notarized. Colleagues should be able to run VPN without their
     own Team (bundle IDs / App Group / NE entitlements must still match
     the portal App IDs used when you signed).
     / Подписано и нотаризовано. Коллегам своя Team обычно не нужна.
EOF
  fi
  echo "======================================================================"
}

# ---------------------------------------------------------------------------
# Preconditions
# ---------------------------------------------------------------------------

have_cmd xcodebuild || die "xcodebuild not found (install Xcode)"
have_cmd xcodegen || die "xcodegen not found (brew install xcodegen)"
have_cmd go || die "go not found (brew install go)"
have_cmd hdiutil || die "hdiutil not found"
[[ -f "$ENT_APP" ]] || die "missing entitlements: $ENT_APP"
[[ -f "$ENT_APPEX" ]] || die "missing entitlements: $ENT_APPEX"
[[ -x "$DAEMON_DIR/scripts/build_carchive.sh" ]] || die "missing build_carchive.sh"

VERSION="$(read_marketing_version)"
DMG_NAME="${PRODUCT_NAME}-${VERSION}-macos.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/time2vpn-dmg.XXXXXX")"
cleanup() { rm -rf "$STAGE_DIR"; }
trap cleanup EXIT

SIGNED="no"
NOTARIZED="no"
IDENTITY=""

if [[ "$SKIP_SIGN" != "1" ]]; then
  if IDENTITY="$(detect_sign_identity)"; then
    info "Codesign identity: $IDENTITY"
    info "Development team: ${DEVELOPMENT_TEAM:-"(unset)"}"
  else
    warn "No Developer ID Application identity found."
    print_signing_next_steps
    warn "Continuing with unsigned/ad-hoc build products for a convenience DMG."
    warn "Set SKIP_SIGN=0 and install Developer ID for real distribution."
    SKIP_SIGN=1
  fi
fi

# ---------------------------------------------------------------------------
# 1) Go c-archive
# ---------------------------------------------------------------------------

if [[ "$SKIP_CARCHIVE" != "1" ]]; then
  info "Building Go c-archive (tags: $GO_BUILD_TAGS)"
  (
    cd "$DAEMON_DIR"
    export GO_BUILD_TAGS
    ARCH="$ARCH" ./scripts/build_carchive.sh
  )
else
  info "Skipping c-archive (SKIP_CARCHIVE=1)"
  [[ -f "$DAEMON_DIR/build/libscepter_core.a" ]] \
    || die "libscepter_core.a missing; unset SKIP_CARCHIVE or build first"
fi

# ---------------------------------------------------------------------------
# 2) XcodeGen
# ---------------------------------------------------------------------------

info "Generating Xcode project"
(
  cd "$MACOS_DIR"
  xcodegen generate
)
[[ -d "$MACOS_DIR/Scepter.xcodeproj" ]] || die "Scepter.xcodeproj not generated"

# ---------------------------------------------------------------------------
# 3) xcodebuild Release
# ---------------------------------------------------------------------------

info "xcodebuild $CONFIGURATION scheme=$SCHEME"
mkdir -p "$DERIVED_DATA" "$DIST_DIR"

# Compile with Xcode automatic signing (Development / Team from project.yml).
# Distribution Developer ID re-sign happens in the next step — more reliable for NE
# than forcing Manual identity during the compile phase (needs matching profiles).
XB_ARGS=(
  -project "$MACOS_DIR/Scepter.xcodeproj"
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  -derivedDataPath "$DERIVED_DATA"
  -destination "platform=macOS"
  build
)

if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  XB_ARGS+=(DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM")
fi

# Keep Xcode ARCHS in sync with Go c-archive (amd64 ↔ x86_64).
XC_ARCHS=()
IFS=',' read -r -a _dmg_archs <<< "$ARCH"
for _a in "${_dmg_archs[@]}"; do
  case "$_a" in
    arm64) XC_ARCHS+=(arm64) ;;
    amd64|x86_64) XC_ARCHS+=(x86_64) ;;
    *) die "unsupported ARCH component: $_a (use arm64 and/or amd64)" ;;
  esac
done
XB_ARGS+=(ARCHS="${XC_ARCHS[*]}" ONLY_ACTIVE_ARCH=NO)
info "Architectures: Go ARCH=$ARCH → xcodebuild ARCHS=${XC_ARCHS[*]}"

# Opt-in unsigned compile (CI smoke / no Team yet). Default: let Xcode sign for link.
if [[ "${FORCE_UNSIGNED_COMPILE:-0}" == "1" ]]; then
  XB_ARGS+=(CODE_SIGNING_ALLOWED=NO)
fi

(
  cd "$MACOS_DIR"
  xcodebuild "${XB_ARGS[@]}"
)

APP_PATH="$(find "$DERIVED_DATA/Build/Products/$CONFIGURATION" -maxdepth 1 -name "${PRODUCT_NAME}.app" -print -quit || true)"
if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  # Fallback: deeper search
  APP_PATH="$(find "$DERIVED_DATA" -name "${PRODUCT_NAME}.app" -type d | head -1 || true)"
fi
[[ -n "$APP_PATH" && -d "$APP_PATH" ]] || die "could not locate ${PRODUCT_NAME}.app under $DERIVED_DATA"

APPEX_PATH="$APP_PATH/Contents/PlugIns/PacketTunnel.appex"
[[ -d "$APPEX_PATH" ]] || die "PacketTunnel.appex missing inside app: $APPEX_PATH"

info "Built: $APP_PATH"

# ---------------------------------------------------------------------------
# 3b) Provisioning profiles (ОБЯЗАТЕЛЬНО для распространения)
# ---------------------------------------------------------------------------
# NE-entitlement (com.apple.developer.networking.networkextension) — ограниченный:
# без embedded.provisionprofile внутри бандла он не авторизуется на чужом Mac,
# а нотаризация отвечает отказом. Профили создаются в портале Apple в разделе
# Developer ID и кладутся в dist/profiles.
PROFILE_APP_PATH="${PROFILE_APP:-$DIST_DIR/profiles/com.time2map.vpn.provisionprofile}"
PROFILE_TUN_PATH="${PROFILE_TUN:-$DIST_DIR/profiles/com.time2map.vpn.tunnel.provisionprofile}"

valid_profile() {  # $1 — профиль, $2 — ожидаемый bundle id; 0 = годится
  local f="$1" bid="$2" dump
  dump=$(security cms -D -i "$f" 2>/dev/null | plutil -p - 2>/dev/null)
  echo "$dump" | grep -q "\"com.apple.application-identifier\" => \"${DEVELOPMENT_TEAM:-$TEAM}.${bid}\"" || {
    warn "$(basename "$f"): application-identifier не $bid  → $(echo "$dump" | grep -o '"com.apple.application-identifier" => "[^"]*"' | head -1)"
    return 1
  }
  # именно packet-tunnel-provider (app extension), а не ...-systemextension
  echo "$dump" | grep -q '"packet-tunnel-provider"' || {
    warn "$(basename "$f"): нет packet-tunnel-provider (есть только systemextension-вариант?)"
    return 1
  }
  return 0
}

if [[ -f "$PROFILE_APP_PATH" && -f "$PROFILE_TUN_PATH" ]]; then
  info "Embedding provisioning profiles"
  PROFILE_OK=1
  valid_profile "$PROFILE_APP_PATH" "com.time2map.vpn" || PROFILE_OK=0
  valid_profile "$PROFILE_TUN_PATH" "com.time2map.vpn.tunnel" || PROFILE_OK=0
  [[ "$PROFILE_OK" == "1" ]] || die "профили не подходят (см. выше). Нужны Developer ID профили для
       com.time2map.vpn и com.time2map.vpn.tunnel, в обоих — capability «Packet Tunnel Provider»
       (НЕ «(System Extension)»). Подробности: dist/README-dostavka.md"
  mkdir -p "$APPEX_PATH/Contents"
  cp -f "$PROFILE_TUN_PATH" "$APPEX_PATH/Contents/embedded.provisionprofile"
  cp -f "$PROFILE_APP_PATH" "$APP_PATH/Contents/embedded.provisionprofile"
  for p in "$PROFILE_APP_PATH" "$PROFILE_TUN_PATH"; do
    security cms -D -i "$p" 2>/dev/null | plutil -p - 2>/dev/null \
      | grep -q "packet-tunnel-provider" \
      || warn "$(basename "$p") не содержит packet-tunnel-provider — это не Developer ID профиль?"
  done
else
  warn "Нет профилей в $DIST_DIR/profiles — Network Extension не авторизуется на других Mac,"
  warn "и нотаризация, скорее всего, откажет. Подробности: dist/README-dostavka.md"
fi

# ---------------------------------------------------------------------------
# 4) Codesign (appex → app, hardened runtime, nested)
# ---------------------------------------------------------------------------

if [[ "$SKIP_SIGN" != "1" ]]; then
  info "Codesigning appex + app (hardened runtime, без --deep)"

  # --deep запаковывает в подпись временные .cstemp и потом они «пропадают» —
  # отсюда «a sealed resource is missing or invalid». Подписываем по порядку.
  find "$APP_PATH" -name "*.cstemp" -delete 2>/dev/null || true

  # Nested binaries / frameworks first (deep), then appex, then outer app.
  codesign --force --options runtime --timestamp \
    --entitlements "$ENT_APPEX" \
    --generate-entitlement-der \
    --sign "$IDENTITY" \
    "$APPEX_PATH"

  codesign --force --options runtime --timestamp \
    --entitlements "$ENT_APP" \
    --generate-entitlement-der \
    --sign "$IDENTITY" \
    "$APP_PATH"

  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
  SIGNED="yes"
else
  warn "Skipping codesign (SKIP_SIGN=1 or no Developer ID). DMG will not be Gatekeeper-safe."
fi

# ---------------------------------------------------------------------------
# 4b) Notarize the .app itself (so the ticket survives being dragged out of DMG)
# ---------------------------------------------------------------------------

APP_NOTARIZED="no"
if [[ "$SKIP_NOTARIZE" != "1" && "${NOTARIZE_APP:-1}" == "1" ]]; then
  NARGS_APP=(submit --wait)
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    NARGS_APP+=(--keychain-profile "$NOTARY_PROFILE")
  elif [[ -n "${APPLE_API_KEY:-}" && -n "${APPLE_API_ISSUER:-}" && -n "${APPLE_API_KEY_PATH:-}" ]]; then
    NARGS_APP+=(--key "$APPLE_API_KEY_PATH" --key-id "$APPLE_API_KEY" --issuer "$APPLE_API_ISSUER")
  fi
  if [[ ${#NARGS_APP[@]} -gt 2 ]]; then
    info "Notarizing app bundle (это отдельная отправка, ~2–10 мин)"
    APP_ZIP="$DIST_DIR/.Time2VPN-app.zip"
    ditto -c -k --keepParent "$APP_PATH" "$APP_ZIP"
    if xcrun notarytool "${NARGS_APP[@]}" "$APP_ZIP"; then
      xcrun stapler staple "$APP_PATH" && APP_NOTARIZED="yes"
      info "App bundle stapled"
    else
      warn "Нотаризация приложения не прошла — смотрите вывод выше (частая причина: нет Developer ID профилей)"
    fi
    rm -f "$APP_ZIP"
  fi
fi

# ---------------------------------------------------------------------------
# 5) Create DMG
# ---------------------------------------------------------------------------

info "Creating DMG → $DMG_PATH"
rm -f "$DMG_PATH"
STAGE_APP="$STAGE_DIR/${PRODUCT_NAME}.app"
ditto "$APP_PATH" "$STAGE_APP"
ln -s /Applications "$STAGE_DIR/Applications"

VOL_NAME="${PRODUCT_NAME} ${VERSION}"

# Primary path: stock hdiutil (no brew dependency). Optional create-dmg polish.
if have_cmd create-dmg; then
  info "Using create-dmg (optional)"
  if ! create-dmg --volname "$VOL_NAME" "$DMG_PATH" "$STAGE_DIR"; then
    warn "create-dmg failed; falling back to hdiutil"
    hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE_DIR" \
      -ov -format UDZO "$DMG_PATH"
  fi
else
  hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE_DIR" \
    -ov -format UDZO "$DMG_PATH"
fi

[[ -f "$DMG_PATH" ]] || die "DMG was not created"

# ---------------------------------------------------------------------------
# 6) Optional notarization
# ---------------------------------------------------------------------------

can_notarize() {
  [[ "$SIGNED" == "yes" ]] || return 1
  [[ "$SKIP_NOTARIZE" != "1" ]] || return 1
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    return 0
  fi
  if [[ -n "${APPLE_API_KEY:-}" && -n "${APPLE_API_ISSUER:-}" && -n "${APPLE_API_KEY_PATH:-}" ]]; then
    return 0
  fi
  return 1
}

if can_notarize; then
  info "Submitting DMG to Apple notary service (this can take several minutes)"
  NOTARY_ARGS=(submit "$DMG_PATH" --wait)
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    NOTARY_ARGS+=(--keychain-profile "$NOTARY_PROFILE")
  else
    NOTARY_ARGS+=(
      --key "$APPLE_API_KEY_PATH"
      --key-id "$APPLE_API_KEY"
      --issuer "$APPLE_API_ISSUER"
    )
  fi
  xcrun notarytool "${NOTARY_ARGS[@]}"
  info "Stapling notarization ticket"
  xcrun stapler staple "$DMG_PATH"
  # Also staple the .app inside a fresh mount? Stapling the DMG is enough for distribution.
  xcrun stapler validate "$DMG_PATH" || warn "stapler validate reported issues"
  NOTARIZED="yes"
elif [[ "$SKIP_NOTARIZE" == "1" ]]; then
  warn "Notarization skipped (SKIP_NOTARIZE=1)."
elif [[ "$SIGNED" != "yes" ]]; then
  warn "Notarization skipped (unsigned)."
else
  warn "Notarization skipped — set NOTARY_PROFILE or APPLE_API_KEY / APPLE_API_ISSUER / APPLE_API_KEY_PATH."
  print_signing_next_steps
fi

print_colleague_checklist "$DMG_PATH" "$SIGNED" "$NOTARIZED"
echo "$DMG_PATH"
