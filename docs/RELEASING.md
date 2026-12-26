# Releasing

This document describes how to produce a signed release build and publish it to
GitHub Releases. **Nothing here is run automatically; publishing requires an
explicit manual step.**

## 0. Local verification before release

GitHub Actions CI has been retired for this solo-maintained repository; run the
checks locally before tagging:

```bash
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/run-update-e2e.sh
./PanelHelper/scripts/build.sh
```

Expected: `159 tests passed`, `44 tests passed`, `UPDATE E2E OK`, and a
successful ad-hoc build.

## 1. Signing assets (one-time local setup)

Releases use two separate keys. Both live **outside the repository** and must
never be committed or printed:

### 1.1 Self-signed code signing certificate `Hop Release Signing`

Create it once in the login Keychain. Either use Keychain Access (Certificate
Assistant → Create a Certificate: name `Hop Release Signing`, Identity “Self
Signed Root Certificate”, Certificate Type “Code Signing”), or use the OpenSSL
4.x / PKCS#12 flow verified on macOS 27.3:

```bash
# Generate a self-signed code-signing certificate (temp directory; delete afterwards)
openssl req -x509 -newkey rsa:2048 -keyout key.pem -out cert.pem -days 3650 -nodes \
  -subj "/CN=Hop Release Signing" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "keyUsage=critical,digitalSignature" \
  -addext "extendedKeyUsage=critical,codeSigning"
# OpenSSL 4.x PKCS#12 needs legacy-compatible algorithms for `security import`
openssl pkcs12 -export -macalg sha1 -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES \
  -inkey key.pem -in cert.pem -out id.p12 -passout "pass:<passphrase>" \
  -name "Hop Release Signing"
security import id.p12 -k "$HOME/Library/Keychains/login.keychain-db" \
  -P "<passphrase>" -T /usr/bin/codesign -T /usr/bin/security
```

Verify the identity is present (`CSSMERR_TP_NOT_TRUSTED` is expected — the
certificate is self-signed and not trusted by the system):

```bash
security find-identity -p codesigning | grep "Hop Release Signing"
```

Back up the `.p12` offline together with its passphrase, outside the repo. This
machine keeps local backup copies at `~/.config/hop/hop-release-signing.p12`
and `~/.config/hop/hop-release-signing.p12.passphrase` (mode `0600`); copy them
to offline storage and keep them secure. **If the certificate/private key is
lost**, a new certificate produces a different designated requirement
(`certificate leaf = H"..."`), so existing users lose their Accessibility grants
on the next install and must re-authorize manually.

### 1.2 Ed25519 update-signing key

The Ed25519 private key signs release zip artifacts; its raw 32-byte public key
is committed in `PanelHelper/Sources/PanelHelper/Info.plist` as
`HopUpdatePublicKey`.

```bash
mkdir -p "$HOME/.config/hop" && chmod 700 "$HOME/.config/hop"
[ -f "$HOME/.config/hop/update-ed25519.pem" ] || \
  openssl genpkey -algorithm ed25519 -out "$HOME/.config/hop/update-ed25519.pem"
chmod 600 "$HOME/.config/hop/update-ed25519.pem"
openssl pkey -in "$HOME/.config/hop/update-ed25519.pem" -pubout -outform DER | tail -c 32 | base64
```

Paste the output into `Info.plist`:

```xml
<key>HopUpdatePublicKey</key><string>«base64 raw public key»</string>
```

Back up `~/.config/hop/update-ed25519.pem` offline. **If the update key is
lost**, existing installed clients pin the old public key and cannot verify new
updates; recovering requires publishing a manual install that embeds a new
public key. `scripts/sign-update.sh` requires an OpenSSL 3+/4 `openssl` on
`PATH` (Homebrew OpenSSL; `/usr/bin/openssl` LibreSSL does not support Ed25519
`pkeyutl -rawin`).

## 2. Bump the version

Edit `PanelHelper/Sources/PanelHelper/Info.plist`:

- `CFBundleShortVersionString` (e.g. `0.5.0`)
- `CFBundleVersion` (monotonic build number, e.g. `5`)

Update `CHANGELOG.md` (add the new version section) and add a release-notes file
under `docs/releases/v<version>.md`.

## 3. Build and package

```bash
PANEL_HELPER_SIGN_IDENTITY="Hop Release Signing" \
PANEL_HELPER_RELEASE_SIGN=1 \
./PanelHelper/scripts/build.sh

mkdir -p dist
ditto -c -k --keepParent "PanelHelper/build/轻跳.app" "dist/Hop-<version>.zip"
./PanelHelper/scripts/sign-update.sh "dist/Hop-<version>.zip" "$HOME/.config/hop/update-ed25519.pem"
shasum -a 256 "dist/Hop-<version>.zip"
```

The release gate (`PANEL_HELPER_RELEASE_SIGN=1`) fails unless the identity is
non-ad-hoc, `codesign --verify --deep --strict` passes, the designated
requirement contains `certificate leaf`, and `Info.plist` has a non-empty
`HopUpdatePublicKey`. Release signing intentionally omits hardened runtime /
notarization because this project has no Apple Developer ID.

Do not use the ad-hoc `./PanelHelper/scripts/build.sh` output for a release.
Developer ID signing + notarization remains possible for anyone who has those
credentials via `PANEL_HELPER_SIGN_IDENTITY` and
`PANEL_HELPER_NOTARY_PROFILE`.

## 4. Verify the artifact

```bash
codesign -d -r- "PanelHelper/build/轻跳.app" 2>&1 | tail -1 | grep 'certificate leaf'
codesign --verify --deep --strict --verbose=2 "PanelHelper/build/轻跳.app"
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
  -c "Print :CFBundleIdentifier" \
  -c "Print :HopUpdatePublicKey" \
  "PanelHelper/build/轻跳.app/Contents/Info.plist"
openssl pkeyutl -verify -rawin -pubin \
  -inkey <(openssl pkey -in "$HOME/.config/hop/update-ed25519.pem" -pubout) \
  -in "dist/Hop-<version>.zip" -sigfile "dist/Hop-<version>.zip.sig"
unzip -l "dist/Hop-<version>.zip" | head
```

The signature check must print `Signature Verified Successfully`, and the zip
must contain `轻跳.app` at the top level. The app validates the zip SHA-256
against the GitHub release asset `digest` (`sha256:<64 hex>`), the Ed25519
signature against `HopUpdatePublicKey`, archive paths, bundle id
`com.liuzhon4.hop`, version, architecture, and code signature before replacing
the installed app.

## 5. Commit and tag

```bash
git add -A
git commit -m "release: v<version>"
git tag -a "v<version>" -m "轻跳 Hop v<version>"
```

## 6. Create the GitHub Release (manual, requires confirmation)

Upload **both** `Hop-<version>.zip` and `Hop-<version>.zip.sig`:

```bash
gh release create "v<version>" \
  "dist/Hop-<version>.zip" \
  "dist/Hop-<version>.zip.sig" \
  --repo liuzhon4/hop \
  --title "轻跳 Hop v<version>" \
  --notes-file "docs/releases/v<version>.md"
```

Notes:

- `dist/` is git-ignored; release binaries are attached to the GitHub Release,
  not committed to the repository.
- Asset names must stay exactly `Hop-<version>.zip` and
  `Hop-<version>.zip.sig`; the client matches them exactly.
- The release must be published (not a draft, not a prerelease) with a semantic
  version tag `v<version>`; other tags and prereleases are rejected by the
  client. The API’s asset `digest` must be `sha256:<64 hex>` (GitHub computes
  it for uploaded assets).
- Update checks read `https://api.github.com/repos/liuzhon4/hop/releases/latest`.
- Only run `git push` / `gh release create` after the repository owner has
  approved publishing.

## 7. Signing transitions and manual verification

- **v0.5.0 is a one-time manual transition.** v0.4.x release builds are ad-hoc
  signed (designated requirement based on CDHash), so upgrading to v0.5.0
  changes the code identity: users must manually install v0.5.0 once and
  re-authorize Accessibility. Starting with v0.5.0, releases are signed with
  `Hop Release Signing`, whose designated requirement is the certificate leaf
  hash; in-app updates between self-signed versions keep the same DR (verified
  stable on this machine) and are expected to preserve Accessibility grants.
  A live check that an actual TCC Accessibility grant survives a self-signed →
  self-signed update on macOS 27.3 still needs to be performed after granting
  permission to the installed build; if it does not survive, update the UI and
  docs to re-open the authorization guide instead of claiming retention.
- **App Management check (macOS 27.3)**: manually verified with a self-signed
  test app (`com.liuzhon4.hop.updatetest`) placed in `/Applications`: the helper
  replaced version 1.0.0 with 1.0.1 without a TCC prompt/denial, invoked
  `HOP_OPEN_CMD` with `-n /Applications/HopUpdateTest.app`, and left no
  `.hop-update-*` staging/backup files. Re-run a real in-app update after
  signing-related changes before publishing.
- Downloads from GitHub carry the quarantine attribute: the first manual launch
  still needs right-click → **Open** (or `xattr -dr com.apple.quarantine`); the
  in-app helper strips quarantine from the replaced app.
- No Apple Developer ID / notarization is available for this project; release
  builds are self-signed only.
