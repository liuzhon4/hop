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
| `AppDelegate.swift` | Owns the 250 ms poll loop. Reloads settings on change, resolves the Finder folder, polls the panel detector, updates the floating prompt and status item, handles confirm/decline. |
| `FloatingPanelController.swift` | Renders the non-activating floating prompt (`.nonactivatingPanel`, borderless, floating level, joins all Spaces, full-screen auxiliary). Shows the target path and **是 / 否** buttons. |
| `StatusItemController.swift` | Menu bar item with two entries: Accessibility permission status / request and Quit. |
| `PanelDetector` | Reads the frontmost app's Accessibility snapshot, classifies it as a native open panel and produces a `PanelObservation` (generation token, bundle ID, PID, app name, window number, frame, directory evidence). Never mutates UI. |
| `FolderSourceResolver` | Resolves Finder's last active window or tab directory via Accessibility (`AXFocusedWindow` / Finder windows / tabs), picking the deepest existing directory. |
| `ConfirmPrompt` | Pure function that maps observation + folder + permission + navigation state to prompt content and status text. |
| `NavigationCoordinator` | Guards one navigation at a time, maps outcomes to user-facing messages, and enforces per-token single use. |
| `SettingsStore` / `StateSnapshotWriter` / `DiagnosticLogger` | Persist settings, optional debug state snapshot, and redacted diagnostic logs. |

Core modules retained from earlier iterations but **not wired into the simplified
UI** (kept for the safety core and tests): `AutoLocate`, `AttemptedTokenStore`,
`LoginItem`, `SharedFolderBridge` / `FolderSourceKind.manual` / `.shared`.

## PanelProbe (core library + probes)

`PanelProbeCore` contains the panel structure analysis and the constrained
navigation engine:

- **Reading**: bounded Accessibility traversal shared across windows
  (`AXReadClient`, `LiveAX`, `AXReadModels`, `AXReading`), identity comparison
  via `CFEqual`, uniqueness / ambiguity rejection.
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
   - `FolderSourceResolver` resolves Finder's last active window/tab folder.
   - `PanelDetector` polls the frontmost app (excluding Hop itself), produces a
     `PanelObservation` with a generation token derived from the panel identity.
2. `ConfirmPromptBuilder` computes the floating prompt from the observation,
   folder result, Accessibility trust, navigation state, and per-token state
   (consumed / resolved / dismissed / last failure).
3. `FloatingPanelController` shows **“是否跳转到最近访问的路径？”** with the path.
   - **否**: the target path is recorded as dismissed for this token and the
     prompt hides; if the path changes, the prompt asks again.
   - **是**: `NavigationCoordinator` → `LiveExternalNavigationExecutor` builds a
     one-shot `ExperimentManifest` with a live authorizer and runs
     `PanelHostExperimentController` / `ExternalNavigationSession`:
     1. prepare the safety store and take the cross-process lock;
     2. verify the panel identity, consistent directory evidence, and that no
        row is selected;
     3. send `⌘⇧G`, wait for the Go-to sheet and path field, write the target
        path through Accessibility, focus the field;
     4. post `Return` down/up under the lease, verify the panel directory now
        matches the target, and record the token as consumed.
4. The prompt refreshes with the outcome message (success or a fail-closed
   reason such as “已在该目录” / “目录为空，暂不支持跳转” / “定位未执行”).

## Safety invariants

- Fail-closed on any ambiguity: multiple panels, truncated snapshots, unmatched
  windows, missing directory evidence, selected rows, or non-standard structure.
- Never selects files, never clicks Open/Upload, never changes the frontmost
  app, never retries a consumed token.
- Key events (`⌘⇧G`, `Return`) are posted only after explicit user confirmation
  and an authorized manifest; the `ReturnLease` bounds the time between
  verification and Return.
- No network code and no telemetry; only public Accessibility and CoreGraphics
  APIs are used.

## Environment variables

| Variable | Used by | Purpose |
|---|---|---|
| `PANEL_HELPER_SETTINGS_DIR` | App | Override settings directory (default `~/Library/Application Support/com.liuzhon4.hop/`). |
| `PANEL_HELPER_LOG_FILE` | App | Override log file (default `~/Library/Logs/PanelHelper/panel-helper.log`). |
| `PANEL_HELPER_STATE_FILE` | App | Write a JSON debug state snapshot for tests/diagnostics. |
| `PANEL_HELPER_SHARED_FOLDER_FILE` | Core (legacy) | Override shared-folder bridge file. |
| `PANEL_HELPER_FOLDER` | Tests | Override folder path in unit tests. |
| `PANEL_HELPER_SIGN_IDENTITY` | `PanelHelper/scripts/build.sh` | Codesign identity (default ad-hoc `-`). |
| `PANEL_HELPER_NOTARY_PROFILE` | `PanelHelper/scripts/build.sh` | `notarytool` keychain profile for notarization. |
| `PANEL_HELPER_ENTITLEMENTS` | `PanelHelper/scripts/build.sh` | Entitlements file for hardened runtime signing. |
| `PANEL_HELPER_INTEGRATION_OUT` | E2E script | Override integration report output directory. |

## Testing layers

1. **Core unit tests** (fast, no UI):
   - `swift run --package-path PanelHelper PanelHelperCoreTests` — 28 tests.
   - `swift build --package-path PanelProbe --product axprobe` then
     `swift run --package-path PanelProbe PanelProbeCoreTests` — 159 tests
     (the CLI-related tests look for `axprobe` next to the test executable).
2. **Read-only probe scripts** (`PanelProbe/scripts/run-detection.sh`,
   `run-readonly-integration.sh`) — inspect real panels without sending input.
3. **End-to-end integration scripts** (`PanelHelper/scripts/run-*.py`) — launch
   `轻跳.app`, drive TextEdit / Chrome / Safari / Claude and verify the complete
   confirm flow. They require Accessibility permission and write reports under
   `logs/panel-probe/` (git-ignored).
