#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROBE="$ROOT/build/axprobe"
manifest="${1:-}"
output="${2:-}"

if [[ -z "$manifest" || -z "$output" ]]; then
  print -u2 "usage: run-panelhost-experiment.sh <approved-manifest.json> <output.json>"
  exit 2
fi
if [[ ! -f "$manifest" ]]; then
  print -u2 "manifest does not exist: $manifest"
  exit 2
fi

# This wrapper never creates or approves a manifest. Fixture creation and
# experiment approval are separate, explicitly authorized later stages.
exec "$PROBE" panelhost-experiment --manifest "$manifest" --output "$output"
