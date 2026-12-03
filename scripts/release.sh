#!/usr/bin/env bash
# Builds Ghostune for Mac, signs it with Developer ID, packs it in a DMG, notarizes and staples it.
#
# One-time setup (an app-specific password from appleid.apple.com):
#   xcrun notarytool store-credentials ghostune --apple-id <you@example.com> --team-id 8MM5MR5TJ9
#
# Usage: scripts/release.sh            → Release/Ghostune-<version>.dmg
#        NOTARIZE=0 scripts/release.sh → signed DMG, not notarized (local test)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Release"
BUILD="$ROOT/build/release"
PROFILE="${NOTARY_PROFILE:-ghostune}"
# Your login keychain's Developer ID certificate, by hash (the name alone can match several copies).
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning "$HOME/Library/Keychains/login.keychain-db" | awk '/Developer ID Application/ {print $2; exit}')}"
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate in the login keychain"; exit 1; }
cd "$ROOT"

command -v xcodegen >/dev/null && xcodegen generate --quiet
rm -rf "$BUILD"; mkdir -p "$BUILD" "$OUT"

echo "• Archiving…"
xcodebuild -project Ghostune.xcodeproj -scheme Ghostune -configuration Release \
  -archivePath "$BUILD/Ghostune.xcarchive" archive -quiet

cat > "$BUILD/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>8MM5MR5TJ9</string>
  <key>signingStyle</key><string>manual</string>
</dict></plist>
PLIST

echo "• Exporting with Developer ID…"
xcodebuild -exportArchive -archivePath "$BUILD/Ghostune.xcarchive" \
  -exportOptionsPlist "$BUILD/ExportOptions.plist" -exportPath "$BUILD/export" -quiet
APP="$BUILD/export/Ghostune.app"
codesign --verify --deep --strict "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
DMG="$OUT/Ghostune-$VERSION.dmg"

echo "• Building the DMG…"
STAGE="$BUILD/dmg"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Ghostune" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
codesign --sign "$IDENTITY" --timestamp "$DMG"

if [ "${NOTARIZE:-1}" = "1" ]; then
  echo "• Notarizing (a few minutes)…"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

echo "✓ $DMG"
