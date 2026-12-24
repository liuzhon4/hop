#!/usr/bin/env python3
"""R2-P2 integration: auto mode, per-app opt-in/disable, stats, product interruptions, edge paths, auto on Chrome/Safari."""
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
FIXTURE_HTML = PROJECT / "PanelProbe/fixtures/upload.html"
OUT_ROOT = PROJECT / "logs/panel-probe/r2p2-integration"

TOOLS = Path(tempfile.mkdtemp(prefix="r2p2-tools-"))
CLICK = TOOLS / "click"
CONTROL = TOOLS / "control"
AX_STATE = TOOLS / "ax-state"
INTERRUPT = TOOLS / "interrupt"
TARGET_APP = TOOLS / "InterruptTarget.app"

LIVE_PIDS = set()
PROCS = set()
PROFILES = set()
PREV_FRONT = None
TE = "com.apple.TextEdit"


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
    while pid in STOPPED_PIDS:
        try:
            os.kill(pid, signal.SIGCONT)
        except ProcessLookupError:
            pass
        STOPPED_PIDS.discard(pid)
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


STOPPED_PIDS = set()


def cleanup():
    for proc in list(PROCS):
        try:
            proc.kill()
        except Exception:
            pass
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
    for source, output in (
        (HELPER_PKG / "scripts/click.swift", CLICK),
        (HELPER_PKG / "scripts/panel-control.swift", CONTROL),
        (TOOLS_SRC / "ax-state.swift", AX_STATE),
    ):
        r = run(["swiftc", "-O", str(source), "-o", str(output)], timeout=60)
        if r.returncode != 0:
            raise RuntimeError(f"compile failed {source}: {r.stderr}")
    r = run(["swiftc", "-O", str(TOOLS_SRC / "interrupt-helper.swift"), "-o", str(INTERRUPT)], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"interrupt helper compile failed: {r.stderr}")
    app_mac = TARGET_APP / "Contents/MacOS"
    app_mac.mkdir(parents=True)
    r = run(["swiftc", "-O", str(TOOLS_SRC / "interrupt-target.swift"), "-o", str(app_mac / "InterruptTarget")], timeout=60)
    if r.returncode != 0:
        raise RuntimeError(f"target app compile failed: {r.stderr}")
    (TARGET_APP / "Contents/Info.plist").write_text(
        """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>InterruptTarget</string>
<key>CFBundleIdentifier</key><string>com.liuzhon4.hop.InterruptTarget</string>
<key>CFBundleName</key><string>InterruptTarget</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
"""
    )
    r = run(["codesign", "--force", "--sign", "-", str(TARGET_APP)], timeout=30)
    if r.returncode != 0:
        raise RuntimeError(f"target app sign failed: {r.stderr}")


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


def stats_count(state, bundle, trigger, field):
    try:
        return int(state.get("stats", {}).get("bundles", {}).get(bundle, {}).get(trigger, {}).get(field, 0))
    except Exception:
        return 0


def stats_skipped(state, bundle, reason):
    try:
        return int(state.get("stats", {}).get("bundles", {}).get(bundle, {}).get("autoSkipped", {}).get(reason, 0))
    except Exception:
        return 0


def check_all(checks, label):
    failed = [k for k, v in checks.items() if not bool(v)]
    print(f"  {label}: {'PASS' if not failed else 'FAIL ' + str(failed)}", flush=True)
    return not failed


def click_center(rect):
    run([CLICK, str(rect[0] + rect[2] / 2.0), str(rect[1] + rect[3] / 2.0)], timeout=10)


def double_click_center(rect):
    run([CLICK, str(rect[0] + rect[2] / 2.0), str(rect[1] + rect[3] / 2.0)], timeout=10)
    run([CLICK, str(rect[0] + rect[2] / 2.0), str(rect[1] + rect[3] / 2.0)], timeout=10)


def wait_until(fn, timeout=8.0, interval=0.05):
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        try:
            last = fn()
            if last:
                return last
        except Exception:
            pass
        time.sleep(interval)
    return last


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
        control("key", str(pid), "31", "100000", "300")
        time.sleep(1.0)
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            control("activate", str(pid))
            return pid, report
        time.sleep(0.2)
    raise RuntimeError("TextEdit panel not ready")


def launch_chrome(target_hint, run_dir):
    profile = tempfile.mkdtemp(prefix="r2p2-chrome-")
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
    control("key", str(pid), "49", "0", "300")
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


def reopen_textedit(pid, target_hint, run_dir):
    control("activate", str(pid))
    time.sleep(0.15)
    control("key", str(pid), "31", "100000", "300")
    time.sleep(0.9)
    probe = run_dir / "reopen-evidence.json"
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, target_hint, probe)
        if rc == 0 and not report.get("error"):
            return report
        time.sleep(0.2)
    raise RuntimeError("TextEdit panel did not reopen")


def launch_interrupt_target():
    subprocess.run(["open", "-n", str(TARGET_APP)], check=True)
    pid = None
    deadline = time.time() + 5
    while time.time() < deadline:
        r = run(["pgrep", "-n", "-f", "InterruptTarget.app/Contents/MacOS/InterruptTarget"])
        if r.returncode == 0 and r.stdout.strip():
            pid = int(r.stdout.strip())
            break
        time.sleep(0.05)
    if pid is None:
        raise RuntimeError("InterruptTarget did not launch")
    LIVE_PIDS.add(pid)
    control("activate", str(pid))
    return pid


class HelperSession:
    def __init__(self, run_dir, folder, auto=None, disabled=None):
        self.run_dir = run_dir
        self.settings_dir = run_dir / "helper-settings"
        self.state_file = run_dir / "helper-state.json"
        self.log_file = run_dir / "helper.log"
        self.settings_dir.mkdir(parents=True, exist_ok=True)
        self.write_settings(folder, auto or [], disabled or [])
        env = os.environ.copy()
        env["PANEL_HELPER_SETTINGS_DIR"] = str(self.settings_dir)
        env["PANEL_HELPER_STATE_FILE"] = str(self.state_file)
        env["PANEL_HELPER_LOG_FILE"] = str(self.log_file)
        env.pop("PANEL_HELPER_FOLDER", None)
        self.proc = subprocess.Popen(
            [str(HELPER_BIN)], env=env,
            stdout=open(run_dir / "helper.out", "w"), stderr=open(run_dir / "helper.err", "w"),
        )
        LIVE_PIDS.add(self.proc.pid)
        deadline = time.time() + 6
        while time.time() < deadline:
            if self.state_file.exists():
                try:
                    if self.state().get("helperPID") == self.proc.pid:
                        return
                except Exception:
                    pass
            time.sleep(0.05)
        raise RuntimeError("helper state did not appear")

    def write_settings(self, folder, auto=None, disabled=None):
        write_json(self.settings_dir / "settings.json", {
            "currentFolderPath": str(folder),
            "logDetailedPaths": False,
            "autoLocateBundleIDs": sorted(auto or []),
            "disabledBundleIDs": sorted(disabled or []),
        })

    def state(self):
        return read_json(self.state_file)

    def wait(self, predicate, timeout=8.0):
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            try:
                last = self.state()
                if predicate(last):
                    return last
            except Exception:
                pass
            time.sleep(0.05)
        return last

    def log(self):
        return self.log_file.read_text() if self.log_file.exists() else ""

    def close(self):
        kill_pid(self.proc.pid)
        LIVE_PIDS.discard(self.proc.pid)


def choose_target(pool, initial_dir):
    for target in pool:
        if canonical(target) != canonical(initial_dir):
            return target
    raise RuntimeError("no target different from current")


def cleanup_app(pid):
    if pid is not None:
        control("activate", str(pid))
        time.sleep(0.1)
        control("press-id", str(pid), "CloseButton")
        time.sleep(0.1)
        control("press-id", str(pid), "CancelButton")
        time.sleep(0.25)
        kill_pid(pid)
        LIVE_PIDS.discard(pid)
    for profile in list(PROFILES):
        shutil.rmtree(profile, ignore_errors=True)
        PROFILES.discard(profile)


def run_textedit_manual_auto(pool):
    run_dir = OUT_ROOT / "textedit-manual-auto"
    run_dir.mkdir(parents=True)
    summary = {"stages": {}}
    pid = None
    helper = None
    try:
        pid, initial = launch_textedit(pool[0], run_dir)
        current = canonical((initial.get("directory") or {}).get("directoryPath"))
        A = pool[0] if canonical(pool[0]) != current else pool[1]
        B = pool[1] if canonical(pool[1]) != canonical(A) else pool[0]
        helper = HelperSession(run_dir, A, auto=[], disabled=[])
        st = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                         and s.get("floatingVisible") is True and s.get("statusText") == "可定位" and s.get("canLocate") is True)
        stage = {}
        time.sleep(0.9)
        off = helper.state()
        _, off_inspect = external_inspect(pid, A, run_dir / "off-inspect.json")
        stage["auto_default_off"] = all(bool(v) for v in {
            "detected": st is not None,
            "no_auto_action": off.get("lastOutcomeState") is None,
            "no_auto_log": "auto_scheduled" not in helper.log() and "locate_start" not in helper.log(),
            "directory_unchanged": canonical((off_inspect.get("directory") or {}).get("directoryPath")) == current,
        }.values())
        print(f"  textedit auto_default_off: {'PASS' if stage['auto_default_off'] else 'FAIL'}", flush=True)

        # Double click manual
        double_click_center(off["locateButtonFrameTopLeft"])
        helper.wait(lambda s: s.get("lastOutcomeState") == "succeeded"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(A), timeout=10)
        time.sleep(0.6)
        man = helper.state()
        _, inspA = external_inspect(pid, A, run_dir / "after-double.json")
        rawA = ax_state(pid, run_dir / "after-double-ax.json")
        checks_manual = {
            "single_navigation": helper.log().count("locate_start") == 1 and helper.log().count("locate_result") == 1,
            "status": man.get("statusText") == "已在该目录" and man.get("canLocate") is False,
            "directory": canonical((inspA.get("directory") or {}).get("directoryPath")) == canonical(A) and (inspA.get("directory") or {}).get("selectedRowCount") == 0,
            "raw": isinstance(rawA, dict) and rawA.get("openButtonEnabled") is False and rawA.get("selectedRowCount") == 0 and rawA.get("stablePanelCount") == 1,
            "frontmost": man.get("frontmostPID") == pid and man.get("helperIsFrontmost") is False,
            "stats": stats_count(man, TE, "manual", "succeeded") == 1 and stats_count(man, TE, "manual", "attempted") == 1,
        }
        stage["double_click_manual"] = check_all(checks_manual, "textedit double_click_manual")

        # Manual on this token consumed the Return ledger; enabling auto on same panel must block with zero events
        helper.write_settings(B, auto=[TE], disabled=[])
        blocked = helper.wait(lambda s: canonical(s.get("folderPath")) == canonical(B)
                              and TE in s.get("autoLocateBundleIDs", [])
                              and s.get("lastOutcomeState") == "aborted"
                              and s.get("lastAction") == "auto", timeout=8)
        time.sleep(0.4)
        blocked_state = helper.state()
        _, insp_blocked = external_inspect(pid, B, run_dir / "after-blocked-auto.json")
        raw_blocked = ax_state(pid, run_dir / "after-blocked-auto-ax.json")
        checks_manual_then_auto = {
            "auto_scheduled": helper.log().count("auto_scheduled") == 1,
            "blocked_before_mutation": helper.log().count("locate_start") == 1,
            "aborted_token_consumed": "generation token already consumed" in str(blocked_state.get("lastOutcomeReason")),
            "directory_still_A": canonical((insp_blocked.get("directory") or {}).get("directoryPath")) == canonical(A),
            "selected_zero_open_disabled": (insp_blocked.get("directory") or {}).get("selectedRowCount") == 0
                and isinstance(raw_blocked, dict) and raw_blocked.get("openButtonEnabled") is False,
            "status_consumed": blocked_state.get("statusText") == "该面板已执行过定位" and blocked_state.get("canLocate") is False,
            "stats_auto_aborted": stats_count(blocked_state, TE, "auto", "aborted") == 1 and stats_count(blocked_state, TE, "auto", "succeeded") == 0,
            "frontmost": blocked_state.get("frontmostPID") == pid and blocked_state.get("helperIsFrontmost") is False,
        }
        stage["manual_then_auto_same_token_blocked"] = check_all(checks_manual_then_auto, "textedit manual_then_auto_same_token_blocked")

        # Fresh panel: auto triggers and succeeds on B
        old_token = (blocked_state.get("detectedPanel") or {}).get("token")
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        reopen_textedit(pid, B, run_dir)
        auto1 = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                            and (s.get("detectedPanel") or {}).get("token") != old_token
                            and s.get("lastOutcomeState") == "succeeded"
                            and s.get("lastAction") == "auto"
                            and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(B), timeout=10)
        time.sleep(0.3)
        auto1_state = helper.state()
        _, inspB = external_inspect(pid, B, run_dir / "after-auto1.json")
        rawB = ax_state(pid, run_dir / "after-auto1-ax.json")
        checks_auto1 = {
            "auto_triggered": auto1_state.get("lastOutcomeState") == "succeeded" and auto1_state.get("lastAction") == "auto"
                and (auto1 is not None),
            "reason": "independent external AX directory verification matched" in str(auto1_state.get("lastOutcomeReason")),
            "log_scheduled_2": helper.log().count("auto_scheduled") == 2,
            "directory": canonical((inspB.get("directory") or {}).get("directoryPath")) == canonical(B) and (inspB.get("directory") or {}).get("selectedRowCount") == 0,
            "raw": isinstance(rawB, dict) and rawB.get("openButtonEnabled") is False and rawB.get("selectedRowCount") == 0,
            "frontmost": auto1_state.get("frontmostPID") == pid and auto1_state.get("helperIsFrontmost") is False,
            "stats_auto": stats_count(auto1_state, TE, "auto", "attempted") == 2 and stats_count(auto1_state, TE, "auto", "succeeded") == 1 and stats_count(auto1_state, TE, "auto", "aborted") == 1,
        }
        stage["auto_triggers_on_fresh_panel"] = check_all(checks_auto1, "textedit auto_triggers_on_fresh_panel")

        # Once per token: change folder to A while same panel token already consumed/attempted -> no auto, button suppressed
        trigger_before = helper.log().count("locate_trigger")
        helper.write_settings(A, auto=[TE], disabled=[])
        suppressed = helper.wait(lambda s: canonical(s.get("folderPath")) == canonical(A)
                                 and s.get("statusText") == "该面板已执行过定位"
                                 and s.get("canLocate") is False, timeout=6)
        time.sleep(0.7)
        skip_state = helper.state()
        _, stillB = external_inspect(pid, A, run_dir / "after-skip-inspect.json")
        if skip_state.get("locateButtonFrameTopLeft"):
            click_center(skip_state["locateButtonFrameTopLeft"])
        time.sleep(0.3)
        checks_skip = {
            "no_second_auto": helper.log().count("auto_scheduled") == 2,
            "directory_still_B": canonical((stillB.get("directory") or {}).get("directoryPath")) == canonical(B),
            "suppressed_status": suppressed is not None and skip_state.get("statusText") == "该面板已执行过定位",
            "cannot_locate": skip_state.get("canLocate") is False,
            "click_no_action": helper.log().count("locate_trigger") == trigger_before,
            "auto_attempts_unchanged": stats_count(skip_state, TE, "auto", "attempted") == 2,
        }
        stage["auto_once_per_token_suppressed"] = check_all(checks_skip, "textedit auto_once_per_token_suppressed")

        # New panel at target -> auto skip already_at_target
        old_token = (skip_state.get("detectedPanel") or {}).get("token")
        helper.write_settings(B, auto=[TE], disabled=[])
        helper.wait(lambda s: canonical(s.get("folderPath")) == canonical(B) and TE in s.get("autoLocateBundleIDs", []), timeout=4)
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        reopen_textedit(pid, B, run_dir)
        at_target = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                                and (s.get("detectedPanel") or {}).get("token") != old_token
                                and s.get("floatingVisible") is True
                                and s.get("statusText") == "已在该目录", timeout=8)
        time.sleep(0.6)
        at_state = helper.state()
        checks_at = {
            "detected_at_target": at_target is not None and at_state.get("statusText") == "已在该目录",
            "no_auto_scheduled": helper.log().count("auto_scheduled") == 2,
            "auto_skip_logged": "auto_skip" in helper.log() and "reason=already_at_target" in helper.log(),
            "skip_stats": stats_skipped(at_state, TE, "already_at_target") == 1,
            "cannot_locate": at_state.get("canLocate") is False,
        }
        stage["auto_skip_already_at_target"] = check_all(checks_at, "textedit auto_skip_already_at_target")

        # New panel with folder A -> auto trigger #3 succeeds
        helper.write_settings(A, auto=[TE], disabled=[])
        helper.wait(lambda s: canonical(s.get("folderPath")) == canonical(A) and TE in s.get("autoLocateBundleIDs", []), timeout=4)
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        reopen_textedit(pid, A, run_dir)
        auto2 = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                            and s.get("lastOutcomeState") == "succeeded"
                            and s.get("lastAction") == "auto"
                            and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(A), timeout=10)
        time.sleep(0.3)
        auto2_state = helper.state()
        checks_auto2 = {
            "auto_triggered_2": auto2_state.get("lastOutcomeState") == "succeeded" and auto2_state.get("lastAction") == "auto",
            "log_scheduled_3": helper.log().count("auto_scheduled") == 3,
            "stats_auto_2": stats_count(auto2_state, TE, "auto", "attempted") == 3
                and stats_count(auto2_state, TE, "auto", "succeeded") == 2
                and stats_count(auto2_state, TE, "auto", "aborted") == 1,
            "directory_A": canonical((auto2_state.get("detectedPanel") or {}).get("directoryPath")) == canonical(A),
        }
        stage["auto_second_panel"] = check_all(checks_auto2, "textedit auto_second_panel")

        # Roll back auto (clear auto list) -> reopen panel: no auto; manual works
        helper.write_settings(B, auto=[], disabled=[])
        helper.wait(lambda s: canonical(s.get("folderPath")) == canonical(B) and s.get("autoLocateBundleIDs") == [], timeout=4)
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        reopen_textedit(pid, B, run_dir)
        ready = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                            and s.get("floatingVisible") is True and s.get("statusText") == "可定位" and s.get("canLocate") is True, timeout=8)
        time.sleep(0.8)
        off_state = helper.state()
        checks_rollback = {
            "no_new_auto": helper.log().count("auto_scheduled") == 3,
            "ready_manual": ready is not None and off_state.get("canLocate") is True and off_state.get("statusText") == "可定位",
            "directory_still_A": canonical((off_state.get("detectedPanel") or {}).get("directoryPath")) == canonical(A),
        }
        click_center(off_state["locateButtonFrameTopLeft"])
        helper.wait(lambda s: s.get("lastOutcomeState") == "succeeded" and s.get("lastAction") == "locate"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(B), timeout=10)
        time.sleep(0.3)
        final_state = helper.state()
        checks_rollback["manual_works"] = stats_count(final_state, TE, "manual", "succeeded") == 2
        stage["auto_rollback_manual_works"] = check_all(checks_rollback, "textedit auto_rollback_manual_works")

        # Disabled app list
        old_rect = final_state.get("locateButtonFrameTopLeft")
        trigger_before_disable = helper.log().count("locate_trigger")
        helper.write_settings(B, auto=[], disabled=[TE])
        disabled_state = helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None
                                     and TE in s.get("disabledBundleIDs", []), timeout=5)
        if old_rect:
            click_center(old_rect)
        time.sleep(0.4)
        _, insp_after_disable = external_inspect(pid, B, run_dir / "after-disable.json")
        checks_disabled = {
            "hidden_and_ignored": disabled_state is not None,
            "old_click_no_action": helper.log().count("locate_trigger") == trigger_before_disable,
            "panel_unchanged": canonical((insp_after_disable.get("directory") or {}).get("directoryPath")) == canonical(B),
        }
        helper.write_settings(B, auto=[], disabled=[])
        reenabled = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                                and s.get("floatingVisible") is True and s.get("statusText") == "已在该目录", timeout=6)
        checks_disabled["re_enabled"] = reenabled is not None
        stage["disabled_app_list"] = check_all(checks_disabled, "textedit disabled_app_list")

        summary["stages"] = stage
        summary["passed"] = all(stage.values())
        return summary["passed"], summary
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def run_textedit_interruptions_edge(pool):
    run_dir = OUT_ROOT / "textedit-interruptions"
    run_dir.mkdir(parents=True)
    summary = {"stages": {}}
    pid = None
    helper = None
    secure = None
    interrupt_target = None
    edge_root = Path(tempfile.mkdtemp(prefix="r2p2-edge-"))
    edge_dirs = []
    try:
        pid, initial = launch_textedit(pool[0], run_dir)
        current = canonical((initial.get("directory") or {}).get("directoryPath"))
        A = pool[0] if canonical(pool[0]) != current else pool[1]
        helper = HelperSession(run_dir, A, auto=[], disabled=[])
        st = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                         and s.get("floatingVisible") is True and s.get("statusText") == "可定位" and s.get("canLocate") is True)
        stages = {}
        locate_rect = st["locateButtonFrameTopLeft"]

        # Secure Input at click
        ready = run_dir / "secure.ready"
        stop = run_dir / "secure.stop"
        secure_out = run_dir / "secure.out"
        secure = subprocess.Popen([str(INTERRUPT), "secure-hold", str(ready), str(stop), "10"],
                                  stdout=open(secure_out, "w"), stderr=subprocess.STDOUT)
        PROCS.add(secure)
        wait_until(lambda: ready.exists(), 2.0)
        ready_text = ready.read_text() if ready.exists() else ""
        click_center(locate_rect)
        secure_wait = helper.wait(lambda s: s.get("lastOutcomeState") == "aborted" and s.get("lastAction") == "locate", timeout=6)
        stop.write_text("stop")
        wait_until(lambda: secure_out.exists() and "now=false" in secure_out.read_text(), 4.0)
        release_text = secure_out.read_text() if secure_out.exists() else ""
        PROCS.discard(secure)
        time.sleep(0.3)
        secure_state = helper.state()
        _, insp_secure = external_inspect(pid, A, run_dir / "after-secure.json")
        raw_secure = ax_state(pid, run_dir / "after-secure-ax.json")
        checks_secure = {
            "enabled": "enabled=true" in ready_text,
            "released": "now=false" in release_text,
            "aborted_host_mismatch": secure_wait is not None and "host context mismatch" in str((secure_wait or {}).get("lastOutcomeReason")),
            "directory_unchanged": canonical((insp_secure.get("directory") or {}).get("directoryPath")) == current,
            "selected_zero": (insp_secure.get("directory") or {}).get("selectedRowCount") == 0
                and isinstance(raw_secure, dict) and raw_secure.get("selectedRowCount") == 0,
            "panel_open": isinstance(raw_secure, dict) and raw_secure.get("stablePanelCount") == 1 and raw_secure.get("goToWindowPresent") is False,
            "stats_aborted": stats_count(secure_state, TE, "manual", "aborted") == 1,
        }
        stages["secure_input_at_click"] = check_all(checks_secure, "textedit secure_input_at_click")

        # Foreground switch before click
        helper.wait(lambda s: s.get("statusText") == "可定位" and s.get("canLocate") is True, timeout=4)
        locate_rect = helper.state()["locateButtonFrameTopLeft"]
        log_before = helper.log().count("locate_start")
        interrupt_target = launch_interrupt_target()
        hidden = helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=5)
        if locate_rect:
            click_center(locate_rect)
        time.sleep(0.5)
        _, insp_fg = external_inspect(pid, A, run_dir / "after-foreground.json")
        checks_fg = {
            "hidden": hidden is not None,
            "old_click_no_action": helper.log().count("locate_start") == log_before,
            "panel_unchanged": canonical((insp_fg.get("directory") or {}).get("directoryPath")) == current,
            "frontmost_target": frontmost() == interrupt_target,
        }
        kill_pid(interrupt_target)
        LIVE_PIDS.discard(interrupt_target)
        interrupt_target = None
        control("activate", str(pid))
        restored = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                               and s.get("floatingVisible") is True and s.get("statusText") == "可定位", timeout=6)
        checks_fg["restored"] = restored is not None
        stages["foreground_switch_before_click"] = check_all(checks_fg, "textedit foreground_switch_before_click")

        # Esc closes panel before click
        locate_rect = helper.state()["locateButtonFrameTopLeft"]
        log_before = helper.log().count("locate_start")
        control("key", str(pid), "53", "0", "200")
        closed = wait_until(lambda: external_inspect(pid, A, run_dir / "after-esc-inspect.json")[0] != 0, 4.0)
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        if locate_rect:
            click_center(locate_rect)
        time.sleep(0.4)
        checks_esc = {
            "panel_closed": bool(closed),
            "old_click_no_action": helper.log().count("locate_start") == log_before,
        }
        reopen_textedit(pid, A, run_dir)
        helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                    and s.get("floatingVisible") is True, timeout=6)
        checks_esc["reopened"] = True
        stages["esc_close_before_click"] = check_all(checks_esc, "textedit esc_close_before_click")

        # Window replacement then manual locate on new panel
        old_state = helper.wait(lambda s: s.get("statusText") == "可定位" and s.get("canLocate") is True, timeout=6)
        old_window = (old_state.get("detectedPanel") or {}).get("windowNumber")
        old_token = (old_state.get("detectedPanel") or {}).get("token")
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
        reopen_textedit(pid, A, run_dir)
        replaced = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                               and s.get("floatingVisible") is True
                               and (s.get("detectedPanel") or {}).get("windowNumber") != old_window
                               and (s.get("detectedPanel") or {}).get("token") != old_token
                               and s.get("canLocate") is True, timeout=8)
        checks_replace = {"replaced_panel_detected": replaced is not None}
        if replaced:
            click_center(replaced["locateButtonFrameTopLeft"])
            moved = helper.wait(lambda s: s.get("lastOutcomeState") == "succeeded"
                                and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(A), timeout=10)
            time.sleep(0.3)
            moved_state = helper.state()
            _, insp_rep = external_inspect(pid, A, run_dir / "after-replace.json")
            raw_rep = ax_state(pid, run_dir / "after-replace-ax.json")
            checks_replace.update({
                "moved": moved is not None,
                "directory": canonical((insp_rep.get("directory") or {}).get("directoryPath")) == canonical(A) and (insp_rep.get("directory") or {}).get("selectedRowCount") == 0,
                "raw_open_disabled": isinstance(raw_rep, dict) and raw_rep.get("openButtonEnabled") is False and raw_rep.get("selectedRowCount") == 0,
                "frontmost": moved_state.get("frontmostPID") == pid and moved_state.get("helperIsFrontmost") is False,
            })
        stages["window_replacement_manual"] = check_all(checks_replace, "textedit window_replacement_manual")

        # Edge paths: non-ASCII+space, symlink, read-only
        nonascii = edge_root / "目标 目录"
        real = edge_root / "real-target"
        link = edge_root / "link-target"
        readonly = edge_root / "readonly-target"
        edge_dirs = [nonascii, real, readonly]
        for directory in edge_dirs:
            directory.mkdir(parents=True, exist_ok=True)
            (directory / "marker.txt").write_text("edge\n")
        os.symlink(real, link)
        os.chmod(readonly, 0o555)
        edge_cases = [
            ("non_ascii_space", nonascii, nonascii),
            ("symlink_target", link, real),
            ("readonly_target", readonly, readonly),
        ]
        for name, folder_path, expected_real in edge_cases:
            control("press-id", str(pid), "CancelButton")
            helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4)
            reopen_textedit(pid, folder_path, run_dir)
            helper.write_settings(folder_path, auto=[], disabled=[])
            ready = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                                and canonical(s.get("folderPath")) == canonical(expected_real)
                                and s.get("statusText") == "可定位" and s.get("canLocate") is True, timeout=8)
            ready_ok = ready is not None and ready.get("canLocate") is True and ready.get("statusText") == "可定位"
            checks = {"ready": ready_ok}
            if ready_ok:
                click_center(ready["locateButtonFrameTopLeft"])
                moved = helper.wait(lambda s: s.get("lastOutcomeState") == "succeeded"
                                    and s.get("lastAction") == "locate"
                                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(expected_real), timeout=10)
                time.sleep(0.3)
                edge_state = helper.state()
                _, insp_edge = external_inspect(pid, expected_real, run_dir / f"after-{name}.json")
                raw_edge = ax_state(pid, run_dir / f"after-{name}-ax.json")
                checks.update({
                    "moved": moved is not None and edge_state.get("lastOutcomeState") == "succeeded",
                    "directory": canonical((insp_edge.get("directory") or {}).get("directoryPath")) == canonical(expected_real),
                    "selected_zero": (insp_edge.get("directory") or {}).get("selectedRowCount") == 0
                        and isinstance(raw_edge, dict) and raw_edge.get("selectedRowCount") == 0,
                    "open_disabled": isinstance(raw_edge, dict) and raw_edge.get("openButtonEnabled") is False,
                    "frontmost": edge_state.get("frontmostPID") == pid and edge_state.get("helperIsFrontmost") is False,
                })
                if edge_state.get("copyButtonFrameTopLeft"):
                    click_center(edge_state["copyButtonFrameTopLeft"])
                    time.sleep(0.2)
                    checks["copy_canonical"] = canonical(run(["pbpaste"]).stdout.strip()) == canonical(expected_real)
            stages[f"edge_{name}"] = check_all(checks, f"textedit edge_{name}")

        summary["stages"] = stages
        summary["passed"] = all(stages.values())
        return summary["passed"], summary
    finally:
        if secure is not None and secure.poll() is None:
            try:
                (run_dir / "secure.stop").write_text("stop")
                secure.wait(timeout=3)
            except Exception:
                secure.kill()
            PROCS.discard(secure)
        if interrupt_target is not None:
            kill_pid(interrupt_target)
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        for directory in edge_dirs:
            try:
                os.chmod(directory, 0o755)
            except Exception:
                pass
        shutil.rmtree(edge_root, ignore_errors=True)
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def run_auto_single_app(app, bundle, launch_fn, pool):
    run_dir = OUT_ROOT / f"{app}-auto"
    run_dir.mkdir(parents=True)
    summary = {"stages": {}}
    pid = None
    helper = None
    try:
        pid, initial = launch_fn(pool[0], run_dir)
        current = canonical((initial.get("directory") or {}).get("directoryPath"))
        target = choose_target(pool, current)
        helper = HelperSession(run_dir, target, auto=[bundle], disabled=[])
        state = helper.wait(lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                            and s.get("floatingVisible") is True
                            and s.get("lastOutcomeState") == "succeeded"
                            and s.get("lastAction") == "auto"
                            and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(target), timeout=10)
        time.sleep(0.3)
        st = helper.state()
        _, insp = external_inspect(pid, target, run_dir / "after-auto.json")
        raw = ax_state(pid, run_dir / "after-auto-ax.json")
        checks = {
            "auto_succeeded": state is not None and st.get("lastOutcomeState") == "succeeded" and st.get("lastAction") == "auto",
            "reason": "independent external AX directory verification matched" in str(st.get("lastOutcomeReason")),
            "directory_target": canonical((insp.get("directory") or {}).get("directoryPath")) == canonical(target),
            "selected_zero": (insp.get("directory") or {}).get("selectedRowCount") == 0
                and isinstance(raw, dict) and raw.get("selectedRowCount") == 0,
            "open_disabled": isinstance(raw, dict) and raw.get("openButtonEnabled") is False,
            "panel_open": isinstance(raw, dict) and raw.get("stablePanelCount") == 1 and raw.get("goToWindowPresent") is False,
            "frontmost": st.get("frontmostPID") == pid and st.get("helperIsFrontmost") is False,
            "log_scheduled": helper.log().count("auto_scheduled") == 1,
            "stats": stats_count(st, bundle, "auto", "succeeded") == 1 and stats_count(st, bundle, "auto", "attempted") == 1,
        }
        passed = check_all(checks, f"{app} auto")
        summary["stages"]["auto"] = {"passed": passed, "checks": checks}
        summary["passed"] = passed
        return passed, summary
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def main():
    global PREV_FRONT
    if not HELPER_BIN.exists():
        print("missing 轻跳.app", file=sys.stderr)
        return 2
    if OUT_ROOT.exists():
        print("output exists", file=sys.stderr)
        return 2
    OUT_ROOT.mkdir(parents=True)
    compile_tools()
    PREV_FRONT = frontmost()
    print(f"R2-P2 tools compiled; prev_front={PREV_FRONT}", flush=True)

    te_pool = [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-textedit"]
    chrome_pool = [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-chrome"]
    safari_pool = [PROJECT / "PanelProbe/fixtures/navigation-target", PROJECT / "PanelProbe/fixtures/d3-target-safari"]

    results = {}
    passed1, summary1 = run_textedit_manual_auto(te_pool)
    write_json(OUT_ROOT / "textedit-manual-auto-summary.json", summary1)
    print(f"=== textedit manual/auto: {'PASS' if passed1 else 'FAIL'} ===", flush=True)
    results["textedit_manual_auto"] = passed1

    passed2, summary2 = run_textedit_interruptions_edge(te_pool)
    write_json(OUT_ROOT / "textedit-interruptions-summary.json", summary2)
    print(f"=== textedit interruptions/edge: {'PASS' if passed2 else 'FAIL'} ===", flush=True)
    results["textedit_interruptions_edge"] = passed2

    passed3, summary3 = run_auto_single_app("chrome", "com.google.Chrome", launch_chrome, chrome_pool)
    write_json(OUT_ROOT / "chrome-auto-summary.json", summary3)
    print(f"=== chrome auto: {'PASS' if passed3 else 'FAIL'} ===", flush=True)
    results["chrome_auto"] = passed3

    passed4, summary4 = run_auto_single_app("safari", "com.apple.Safari", launch_safari, safari_pool)
    write_json(OUT_ROOT / "safari-auto-summary.json", summary4)
    print(f"=== safari auto: {'PASS' if passed4 else 'FAIL'} ===", flush=True)
    results["safari_auto"] = passed4

    all_passed = all(results.values())
    write_json(OUT_ROOT / "summary.json", {"passed": all_passed, "sections": results})
    print(f"R2-P2 INTEGRATION passed={all_passed}", flush=True)
    return 0 if all_passed else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    finally:
        cleanup()
        shutil.rmtree(TOOLS, ignore_errors=True)
