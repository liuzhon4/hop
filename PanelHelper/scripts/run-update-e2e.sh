#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"

fail() {
  print -u2 "E2E FAIL: $1"
  exit 1
}

./PanelHelper/scripts/build.sh >/dev/null

E2E="$(mktemp -d "${TMPDIR:-/tmp}/hop-update-e2e.XXXXXX")"
trap 'rm -rf "$E2E"' EXIT

APP_SRC="$ROOT/PanelHelper/build/轻跳.app"
INSTALLED_DIR="$E2E/installed"
INSTALLED_APP="$INSTALLED_DIR/轻跳.app"
UPDATED_APP="$E2E/update/轻跳.app"
mkdir -p "$INSTALLED_DIR" "$E2E/update"

ditto "$APP_SRC" "$INSTALLED_APP"
ditto "$INSTALLED_APP" "$UPDATED_APP"

OLD_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist")"
OLD_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INSTALLED_APP/Contents/Info.plist")"
parts=(${(s:.:)OLD_VERSION})
[[ ${#parts[@]} -eq 3 ]] || fail "unexpected version format: $OLD_VERSION"
NEW_VERSION="${parts[1]}.${parts[2]}.$(( parts[3] + 1 ))"
NEW_BUILD=$(( OLD_BUILD + 1 ))

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $NEW_VERSION" "$UPDATED_APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_BUILD" "$UPDATED_APP/Contents/Info.plist"
codesign --force --deep --sign - "$UPDATED_APP" >/dev/null
ditto -c -k --keepParent "$UPDATED_APP" "$E2E/update.zip"

# Put a sentinel in the old app after copying the update fixture; a successful swap must remove it.
print "old-marker" > "$INSTALLED_APP/Contents/Resources/e2e-old-marker.txt"
[[ -f "$INSTALLED_APP/Contents/Resources/e2e-old-marker.txt" ]] || fail "failed to create old marker"

openssl genpkey -algorithm ed25519 -out "$E2E/signing.pem"
openssl genpkey -algorithm ed25519 -out "$E2E/wrong.pem"
PUB="$(openssl pkey -in "$E2E/signing.pem" -pubout -outform DER | tail -c 32 | base64 | tr -d '\n')"
WRONG_PUB="$(openssl pkey -in "$E2E/wrong.pem" -pubout -outform DER | tail -c 32 | base64 | tr -d '\n')"
./PanelHelper/scripts/sign-update.sh "$E2E/update.zip" "$E2E/signing.pem" >/dev/null
ARCH="$(uname -m)"

verify_out="$(swift run --package-path PanelHelper UpdateHarness verify \
  "$E2E/update.zip" "$E2E/update.zip.sig" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH")"
[[ "$verify_out" == *"VERIFY OK"* ]] || fail "verify did not print VERIFY OK: $verify_out"

if swift run --package-path PanelHelper UpdateHarness verify \
  "$E2E/update.zip" "$E2E/update.zip.sig" "$NEW_VERSION" "$WRONG_PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" >/dev/null 2>&1; then
  fail "verify unexpectedly accepted wrong public key"
fi

cp "$E2E/update.zip.sig" "$E2E/tampered.sig"
print -n "x" >> "$E2E/tampered.sig"
if swift run --package-path PanelHelper UpdateHarness verify \
  "$E2E/update.zip" "$E2E/tampered.sig" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" >/dev/null 2>&1; then
  fail "verify unexpectedly accepted tampered signature"
fi

if swift run --package-path PanelHelper UpdateHarness verify \
  "$E2E/update.zip" "-" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" >/dev/null 2>&1; then
  fail "verify unexpectedly accepted missing signature"
fi

install_out="$(HOP_OPEN_CMD=/usr/bin/true swift run --package-path PanelHelper UpdateHarness install \
  "$E2E/update.zip" "$E2E/update.zip.sig" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" "$INSTALLED_APP")"
[[ "$install_out" == *"HELPER LAUNCHED"* ]] || fail "install did not print HELPER LAUNCHED: $install_out"

installed_version=""
for _ in {1..100}; do
  installed_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$installed_version" == "$NEW_VERSION" ]] && break
  sleep 0.1
done
[[ "$installed_version" == "$NEW_VERSION" ]] || fail "installed version remained $installed_version (expected $NEW_VERSION)"
[[ ! -e "$INSTALLED_APP/Contents/Resources/e2e-old-marker.txt" ]] || fail "old app content still present"
codesign --verify --deep --strict "$INSTALLED_APP" >/dev/null 2>&1 || fail "installed app code signature invalid"
if find "$INSTALLED_DIR" -maxdepth 1 -name '.hop-update-*' -print | grep -q .; then
  fail "staging or backup remnants left behind"
fi

rm -rf "$INSTALLED_APP"
ditto "$APP_SRC" "$INSTALLED_APP"

if HOP_OPEN_CMD=/usr/bin/true swift run --package-path PanelHelper UpdateHarness install \
  "$E2E/update.zip" "$E2E/update.zip.sig" "$NEW_VERSION" "$WRONG_PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" "$INSTALLED_APP" >/dev/null 2>&1; then
  fail "install unexpectedly accepted wrong public key"
fi
restored_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist")"
[[ "$restored_version" == "$OLD_VERSION" ]] || fail "wrong-key install modified installed app"
if find "$INSTALLED_DIR" -maxdepth 1 -name '.hop-update-*' -print | grep -q .; then
  fail "wrong-key install left staging behind"
fi

if HOP_OPEN_CMD=/usr/bin/true swift run --package-path PanelHelper UpdateHarness install \
  "$E2E/update.zip" "-" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" "$INSTALLED_APP" >/dev/null 2>&1; then
  fail "install unexpectedly accepted missing signature"
fi
restored_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist")"
[[ "$restored_version" == "$OLD_VERSION" ]] || fail "missing-signature install modified installed app"
if find "$INSTALLED_DIR" -maxdepth 1 -name '.hop-update-*' -print | grep -q .; then
  fail "missing-signature install left staging behind"
fi

# Crafted archive with a symlinked .app bundle root must be rejected without touching the installed app.
SYMLINK_SRC="$E2E/symlink-src"
mkdir -p "$SYMLINK_SRC/wrap/real"
ditto "$UPDATED_APP" "$SYMLINK_SRC/wrap/real/轻跳.app"
ln -s "real/轻跳.app" "$SYMLINK_SRC/wrap/轻跳.app"
ditto -c -k --keepParent "$SYMLINK_SRC/wrap" "$E2E/symlink.zip"
./PanelHelper/scripts/sign-update.sh "$E2E/symlink.zip" "$E2E/signing.pem" >/dev/null
if HOP_OPEN_CMD=/usr/bin/true swift run --package-path PanelHelper UpdateHarness install \
  "$E2E/symlink.zip" "$E2E/symlink.zip.sig" "$NEW_VERSION" "$PUB" \
  "com.liuzhon4.hop" "$NEW_VERSION" "$ARCH" "$INSTALLED_APP" >/dev/null 2>&1; then
  fail "install unexpectedly accepted symlinked .app bundle"
fi
restored_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist")"
[[ "$restored_version" == "$OLD_VERSION" ]] || fail "symlinked-bundle install modified installed app"
[[ ! -L "$INSTALLED_APP" ]] || fail "installed app became a symlink"
if find "$INSTALLED_DIR" -maxdepth 1 -name '.hop-update-*' -print | grep -q .; then
  fail "symlinked-bundle install left staging behind"
fi

print "UPDATE E2E OK"
