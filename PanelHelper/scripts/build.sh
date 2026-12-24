#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/build/轻跳.app"
IDENTITY="${PANEL_HELPER_SIGN_IDENTITY:--}"
NOTARY_PROFILE="${PANEL_HELPER_NOTARY_PROFILE:-}"
ENTITLEMENTS="${PANEL_HELPER_ENTITLEMENTS:-}"

swift build --package-path "$ROOT" --product PanelHelper
BIN_DIR="$(swift build --package-path "$ROOT" --show-bin-path)"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/PanelHelper" "$APP_DIR/Contents/MacOS/PanelHelper"
cp "$ROOT/Sources/PanelHelper/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null

if [[ "$IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP_DIR" >/dev/null
  printf 'Built %s (ad-hoc signed, development only)\n' "$APP_DIR"
else
  sign_args=(--force --options runtime --timestamp --sign "$IDENTITY")
  if [[ -n "$ENTITLEMENTS" ]]; then
    sign_args+=(--entitlements "$ENTITLEMENTS")
  fi
  codesign "${sign_args[@]}" "$APP_DIR" >/dev/null
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
  if [[ -n "$NOTARY_PROFILE" ]]; then
    zip_dir="$(mktemp -d "$ROOT/build/notarize.XXXXXX")"
    zip_path="$zip_dir/PanelHelper.zip"
    ditto -c -k --keepParent "$APP_DIR" "$zip_path"
    xcrun notarytool submit "$zip_path" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP_DIR"
    spctl --assess --type execute --verbose=4 "$APP_DIR" || true
    rm -rf "$zip_dir"
  else
    print 'Signed with Hardened Runtime; notarization skipped (set PANEL_HELPER_NOTARY_PROFILE).'
  fi
  printf 'Built %s (identity=%s)\n' "$APP_DIR" "$IDENTITY"
fi
