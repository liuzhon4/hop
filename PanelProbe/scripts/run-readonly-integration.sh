#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_ROOT="$(cd "$ROOT/.." && pwd)"
PROBE="$ROOT/build/axprobe"
PANEL_HOST="$ROOT/build/PanelHost.app/Contents/MacOS/PanelHost"
TARGET="$ROOT/fixtures/navigation-target"
OUT_ROOT="$PROJECT_ROOT/logs/panel-probe"
mkdir -p "$OUT_ROOT"

current_pid=""
trap 'if [[ -n "$current_pid" ]]; then kill "$current_pid" 2>/dev/null || true; fi' EXIT

for form in window sheet; do
  run_dir="$(mktemp -d "$OUT_ROOT/d2a-$form-XXXXXX")"
  status_file="$run_dir/status.json"
  report="$OUT_ROOT/d2a-$form-result.json"
  "$PANEL_HOST" --open-mode "$form" --status-file "$status_file" --initial-directory "$TARGET" >/dev/null 2>&1 &
  current_pid=$!
  ready=0
  for attempt in {1..80}; do
    if [[ -f "$status_file" ]] && python3 -I -c 'import json,sys; s=json.load(open(sys.argv[1])); assert s["state"]=="open" and s["processIdentifier"]==int(sys.argv[2]) and s["panelNonce"]' "$status_file" "$current_pid" 2>/dev/null; then
      ready=1
      break
    fi
    sleep 0.1
  done
  if [[ "$ready" != "1" ]]; then
    print -u2 "PanelHost $form did not produce bound status"
    exit 1
  fi
  "$PROBE" inspect-panel --pid "$current_pid" --status-file "$status_file" --target-path "$TARGET" --output "$report"
  report_second="$OUT_ROOT/d2a-$form-result-2.json"
  sleep 0.2
  "$PROBE" inspect-panel --pid "$current_pid" --status-file "$status_file" --target-path "$TARGET" --output "$report_second"
  kill "$current_pid" 2>/dev/null || true
  wait "$current_pid" 2>/dev/null || true
  current_pid=""
  python3 -I -c 'import json,sys,time; r=json.load(open(sys.argv[1])); r2=json.load(open(sys.argv[2])); expected=sys.argv[3]; assert r.get("error") is None and r2.get("error") is None; assert r["status"]["panelNonce"]==r["axPanelNonce"]==r2["axPanelNonce"]; assert r["status"]["processIdentifier"]==r["processIdentifier"]==r2["processIdentifier"]; assert r["hasUniqueOpenPanel"] and not r["isTruncated"] and r["hasStableGenerationToken"]; assert r["targetExists"] and r["targetIsDirectory"]; assert r["identityComparison"]=="CFEqual"; assert expected in r["axRoles"], r["axRoles"]; assert all(v==0 for v in r["mutationCounts"].values()); assert r2["status"]["writeSequence"]>r["status"]["writeSequence"]; assert r2["status"]["updatedAtUptime"]>=r["status"]["updatedAtUptime"]; assert 0<=time.monotonic()-r2["status"]["updatedAtUptime"]<=0.5; print("PASS", sys.argv[4], r["axRoles"], r2["status"]["writeSequence"]-r["status"]["writeSequence"])' "$report" "$report_second" "$([[ "$form" == "window" ]] && print AXWindow || print AXSheet)" "$form"
done
