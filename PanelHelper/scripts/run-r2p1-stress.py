#!/usr/bin/env python3
"""R2-P1 100-operation mixed stress: 25 cycles x (open panel, locate click, copy path, close panel) on TextEdit."""
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
HELPER_PKG = PROJECT / "PanelHelper"
TOOLS_SRC = HELPER_PKG / "scripts"
HELPER_BIN = HELPER_PKG / "build/轻跳.app/Contents/MacOS/PanelHelper"
PROBE = PROJECT / "PanelProbe/build/axprobe"
OUT_ROOT = PROJECT / "logs/panel-probe/r2p1-stress"
TARGETS = [
    PROJECT / "PanelProbe/fixtures/navigation-target",
    PROJECT / "PanelProbe/fixtures/d3-target-textedit",
]
CYCLES = 25

TOOLS = Path(tempfile.mkdtemp(prefix="r2p1-stress-tools-"))
CLICK = TOOLS / "click"
CONTROL = TOOLS / "control"
AX_STATE = TOOLS / "ax-state"

HELPER_PROC = None
TEXTEDIT_PID = None
PREV_FRONT = None


def run(cmd, timeout=30):
    return subprocess.run([str(part) for part in cmd], capture_output=True, text=True, timeout=timeout)


def control(*args, timeout=10):
    return run([CONTROL, *args], timeout=timeout)


def kill_pid(pid, timeout=2.0):
    if pid is None:
        return
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return
        time.sleep(0.05)
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def read_json(path):
    return json.loads(Path(path).read_text())


def write_json(path, data):
    Path(path).write_text(json.dumps(data, indent=2, sort_keys=True))


def canonical(path):
    if path is None:
        return None
    return os.path.realpath(os.fspath(path))


def compile_tools():
    for source, output in (
        (HELPER_PKG / "scripts/click.swift", CLICK),
        (HELPER_PKG / "scripts/panel-control.swift", CONTROL),
        (TOOLS_SRC / "ax-state.swift", AX_STATE),
    ):
        r = run(["swiftc", "-O", str(source), "-o", str(output)], timeout=60)
        if r.returncode != 0:
            raise RuntimeError(f"compile failed {source}: {r.stderr}")


def external_inspect(pid, output):
    r = run([PROBE, "external-inspect", "--pid", str(pid), "--target-path", str(TARGETS[0]), "--output", str(output)], timeout=20)
    try:
        report = read_json(output)
    except Exception:
        report = {"error": "inspect failed"}
    return r.returncode, report


def ax_state(pid, output):
    run([AX_STATE, str(pid), str(output)], timeout=15)
    return read_json(output) if Path(output).exists() else None


def wait_state(state_file, predicate, timeout=8.0):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        try:
            last = read_json(state_file)
            if predicate(last):
                return last
        except Exception:
            pass
        time.sleep(0.04)
    return last


def write_settings(settings_dir, folder):
    write_json(settings_dir / "settings.json", {"currentFolderPath": str(folder), "logDetailedPaths": False})


def click_rect_center(rect):
    run([CLICK, str(rect[0] + rect[2] / 2), str(rect[1] + rect[3] / 2)], timeout=10)


def main():
    global HELPER_PROC, TEXTEDIT_PID, PREV_FRONT
    if not HELPER_BIN.exists():
        print("missing 轻跳.app", file=sys.stderr)
        return 2
    if OUT_ROOT.exists():
        print("output exists", file=sys.stderr)
        return 2
    OUT_ROOT.mkdir(parents=True)
    compile_tools()
    PREV_FRONT = run([CONTROL, "frontmost"]).stdout.strip()
    settings_dir = OUT_ROOT / "helper-settings"
    settings_dir.mkdir()
    write_settings(settings_dir, TARGETS[0])
    state_file = OUT_ROOT / "helper-state.json"
    log_file = OUT_ROOT / "helper.log"
    env = os.environ.copy()
    env["PANEL_HELPER_SETTINGS_DIR"] = str(settings_dir)
    env["PANEL_HELPER_STATE_FILE"] = str(state_file)
    env["PANEL_HELPER_LOG_FILE"] = str(log_file)
    env.pop("PANEL_HELPER_FOLDER", None)
    HELPER_PROC = subprocess.Popen(
        [str(HELPER_BIN)], env=env,
        stdout=open(OUT_ROOT / "helper.out", "w"), stderr=open(OUT_ROOT / "helper.err", "w"),
    )
    deadline = time.time() + 6
    while time.time() < deadline:
        if state_file.exists():
            try:
                if read_json(state_file).get("helperPID") == HELPER_PROC.pid:
                    break
            except Exception:
                pass
        time.sleep(0.05)
    else:
        print("helper did not start", file=sys.stderr)
        return 1

    subprocess.run(["open", "-n", "/System/Applications/TextEdit.app"], check=True)
    deadline = time.time() + 8
    while time.time() < deadline:
        r = run(["pgrep", "-n", "-x", "TextEdit"])
        if r.returncode == 0 and r.stdout.strip():
            TEXTEDIT_PID = int(r.stdout.strip())
            break
        time.sleep(0.1)
    if TEXTEDIT_PID is None:
        print("TextEdit did not launch", file=sys.stderr)
        return 1
    time.sleep(1.1)
    control("activate", str(TEXTEDIT_PID))
    time.sleep(0.4)
    # Ensure panel is closed before starting cycles.
    control("press-id", str(TEXTEDIT_PID), "CloseButton")
    time.sleep(0.1)
    control("press-id", str(TEXTEDIT_PID), "CancelButton")
    wait_state(state_file, lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=3.0)

    operations = 0
    seen_windows = set()
    seen_tokens = set()
    cycles = []
    all_passed = True
    for cycle in range(1, CYCLES + 1):
        started = time.time()
        cycle_dir = OUT_ROOT / f"cycle-{cycle:02d}"
        cycle_dir.mkdir()
        # Operation 1: open panel via Cmd+O
        control("activate", str(TEXTEDIT_PID))
        time.sleep(0.1)
        control("key", str(TEXTEDIT_PID), "31", "100000", "300")
        operations += 1
        time.sleep(0.7)
        state = wait_state(
            state_file,
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == TEXTEDIT_PID
                and s.get("floatingVisible") is True,
            timeout=5.0,
        )
        if not state or not state.get("detectedPanel"):
            print(f"FAIL cycle {cycle}: panel not detected", flush=True)
            all_passed = False
            break
        current = (state.get("detectedPanel") or {}).get("directoryPath")
        window = (state.get("detectedPanel") or {}).get("windowNumber")
        token = (state.get("detectedPanel") or {}).get("token")
        seen_windows.add(window)
        seen_tokens.add(token.get("panelNonce") if isinstance(token, dict) else str(token))
        target = next((t for t in TARGETS if canonical(t) != canonical(current)), TARGETS[0])
        # Switch folder via settings hot reload.
        write_settings(settings_dir, target)
        state = wait_state(
            state_file,
            lambda s: canonical(s.get("folderPath")) == canonical(target) and s.get("canLocate") is True,
            timeout=4.0,
        )
        if not state or not state.get("canLocate") or not state.get("locateButtonFrameTopLeft"):
            print(f"FAIL cycle {cycle}: folder not ready (current={current} target={target})", flush=True)
            all_passed = False
            break

        # Operation 2: click locate
        click_rect_center(state["locateButtonFrameTopLeft"])
        operations += 1
        state = wait_state(
            state_file,
            lambda s: s.get("lastOutcomeState") == "succeeded"
                and s.get("isNavigating") is False
                and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(target),
            timeout=8.0,
        )
        locate_ok = bool(state) and state.get("lastOutcomeState") == "succeeded"

        # Operation 3: click copy
        copy_ok = False
        if locate_ok and state.get("copyButtonFrameTopLeft"):
            click_rect_center(state["copyButtonFrameTopLeft"])
            operations += 1
            time.sleep(0.15)
            state_copy = read_json(state_file)
            copy_ok = state_copy.get("lastAction") == "copy" and run(["pbpaste"]).stdout.strip() == str(target)

        # Verify panel + raw ax state + frontmost
        _, inspect_report = external_inspect(TEXTEDIT_PID, cycle_dir / "inspect.json")
        raw = ax_state(TEXTEDIT_PID, cycle_dir / "state.json")
        time.sleep(0.1)
        state = read_json(state_file)
        cycle_checks = {
            "locate_succeeded": locate_ok,
            "copy_ok": copy_ok,
            "directory_target": canonical((inspect_report.get("directory") or {}).get("directoryPath")) == canonical(target),
            "selected_zero": (inspect_report.get("directory") or {}).get("selectedRowCount") == 0
                and isinstance(raw, dict) and raw.get("selectedRowCount") == 0,
            "open_disabled": isinstance(raw, dict) and raw.get("openButtonEnabled") is False,
            "panel_open": isinstance(raw, dict) and raw.get("stablePanelCount") == 1 and raw.get("goToWindowPresent") is False,
            "raw_frontmost": isinstance(raw, dict) and raw.get("frontmostProcessIdentifier") == TEXTEDIT_PID,
            "helper_frontmost_false": state.get("frontmostPID") == TEXTEDIT_PID and state.get("helperIsFrontmost") is False,
            "helper_alive": HELPER_PROC.poll() is None,
        }
        passed = all(bool(v) for v in cycle_checks.values())
        duration = round(time.time() - started, 2)
        write_json(cycle_dir / "result.json", {
            "cycle": cycle, "target": str(target), "currentBefore": current, "windowNumber": window,
            "passed": passed, "checks": cycle_checks, "durationSeconds": duration,
        })
        cycles.append({"cycle": cycle, "passed": passed, "durationSeconds": duration, "window": window,
                       "target": target.name, "failed": [k for k, v in cycle_checks.items() if not v]})
        if not passed:
            print(f"FAIL cycle {cycle}: {[k for k, v in cycle_checks.items() if not v]}", flush=True)
            all_passed = False
            break

        # Operation 4: close panel
        control("press-id", str(TEXTEDIT_PID), "CancelButton")
        operations += 1
        hidden = wait_state(state_file, lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4.0)
        if not hidden or hidden.get("floatingVisible") is not False:
            print(f"FAIL cycle {cycle}: floating panel did not hide", flush=True)
            all_passed = False
            break
        print(f"PASS cycle {cycle:02d} ops={operations} target={target.name} window={window} duration={duration}s", flush=True)

    summary = {
        "passed": all_passed and len(cycles) == CYCLES and operations == CYCLES * 4,
        "cycles": len(cycles),
        "operations": operations,
        "expectedOperations": CYCLES * 4,
        "uniqueWindows": len(seen_windows),
        "uniqueTokens": len(seen_tokens),
        "helperAliveAtEnd": HELPER_PROC.poll() is None,
        "cycleResults": cycles,
    }
    write_json(OUT_ROOT / "summary.json", summary)
    print(f"STRESS passed={summary['passed']} cycles={summary['cycles']} operations={summary['operations']} uniqueWindows={summary['uniqueWindows']} uniqueTokens={summary['uniqueTokens']}", flush=True)
    return 0 if summary["passed"] else 1


if __name__ == "__main__":
    try:
        rc = main()
    finally:
        if TEXTEDIT_PID is not None:
            control("activate", str(TEXTEDIT_PID))
            time.sleep(0.1)
            control("press-id", str(TEXTEDIT_PID), "CloseButton")
            time.sleep(0.1)
            control("press-id", str(TEXTEDIT_PID), "CancelButton")
            time.sleep(0.2)
            kill_pid(TEXTEDIT_PID)
        if HELPER_PROC is not None:
            kill_pid(HELPER_PROC.pid)
        if PREV_FRONT:
            try:
                control("activate", str(PREV_FRONT))
            except Exception:
                pass
        shutil.rmtree(TOOLS, ignore_errors=True)
    sys.exit(rc)
