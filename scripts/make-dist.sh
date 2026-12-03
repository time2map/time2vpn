#!/bin/bash
# make-dist.sh — архив + экспорт Developer ID для Time2VPN.
#
# Зачем так: архив собирается с development-подписью (автоматическая подпись
# Xcode не даёт совмещать её с Developer ID), а на экспорте методом developer-id
# Xcode 27 сам:
#   * подписывает всё Developer ID Application + hardened runtime;
#   * переписывает NE-entitlement на вариант с суффиксом -systemextension
#     (обязателен для прямого распространения по TN3134);
#   * вшивает Direct-профили (Developer ID) в приложение и расширение.
#
# Результат: dist/export/Time2VPN.app — готов к нотаризации.
#
#   ./scripts/make-dist.sh              # архив + экспорт
#   NOTARY_PROFILE=claudevpn-notary ./scripts/make-dist.sh --notarize
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

ARCH=dist/Time2VPN.xcarchive
OUT=dist/export
OPTS=dist/ExportOptions-developer-id.plist

mkdir -p dist
cat > "$OPTS" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>teamID</key>
    <string>6U423BBFNH</string>
    <key>signingCertificate</key>
    <string>Developer ID Application</string>
    <key>destination</key>
    <string>export</string>
</dict>
</plist>
PLIST

rm -rf "$ARCH" "$OUT"

echo "=== 1/2 архив (development-подпись)"
xcodebuild -project apps/macos-tunnel/Scepter.xcodeproj -scheme Scepter -configuration Release \
    -archivePath "$ARCH" archive -allowProvisioningUpdates \
    DEVELOPMENT_TEAM=6U423BBFNH 2>&1 | tail -20 | grep -E "error|ARCHIVE|warning: .*entitlement" || true
[ -d "$ARCH" ] || { echo "АРХИВ НЕ СОБРАЛСЯ"; exit 1; }

echo "=== 2/2 экспорт developer-id"
xcodebuild -exportArchive -archivePath "$ARCH" -exportPath "$OUT" \
    -exportOptionsPlist "$OPTS" -allowProvisioningUpdates 2>&1 | tail -20 | grep -E "error|EXPORT" || true
[ -d "$OUT/Time2VPN.app" ] || { echo "ЭКСПОРТ НЕ УДАЛСЯ"; exit 1; }

APP="$OUT/Time2VPN.app"
echo "=== проверка"
echo "  подпись : $(codesign -dv "$APP" 2>&1 | grep -oE 'flags=0x[0-9a-f]+\([a-z,]*\)')"
echo "  NE      : $(codesign -d --entitlements :- "$APP/Contents/Library/SystemExtensions/PacketTunnel.systemextension" 2>/dev/null | plutil -p - 2>/dev/null | grep -o 'packet-tunnel-provider[a-z-]*')"
echo "  архи   : $(lipo -info "$APP/Contents/MacOS/Time2VPN" 2>/dev/null | awk '{print $(NF-1), $NF}')"
echo "  sysx   : $(ls "$APP/Contents/Library/SystemExtensions" 2>/dev/null)"
echo "  appex  : $(ls "$APP/Contents/PlugIns" 2>/dev/null || echo 'нет (правильно)')"

if [ "${1:-}" = "--notarize" ]; then
    : "${NOTARY_PROFILE:?задайте NOTARY_PROFILE (см. dist/README-dostavka.md)}"
    echo "=== нотаризация приложения"
    ZIP="dist/.notarize-app.zip"
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
    spctl -a -vvv "$APP" 2>&1 | head -2
fi
