# Privacy

Hop is a local-only utility. This page lists exactly what it reads, what it
writes, and what it never does.

## Permissions

Hop requests **Accessibility** permission only. On macOS 27.3 and later the
permission is scoped to individual apps.

| Permission | Requested | Why |
|---|---|---|
| Accessibility | Yes | Finder: read the current directory of each open Finder window (active tab only). Each app you allow: read the structure of its file panel and, after you click **是**, write the target path into the Go-to sheet and send `⌘⇧G` / `Return`. |
| Screen Recording | No | — |
| Input Monitoring | No | — |
| Full Disk Access | No | — |
| Apple Events / Automation | No | — |

### macOS 27.3+: per-app authorization

macOS 27.3 turns Accessibility into **System & App Protection Override**. Hop
passes `kAXTrustedCheckOptionTargetBundleIdentifier` to
`AXIsProcessTrustedWithOptions`, so it never asks to control all applications:

- The first-run prompt lists only Finder, the frontmost app and other regular
  running apps. In System Settings click **Choose Apps** and select just Finder
  and the apps whose panels you want Hop to handle.
- Do **not** click **Override System Protections**. That grants control of the
  entire Mac and all apps; its review page lists all data, photos, browsing
  history and input monitoring because that global grant covers everything.
  Hop does not use any of those scopes and never needs the override.
- All trust checks (status item, onboarding, navigation gate) query the
  specific target bundle IDs, not the global "trusted for all apps" flag.

When permission is not granted for a target app, Hop does not detect that
app's panels, does not show the floating prompt, and does not send any key
events.

## Network

Hop contains **no networking code**: no `URLSession`, no sockets, no network
framework usage, no analytics, no crash reporting, no telemetry, and no
auto-update.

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
| `~/Library/Application Support/com.liuzhon4.hop/settings.json` | `onboardingShown`, `logDetailedPaths` (detailed-path logging is off by default). |
| `~/Library/Logs/PanelHelper/panel-helper.log` | Local diagnostic events (panel detected, prompt shown/confirmed/declined, navigation result). Paths are redacted by default to `…/<last component>`. |
| `~/.hop/safety-store/` | Generation-token ledger and cross-process lock for navigation safety (directory mode `0700`). |
| `~/Library/Application Support/com.liuzhon4.hop/shared-folder.json` | Legacy shared-folder bridge, only if written by `scripts/publish-folder.py`; not used by the current UI. |
| `PANEL_HELPER_STATE_FILE` (only when the env var is set) | Debug/state snapshot for tests. |

Nothing is uploaded anywhere.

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
