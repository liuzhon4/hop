<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Hop app icon">
</p>

<h1 align="center">轻跳 Hop</h1>

<p align="center">A tiny macOS menu bar helper that jumps the native open panel to your last Finder folder.</p>

<p align="center">
  <a href="https://github.com/liuzhon4/hop/releases/latest"><img src="https://img.shields.io/github/v/release/liuzhon4/hop?label=release" alt="Latest release"></a>
  <a href="https://github.com/liuzhon4/hop/releases"><img src="https://img.shields.io/github/downloads/liuzhon4/hop/total" alt="Downloads"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white" alt="macOS 14+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <strong>English</strong>
</p>

## Why Hop

When you upload a file or press ⌘O, macOS opens a native file panel — usually in the last directory you used, not the folder you were just browsing in Finder. So you end up clicking your way back through the panel every time.

**Hop** lives in the menu bar (`LSUIElement`, no Dock icon, never steals focus). Whenever a supported native open panel appears, it shows a small floating prompt asking one question:

> **Jump to the folder you last visited?** (lists every open Finder window's current folder, with the last active window / tab selected by default)

- **Yes** — the open panel navigates straight to the selected folder. No file is selected, "Open/Upload" is not clicked, and the frontmost app stays unchanged.
- **No** — only this prompt is dismissed; the panel stays as it is.

## Features

- **One click** instead of digging through the panel.
- **Generic structure detection** — no per-app allowlist; works with any app exposing the standard macOS `open-panel` structure.
- **Follows Finder** — lists every open Finder window's current folder (the last active window / tab is selected by default, duplicate paths are merged). Switch to Finder while the panel is open, browse to another folder, switch back, and the prompt updates to the new path (including after you previously clicked No, if the folder list changed).
- **Selectable targets** — with multiple windows, click any row to change the target. Folders you are already in or that are empty are marked and cannot be confirmed; your selection is never silently skipped.
- **Once per panel** — each new open panel prompts again; the same panel is navigated at most once.
- **Fail-closed by design** — Save panels, custom file pickers, multiple panels, truncated snapshots, unmatched windows or panels without directory evidence are ignored without prompting or sending any key events. Empty target folders and missing Finder windows are skipped; if you are already in the target folder, it only says so.
- **Settings window** — the menu bar's **Settings…** opens a 780×600 sidebar window: Permissions & Modes (plain-language explanation of both authorization modes, live status cards and setup steps), Updates (in-app download/install, progress, failure and success banners), and About. On first use, and after a version change leaves Hop unauthorized, the first-use guide opens automatically. “Settings…” keeps the current tab; “Accessibility permission” jumps straight to Permissions & Modes.
- **In-app updates** — checks GitHub Releases on launch and every 24 hours (can be turned off in Settings). When a new version is available, click “下载并安装更新” (Download & Install Update) in the Updates tab; Hop downloads `Hop-<version>.zip` and `.sig`, verifies SHA-256, Ed25519 signature, archive paths, version/architecture and code signature, then a local update helper atomically swaps the app (rolling back on failure) and relaunches it — no browser or manual replacement needed. Automatic checks fetch release metadata only; download and install happen only after you click.
- **Self-signed release certificate** — starting with v0.5.0, release builds are signed with a self-signed code signing certificate (`Hop Release Signing`). Updates signed by the same certificate keep the same code identity (the DR certificate-leaf hash was verified stable across builds), so Accessibility grants are expected to be preserved; live TCC retention still needs an on-device grant check.
- **Local, no telemetry** — uses public Accessibility / CoreGraphics APIs only. No Screen Recording, Input Monitoring, Full Disk Access, or Apple Events. Network access is limited to update checks and in-app update downloads from GitHub (`github.com` and `*.githubusercontent.com` redirects); no account or device information is sent.

## Download & Install

### From Releases

Download `Hop-*.zip` from **[Releases](https://github.com/liuzhon4/hop/releases/latest)**, unzip it and move `轻跳.app` to your Applications folder.

> **One-time transition for v0.5.0**: upgrading from v0.4.x (ad-hoc signed) to v0.5.0 (self-signed certificate) requires one manual download/install and one re-authorization step. Starting with v0.5.0, click “下载并安装更新” (Download & Install Update) in **Settings → Updates**; no browser or manual replacement is needed, and in-app updates between self-signed versions are expected to preserve Accessibility grants (the DR certificate-leaf hash does not change between versions).
>
> Release builds are signed with the self-signed `Hop Release Signing` certificate (no Apple Developer ID, not notarized). On first launch, right-click `轻跳.app` → **Open**. If macOS still blocks it, run:
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/轻跳.app
> ```
>
> In-app updates remove the quarantine attribute from the replaced app automatically.

### Build from source

Requirements: macOS 14+, Swift 6 (Xcode 16 or matching Command Line Tools).

```bash
./PanelHelper/scripts/build.sh
open PanelHelper/build/轻跳.app
```

On first launch (before permission is granted) Hop automatically opens the **轻跳设置** window on its “Permissions & Modes” tab; click “打开系统设置” (Open System Settings) to go to **System Settings → Privacy & Security**.

**macOS 27.3 and later**: the system asks how “轻跳” may control other apps in **System & App Protection Override**. Pick the mode you want:

- **All apps**: click **Override System Protections**, confirm the 5 items (OK each), then click **Allow System & App Protection Override**. Hop then works in every app, including apps installed later. Those 5 items are macOS's generic risk disclosure for granting control of the entire Mac and all apps; they are not permissions Hop requests. Hop only reads Finder window paths and the frontmost app's open panel, and sends keys only after you click “是”.
- **Selected apps only**: click **Choose Apps**, then add **Finder** and the apps where you open file panels (e.g. TextEdit, Chrome, Safari) via the “+” button. Grants apply only to the apps you pick, new apps must be added later, and per-app grants do not include global key-event posting, so jumping may not complete.

If the “Choose Apps for ‘轻跳.app’ to Control” sheet does not appear automatically, click “+” at the bottom-left of the System Settings list → Recently Requested → 轻跳.app. After configuring, click “重新检测” (Re-check) in Settings; the status card should show “已授权 · 所有 App” or “已授权 · 仅所选 App”. On macOS 27.3 Hop checks and requests Accessibility per target bundle ID with `AXIsProcessTrustedWithOptions` and `kAXTrustedCheckOptionTargetBundleIdentifier`; it never asks for control of all apps by itself.

**Earlier macOS**: enable `轻跳` in **System Settings → Privacy & Security → Accessibility**. If it does not take effect, quit from the menu bar and reopen. Without permission Hop does not detect panels, show the prompt, or send any key events.

## Usage

1. In Finder, open the folder containing the file you want to upload / open (multiple windows are fine; the last active window / tab is selected by default).
2. Open a native file panel in the target app (e.g. TextEdit `⌘O`, Chrome/Safari upload button).
3. The floating prompt lists every Finder window's current folder (or just the path when there is one window). Pick a target, then click **是 (Yes)** or **否 (No)**.
4. To change folder: keep the panel open, switch to Finder, browse to a new folder, switch back — the prompt updates automatically, then click **是**.

The menu bar icon offers four entries: **Accessibility permission**, **Settings…**, **Check for Updates…**, and **Quit 轻跳**.

## Scope

- **Tested with**: TextEdit, Chrome, Safari, Claude, Kimi (Electron; rendered by the system `Open and Save Panel Service`, while the host app exposes a standard AX panel proxy).
- **Structure requirements**: a single `AXWindow`/`AXSheet` with identifier `open-panel`; native Cancel/Open button pair; `ListView` rows whose `AXURL` prove a consistent directory; no selected row; the AX panel frame uniquely matches the target app's `CGWindow`; frontmost PID/bundle matches the token.
- **Not prompted / not navigated**: Save panels, custom file pickers, multiple/truncated panels, unmatched windows or missing directory evidence; missing directories; no Finder window. Empty directories remain confirmable; if you are already in the target directory, only a status message is shown and it cannot be confirmed again.

## Known limitations

- Only each Finder window's **active tab** is resolved; inactive tabs in the same window are not listed separately (Accessibility does not expose their full paths, and switching tabs would mutate Finder state, so Hop does not do it).
- Finder windows showing Recents, AirDrop, Tags, search results and similar virtual locations that do not resolve to a single directory are skipped; if none resolve, Hop behaves as if there is no Finder window.

## Permissions & Privacy

- Requires **Accessibility** permission only (checked per target app on macOS 27.3+, or granted as a global override by you in System Settings) — not Screen Recording, Input Monitoring, Full Disk Access, or Apple Events.
- The settings window only reads authorization status and never triggers a permission prompt; only clicking “Open System Settings” requests access.
- No telemetry, no silent downloads, no automatic installation. Automatic checks fetch only GitHub Releases metadata; Hop downloads the update package and signature and replaces the app only after you click “Download & Install Update”. Network access is limited to `github.com` / `*.githubusercontent.com`; no account or device information is sent.
- Starting with v0.5.0, release builds are signed with the self-signed `Hop Release Signing` certificate: in-app updates between self-signed versions are expected to preserve Accessibility grants (the DR certificate-leaf hash stays stable across versions). Upgrading from the older ad-hoc builds (≤ 0.4.x) to v0.5.0 requires completing first-use authorization once again (the settings window opens the guide automatically).
- Navigation keys (`⌘⇧G` → type path → `Return`) are sent only after you click **是**.
- Logged paths are redacted by default (only the last path component is kept); detailed paths are off by default.
- See [docs/PRIVACY.md](docs/PRIVACY.md) for details.

## Known Limitations

- Tested only on macOS 27.3 (Build 26C62) arm64; minimum supported version is macOS 14.
- No Apple Developer ID and not notarized: the first install still requires right-click → Open or removing the quarantine attribute. The self-signed certificate is not trusted by the system, but keeps the app's code identity (and TCC/Accessibility grants) stable across updates.
- On macOS 27.3 the “Override System Protections” review page lists five global risks (all data, photos, browsing history, input monitoring). That is the system's generic warning for controlling the entire Mac and all apps, not permissions Hop requests; choose it only if you want Hop to work in every app, otherwise use “Choose Apps”.
- Only apps exposing the standard native `open-panel` structure are supported; other panel types fail closed (no prompt).
- While Finder is focused the floating window hides; it reappears with the updated path when you return to the panel. Separate-Space Finder windows, Stage Manager, and full-screen were not individually verified.
- If you click **是** extremely quickly (~100 ms) after switching back from Finder, Safari may not be ready for the shortcut yet and the prompt reports “定位未执行” (fail-closed). A consumed panel is not retried; reopen the panel.
- Claude's panel is rendered out-of-process by the system `Open and Save Panel Service` and relies on the standard AX proxy AppKit exposes in the host process; other out-of-process panels without a host proxy need separate evaluation.
- The simplified UI removed the legacy manual folder picker, shared-folder source, per-app auto mode, disable list, statistics, login item, and copy-path menu; the underlying safety core remains.

## Repository Layout

```
hop/
├── PanelHelper/     # macOS app (Swift Package): menu bar helper, floating UI, panel detection & navigation coordination
├── PanelProbe/      # Core library + probe (Swift Package): AX reading, panel classification, navigation safety core, PanelHost / axprobe
├── docs/            # Architecture, privacy, releasing and release notes
├── dist/            # Local build artifacts (not tracked in Git)
├── CHANGELOG.md
├── CONTRIBUTING.md
├── SECURITY.md
└── LICENSE
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for details.

## Development & Testing

```bash
# PanelHelper core tests (44 tests)
swift run --package-path PanelHelper PanelHelperCoreTests

# Update install end-to-end check (temp directory: sign, verify, atomic swap, failure rollback)
./PanelHelper/scripts/run-update-e2e.sh

# PanelProbe core tests (159 tests); build axprobe first
swift build --package-path PanelProbe --product axprobe
swift run --package-path PanelProbe PanelProbeCoreTests
```

> Unit tests are pure logic and never touch real UI. End-to-end integration tests (e.g. `PanelHelper/scripts/run-simple-confirm-integration.py`) launch the real app and drive TextEdit / Chrome / Safari panels; they require Accessibility permission — read the script header before running.

## Contributing

Issues and PRs are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first. For security issues, follow [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 liuzhon4
