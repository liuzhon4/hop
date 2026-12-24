# Security Policy

## Supported versions

Security fixes are applied to the latest released version.

## Reporting a vulnerability

Please **do not** open a public GitHub issue for security-sensitive reports.

Use GitHub's private vulnerability reporting:
**Security → Report a vulnerability** in this repository
(<https://github.com/liuzhon4/hop/security/advisories/new>).

Please include:

- a description of the issue and its impact;
- steps to reproduce, if available;
- the Hop version, macOS version/machine, and the app whose file panel was involved.

We will acknowledge the report and follow up as soon as reasonably possible.

## Security model at a glance

- Hop requests **Accessibility** permission only; it does not request Screen
  Recording, Input Monitoring, Full Disk Access, or Apple Events.
- No network access, no telemetry, no auto-update.
- Synthetic key events (`⌘⇧G`, `Return`) are posted only after the user clicks
  **是** on a panel that passed structural checks (unique `open-panel` identity,
  matching `CGWindow`, consistent directory evidence, no selected rows, native
  Cancel/Open button pair).
- Navigation is fail-closed: any ambiguity, truncated snapshot, missing evidence,
  consumed generation token, or non-standard panel aborts without sending events.
- A cross-process lock and a 0700 safety store under `~/.hop/safety-store` keep
  navigation state local to the user account.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [docs/PRIVACY.md](docs/PRIVACY.md)
for more detail.
