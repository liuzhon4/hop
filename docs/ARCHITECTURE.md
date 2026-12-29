# Architecture

Hop is split into two Swift packages. `PanelHelper` is the menu bar app;
`PanelProbe` contains the shared core library (`PanelProbeCore`), a fixture host
app (`PanelHost`) and a probe CLI (`axprobe`) used for testing.

```
hop/
├── PanelHelper/                 # App package (Swift Package)
│   ├── Sources/PanelHelper/     # Menu bar app executable (AppKit)
│   ├── Sources/PanelHelperCore/ # Pure-logic core (detection, prompt, coordination)
│   ├── Tests/PanelHelperCoreTests/
│   ├── Resources/AppIcon.icns
│   ├── design/                  # Icon sources
│   └── scripts/                 # build.sh + E2E integration scripts & helper tools
├── PanelProbe/                  # Core library + probe package (Swift Package)
│   ├── Sources/PanelProbeCore/  # AX reading, classification, navigation safety core
│   ├── Sources/PanelHost/       # Fixture host app (none / sheet / window)
│   ├── Sources/axprobe/         # Probe CLI
│   ├── Tests/PanelProbeCoreTests/
│   ├── fixtures/                # Static fixtures for E2E tests
│   └── scripts/                 # build.sh + detection / read-only integration scripts
└── docs/
```

## PanelHelper (the app)

| Component | Responsibility |
|---|---|
| `AppDelegate.swift` | Owns the 250 ms poll loop. Reloads settings on change, resolves the Finder window folders (throttled when no panel is open), polls the panel detector, tracks the selected target, updates the floating prompt and status item, handles select/confirm/decline. Also collects `AccessibilityStatus` (per-target checks, global override flag, `CGPreflightPostEventAccess`), tracks the last non-Hop/non-System-Settings frontmost app, wires the status-item callbacks (`onOpenPermissions`, `onOpenSettings`, `onCheckUpdates`) and `UpdateController` (downloader, installer, `HopUpdatePublicKey`), and runs the 0.35 s launch presentation (`LaunchPresentationPolicy`: permissions guide > update-success banner > none) that seeds and clears `lastUpdatedToVersion`. |
| `FloatingPanelController.swift` | Renders the non-activating 392pt floating prompt card (`.nonactivatingPanel`, borderless, floating level, joins all Spaces, full-screen auxiliary): `.popover` material, folder-name title, `~`-abbreviated path with full-path tooltip, status row (recent / warning / error / progress), and pill buttons (**跳转 / 不跳转 / 关闭**, first-mouse clickable without activating Hop, ≥ 11pt text). With multiple Finder windows renders a 40pt selectable row list (max 5 visible rows plus scrolling, selected highlight/checkmark, `当前目录`/`空目录` badges, accessibility labels) while staying non-activating. |
| `StatusItemController.swift` | Menu bar item with Accessibility permission status (`onOpenPermissions`), **设置…** (`onOpenSettings`, keeps the current settings tab), **检查更新…** (or **有新版本 vX.Y.Z…**, opens Updates and checks only when allowed) and **退出 轻跳**. |
| `SettingsWindowController.swift` / `SettingsView.swift` / `PermissionsSettingsView.swift` / `UpdatesSettingsView.swift` / `AboutSettingsView.swift` / `SettingsComponents.swift` / `SettingsViewModel.swift` | SwiftUI settings window hosted in a fixed 780×600 `NSWindow` with a 196 pt material sidebar and three pages: 权限与模式 (hero status card, 2×2 status tiles, mode comparison cards with collapsible details, setup stepper), 更新 (version hero, available update card, progress card, failure banner, auto-check toggle, success banner, signature/privacy footer), 关于. Polls permission status every second while visible (paused while minimized); reflects `UpdateState`, `AppSignature.current()` and `HopUpdatePublicKey` configuration. `show(tab:)` with `nil` keeps the current tab. |
| `UpdateController.swift` | Update state machine and orchestration: launch + 24 h metadata checks, manual checks, one-time auto-notify alert, skip/unskip, in-app `downloadAndInstall` (install-obstacle pre-check → `.downloading` → `.verifying` → obstacle re-check → `UpdateInstaller` → `.installing` → persist `lastUpdatedToVersion` → terminate), cancel restoring skipped state, a 0.4 s restart delay, and error mapping for update-check/download/install errors. Auto-check never downloads or installs. |
| `UpdateVerification.swift` | `PayloadVerifier` (streaming SHA-256, Ed25519), `ArchivePathValidator`, `AppBundleValidator` (bundle id/version/architecture/symlink escape/codesign), `SystemCodeSignatureVerifier`, `SystemArchitectureProvider`. |
| `UpdateDownloading.swift` | `UpdateDownloading` protocol and `URLSessionUpdateDownloader`: sequential zip + `.sig` downloads into `HopUpdate-<UUID>/`, progress, cancellation, redirect allowlist (`github.com` / `*.githubusercontent.com`), ephemeral no-cookie session. |
| `UpdateInstaller.swift` | `InstallObstacleDetector` (App Translocation / unwritable parent), `InstallPlan` + safe `install.sh` template, `UpdateInstaller` pipeline (digest → Ed25519 → archive path safety → `ditto` extraction → bundle validation → script → detached helper launch) with staging cleanup and same-volume backup/rollback. |
| `UpdateState.swift` | Pure update phase model (`UpdateState.Phase`, `canStartCheck`, `hasPendingUpdate`, `menuTitle`, `restoreAvailableAfterCancel`) and `LaunchPresentationPolicy`. |
| `AppSignature.swift` (PanelProbeCore) | Runtime code-signing kind detection via `SecCodeCopySelf` + `SecCodeCopySigningInformation`: ad-hoc / self-signed / Developer ID / unknown, used for UI copy about whether Accessibility grants survive updates. |
| `UpdateHarness` (dev-only executable) | CLI under `PanelHelper/Sources/UpdateHarness/` that runs verification or starts the install helper against local fixtures; not copied into `轻跳.app` and not part of the app bundle. |
| `PanelDetector` | Reads the frontmost app's Accessibility snapshot, classifies it as a native open panel and produces a `PanelObservation` (generation token, bundle ID, PID, app name, window number, frame, directory evidence). Never mutates UI. |
| `FolderSourceResolver` | Resolves every open Finder window's current directory via Accessibility (`FinderFolderReader.folderURLs`), focused window first, de-duplicated and bounded; windows without a consistent directory chain are skipped. |
| `ConfirmPrompt` | Pure function that maps observation + candidate targets (ready / empty / already-at-target) + selected target + permission + navigation state to prompt content and status text. Decline is remembered per token as the candidate-path signature, so a changed folder list re-prompts. |
| `NavigationCoordinator` | Guards one navigation at a time, maps outcomes to user-facing messages, and enforces per-token single use. |
| `SettingsStore` / `StateSnapshotWriter` / `DiagnosticLogger` | Persist settings, optional debug state snapshot, and redacted diagnostic logs. |

Core modules retained from earlier iterations but **not wired into the simplified
UI** (kept for the safety core and tests): `AutoLocate`, `AttemptedTokenStore`,
`LoginItem`, `SharedFolderBridge` / `FolderSourceKind.manual` / `.shared`.

`PanelHelperCore` also contains `AccessibilityStatus` (authorization mode
evaluation, external-app tracking filter, launch-guide policy),
`UpdateChecking` (`SemanticVersion`, `ReleaseAsset`, `GitHubReleaseDecoder`,
`UpdateEvaluator`, `UpdateSchedule`, `UpdateAlertPolicy`, `GitHubReleaseClient`),
and the update modules listed in the table above (`UpdateState`,
`UpdateVerification`, `UpdateDownloading`, `UpdateInstaller`).

## PanelProbe (core library + probes)

`PanelProbeCore` contains the panel structure analysis and the constrained
navigation engine:

- **Reading**: bounded Accessibility traversal shared across windows
  (`AXReadClient`, `LiveAX`, `AXReadModels`, `AXReading`), identity comparison
  via `CFEqual`, uniqueness / ambiguity rejection.
- **Permissions** (`AccessibilityPermission`): on macOS 27.3+ trust checks and
  prompts pass `kAXTrustedCheckOptionTargetBundleIdentifier` so access is
  requested and verified per target app (Finder, frontmost app, running regular
  apps); `isTrustedForAllApplications()` checks the separate global override
  (`kAXTrustedCheckTargetAllApplications`); earlier systems use the global
  Accessibility check. Hop never asks to control all applications by itself.
- **Signing kind** (`AppSignature`): reads the running app's own signing
  information (`kSecCodeInfoCertificates`, `kSecCodeInfoTeamIdentifier`) to
  classify the build as ad-hoc, self-signed, Developer ID or unknown; drives
  whether the UI says Accessibility grants are preserved after an update.
- **Classification** (`PanelClassifier`): requires a unique `AXWindow`/`AXSheet`
  with identifier `open-panel`, native Cancel/Open button pair, `ListView` rows
  whose `AXURL` proves a consistent directory, no selected row, non-truncated
  snapshot, and a unique `CGWindow` frame match.
- **Navigation safety core**: `ExternalNavigation`, `NavigationSession`,
  `SystemNavigationDriver`, `CGEventBackend`, `ReturnLease` (100 ms lease),
  `GenerationTokenLedger` (persistent consumed-token ledger),
  `CrossProcessNavigationLock`, `SafetyStore` (`0700` directory),
  `ExperimentManifest` / `ExperimentAuthorization` (per-stage authorization),
  `ManifestConsumptionLedger`, `NavigationAudit`, `OracleStatusValidator`.

Two executables live alongside the library:

- `PanelHost` — a fixture app that opens a native panel in `none` / `sheet` /
  `window` mode and writes a bound status file (`--open-mode`, `--status-file`,
  `--initial-directory`).
- `axprobe` — read-only probe CLI: `snapshot`, `detect`, `inspect-panel` and the
  manifest-gated `panelhost-experiment`.

## Confirm → navigate flow

1. `AppDelegate` polls every 250 ms:
   - `FolderSourceResolver` resolves every open Finder window's active-tab folder
     (focused window first, canonical de-duplication). Scanning is throttled to
     1 s while no panel is open and runs immediately when a panel appears.
   - `PanelDetector` polls the frontmost app (excluding Hop itself), produces a
     `PanelObservation` with a generation token derived from the panel identity.
2. `ConfirmPromptBuilder` computes the floating prompt from the observation,
   candidate targets (each ready / empty / already at the panel directory),
   selected target, Accessibility trust, navigation state, and per-token state
   (consumed / resolved / dismissed candidate signature / last failure). Empty
   directories remain confirmable; missing directories are still rejected.
3. `FloatingPanelController` shows **“是否跳转到最近访问的路径？”** with the
   selected path, or a selectable list when more than one Finder window
   resolves. Clicking a row selects that target without activating Hop.
   - **否**: the current candidate-path signature is recorded as dismissed for
     this token and the prompt hides; if the candidate set changes (e.g. the
     focused Finder window navigates elsewhere or another window opens), the
     prompt asks again.
   - **是**: `NavigationCoordinator` → `LiveExternalNavigationExecutor` builds a
     one-shot `ExperimentManifest` for the selected folder with a live
     authorizer and runs `PanelHostExperimentController` /
     `ExternalNavigationSession`:
     1. prepare the safety store and take the cross-process lock;
     2. verify the panel identity, consistent directory evidence, and that no
        row is selected;
     3. send `⌘⇧G`, wait for the Go-to sheet and path field, write the target
        path through Accessibility, focus the field;
     4. post `Return` down/up under the lease, verify the panel directory now
        matches the target, and record the token as consumed.
4. The prompt refreshes with the outcome message (success or a fail-closed
   reason such as “已在该目录” / “定位未执行”).

## Safety invariants

- Fail-closed on any ambiguity: multiple panels, truncated snapshots, unmatched
  windows, missing directory evidence, selected rows, or non-standard structure.
- Never selects files, never clicks Open/Upload, never changes the frontmost
  app, never retries a consumed token.
- Only read-only Accessibility traversal is used for Finder: only each window's
  active tab is resolved; inactive tabs are never switched. Windows with
  virtual locations or ambiguous directory evidence are skipped.
- Key events (`⌘⇧G`, `Return`) are posted only after explicit user confirmation
  and an authorized manifest; the `ReturnLease` bounds the time between
  verification and Return.
- No telemetry. Automatic update checks read GitHub Releases metadata only and
  never download or install; download and install run only after an explicit
  user click. Metadata, download URLs and redirects are validated (https,
  `github.com`, `/liuzhon4/hop/releases/download/`, redirect hosts limited to
  `github.com` / `*.githubusercontent.com`). Panel reading, classification and
  navigation use only public Accessibility and CoreGraphics APIs.
- Update installation fails closed: SHA-256 digest, Ed25519 signature (when
  `HopUpdatePublicKey` is configured), archive path safety, bundle
  identifier/version/architecture, symlink containment and `codesign --verify
  --deep --strict` must all pass before a helper is launched. Staging and
  backup live on the same volume as the installed app; the old app is moved to
  a backup first, a failed move restores it, and the helper never escalates
  privileges or waits on the app for more than 30 seconds.
- The launch presentation is decided once: `LaunchPresentationPolicy` gives the
  permissions guide priority on first run / version change when unauthorized,
  otherwise shows a one-session update-success banner seeded from
  `lastUpdatedToVersion` (cleared from disk immediately at launch).

## Environment variables

| Variable | Used by | Purpose |
|---|---|---|
| `PANEL_HELPER_SETTINGS_DIR` | App | Override settings directory (default `~/Library/Application Support/com.liuzhon4.hop/`). |
| `PANEL_HELPER_LOG_FILE` | App | Override log file (default `~/Library/Logs/PanelHelper/panel-helper.log`). |
| `PANEL_HELPER_STATE_FILE` | App | Write a JSON debug state snapshot for tests/diagnostics. |
| `PANEL_HELPER_SHARED_FOLDER_FILE` | Core (legacy) | Override shared-folder bridge file. |
| `PANEL_HELPER_FOLDER` | Tests | Override folder path in unit tests. |
| `PANEL_HELPER_SIGN_IDENTITY` | `PanelHelper/scripts/build.sh` | Codesign identity (default ad-hoc `-`; self-signed release uses `Hop Release Signing`). |
| `PANEL_HELPER_RELEASE_SIGN` | `PanelHelper/scripts/build.sh` | Set to `1` to enforce the release-signing gate (non-ad-hoc identity, DR with `certificate leaf`, non-empty `HopUpdatePublicKey`). |
| `PANEL_HELPER_NOTARY_PROFILE` | `PanelHelper/scripts/build.sh` | `notarytool` keychain profile for notarization (Developer ID builds). |
| `PANEL_HELPER_ENTITLEMENTS` | `PanelHelper/scripts/build.sh` | Entitlements file for hardened runtime signing. |
| `HOP_OPEN_CMD` | install helper script (tests) | Override the `open` command used after replacement (e.g. `/usr/bin/true` in E2E tests). |
| `HOP_WAIT_TICKS` | install helper script (tests) | Override the wait loop limit (default 300 ticks ≈ 30 s). |
| `PANEL_HELPER_INTEGRATION_OUT` | E2E script | Override integration report output directory. |

## Testing layers

1. **Core unit tests** (fast, no UI):
   - `swift run --package-path PanelHelper PanelHelperCoreTests` — 45 tests.
   - `./PanelHelper/scripts/run-update-e2e.sh` — update verification/install
     end-to-end script (temporary fixtures; checks signature/digest failures and
     atomic swap/rollback).
   - `swift build --package-path PanelProbe --product axprobe` then
     `swift run --package-path PanelProbe PanelProbeCoreTests` — 159 tests
     (the CLI-related tests look for `axprobe` next to the test executable).
2. **Read-only probe scripts** (`PanelProbe/scripts/run-detection.sh`,
   `run-readonly-integration.sh`) — inspect real panels without sending input.
3. **End-to-end integration scripts** (`PanelHelper/scripts/run-*.py`) — launch
   `轻跳.app`, drive TextEdit / Chrome / Safari / Claude and verify the complete
   confirm flow. They require Accessibility permission and write reports under
   `logs/panel-probe/` (git-ignored).
