# Contributing to 轻跳 Hop

Thanks for your interest in improving Hop! Bug reports, fixes, documentation and
translations are all welcome.

## Development setup

Requirements:

- macOS 14 or later
- Swift 6 toolchain (Xcode 16 or matching Command Line Tools)

```bash
# Build the app bundle (ad-hoc signed, development only)
./PanelHelper/scripts/build.sh
open PanelHelper/build/轻跳.app

# Build the probe fixtures and CLI
./PanelProbe/scripts/build.sh
```

Grant Accessibility permission to `轻跳` in **System Settings → Privacy & Security → Accessibility** when testing manually.

## Tests

Please run both core test suites before opening a pull request:

```bash
swift run --package-path PanelHelper PanelHelperCoreTests

swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
```

The end-to-end integration scripts under `PanelHelper/scripts/run-*.py` launch the
real app and drive real app windows (TextEdit, Chrome, Safari, …). They require
Accessibility permission and may move focus/type into other apps — read the script
header and run them only in an interactive session you control. Their outputs go
to `logs/` (ignored by git).

## Pull requests

- Keep changes small and focused; explain **why** in the PR description.
- Follow the existing code style (Swift 6 concurrency rules, no new dependencies).
- Add or update tests in `PanelHelper/Tests/PanelHelperCoreTests` or
  `PanelProbe/Tests/PanelProbeCoreTests` when logic changes.
- Update `CHANGELOG.md` under the `Unreleased` heading for user-visible changes.
- Mention the macOS version and architecture you tested on.

## Safety expectations

Hop sends synthetic key events only after explicit user confirmation and only on
panels that pass strict structural checks. Changes to panel detection,
classification, token handling, or navigation must **preserve the fail-closed
guarantees**:

- never navigate without a unique panel identity and directory evidence;
- never select files or click Open/Upload;
- never retry a panel whose token has been consumed;
- never reduce permission requirements.

If your change touches the navigation core, explain how the existing safety
invariants still hold in the PR description.

## Reporting bugs

Use the issue templates. Please include:

- macOS version and build number (`sw_vers`), architecture (`uname -m`)
- Hop version (from the zip name / `CFBundleShortVersionString`)
- which app's file panel you used (e.g. TextEdit, Chrome, Safari, Claude, Kimi)
- expected vs. actual behavior, and relevant lines from
  `~/Library/Logs/PanelHelper/panel-helper.log`

## Security issues

Do **not** open a public issue for security-sensitive reports. See [SECURITY.md](SECURITY.md).
