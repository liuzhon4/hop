# Privacy

Hop is a local-only utility. This page lists exactly what it reads, what it
writes, and what it never does.

## Permissions

Hop requests **Accessibility** permission only. On macOS 27.3 and later the
permission can be scoped to individual apps or granted as a global override.

| Permission | Requested | Why |
|---|---|---|
| Accessibility | Yes | Finder: read the current directory of each open Finder window (active tab only). Each app you allow: read the structure of its file panel and, after you click **是**, write the target path into the Go-to sheet and send `⌘⇧G` / `Return`. |
| Screen Recording | No | — |
| Input Monitoring | No | — |
| Full Disk Access | No | — |
| Apple Events / Automation | No | — |

The settings window only reads authorization status (`AXIsProcessTrusted`,
per-target checks, `CGPreflightPostEventAccess`); those checks never show a
system prompt. The only action that requests permission is the "打开系统设置"
button in the settings window or the equivalent menu-bar entry.

### macOS 27.3+: two authorization modes

macOS 27.3 folds Accessibility into **System & App Protection Override**. Hop
passes `kAXTrustedCheckOptionTargetBundleIdentifier` to
`AXIsProcessTrustedWithOptions`, so it never asks to control all applications
on its own. Two modes exist:

- **Choose Apps (per app)** — you pick Finder and the apps whose panels Hop
  should handle. Hop only checks and uses those target bundle IDs. New apps
  must be added manually, and per-app grants do not include global key-event
  posting, so jumping may not complete in this mode.
- **Override System Protections (global)** — grants control of the entire Mac
  and all apps. Its review page lists all data, photos, browsing history and
  input monitoring because that global grant covers everything. Hop does not
  use any of those scopes; choose it only if you want Hop to work in every app
  (including apps installed later).

Hop never asks for the global override itself; it only explains both modes and
reports which one is active. All trust checks (status item, settings window,
onboarding, navigation gate) query the specific target bundle IDs and the
global override flag separately.

When permission is not granted for a target app, Hop does not detect that
app's panels, does not show the floating prompt, and does not send any key
events.

## Update checks, in-app downloads and network

Hop contains no analytics, crash reporting, telemetry or accounts. Network
access happens only for update checks and for in-app updates you explicitly
start:

- **Metadata check** — `GET https://api.github.com/repos/liuzhon4/hop/releases/latest`
  - **When**: 5 seconds after launch when “启动时自动检查更新” is on and the last
    check was ≥ 24 hours ago (re-checked hourly afterwards); or when you click
    “立即检查” / “检查更新…”. With automatic checks off, no automatic request is
    made.
  - **Headers**: `Accept: application/vnd.github+json`, `User-Agent: Hop/<version>`,
    `X-GitHub-Api-Version: 2022-11-28`.
  - **Response handling**: compares the release tag with the current version and
    may show release notes. Automatic checks fetch metadata only; they never
    download or install anything.
- **In-app download and install** — only after you click “下载并安装更新” (or
  confirm the “发现新版本” alert):
  - Downloads the validated `Hop-<version>.zip` asset from
    `https://github.com/liuzhon4/hop/releases/download/...` and its
    `Hop-<version>.zip.sig` signature asset. Redirects are followed only to
    `github.com` or hosts ending in `.githubusercontent.com`; any other redirect
    is rejected.
  - Uses an ephemeral `URLSession` with no cookies and no cache; the same
    `User-Agent: Hop/<version>` is sent. No account, device identifier, usage
    data or query parameters are sent. GitHub, as the host, still sees your IP
    address as with any HTTPS request.
  - Verifies the SHA-256 digest from the release metadata, the Ed25519 signature
    against the `HopUpdatePublicKey` bundled in `Info.plist`, archive paths,
    bundle identifier/version/architecture, and the code signature of the new
    app before replacing anything. Automatic checks and manual checks never
    download or install updates by themselves.
- **Local replacement**: after verification, Hop writes an install script in a
  same-volume staging directory, launches it detached, and quits. The helper
  waits for Hop to exit, moves the old app to a backup, moves the new app into
  place, strips the quarantine attribute, reopens Hop, and removes the backup
  and staging directory; if the swap fails it restores the backup and cleans
  up. Everything happens locally with your user privileges; no elevation or
  helper daemon is installed.

## What is read

- **Frontmost application's Accessibility tree** — limited to locating a native
  `open-panel` window/sheet, its Cancel/Open button pair, file-row `AXURL`
  values, selected-row state, and the panel frame. Traversal is bounded by
  depth and node budgets and skips the file list container.
- **Window list** (CoreGraphics public API) — to match the AX panel frame
  against the frontmost app's `CGWindow`.
- **Finder's Accessibility windows** — to resolve the current directory of each
  open Finder window (focused first, de-duplicated, active tab only). Only the
  final directory path is used; file contents are never read and tabs are never
  switched.
- **Directory check** — whether the target folder exists and is non-empty
  (listing names only).

## What is written

| Location | Content |
|---|---|
| `~/Library/Application Support/com.liuzhon4.hop/settings.json` | `onboardingShown`, `logDetailedPaths`, `autoCheckUpdates`, `lastUpdateCheckAt`, `skippedUpdateVersion`, `notifiedUpdateVersion`, `lastLaunchedVersion`, `lastUpdatedToVersion` (detailed-path logging is off by default; `lastUpdatedToVersion` is cleared on the next launch after the success banner is seeded in memory). |
| System temporary directory (`…/TemporaryItems/HopUpdate-<UUID>/`) | Only during an in-app update: the downloaded `Hop-<version>.zip` and `.sig`, plus a same-volume `.hop-update-*` staging directory and script beside the installed app. Removed on cancel or failure; staging/backup are removed by the helper after a successful swap (the completed download in the system temp directory may remain until macOS cleans temporary files). |
| `~/Library/Logs/PanelHelper/panel-helper.log` | Local diagnostic events (panel detected, prompt shown/confirmed/declined, navigation result, update checks/install outcomes). Paths are redacted by default to `…/<last component>`. |
| `~/.hop/safety-store/` | Generation-token ledger and cross-process lock for navigation safety (directory mode `0700`). |
| `~/Library/Application Support/com.liuzhon4.hop/shared-folder.json` | Legacy shared-folder bridge, only if written by `scripts/publish-folder.py`; not used by the current UI. |
| `PANEL_HELPER_STATE_FILE` (only when the env var is set) | Debug/state snapshot for tests. |

No usage data or telemetry is uploaded anywhere.

## Key events

Hop sends synthetic key events only after you click **是** on a panel that
passed all structural checks:

1. `⌘⇧G` to open the Go-to-folder sheet in the panel;
2. the target path written into the sheet's path field via Accessibility;
3. `Return` to confirm the folder change.

Hop never selects files, never clicks “Open / Upload”, and never changes the
frontmost application.

## Logs and redaction

- Default log redaction: `/Users/you/Documents/Trip/photo.png` → `…/photo.png` (only the last component is kept).
- Detailed paths are written only if `logDetailedPaths` is enabled in settings.
- Logs stay on your Mac; delete `~/Library/Logs/PanelHelper/panel-helper.log`
  at any time.

## Uninstalling

1. Quit Hop from the menu bar.
2. Delete `/Applications/轻跳.app`.
3. Optionally remove:
   - `~/Library/Application Support/com.liuzhon4.hop/`
   - `~/Library/Logs/PanelHelper/`
   - `~/.hop/`
   - the Hop entry in System Settings → Privacy & Security → System & App Protection Override (macOS 27.3+) or Accessibility (earlier macOS).
