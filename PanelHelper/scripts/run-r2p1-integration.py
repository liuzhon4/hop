#!/usr/bin/env python3
"""R2-P1 integration: menu bar helper floating panel manual locate/copy on TextEdit, Chrome, Safari."""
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
HELPER_APP = HELPER_PKG / "build/轻跳.app"
PROBE = PROJECT / "PanelProbe/build/axprobe"
FIXTURE_HTML = PROJECT / "PanelProbe/fixtures/upload.html"
OUT_ROOT = PROJECT / "logs/panel-probe/r2p1-integration"

TOOLS = Path(tempfile.mkdtemp(prefix="r2p1-tools-"))
CLICK = TOOLS / "click"
CONTROL = TOOLS / "control"
AX_STATE = TOOLS / "ax-state"

LIVE_PIDS = set()
PROFILES = set()
PREV_FRONT = None


def run(cmd, timeout=30):
    return subprocess.run([str(part) for part in cmd], capture_output=True, text=True, timeout=timeout)


def control(*args, timeout=10):
    return run([CONTROL, *args], timeout=timeout)


def frontmost():
    r = control("frontmost")
    try:
        return int(r.stdout.strip())
    except ValueError:
        return -1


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


def cleanup():
    for pid in list(LIVE_PIDS):
        kill_pid(pid)
    for profile in list(PROFILES):
        shutil.rmtree(profile, ignore_errors=True)
    if PREV_FRONT is not None and PREV_FRONT > 0:
        try:
            control("activate", str(PREV_FRONT))
        except Exception:
            pass


def compile_tools():
    r = run(["swiftc", "-O", str(HELPER_PKG / "scripts/click.swift"), "-o", str(CLICK)], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"click compile failed: {r.stderr}")
    r = run(["swiftc", "-O", str(HELPER_PKG / "scripts/panel-control.swift"), "-o", str(CONTROL)], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"control compile failed: {r.stderr}")
    r = run(["swiftc", "-O", str(TOOLS_SRC / "ax-state.swift"), "-o", str(AX_STATE)], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"ax-state compile failed: {r.stderr}")


def read_json(path):
    return json.loads(Path(path).read_text())


def write_json(path, data):
    Path(path).write_text(json.dumps(data, indent=2, sort_keys=True))


def canonical(path):
    if path is None:
        return None
    return os.path.realpath(os.fspath(path))


def external_inspect(pid, target_hint, output):
    r = run([PROBE, "external-inspect", "--pid", str(pid), "--target-path", str(target_hint), "--output", str(output)], timeout=20)
    try:
        report = read_json(output)
    except Exception:
        report = {"error": f"inspect unreadable rc={r.returncode}"}
    return r.returncode, report


def ax_state(pid, output):
    run([AX_STATE, str(pid), str(output)], timeout=15)
    return read_json(output) if Path(output).exists() else None


def key(pid, keycode, flags_hex, hold_ms=300):
    return control("key", str(pid), str(keycode), flags_hex, str(hold_ms))


def launch_textedit(target_hint, run_dir):
    subprocess.run(["open", "-n", "/System/Applications/TextEdit.app"], check=True)
    pid = None
    deadline = time.time() + 8
    while time.time() < deadline:
        r = run(["pgrep", "-n", "-x", "TextEdit"])
        if r.returncode == 0 and r.stdout.strip():
            pid = int(r.stdout.strip())
            break
        time.sleep(0.1)
    if pid is None:
        raise RuntimeError("TextEdit did not launch")
    LIVE_PIDS.add(pid)
    time.sleep(1.1)
    control("activate", str(pid))
    time.sleep(0.4)
    probe = run_dir / "initial-evidence.json"
    rc, report = external_inspect(pid, target_hint, probe)
    if rc != 0 or report.get("error"):
        key(pid, 31, "100000", 300)
        time.sleep(1.0)
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            break
        time.sleep(0.2)
    else:
        raise RuntimeError(f"TextEdit panel not ready: {report}")
    control("activate", str(pid))
    return pid, report


def launch_chrome(target_hint, run_dir):
    profile = tempfile.mkdtemp(prefix="r2p1-chrome-")
    PROFILES.add(profile)
    subprocess.run([
        "open", "-n", "-a", "Google Chrome", "--args",
        f"--user-data-dir={profile}",
        "--no-first-run", "--no-default-browser-check", "--disable-background-networking",
        "--new-window", f"file://{FIXTURE_HTML}",
    ], check=True)
    pid = None
    deadline = time.time() + 15
    while time.time() < deadline:
        r = run(["ps", "ax", "-o", "pid=,command="])
        for line in r.stdout.splitlines():
            if f"--user-data-dir={profile}" in line and "/Contents/MacOS/Google Chrome " in line and "Helpers" not in line:
                pid = int(line.strip().split()[0])
                break
        if pid is not None:
            break
        time.sleep(0.15)
    if pid is None:
        raise RuntimeError("isolated Chrome did not launch")
    LIVE_PIDS.add(pid)
    time.sleep(2.5)
    control("activate", str(pid))
    time.sleep(0.6)
    key(pid, 49, 0, 300)
    time.sleep(1.2)
    probe = run_dir / "initial-evidence.json"
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            control("activate", str(pid))
            return pid, report
        time.sleep(0.2)
    raise RuntimeError("Chrome panel not ready")


def launch_safari(target_hint, run_dir):
    if run(["pgrep", "-x", "Safari"]).stdout.strip():
        raise RuntimeError("Safari already running")
    subprocess.run(["open", "-n", "-a", "Safari", f"file://{FIXTURE_HTML}"], check=True)
    pid = None
    deadline = time.time() + 10
    while time.time() < deadline:
        r = run(["pgrep", "-n", "-x", "Safari"])
        if r.returncode == 0 and r.stdout.strip():
            pid = int(r.stdout.strip())
            break
        time.sleep(0.1)
    if pid is None:
        raise RuntimeError("Safari did not launch")
    LIVE_PIDS.add(pid)
    time.sleep(2.5)
    control("activate", str(pid))
    time.sleep(0.5)
    probe = run_dir / "initial-evidence.json"
    report = {}
    for _ in range(8):
        control("press-title", str(pid), "no file selected")
        time.sleep(0.8)
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            control("activate", str(pid))
            return pid, report
        time.sleep(0.4)
    raise RuntimeError(f"Safari panel not ready: {report}")


def reopen_panel(app, pid, target_hint, run_dir):
    control("activate", str(pid))
    time.sleep(0.2)
    probe = run_dir / "reopen-evidence.json"
    if app == "textedit":
        key(pid, 31, "100000", 300)
        time.sleep(1.0)
    elif app == "chrome":
        key(pid, 49, 0, 300)
        time.sleep(1.0)
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            return report
        key(pid, 15, "100000", 300)
        time.sleep(0.9)
        key(pid, 49, 0, 300)
        time.sleep(1.2)
    else:
        for _ in range(8):
            control("press-title", str(pid), "no file selected")
            time.sleep(0.8)
            rc, report = external_inspect(pid, target_hint, probe)
            if rc == 0 and not report.get("error"):
                return report
            time.sleep(0.4)
        raise RuntimeError("Safari panel did not reopen")
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            return report
        time.sleep(0.2)
    raise RuntimeError(f"{app} panel did not reopen")


def write_settings(settings_dir, folder):
    settings_dir.mkdir(parents=True, exist_ok=True)
    write_json(settings_dir / "settings.json", {"currentFolderPath": str(folder), "logDetailedPaths": False})


def launch_helper(run_dir, folder):
    settings_dir = run_dir / "helper-settings"
    state_file = run_dir / "helper-state.json"
    log_file = run_dir / "helper.log"
    write_settings(settings_dir, folder)
    env = os.environ.copy()
    env["PANEL_HELPER_SETTINGS_DIR"] = str(settings_dir)
    env["PANEL_HELPER_STATE_FILE"] = str(state_file)
    env["PANEL_HELPER_LOG_FILE"] = str(log_file)
    env.pop("PANEL_HELPER_FOLDER", None)
    proc = subprocess.Popen(
        [str(HELPER_BIN)], env=env,
        stdout=open(run_dir / "helper.out", "w"), stderr=open(run_dir / "helper.err", "w"),
    )
    LIVE_PIDS.add(proc.pid)
    deadline = time.time() + 6
    while time.time() < deadline:
        if state_file.exists():
            try:
                state = read_json(state_file)
                if state.get("helperPID") == proc.pid:
                    return proc, state_file, log_file, settings_dir, state
            except Exception:
                pass
        time.sleep(0.05)
    raise RuntimeError("helper state file did not appear")


def read_state(state_file):
    return read_json(state_file)


def wait_state(state_file, predicate, timeout=8.0, interval=0.05):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        try:
            last = read_state(state_file)
            if predicate(last):
                return last
        except Exception:
            pass
        time.sleep(interval)
    return last


def check_all(checks, label):
    failed = [k for k, v in checks.items() if not bool(v)]
    print(f"  {label}: {'PASS' if not failed else 'FAIL ' + str(failed)}", flush=True)
    return not failed


def choose_target(pool, initial_report):
    current = canonical((initial_report.get("directory") or {}).get("directoryPath"))
    for target in pool:
        if canonical(target) != current:
            return target
    raise RuntimeError(f"no target different from current {current}")


def click_rect_center(rect):
    x = rect[0] + rect[2] / 2.0
    y = rect[1] + rect[3] / 2.0
    run([CLICK, str(x), str(y)], timeout=10)
    return x, y


def run_app(app, bundle, pool, launch_fn):
    app_dir = OUT_ROOT / app
    app_dir.mkdir(parents=True)
    pid = None
    helper_proc = None
    summary = {"app": app, "bundle": bundle, "stages": {}}
    try:
        pid, initial = launch_fn(pool[0], app_dir)
        summary["pid"] = pid
        target = choose_target(pool, initial)
        summary["target"] = str(target)
        helper_proc, state_file, log_file, settings_dir, initial_state = launch_helper(app_dir, target)
        helper_proc_pid = helper_proc.pid
        summary["helperPid"] = helper_proc_pid
        print(f"=== {app}: pid={pid} helper={helper_proc_pid} target={target} ===", flush=True)

        state = wait_state(
            state_file,
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and s.get("floatingVisible") is True
                and s.get("statusText") == "可定位"
                and s.get("canLocate") is True,
            timeout=8.0,
        )
        state = state or {}
        panel_frame = ((state or {}).get("detectedPanel") or {}).get("panelFrameTopLeft") or [0, 0, 0, 0]
        floating_frame = (state or {}).get("floatingFrameTopLeft") or [0, 0, 0, 0]
        below = abs(floating_frame[1] - (panel_frame[1] + panel_frame[3] + 8)) <= 1.5
        above = abs((floating_frame[1] + floating_frame[3]) - (panel_frame[1] - 8)) <= 1.5
        no_overlap = floating_frame[1] >= panel_frame[1] + panel_frame[3] - 0.5 or floating_frame[1] + floating_frame[3] <= panel_frame[1] + 0.5
        detect_checks = {
            "state_detected": state is not None and (state.get("detectedPanel") or {}).get("processIdentifier") == pid,
            "bundle_matches": (state.get("detectedPanel") or {}).get("bundleIdentifier") == bundle,
            "floating_visible": state.get("floatingVisible") is True,
            "status_ready": state.get("statusText") == "可定位" and state.get("canLocate") is True,
            "frontmost_app": state.get("frontmostPID") == pid and state.get("helperIsFrontmost") is False,
            "ax_trusted": state.get("axTrusted") is True,
            "floating_size": abs(floating_frame[2] - 380) <= 0.5 and abs(floating_frame[3] - 84) <= 0.5,
            "floating_attached": below or above,
            "floating_no_overlap": no_overlap,
            "button_frames_present": bool(state.get("locateButtonFrameTopLeft")) and bool(state.get("copyButtonFrameTopLeft")),
            "help_bundle_default_folder_ignored": state.get("folderPath") == str(target),
        }
        detect_ok = check_all(detect_checks, f"{app} detect/float")
        summary["stages"]["detect_float"] = {"passed": detect_ok, "checks": detect_checks,
                                             "panelFrame": panel_frame, "floatingFrame": floating_frame,
                                             "placement": "below" if below else ("above" if above else "clamped")}
        if not detect_ok:
            return False, summary

        old_window = (state.get("detectedPanel") or {}).get("windowNumber")
        old_token = (state.get("detectedPanel") or {}).get("token")

        # locate click
        click_rect_center(state["locateButtonFrameTopLeft"])
        time.sleep(0.15)
        during = read_state(state_file)
        locate_checks = {
            "locate_action_recorded": during.get("lastAction") == "locate",
            "frontmost_unchanged_immediately": during.get("frontmostPID") == pid and during.get("helperIsFrontmost") is False,
            "navigating_flag_seen": during.get("isNavigating") is True or during.get("lastOutcomeState") in ("succeeded", "aborted", "unverified"),
        }
        after = wait_state(
            state_file,
            lambda s: s.get("lastOutcomeState") == "succeeded"
                and s.get("isNavigating") is False
                and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(target),
            timeout=10.0,
        )
        _, inspect_after = external_inspect(pid, target, app_dir / "after-locate.json")
        raw_after = ax_state(pid, app_dir / "after-locate-state.json")
        log_text = log_file.read_text() if log_file.exists() else ""
        locate_checks.update({
            "outcome_succeeded": (after or {}).get("lastOutcomeState") == "succeeded",
            "reason_verified": "independent external AX directory verification matched" in str((after or {}).get("lastOutcomeReason")),
            "status_at_target": (after or {}).get("statusText") == "已在该目录",
            "frontmost_unchanged_after": (after or {}).get("frontmostPID") == pid and (after or {}).get("helperIsFrontmost") is False,
            "floating_still_visible": (after or {}).get("floatingVisible") is True,
            "inspect_directory_target": canonical((inspect_after.get("directory") or {}).get("directoryPath")) == canonical(target),
            "inspect_selected_empty": (inspect_after.get("directory") or {}).get("selectedRowCount") == 0,
            "raw_directory_target": isinstance(raw_after, dict) and canonical(raw_after.get("derivedDirectoryPath")) == canonical(target),
            "raw_no_selection": isinstance(raw_after, dict) and raw_after.get("selectedRowCount") == 0,
            "raw_open_disabled": isinstance(raw_after, dict) and raw_after.get("openButtonEnabled") is False,
            "raw_panel_open": isinstance(raw_after, dict) and raw_after.get("stablePanelCount") == 1 and raw_after.get("goToWindowPresent") is False,
            "raw_frontmost": isinstance(raw_after, dict) and raw_after.get("frontmostProcessIdentifier") == pid,
            "log_contains_locate": "locate_start" in log_text and "locate_result" in log_text,
            "log_path_redacted": str(target) not in log_text,
        })
        locate_ok = check_all(locate_checks, f"{app} locate")
        summary["stages"]["locate"] = {"passed": locate_ok, "checks": locate_checks}
        if not locate_ok:
            return False, summary

        # copy path click
        click_rect_center(after["copyButtonFrameTopLeft"])
        time.sleep(0.25)
        after_copy = read_state(state_file)
        paste = run(["pbpaste"]).stdout.strip()
        copy_checks = {
            "copy_action_recorded": after_copy.get("lastAction") == "copy",
            "frontmost_unchanged": after_copy.get("frontmostPID") == pid and after_copy.get("helperIsFrontmost") is False,
            "pasteboard_has_target": paste == str(target),
            "log_copied": "copy_path" in (log_file.read_text() if log_file.exists() else ""),
        }
        copy_ok = check_all(copy_checks, f"{app} copy")
        summary["stages"]["copy"] = {"passed": copy_ok, "checks": copy_checks}
        if not copy_ok:
            return False, summary

        # hide on close, show on reopen
        control("press-id", str(pid), "CancelButton")
        hidden = wait_state(state_file, lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=5.0)
        reopened = reopen_panel(app, pid, target, app_dir)
        shown = wait_state(
            state_file,
            lambda s: s.get("floatingVisible") is True
                and (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and (s.get("detectedPanel") or {}).get("windowNumber") != old_window,
            timeout=6.0,
        )
        new_window = ((shown or {}).get("detectedPanel") or {}).get("windowNumber")
        new_token = ((shown or {}).get("detectedPanel") or {}).get("token")
        hide_checks = {
            "hidden_after_cancel": (hidden or {}).get("floatingVisible") is False and (hidden or {}).get("detectedPanel") is None,
            "reopened_evidence_ok": not reopened.get("error"),
            "shown_again": (shown or {}).get("floatingVisible") is True,
            "new_window": isinstance(new_window, int) and new_window != old_window,
            "new_token": new_token != old_token,
            "frontmost_app": (shown or {}).get("frontmostPID") == pid and (shown or {}).get("helperIsFrontmost") is False,
        }
        hide_ok = check_all(hide_checks, f"{app} hide/show")
        summary["stages"]["hide_show"] = {"passed": hide_ok, "checks": hide_checks}
        if not hide_ok:
            return False, summary

        # Hot reload + empty folder unsupported state (only once for textedit)
        if app == "textedit":
            empty_dir = Path(tempfile.mkdtemp(prefix="r2p1-empty-"))
            try:
                write_settings(settings_dir, empty_dir)
                empty_state = wait_state(
                    state_file,
                    lambda s: canonical(s.get("folderPath")) == canonical(empty_dir)
                        and s.get("statusText") == "目录为空，暂不支持自动定位",
                    timeout=4.0,
                )
                empty_checks = {
                    "settings_reloaded": canonical((empty_state or {}).get("folderPath")) == canonical(empty_dir),
                    "empty_status": (empty_state or {}).get("statusText") == "目录为空，暂不支持自动定位",
                    "empty_cannot_locate": (empty_state or {}).get("canLocate") is False,
                    "empty_can_copy": (empty_state or {}).get("floatingVisible") is True and bool((empty_state or {}).get("copyButtonFrameTopLeft")),
                }
                empty_ok = check_all(empty_checks, f"{app} empty-folder UX + settings reload")
                summary["stages"]["empty_folder"] = {"passed": empty_ok, "checks": empty_checks}
                if not empty_ok:
                    return False, summary
            finally:
                shutil.rmtree(empty_dir, ignore_errors=True)

        return True, summary
    finally:
        if pid is not None:
            control("activate", str(pid))
            time.sleep(0.1)
            control("press-id", str(pid), "CloseButton")
            time.sleep(0.1)
            control("press-id", str(pid), "CancelButton")
            time.sleep(0.25)
            kill_pid(pid)
            LIVE_PIDS.discard(pid)
        if helper_proc is not None:
            kill_pid(helper_proc.pid)
            LIVE_PIDS.discard(helper_proc.pid)
        for profile in list(PROFILES):
            shutil.rmtree(profile, ignore_errors=True)
            PROFILES.discard(profile)
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def run_launchservices_precheck():
    """Launch helper.app via LaunchServices (separate TCC identity) to record its own permission state."""
    app_dir = OUT_ROOT / "launchservices"
    app_dir.mkdir(parents=True)
    settings_dir = app_dir / "settings"
    state_file = app_dir / "state.json"
    log_file = app_dir / "helper.log"
    folder = PROJECT / "PanelProbe/fixtures/navigation-target"
    write_settings(settings_dir, folder)
    r = run([
        "open", "-n", "-a", str(HELPER_APP),
        "--env", f"PANEL_HELPER_SETTINGS_DIR={settings_dir}",
        "--env", f"PANEL_HELPER_STATE_FILE={state_file}",
        "--env", f"PANEL_HELPER_LOG_FILE={log_file}",
    ], timeout=20)
    if r.returncode != 0:
        return {"passed": False, "openError": r.stderr}
    deadline = time.time() + 6
    state = None
    while time.time() < deadline:
        if state_file.exists():
            try:
                state = read_json(state_file)
                break
            except Exception:
                pass
        time.sleep(0.1)
    if state is None:
        return {"passed": False, "error": "no state file"}
    helper_pid = state.get("helperPID")
    checks = {
        "helper_launched": isinstance(helper_pid, int) and helper_pid > 0,
        "screen_capture_preflight_false": state.get("screenCapturePreflight") is False,
        "ax_trusted_false_without_grant": state.get("axTrusted") is False,
        "floating_hidden_without_permission": state.get("floatingVisible") is False,
        "panel_not_detected_without_permission": state.get("detectedPanel") is None,
    }
    if isinstance(helper_pid, int):
        kill_pid(helper_pid)
    passed = check_all(checks, "launchservices TCC precheck")
    return {"passed": passed, "checks": checks, "state": state}


def main():
    global PREV_FRONT
    if not HELPER_BIN.exists():
        print("missing 轻跳.app; run PanelHelper/scripts/build.sh", file=sys.stderr)
        return 2
    if OUT_ROOT.exists():
        print(f"output exists: {OUT_ROOT}", file=sys.stderr)
        return 2
    OUT_ROOT.mkdir(parents=True)
    compile_tools()
    PREV_FRONT = frontmost()
    print(f"R2-P1 integration tools compiled; prev_front={PREV_FRONT}", flush=True)

    pools = {
        "textedit": [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-textedit"],
        "chrome": [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-chrome"],
        "safari": [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-safari"],
    }
    results = {}
    all_passed = True
    for app, bundle, launch_fn in (
        ("textedit", "com.apple.TextEdit", launch_textedit),
        ("chrome", "com.google.Chrome", launch_chrome),
        ("safari", "com.apple.Safari", launch_safari),
    ):
        passed, summary = run_app(app, bundle, pools[app], launch_fn)
        results[app] = {"passed": passed, "stages": summary.get("stages", {}), "target": summary.get("target"), "pid": summary.get("pid"), "helperPid": summary.get("helperPid")}
        write_json(OUT_ROOT / f"{app}-summary.json", summary)
        print(f"=== {app}: {'PASS' if passed else 'FAIL'} ===", flush=True)
        all_passed = all_passed and passed
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))

    ls_result = run_launchservices_precheck()
    results["launchservices_precheck"] = ls_result
    all_passed = all_passed and ls_result.get("passed", False)
    write_json(OUT_ROOT / "summary.json", {"passed": all_passed, "apps": results})
    print(f"R2-P1 INTEGRATION passed={all_passed}", flush=True)
    return 0 if all_passed else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    finally:
        cleanup()
        shutil.rmtree(TOOLS, ignore_errors=True)
