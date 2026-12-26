#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$ROOT/build/轻跳.app"
IDENTITY="${PANEL_HELPER_SIGN_IDENTITY:--}"
RELEASE_SIGN="${PANEL_HELPER_RELEASE_SIGN:-0}"
NOTARY_PROFILE="${PANEL_HELPER_NOTARY_PROFILE:-}"
ENTITLEMENTS="${PANEL_HELPER_ENTITLEMENTS:-}"

swift build --package-path "$ROOT" --product PanelHelper
BIN_DIR="$(swift build --package-path "$ROOT" --show-bin-path)"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/PanelHelper" "$APP_DIR/Contents/MacOS/PanelHelper"
cp "$ROOT/Sources/PanelHelper/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null

if [[ "$RELEASE_SIGN" == "1" ]]; then
  if [[ -z "$IDENTITY" || "$IDENTITY" == "-" ]]; then
    print -u2 'error: PANEL_HELPER_RELEASE_SIGN=1 requires a non-ad-hoc PANEL_HELPER_SIGN_IDENTITY'
    exit 1
  fi
  codesign --force --sign "$IDENTITY" "$APP_DIR" >/dev/null
  codesign --verify --deep --strict --verbose=2 "$APP_DIR"
  if ! codesign -d -r- "$APP_DIR" 2>&1 | grep -q 'certificate leaf'; then
    print -u2 'error: release signing designated requirement must contain certificate leaf'
    exit 1
  fi
  public_key="$(/usr/libexec/PlistBuddy -c 'Print :HopUpdatePublicKey' "$APP_DIR/Contents/Info.plist" 2>/dev/null || true)"
  if [[ -z "$public_key" ]]; then
    print -u2 'error: HopUpdatePublicKey is missing or empty in Info.plist'
    exit 1
  fi
  printf 'Built %s (identity=%s, release signed)\n' "$APP_DIR" "$IDENTITY"
elif [[ "$IDENTITY" == "-" ]]; then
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
