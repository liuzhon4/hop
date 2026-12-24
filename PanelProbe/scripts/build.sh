#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/PanelHost.app"

swift build --package-path "$ROOT" --product PanelHost
swift build --package-path "$ROOT" --product axprobe
BIN_DIR="$(swift build --package-path "$ROOT" --show-bin-path)"

mkdir -p "$APP_DIR/Contents/MacOS"
cp "$BIN_DIR/PanelHost" "$APP_DIR/Contents/MacOS/PanelHost"
cp "$ROOT/Sources/PanelHost/Info.plist" "$APP_DIR/Contents/Info.plist"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null
cp "$BIN_DIR/axprobe" "$BUILD_DIR/axprobe"
codesign --force --sign - "$APP_DIR" >/dev/null

printf 'Built %s\n' "$APP_DIR"
printf 'Built %s\n' "$BUILD_DIR/axprobe"
