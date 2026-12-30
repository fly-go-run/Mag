#!/bin/zsh
# Build a universal release, sign it with Developer ID, notarize it and package it as a DMG.
#
#   ASC_KEY_PATH=... ASC_KEY_ID=... ASC_ISSUER_ID=... scripts/release-dmg.sh
#
# Output: dist/Mag-<version>.dmg and its .sha256
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Mag.app"
IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"
: "${ASC_KEY_PATH:?}" "${ASC_KEY_ID:?}" "${ASC_ISSUER_ID:?}"

UNIVERSAL=1 "$ROOT/scripts/package_app.sh"
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG="$ROOT/dist/Mag-$VERSION.dmg"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$APP" "$STAGING/Mag.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "Mag $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

xcrun notarytool submit "$DMG" --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait
xcrun stapler staple "$DMG"
(cd "$ROOT/dist" && shasum -a 256 "Mag-$VERSION.dmg" | tee "Mag-$VERSION.dmg.sha256")
