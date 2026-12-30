#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Mag.app"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ZIP_PATH="$DIST_DIR/Mag-unsigned.zip"

echo "[1/4] Building release binary..."
cd "$ROOT_DIR"
# UNIVERSAL=1 builds for both Apple silicon and Intel (used by release-dmg.sh).
ARCH_FLAGS=()
[[ "${UNIVERSAL:-0}" == "1" ]] && ARCH_FLAGS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCH_FLAGS[@]}"
BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"

echo "[2/4] Preparing app bundle..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/Mag" "$MACOS_DIR/Mag"
cp "$ROOT_DIR/Mag/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$ROOT_DIR/Mag/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
cp "$ROOT_DIR/Mag/Resources/StatusBarIconTemplate.png" "$RESOURCES_DIR/StatusBarIconTemplate.png"

chmod +x "$MACOS_DIR/Mag"

echo "[3/4] Writing zip artifact..."
rm -f "$ZIP_PATH"
(
  cd "$DIST_DIR"
  zip -qry "$(basename "$ZIP_PATH")" "$APP_NAME"
)

echo "[4/4] Done."
ls -lh "$MACOS_DIR/Mag" "$RESOURCES_DIR/AppIcon.icns" "$RESOURCES_DIR/StatusBarIconTemplate.png" "$ZIP_PATH"
