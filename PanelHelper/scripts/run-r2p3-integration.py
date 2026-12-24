#!/usr/bin/env python3
"""R2-P3 integration: Finder FolderSource, shared-file bridge, first-launch onboarding, release environment checks."""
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
OUT_ROOT = PROJECT / "logs/panel-probe/r2p3-integration"
FIXTURES = [
    PROJECT / "PanelProbe/fixtures/navigation-target",
    PROJECT / "PanelProbe/fixtures/d3-target-textedit",
    PROJECT / "PanelProbe/fixtures/d3-target-chrome",
    PROJECT / "PanelProbe/fixtures/d3-target-safari",
]

TOOLS = Path(tempfile.mkdtemp(prefix="r2p3-tools-"))
CLICK = TOOLS / "click"
CONTROL = TOOLS / "control"
AX_STATE = TOOLS / "ax-state"
FINDER_STATUS = TOOLS / "finder-status"

LIVE_PIDS = set()
PREV_FRONT = None
FINDER_WINDOW_OPENED = False


def run(cmd, timeout=30, env=None):
    return subprocess.run([str(part) for part in cmd], capture_output=True, text=True, timeout=timeout, env=env)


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
    global FINDER_WINDOW_OPENED
    for pid in list(LIVE_PIDS):
        kill_pid(pid)
    if FINDER_WINDOW_OPENED:
        close_our_finder_window()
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
        (HELPER_PKG / "scripts/finder-status.swift", FINDER_STATUS),
    ):
        r = run(["swiftc", "-O", str(source), "-o", str(output)], timeout=60)
        if r.returncode != 0:
            raise RuntimeError(f"compile failed {source}: {r.stderr}")


def read_json(path):
    return json.loads(Path(path).read_text())


def write_json(path, data):
    Path(path).write_text(json.dumps(data, indent=2, sort_keys=True))


def canonical(path):
    if path is None:
        return None
    return os.path.realpath(os.fspath(path))


def finder_status(output=None):
    cmd = [str(FINDER_STATUS)]
    if output:
        cmd.append(str(output))
        run(cmd, timeout=15)
        return read_json(output)
    r = run(cmd, timeout=15)
    try:
        return json.loads(r.stdout)
    except Exception:
        return {"finderWindowCount": -1, "finderWindows": []}


def close_our_finder_window():
    global FINDER_WINDOW_OPENED
    for _ in range(3):
        status = finder_status()
        if status.get("finderWindowCount", 0) <= 0:
            FINDER_WINDOW_OPENED = False
            return True
        finder_pid = status.get("finderPID")
        if not isinstance(finder_pid, int) or finder_pid <= 0:
            break
        control("activate", str(finder_pid))
        time.sleep(0.2)
        control("key", str(finder_pid), "13", "100000", "200")
        time.sleep(0.5)
    status = finder_status()
    FINDER_WINDOW_OPENED = status.get("finderWindowCount", 0) > 0
    return status.get("finderWindowCount", 0) <= 0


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


def click_center(rect):
    run([CLICK, str(rect[0] + rect[2] / 2.0), str(rect[1] + rect[3] / 2.0)], timeout=10)


def wait_until(fn, timeout=8.0, interval=0.05):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            result = fn()
            if result:
                return result
        except Exception:
            pass
        time.sleep(interval)
    return None


def check_all(checks, label):
    failed = [k for k, v in checks.items() if not bool(v)]
    print(f"  {label}: {'PASS' if not failed else 'FAIL ' + str(failed)}", flush=True)
    return not failed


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


class HelperSession:
    def __init__(self, run_dir, folder, source_kind, auto=None, disabled=None, shared_file=None, onboarding_shown=True):
        self.run_dir = run_dir
        self.settings_dir = run_dir / "helper-settings"
        self.state_file = run_dir / "helper-state.json"
        self.log_file = run_dir / "helper.log"
        self.settings_dir.mkdir(parents=True, exist_ok=True)
        self.folder = folder
        self.source_kind = source_kind
        self.auto = sorted(auto or [])
        self.disabled = sorted(disabled or [])
        self.onboarding_shown = onboarding_shown
        self.write_settings()
        env = os.environ.copy()
        env["PANEL_HELPER_SETTINGS_DIR"] = str(self.settings_dir)
        env["PANEL_HELPER_STATE_FILE"] = str(self.state_file)
        env["PANEL_HELPER_LOG_FILE"] = str(self.log_file)
        env.pop("PANEL_HELPER_FOLDER", None)
        if shared_file is not None:
            env["PANEL_HELPER_SHARED_FOLDER_FILE"] = str(shared_file)
        else:
            env.pop("PANEL_HELPER_SHARED_FOLDER_FILE", None)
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

    def write_settings(self):
        write_json(self.settings_dir / "settings.json", {
            "currentFolderPath": str(self.folder),
            "logDetailedPaths": False,
            "autoLocateBundleIDs": self.auto,
            "disabledBundleIDs": self.disabled,
            "folderSourceKind": self.source_kind,
            "onboardingShown": self.onboarding_shown,
        })

    def state(self):
        return read_json(self.state_file)

    def wait(self, predicate, timeout=8.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                state = self.state()
                if predicate(state):
                    return state
            except Exception:
                pass
            time.sleep(0.05)
        return None

    def log(self):
        return self.log_file.read_text() if self.log_file.exists() else ""

    def close(self):
        kill_pid(self.proc.pid)
        LIVE_PIDS.discard(self.proc.pid)


def pick_targets(current, count):
    chosen = []
    for fixture in FIXTURES:
        if canonical(fixture) == canonical(current) or not fixture.is_dir():
            continue
        if any(canonical(fixture) == canonical(existing) for existing in chosen):
            continue
        chosen.append(fixture)
        if len(chosen) == count:
            break
    if len(chosen) < count:
        raise RuntimeError("insufficient fixture directories")
    return chosen


def run_finder_source(out_root):
    global FINDER_WINDOW_OPENED
    run_dir = out_root / "finder-source"
    run_dir.mkdir(parents=True)
    checks = {}
    pid = None
    helper = None
    try:
        before = finder_status(run_dir / "finder-before.json")
        if before.get("finderWindowCount", -1) != 0:
            checks["no_preexisting_finder_window"] = False
            return check_all(checks, "p3 finder source"), checks
        checks["no_preexisting_finder_window"] = True
        pid, initial = launch_textedit(FIXTURES[0], run_dir)
        current = canonical((initial.get("directory") or {}).get("directoryPath"))
        finder_folder, fallback_folder = pick_targets(current, 2)
        helper = HelperSession(run_dir, fallback_folder, source_kind="finder", onboarding_shown=True)
        fallback_state = helper.wait(
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and canonical(s.get("folderPath")) == canonical(fallback_folder)
                and s.get("folderFallback") is True
                and s.get("folderSourceKind") == "finder"
                and s.get("floatingVisible") is True
                and s.get("statusText") == "可定位" and s.get("canLocate") is True,
            timeout=8.0,
        )
        checks["fallback_without_finder_window"] = fallback_state is not None

        # Open a Finder window on the owned fixture folder, then return focus to TextEdit.
        subprocess.run(["open", str(finder_folder)], check=True)
        FINDER_WINDOW_OPENED = True
        opened = wait_until(lambda: finder_status().get("finderWindowCount", 0) == 1, timeout=6.0)
        checks["finder_window_opened"] = bool(opened)
        control("activate", str(pid))
        ready = helper.wait(
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and canonical(s.get("folderPath")) == canonical(finder_folder)
                and s.get("folderFallback") is False
                and s.get("folderSourceKind") == "finder"
                and "Finder" in str(s.get("folderSourceDescription"))
                and s.get("floatingVisible") is True
                and s.get("statusText") == "可定位" and s.get("canLocate") is True,
            timeout=8.0,
        )
        checks["finder_folder_detected"] = ready is not None
        if ready is not None:
            click_center(ready["locateButtonFrameTopLeft"])
            moved = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(finder_folder),
                timeout=10.0,
            )
            time.sleep(0.3)
            state = helper.state()
            _, insp = external_inspect(pid, finder_folder, run_dir / "after-finder-locate.json")
            raw = ax_state(pid, run_dir / "after-finder-locate-ax.json")
            checks.update({
                "finder_locate_succeeded": moved is not None and state.get("lastOutcomeState") == "succeeded",                "finder_directory_target": canonical((insp.get("directory") or {}).get("directoryPath")) == canonical(finder_folder),
                "finder_selected_zero_open_disabled": (insp.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw, dict) and raw.get("openButtonEnabled") is False and raw.get("selectedRowCount") == 0,
                "finder_frontmost": state.get("frontmostPID") == pid and state.get("helperIsFrontmost") is False,
            })

        checks["finder_window_closed"] = close_our_finder_window()
        control("activate", str(pid))
        after_close = helper.wait(
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and canonical(s.get("folderPath")) == canonical(fallback_folder)
                and s.get("folderFallback") is True
                and s.get("folderSourceKind") == "finder",
            timeout=8.0,
        )
        checks["fallback_after_finder_close"] = after_close is not None
        return check_all(checks, "p3 finder source"), checks
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        if FINDER_WINDOW_OPENED:
            close_our_finder_window()
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def run_shared_source(out_root):
    run_dir = out_root / "shared-source"
    run_dir.mkdir(parents=True)
    checks = {}
    pid = None
    helper = None
    try:
        shared_file = run_dir / "shared-folder.json"
        pid, initial = launch_textedit(FIXTURES[0], run_dir)
        current = canonical((initial.get("directory") or {}).get("directoryPath"))
        shared1, shared2, fallback = pick_targets(current, 3)
        helper = HelperSession(
            run_dir, fallback, source_kind="shared", shared_file=shared_file, onboarding_shown=True
        )
        initial_state = helper.wait(
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and canonical(s.get("folderPath")) == canonical(fallback)
                and s.get("folderFallback") is True
                and s.get("folderSourceKind") == "shared"
                and "共享文件不可用" in str(s.get("folderSourceDescription"))
                and s.get("loginItemEnabled") is False,
            timeout=8.0,
        )
        checks["shared_fallback_missing"] = initial_state is not None
        checks["login_item_default_off"] = (initial_state or {}).get("loginItemEnabled") is False

        env = os.environ.copy()
        env["PANEL_HELPER_SHARED_FOLDER_FILE"] = str(shared_file)
        r = run(["python3", "-I", str(HELPER_PKG / "scripts/publish-folder.py"), str(shared1)], env=env)
        checks["publish_script_ok"] = r.returncode == 0 and shared_file.exists()
        ready1 = helper.wait(
            lambda s: canonical(s.get("folderPath")) == canonical(shared1)
                and s.get("folderFallback") is False
                and "共享文件" in str(s.get("folderSourceDescription"))
                and s.get("floatingVisible") is True
                and s.get("statusText") == "可定位" and s.get("canLocate") is True,
            timeout=6.0,
        )
        checks["shared_folder_detected"] = ready1 is not None
        if ready1 is not None:
            click_center(ready1["locateButtonFrameTopLeft"])
            moved1 = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(shared1),
                timeout=10.0,
            )
            time.sleep(0.3)
            state1 = helper.state()
            _, insp1 = external_inspect(pid, shared1, run_dir / "after-shared1.json")
            raw1 = ax_state(pid, run_dir / "after-shared1-ax.json")
            checks.update({
                "shared_locate_1": moved1 is not None and state1.get("lastOutcomeState") == "succeeded",
                "shared_directory_1": canonical((insp1.get("directory") or {}).get("directoryPath")) == canonical(shared1),
                "shared_selected_zero_1": (insp1.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw1, dict) and raw1.get("openButtonEnabled") is False and raw1.get("selectedRowCount") == 0,
                "shared_frontmost_1": state1.get("frontmostPID") == pid and state1.get("helperIsFrontmost") is False,
            })

        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("floatingVisible") is False and s.get("detectedPanel") is None, timeout=4.0)
        reopen_textedit(pid, shared2, run_dir)
        r2 = run(["python3", "-I", str(HELPER_PKG / "scripts/publish-folder.py"), str(shared2)], env=env)
        checks["publish_update_ok"] = r2.returncode == 0
        ready2 = helper.wait(
            lambda s: (s.get("detectedPanel") or {}).get("processIdentifier") == pid
                and canonical(s.get("folderPath")) == canonical(shared2)
                and s.get("folderFallback") is False
                and s.get("floatingVisible") is True
                and s.get("statusText") == "可定位" and s.get("canLocate") is True,
            timeout=8.0,
        )
        checks["shared_update_detected"] = ready2 is not None
        if ready2 is not None:
            click_center(ready2["locateButtonFrameTopLeft"])
            moved2 = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(shared2),
                timeout=10.0,
            )
            time.sleep(0.3)
            state2 = helper.state()
            _, insp2 = external_inspect(pid, shared2, run_dir / "after-shared2.json")
            raw2 = ax_state(pid, run_dir / "after-shared2-ax.json")
            checks.update({
                "shared_locate_2": moved2 is not None and state2.get("lastOutcomeState") == "succeeded",
                "shared_directory_2": canonical((insp2.get("directory") or {}).get("directoryPath")) == canonical(shared2),
                "shared_selected_zero_2": (insp2.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw2, dict) and raw2.get("openButtonEnabled") is False and raw2.get("selectedRowCount") == 0,
                "shared_frontmost_2": state2.get("frontmostPID") == pid and state2.get("helperIsFrontmost") is False,
            })

        os.remove(shared_file)
        fallback_state = helper.wait(
            lambda s: canonical(s.get("folderPath")) == canonical(fallback)
                and s.get("folderFallback") is True
                and s.get("folderSourceKind") == "shared"
                and "共享文件不可用" in str(s.get("folderSourceDescription")),
            timeout=6.0,
        )
        checks["shared_delete_fallback"] = fallback_state is not None
        return check_all(checks, "p3 shared source"), checks
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        if PREV_FRONT:
            control("activate", str(PREV_FRONT))


def run_onboarding_launchservices(out_root):
    run_dir = out_root / "onboarding"
    run_dir.mkdir(parents=True)
    settings_dir = run_dir / "settings"
    settings_dir.mkdir()
    state_file = run_dir / "state.json"
    log_file = run_dir / "helper.log"
    folder = FIXTURES[0]
    write_json(settings_dir / "settings.json", {
        "currentFolderPath": str(folder),
        "logDetailedPaths": False,
        "autoLocateBundleIDs": [],
        "disabledBundleIDs": [],
        "folderSourceKind": "manual",
        "onboardingShown": False,
    })
    r = run([
        "open", "-n", "-a", str(HELPER_APP),
        "--stdout", str(run_dir / "helper.out"),
        "--stderr", str(run_dir / "helper.err"),
        "--env", f"PANEL_HELPER_SETTINGS_DIR={settings_dir}",
        "--env", f"PANEL_HELPER_STATE_FILE={state_file}",
        "--env", f"PANEL_HELPER_LOG_FILE={log_file}",
    ], timeout=20)
    checks = {"open_ok": r.returncode == 0}
    timeline = [{"event": "open", "returncode": r.returncode, "stderr": r.stderr.strip()}]
    deadline = time.time() + 25
    state = None
    log_text = ""
    last_probe = 0.0
    while time.time() < deadline:
        if time.time() - last_probe >= 1.0:
            last_probe = time.time()
            pg = run(["pgrep", "-f", str(HELPER_BIN)])
            pids = [line.strip() for line in pg.stdout.splitlines() if line.strip().isdigit()]
            timeline.append({
                "t": round(time.time() - (deadline - 25), 2),
                "pids": pids,
                "state": state_file.exists(),
                "log": log_file.exists(),
            })
        if state_file.exists() and log_file.exists():
            try:
                state = read_json(state_file)
                log_text = log_file.read_text()
                if "onboarding_prompted" in log_text and state.get("onboardingShown") is True:
                    timeline.append({"event": "ready", "t": round(time.time() - (deadline - 25), 2)})
                    break
            except Exception:
                pass
        time.sleep(0.1)
    write_json(run_dir / "launch-timeline.json", timeline)
    if state:
        checks.update({
            "state_written": True,
            "screen_capture_preflight_false": state.get("screenCapturePreflight") is False,
            "ax_untrusted_without_grant": state.get("axTrusted") is False,
            "onboarding_logged": "onboarding_prompted" in log_text,
            "onboarding_flag_persisted": state.get("onboardingShown") is True,
            "no_panel_action_without_permission": state.get("floatingVisible") is False and state.get("detectedPanel") is None,
            "folder_configured": canonical(state.get("folderPath")) == canonical(folder),
        })
        helper_pid = state.get("helperPID")
        if isinstance(helper_pid, int):
            kill_pid(helper_pid)
    else:
        checks["state_written"] = False
        pg = run(["pgrep", "-f", str(HELPER_BIN)])
        for line in pg.stdout.splitlines():
            if line.strip().isdigit():
                kill_pid(int(line.strip()))
    return check_all(checks, "p3 onboarding LaunchServices"), checks


def run_release_environment(out_root):
    run_dir = out_root / "release-environment"
    run_dir.mkdir(parents=True)
    sw = run(["sw_vers"])
    identities = run(["security", "find-identity", "-v", "-p", "codesigning"])
    notary = run(["xcrun", "notarytool", "--version"])
    verify = run(["codesign", "--verify", "--deep", "--strict", str(HELPER_APP)])
    plist_bundle = run(["plutil", "-extract", "CFBundleIdentifier", "raw", str(HELPER_APP / "Contents/Info.plist")])
    plist_lsui = run(["plutil", "-extract", "LSUIElement", "raw", str(HELPER_APP / "Contents/Info.plist")])
    sign_info = run(["codesign", "-dv", "--verbose=2", str(HELPER_APP)])
    identity_text = identities.stdout.strip()
    missing_identity = identity_text.startswith("0 valid identities found") or "valid identities found" not in identity_text
    report = {
        "swVers": sw.stdout.strip(),
        "macOSVersion": sw.stdout.splitlines()[1].split()[-1] if len(sw.stdout.splitlines()) > 1 else "",
        "codesignIdentities": identity_text,
        "notarytool": notary.stdout.strip(),
        "appCodesignVerifyExit": verify.returncode,
        "bundleIdentifier": plist_bundle.stdout.strip(),
        "lsuiElement": plist_lsui.stdout.strip(),
        "codesignInfo": sign_info.stderr.strip(),
        "releaseSigningBlockedByMissingIdentity": missing_identity,
    }
    write_json(run_dir / "release-environment.json", report)
    checks = {
        "app_codesign_verify": verify.returncode == 0,
        "bundle_id": plist_bundle.stdout.strip() == "com.liuzhon4.hop",
        "lsui_element_true": plist_lsui.stdout.strip() == "true",
        "notarytool_available": notary.returncode == 0,
        "current_os_recorded": bool(report["macOSVersion"]),
    }
    print(f"  p3 release environment: {'PASS' if all(checks.values()) else 'FAIL'} (valid Developer ID identities: {'no - release signing/notarization requires credentials' if missing_identity else 'yes'})", flush=True)
    return all(checks.values()), checks, report


def main():
    global PREV_FRONT, FINDER_WINDOW_OPENED
    if not HELPER_BIN.exists():
        print("missing 轻跳.app", file=sys.stderr)
        return 2
    if OUT_ROOT.exists():
        print("output exists", file=sys.stderr)
        return 2
    OUT_ROOT.mkdir(parents=True)
    compile_tools()
    PREV_FRONT = frontmost()
    print(f"R2-P3 tools compiled; prev_front={PREV_FRONT}", flush=True)

    results = {}
    passed_finder, checks_finder = run_finder_source(OUT_ROOT)
    results["finder_source"] = passed_finder
    write_json(OUT_ROOT / "finder-source-summary.json", {"passed": passed_finder, "checks": checks_finder})
    print(f"=== finder source: {'PASS' if passed_finder else 'FAIL'} ===", flush=True)

    passed_shared, checks_shared = run_shared_source(OUT_ROOT)
    results["shared_source"] = passed_shared
    write_json(OUT_ROOT / "shared-source-summary.json", {"passed": passed_shared, "checks": checks_shared})
    print(f"=== shared source: {'PASS' if passed_shared else 'FAIL'} ===", flush=True)

    passed_onboarding, checks_onboarding = run_onboarding_launchservices(OUT_ROOT)
    results["onboarding"] = passed_onboarding
    write_json(OUT_ROOT / "onboarding-summary.json", {"passed": passed_onboarding, "checks": checks_onboarding})
    print(f"=== onboarding LaunchServices: {'PASS' if passed_onboarding else 'FAIL'} ===", flush=True)

    passed_env, checks_env, env_report = run_release_environment(OUT_ROOT)
    results["release_environment"] = passed_env
    write_json(OUT_ROOT / "release-environment-summary.json", {"passed": passed_env, "checks": checks_env, "report": env_report})
    print(f"=== release environment: {'PASS' if passed_env else 'FAIL'} ===", flush=True)

    all_passed = all(results.values())
    write_json(OUT_ROOT / "summary.json", {"passed": all_passed, "sections": results, "releaseEnvironment": env_report})
    print(f"R2-P3 INTEGRATION passed={all_passed}", flush=True)
    return 0 if all_passed else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    finally:
        cleanup()
        shutil.rmtree(TOOLS, ignore_errors=True)
