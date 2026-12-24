# Changelog

All notable changes to **轻跳 Hop** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.2.0] - 2026-12-24

First public open-source release.

### Added

- Menu bar helper (`LSUIElement`, no Dock icon, non-activating) that watches for standard macOS native open panels in any app, without a hard-coded app allowlist.
- Floating confirmation prompt — “是否跳转到最近访问的路径？” — showing the folder of Finder's last active window or tab.
- Confirmation flow: **是** jumps the open panel to that folder without selecting a file or pressing Open; **否** only dismisses the prompt.
- Dynamic prompt updates when switching to Finder to pick another folder and back to the open panel; re-prompts after a previous decline if the target path changes.
- Per-panel generation token with single-use navigation; each new panel prompts again and the same panel is navigated at most once.
- Fail-closed panel classification: Save panels, custom pickers, multiple panels, truncated snapshots, unmatched windows and missing directory evidence are ignored without prompting or sending key events.
- Bounded Accessibility reading, CGWindow frame matching, Go-to-folder navigation core, Return lease, generation-token ledger, cross-process lock and 0700 safety store (`PanelProbeCore`).
- Fixture host `PanelHost` (`none` / `sheet` / `window` modes) and probe CLI `axprobe` (`snapshot`, `detect`, `inspect-panel`, `panelhost-experiment`).
- Build script producing an ad-hoc signed `轻跳.app`; prebuilt zip attached to GitHub Releases.
- Open-source project files: bilingual README, architecture, privacy, releasing and security docs, contributing guide, issue templates, CI workflow.

### Changed

- Reorganized into a standalone repository: `PanelHelper/` (app package) and `PanelProbe/` (core library + probe package).
- Bundle identifier is now `com.liuzhon4.hop`; PanelHost fixture bundle is `com.liuzhon4.hop.panelhost`.
- Settings and shared-folder state are stored under `~/Library/Application Support/com.liuzhon4.hop/`; safety store under `~/.hop/safety-store`.
- Integration scripts derive paths from the repository root instead of a hard-coded machine path, and bundle their helper Swift sources under `PanelHelper/scripts/`.

### Known limitations

- Requires macOS 14+; tested only on macOS 27.3 (Build 26C62) arm64.
- Release builds are ad-hoc signed (not notarized); users must approve the app manually on first launch.
- Only apps exposing the standard native `open-panel` structure are supported; other panels fail closed.
