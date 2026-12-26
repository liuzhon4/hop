# Releasing

This document describes how to produce a release build and publish it to GitHub
Releases. **Nothing here is run automatically; publishing requires an explicit
manual step.**

## 0. Local verification before release

GitHub Actions CI has been retired for this solo-maintained repository; run the
checks locally before tagging:

```bash
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
swift run --package-path PanelHelper PanelHelperCoreTests
./PanelHelper/scripts/build.sh
```

Expected: `159 tests passed`, `34 tests passed`, and a successful build.

## 1. Bump the version

Edit `PanelHelper/Sources/PanelHelper/Info.plist`:

- `CFBundleShortVersionString` (e.g. `0.2.0`)
- `CFBundleVersion` (monotonic build number, e.g. `2`)

Update `CHANGELOG.md` (add the new version section) and add a release-notes file
under `docs/releases/v<version>.md`.

## 2. Build and package

```bash
./PanelHelper/scripts/build.sh
mkdir -p dist
ditto -c -k --keepParent "PanelHelper/build/轻跳.app" "dist/Hop-<version>.zip"
shasum -a 256 "dist/Hop-<version>.zip"
```

`scripts/build.sh` ad-hoc signs the app by default. For a Developer ID build +
notarization (requires a Developer ID certificate and a `notarytool` keychain
profile):

```bash
PANEL_HELPER_SIGN_IDENTITY="Developer ID Application: <Name> (<TEAMID>)" \
PANEL_HELPER_NOTARY_PROFILE="<keychain-profile>" \
./PanelHelper/scripts/build.sh
```

## 3. Verify the artifact

```bash
unzip -l "dist/Hop-<version>.zip"
codesign -dv "PanelHelper/build/轻跳.app"
/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
  -c "Print :CFBundleIdentifier" "PanelHelper/build/轻跳.app/Contents/Info.plist"
```

## 4. Commit and tag

```bash
git add -A
git commit -m "release: v<version>"
git tag -a "v<version>" -m "轻跳 Hop v<version>"
```

## 5. Create the GitHub Release (manual, requires confirmation)

```bash
gh release create "v<version>" "dist/Hop-<version>.zip" \
  --repo liuzhon4/hop \
  --title "轻跳 Hop v<version>" \
  --notes-file "docs/releases/v<version>.md"
```

Notes:

- `dist/` is git-ignored; release binaries are attached to the GitHub Release,
  not committed to the repository.
- The filename in the Release asset must stay `Hop-<version>.zip` so that
  `releases/latest/download/Hop-<version>.zip` works.
- Update checks read `https://api.github.com/repos/liuzhon4/hop/releases/latest`.
  The release must be published (not a draft, not a prerelease) with a
  semantic version tag `v<version>`; other tags are rejected by the client.
- Release builds are ad-hoc signed by default. Replacing the app with a new
  version changes its code fingerprint, so macOS treats it as a new app and
  Accessibility / Override grants are reset. Release notes should remind users
  to complete the first-use guide again (the settings window opens it
  automatically when the version changes and permission is missing).
- Only run the `git push` / `gh release create` commands after the repository
  owner has approved publishing.
