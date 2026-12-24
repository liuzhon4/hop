#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_ROOT="$(cd "$ROOT/.." && pwd)"
PROBE="$ROOT/build/axprobe"
PANEL_HOST="$ROOT/build/PanelHost.app/Contents/MacOS/PanelHost"
OUT_ROOT="$PROJECT_ROOT/logs/panel-probe"
mkdir -p "$OUT_ROOT"

mode="${1:-}"
case "$mode" in
  panelhost)
    form="${2:-window}"
    iterations="${3:-30}"
    if [[ "$form" != "sheet" && "$form" != "window" && "$form" != "none" ]]; then
      print -u2 "form must be sheet, window, or none"
      exit 2
    fi
    report_dir="$OUT_ROOT/panelhost-$form-runs"
    mkdir -p "$report_dir"
    current_pid=""
    trap 'if [[ -n "$current_pid" ]]; then kill "$current_pid" 2>/dev/null || true; fi' EXIT
    for index in {1..$iterations}; do
      status_file="$report_dir/status-$index.json"
      rm -f "$status_file"
      "$PANEL_HOST" --open-mode "$form" --status-file "$status_file" >/dev/null 2>&1 &
      current_pid=$!
      ready=0
      for attempt in {1..60}; do
        if [[ -f "$status_file" ]]; then
          ready=1
          break
        fi
        sleep 0.1
      done
      if [[ "$ready" != "1" ]]; then
        print -u2 "PanelHost did not write status for iteration $index"
        exit 1
      fi
      sleep 0.8
      "$PROBE" snapshot --pid "$current_pid" --output "$report_dir/sample-$index.json"
      kill "$current_pid" 2>/dev/null || true
      wait "$current_pid" 2>/dev/null || true
      current_pid=""
    done
    python3 -I - "$report_dir" "$form" "$iterations" <<'PY'
import json, pathlib, sys
folder, form, expected = pathlib.Path(sys.argv[1]), sys.argv[2], int(sys.argv[3])
samples = [json.loads(p.read_text())["samples"][0] for p in sorted(folder.glob("sample-*.json"))]
accepted = [s for s in samples if (s.get("evidence") or {}).get("canNavigate")]
errors = [s for s in samples if s.get("error")]
elapsed = [s["elapsedMilliseconds"] for s in samples]
expected_accepted = 0 if form == "none" else expected
summary = {
    "form": form,
    "iterations": len(samples),
    "accepted": len(accepted),
    "expectedAccepted": expected_accepted,
    "errors": len(errors),
    "passed": len(samples) == expected and len(accepted) == expected_accepted and not errors and not any((s.get("snapshot") or {}).get("isTruncated", False) for s in samples),
    "maxElapsedMilliseconds": max(elapsed, default=None),
    "maxClassifierVisitedNodes": max(((s.get("evidence") or {}).get("visitedNodeCount", 0) for s in samples), default=0),
    "maxSnapshotVisitedNodes": max(((s.get("snapshot") or {}).get("visitedNodeCount", 0) for s in samples), default=0),
    "anySnapshotTruncated": any((s.get("snapshot") or {}).get("isTruncated", False) for s in samples),
}
(folder / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
print(json.dumps(summary))
PY
    ;;
  existing)
    name="${2:-}"
    pid="${3:-}"
    iterations="${4:-30}"
    if [[ -z "$name" || -z "$pid" ]]; then
      print -u2 "usage: run-detection.sh existing <name> <pid> [iterations]"
      exit 2
    fi
    "$PROBE" detect --pid "$pid" --iterations "$iterations" --output "$OUT_ROOT/$name-detection.json"
    ;;
  *)
    print -u2 "usage: run-detection.sh panelhost <sheet|window|none> [iterations] | existing <name> <pid> [iterations]"
    exit 2
    ;;
esac
