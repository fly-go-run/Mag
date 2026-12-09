#!/bin/zsh
# Build a release bundle, sign it with a local Apple Development identity and install it into
# /Applications. A stable signing identity keeps the Accessibility grant (needed for auto-paste)
# valid across rebuilds; ad-hoc builds get a new cdhash and lose it every time.
#
# The identity is detected from the login keychain; override with LOCAL_SIGNING_IDENTITY.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TARGET="/Applications/Mag.app"

IDENTITY="${LOCAL_SIGNING_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY=$(security find-identity -p codesigning -v | sed -nE 's/.*"(Apple Development: [^"]+)".*/\1/p' | head -1)
fi
if [[ -z "$IDENTITY" ]]; then
  echo "ERROR: No Apple Development signing identity found; set LOCAL_SIGNING_IDENTITY." >&2
  exit 1
fi

"$ROOT/scripts/package_app.sh"

codesign --force --deep --options runtime --sign "$IDENTITY" "$ROOT/dist/Mag.app"

osascript -e 'quit app "Mag"' >/dev/null 2>&1 || true
for _ in {1..20}; do
  pgrep -x Mag >/dev/null || break
  sleep 0.5
done
pkill -x Mag 2>/dev/null || true

rm -rf "$TARGET"
ditto "$ROOT/dist/Mag.app" "$TARGET"
codesign --verify --deep --strict "$TARGET"
open -g "$TARGET"
echo "Installed $(defaults read "$TARGET/Contents/Info.plist" CFBundleShortVersionString) to $TARGET, signed by $IDENTITY"
