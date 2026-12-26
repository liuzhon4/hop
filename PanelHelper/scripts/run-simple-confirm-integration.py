#!/usr/bin/env python3
"""Simple confirm-prompt integration: Finder last-visited sync, Yes/No, every new upload prompt, TextEdit/Chrome/Safari, onboarding."""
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
FIXTURES_DIR = PROJECT / "PanelProbe/fixtures"
FIXTURE_HTML = FIXTURES_DIR / "upload.html"
FIXTURE_DIRS = [
    FIXTURES_DIR / "navigation-target",
    FIXTURES_DIR / "d3-target-textedit",
    FIXTURES_DIR / "d3-target-chrome",
    FIXTURES_DIR / "d3-target-safari",
]
OUT_ROOT = Path(os.environ.get("PANEL_HELPER_INTEGRATION_OUT", str(PROJECT / "logs/panel-probe/simple-confirm-integration")))

TOOLS = Path(tempfile.mkdtemp(prefix="simple-confirm-tools-"))
CONTROL = TOOLS / "panel-control"
CLICK = TOOLS / "click"
AX_STATE = TOOLS / "ax-state"
FINDER_SNAPSHOT = TOOLS / "finder-snapshot"
FINDER_ACTION = TOOLS / "finder-action"
TYPE_TEXT = TOOLS / "type-text"
PRESS_MENU = TOOLS / "press-menu-item"

LIVE_PIDS = set()
PROFILES = set()
PREV_FRONT = None
FINDER_PATHS_OPENED = set()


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


def read_json(path):
    return json.loads(Path(path).read_text())


def write_json(path, data):
    Path(path).write_text(json.dumps(data, indent=2, sort_keys=True))


def canonical(path):
    if path is None:
        return None
    return os.path.realpath(os.fspath(path))


def compile_tools():
    sources = [
        (HELPER_PKG / "scripts/panel-control.swift", CONTROL),
        (HELPER_PKG / "scripts/click.swift", CLICK),
        (TOOLS_SRC / "ax-state.swift", AX_STATE),
        (TOOLS_SRC / "finder-snapshot.swift", FINDER_SNAPSHOT),
        (TOOLS_SRC / "finder-action.swift", FINDER_ACTION),
        (TOOLS_SRC / "type-text.swift", TYPE_TEXT),
        (TOOLS_SRC / "press-menu-item.swift", PRESS_MENU),
    ]
    for source, output in sources:
        r = run(["swiftc", "-O", str(source), "-o", str(output)], timeout=60)
        if r.returncode != 0:
            raise RuntimeError(f"compile failed {source}: {r.stderr}")


def wait_until(fn, timeout=8.0, interval=0.08):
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


def finder_snapshot():
    r = run([FINDER_SNAPSHOT], timeout=15)
    try:
        return json.loads(r.stdout)
    except Exception:
        return {"windows": [], "finderPID": -1}


def finder_pid():
    return finder_snapshot().get("finderPID") or 758


def focused_finder_window():
    for w in finder_snapshot().get("windows", []):
        if w.get("isFocused"):
            return w
    return None


def fixture_paths():
    return {canonical(p) for p in FIXTURE_DIRS}


def close_own_finder_windows(timeout=5.0):
    deadline = time.time() + timeout
    while time.time() < deadline:
        snap = finder_snapshot()
        ours = [w for w in snap.get("windows", []) if canonical(w.get("pathDirectory")) in fixture_paths()]
        if not ours:
            return True
        for w in ours:
            run([FINDER_ACTION, "close-window", w.get("pathDirectory")], timeout=10)
        time.sleep(0.45)
    return not any(canonical(w.get("pathDirectory")) in fixture_paths() for w in finder_snapshot().get("windows", []))


def preexisting_user_windows():
    return [
        {"title": w.get("title"), "pathDirectory": w.get("pathDirectory")}
        for w in finder_snapshot().get("windows", [])
        if canonical(w.get("pathDirectory")) not in fixture_paths()
    ]


def open_finder_window(path):
    want = canonical(path)
    before = finder_snapshot()
    before_ids = {
        (w.get("title"), w.get("pathDirectory"), tuple(w.get("frame") or []))
        for w in before.get("windows", [])
    }
    pid = activate_finder()
    control("key", str(pid), "45", "100000", "100")
    time.sleep(1.1)
    snap = finder_snapshot()
    focused = focused_finder_window()
    if focused is None:
        raise RuntimeError(f"Cmd+N produced no focused Finder window: {snap}")
    focused_id = (focused.get("title"), focused.get("pathDirectory"), tuple(focused.get("frame") or []))
    if focused_id in before_ids:
        raise RuntimeError(f"Cmd+N did not create a distinct window; refusing to touch existing window: {snap}")
    initial_path = focused.get("pathDirectory")
    try:
        finder_goto(path)
        ok = wait_until(lambda: (focused_finder_window() or {}).get("pathDirectory") == want, timeout=5.0)
        if not ok:
            raise RuntimeError(f"dedicated Finder window did not navigate to {path}: {finder_snapshot()}")
    except Exception:
        run([FINDER_ACTION, "close-window", str(initial_path)], timeout=10)
        raise
    FINDER_PATHS_OPENED.add(want)
    return finder_snapshot()


def activate_finder():
    pid = finder_pid()
    if frontmost() == pid:
        return pid
    control("activate", str(pid))
    wait_until(lambda: frontmost() == pid, timeout=3.0)
    return pid


def finder_goto(path, new_tab=False):
    pid = activate_finder()
    if new_tab:
        control("key", str(pid), "17", "100000", "100")
        time.sleep(0.9)
    control("key", str(pid), "5", "120000", "100")
    time.sleep(0.8)
    run([TYPE_TEXT, str(path)], timeout=15)
    time.sleep(0.5)
    control("key", str(pid), "36", "0", "100")
    time.sleep(1.1)
    ok = wait_until(lambda: (focused_finder_window() or {}).get("pathDirectory") == canonical(path), timeout=5.0)
    if not ok:
        raise RuntimeError(f"Finder did not navigate to {path}: {finder_snapshot()}")


def activate_app(pid):
    if frontmost() == pid:
        return
    control("activate", str(pid))
    wait_until(lambda: frontmost() == pid, timeout=3.0)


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


def launch_textedit_panel(run_dir, hint):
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
    time.sleep(1.2)
    activate_app(pid)
    time.sleep(0.3)
    control("key", str(pid), "31", "100000", "300")
    time.sleep(0.9)
    probe = run_dir / "initial-evidence.json"
    report = {}
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, hint, probe)
        if rc == 0 and not report.get("error") and report.get("hasUniqueOpenPanel"):
            activate_app(pid)
            return pid, report
        time.sleep(0.2)
    raise RuntimeError(f"TextEdit panel not ready: {report}")


def launch_chrome_panel(run_dir, hint):
    profile = tempfile.mkdtemp(prefix="simple-chrome-")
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
    activate_app(pid)
    time.sleep(0.5)
    control("key", str(pid), "49", "0", "300")
    time.sleep(1.1)
    probe = run_dir / "initial-evidence.json"
    report = {}
    deadline = time.time() + 8
    while time.time() < deadline:
        rc, report = external_inspect(pid, hint, probe)
        if rc == 0 and not report.get("error") and report.get("hasUniqueOpenPanel"):
            activate_app(pid)
            return pid, report
        time.sleep(0.2)
    raise RuntimeError(f"Chrome panel not ready: {report}")


def launch_safari_panel(run_dir, hint):
    if run(["pgrep", "-x", "Safari"]).stdout.strip():
        raise RuntimeError("Safari already running; refusing to touch user session")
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
    activate_app(pid)
    time.sleep(0.5)
    probe = run_dir / "initial-evidence.json"
    report = {}
    for _ in range(8):
        control("press-title", str(pid), "no file selected")
        time.sleep(0.8)
        rc, report = external_inspect(pid, hint, probe)
        if rc == 0 and not report.get("error") and report.get("hasUniqueOpenPanel"):
            activate_app(pid)
            return pid, report
        time.sleep(0.4)
    raise RuntimeError(f"Safari panel not ready: {report}")


def cleanup_app(pid):
    if pid is None:
        return
    control("activate", str(pid))
    time.sleep(0.12)
    control("press-id", str(pid), "CloseButton")
    time.sleep(0.12)
    control("press-id", str(pid), "CancelButton")
    time.sleep(0.25)
    kill_pid(pid)
    LIVE_PIDS.discard(pid)
    for profile in list(PROFILES):
        shutil.rmtree(profile, ignore_errors=True)
        PROFILES.discard(profile)


class HelperSession:
    def __init__(self, run_dir, onboarding_shown=True):
        self.run_dir = run_dir
        self.settings_dir = run_dir / "helper-settings"
        self.state_file = run_dir / "helper-state.json"
        self.log_file = run_dir / "helper.log"
        self.settings_dir.mkdir(parents=True, exist_ok=True)
        write_json(self.settings_dir / "settings.json", {
            "logDetailedPaths": False,
            "onboardingShown": onboarding_shown,
        })
        env = os.environ.copy()
        env["PANEL_HELPER_SETTINGS_DIR"] = str(self.settings_dir)
        env["PANEL_HELPER_STATE_FILE"] = str(self.state_file)
        env["PANEL_HELPER_LOG_FILE"] = str(self.log_file)
        env.pop("PANEL_HELPER_FOLDER", None)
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

    def state(self):
        return read_json(self.state_file)

    def wait(self, predicate, timeout=8.0):
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                s = self.state()
                if predicate(s):
                    return s
            except Exception:
                pass
            time.sleep(0.05)
        return None

    def log(self):
        return self.log_file.read_text() if self.log_file.exists() else ""

    def close(self):
        kill_pid(self.proc.pid)
        LIVE_PIDS.discard(self.proc.pid)


def prompt_ready(state, pid, path, token_gen=None):
    if state.get("promptVisible") is not True:
        return False
    if canonical(state.get("promptTargetPath")) != canonical(path):
        return False
    panel = state.get("detectedPanel") or {}
    if panel.get("processIdentifier") != pid:
        return False
    if token_gen is not None and (panel.get("token") or {}).get("generation") != token_gen:
        return False
    targets = state.get("promptTargetPaths") or []
    expected_title = "跳转到哪个文件夹？" if len(targets) > 1 else f"跳转到「{Path(path).name}」？"
    return (
        state.get("promptQuestion") == expected_title
        and state.get("promptCanConfirm") is True
        and state.get("promptCanDismiss") is True
        and state.get("folderFallback") is False
        and state.get("floatingVisible") is True
        and state.get("helperIsFrontmost") is False
        and isinstance(state.get("yesButtonFrameTopLeft"), list)
        and isinstance(state.get("noButtonFrameTopLeft"), list)
    )


def wait_prompt_ready(helper, pid, path, token_gen=None, timeout=8.0):
    return helper.wait(lambda s: prompt_ready(s, pid, path, token_gen), timeout=timeout)


def save_state(run_dir, stage, state, extra=None):
    data = {"stage": stage, "state": state}
    if extra:
        data.update(extra)
    write_json(run_dir / f"stage-{stage}.json", data)


def run_graph_textedit(run_dir):
    run_dir.mkdir(parents=True)
    checks = {}
    pid = None
    helper = None
    try:
        close_own_finder_windows()
        pid, initial = launch_textedit_panel(run_dir, FIXTURE_DIRS[0])
        initial_dir = canonical((initial.get("directory") or {}).get("directoryPath"))
        candidates = [d for d in FIXTURE_DIRS if canonical(d) != initial_dir]
        A, B, C = candidates[0], candidates[1], candidates[2]
        open_finder_window(A)
        helper = HelperSession(run_dir, onboarding_shown=True)
        activate_app(pid)
        stA = wait_prompt_ready(helper, pid, A)
        checks["initial_prompt_A"] = stA is not None
        token_gen = ((stA or {}).get("detectedPanel") or {}).get("token", {}).get("generation")
        save_state(run_dir, "initial_prompt_A", stA or helper.state(), {"target": str(A)})

        # User switches to Finder, opens new tab and navigates to B, then returns to upload panel.
        finder_goto(B, new_tab=True)
        activate_app(pid)
        stB = wait_prompt_ready(helper, pid, B, token_gen=token_gen, timeout=8.0)
        checks["dynamic_sync_B_same_panel"] = stB is not None
        log_after_B = helper.log()
        checks["log_finder_path_changed_B"] = f"folder=…/{B.name}" in log_after_B and "finder_path_changed" in log_after_B
        save_state(run_dir, "dynamic_sync_B", stB or helper.state(), {"target": str(B), "tokenGeneration": token_gen})

        # Click Yes -> navigate to B.
        time.sleep(0.5)
        click_center(stB["yesButtonFrameTopLeft"])
        moved = helper.wait(
            lambda s: s.get("lastOutcomeState") == "succeeded"
                and s.get("promptVisible") is False
                and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(B),
            timeout=12.0,
        )
        time.sleep(0.3)
        after_yes = helper.state()
        _, insp_after_yes = external_inspect(pid, B, run_dir / "after-yes-inspect.json")
        raw_after_yes = ax_state(pid, run_dir / "after-yes-ax.json")
        checks.update({
            "yes_navigated_to_B": moved is not None and after_yes.get("lastOutcomeState") == "succeeded",
            "yes_prompt_hidden": after_yes.get("promptVisible") is False,
            "yes_directory_B": canonical((insp_after_yes.get("directory") or {}).get("directoryPath")) == canonical(B),
            "yes_selected_zero_open_disabled": (insp_after_yes.get("directory") or {}).get("selectedRowCount") == 0
                and isinstance(raw_after_yes, dict) and raw_after_yes.get("openButtonEnabled") is False and raw_after_yes.get("selectedRowCount") == 0,
            "yes_panel_open_frontmost_textedit": bool(insp_after_yes.get("hasUniqueOpenPanel"))
                and after_yes.get("frontmostPID") == pid and after_yes.get("helperIsFrontmost") is False,
            "yes_logged": "prompt_confirmed" in helper.log() and "locate_result state=succeeded" in helper.log(),
        })
        save_state(run_dir, "after_yes_B", after_yes)

        # Finder target changes while panel token is consumed -> prompt must not reappear.
        finder_goto(C)
        activate_app(pid)
        time.sleep(0.8)
        after_consumed = wait_until(
            lambda: (lambda s: s if canonical(s.get("folderPath")) == canonical(C) and not s.get("promptVisible") else None)(helper.state()),
            timeout=6.0,
        )
        checks["consumed_token_no_reprompt_on_C"] = after_consumed is not None
        save_state(run_dir, "consumed_no_reprompt_C", helper.state(), {"target": str(C)})

        # New upload panel -> prompt again (even after previous declined/success). Set Finder target distinct from reopened dir.
        activate_app(pid)
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("detectedPanel") is None and s.get("promptVisible") is False, timeout=5.0)
        control("key", str(pid), "31", "100000", "300")
        time.sleep(0.9)
        probe_reopen = run_dir / "reopen-panel-1.json"
        deadline = time.time() + 8
        reopened = {}
        while time.time() < deadline:
            rc, reopened = external_inspect(pid, C, probe_reopen)
            if rc == 0 and not reopened.get("error") and reopened.get("hasUniqueOpenPanel"):
                break
            time.sleep(0.2)
        reopened_dir = canonical((reopened.get("directory") or {}).get("directoryPath"))
        second_target = C if reopened_dir != canonical(C) else A
        if second_target != C:
            finder_goto(second_target)
            activate_app(pid)
        second_gen = ((reopened.get("token") or {}).get("generation"))
        st_p2 = wait_prompt_ready(helper, pid, second_target, token_gen=second_gen, timeout=8.0)
        checks["new_panel_prompts_again"] = st_p2 is not None and second_gen != token_gen
        save_state(run_dir, "new_panel_prompt", st_p2 or helper.state(), {"target": str(second_target), "tokenGeneration": second_gen})

        # Click No -> prompt hidden, no navigation, directory unchanged.
        before_no_inspect = external_inspect(pid, second_target, run_dir / "before-no-inspect.json")[1]
        before_dir = canonical((before_no_inspect.get("directory") or {}).get("directoryPath"))
        locate_starts_before = helper.log().count("locate_start")
        time.sleep(0.4)
        click_center(st_p2["noButtonFrameTopLeft"])
        declined = helper.wait(lambda s: s.get("promptVisible") is False and s.get("lastAction") == "decline", timeout=4.0)
        time.sleep(0.4)
        after_no_inspect = external_inspect(pid, second_target, run_dir / "after-no-inspect.json")[1]
        after_no_dir = canonical((after_no_inspect.get("directory") or {}).get("directoryPath"))
        checks.update({
            "no_hides_prompt": declined is not None,
            "no_does_not_navigate": after_no_dir == before_dir and helper.log().count("locate_start") == locate_starts_before,
            "no_logged": "prompt_declined" in helper.log(),
        })
        save_state(run_dir, "after_no", helper.state(), {"beforeDirectory": before_dir, "afterDirectory": after_no_dir})

        # Switch to Finder without changing path, return -> prompt stays hidden for same dismissed target.
        activate_finder()
        time.sleep(0.5)
        activate_app(pid)
        time.sleep(0.8)
        same_dismissed = helper.wait(lambda s: s.get("detectedPanel") is not None and canonical(s.get("folderPath")) == canonical(second_target) and s.get("promptVisible") is False, timeout=5.0)
        checks["no_then_same_path_stays_hidden"] = same_dismissed is not None
        save_state(run_dir, "no_same_path_hidden", same_dismissed or helper.state())

        # Switch to Finder and change target -> prompt reappears with new target, then Yes navigates.
        new_target = A if canonical(second_target) != canonical(A) else B
        finder_goto(new_target)
        activate_app(pid)
        st_new = wait_prompt_ready(helper, pid, new_target, token_gen=second_gen, timeout=8.0)
        checks["no_then_new_path_reprompts"] = st_new is not None
        if st_new is not None:
            time.sleep(0.5)
            click_center(st_new["yesButtonFrameTopLeft"])
            moved2 = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and s.get("promptVisible") is False
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(new_target),
                timeout=12.0,
            )
            time.sleep(0.3)
            after_yes2 = helper.state()
            _, insp_yes2 = external_inspect(pid, new_target, run_dir / "after-yes-2-inspect.json")
            raw_yes2 = ax_state(pid, run_dir / "after-yes-2-ax.json")
            checks.update({
                "new_path_yes_navigated": moved2 is not None and after_yes2.get("lastOutcomeState") == "succeeded",
                "new_path_directory": canonical((insp_yes2.get("directory") or {}).get("directoryPath")) == canonical(new_target),
                "new_path_selected_zero_open_disabled": (insp_yes2.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw_yes2, dict) and raw_yes2.get("openButtonEnabled") is False and raw_yes2.get("selectedRowCount") == 0,
                "new_path_frontmost_panel_open": bool(insp_yes2.get("hasUniqueOpenPanel")) and after_yes2.get("frontmostPID") == pid,
            })
            save_state(run_dir, "after_yes_new_path", after_yes2, {"target": str(new_target)})

        # Reopen once more and press Esc -> prompt hides, panel closes, no navigation.
        activate_app(pid)
        control("press-id", str(pid), "CancelButton")
        helper.wait(lambda s: s.get("detectedPanel") is None and s.get("promptVisible") is False, timeout=5.0)
        # Ensure Finder target differs from likely reopened dir (current target was new_target; navigate to other)
        esc_target = B if canonical(new_target) != canonical(B) else C
        finder_goto(esc_target)
        activate_app(pid)
        control("key", str(pid), "31", "100000", "300")
        time.sleep(0.9)
        probe3 = run_dir / "reopen-panel-2.json"
        reopened3 = {}
        deadline = time.time() + 8
        while time.time() < deadline:
            rc, reopened3 = external_inspect(pid, esc_target, probe3)
            if rc == 0 and not reopened3.get("error") and reopened3.get("hasUniqueOpenPanel"):
                break
            time.sleep(0.2)
        gen3 = ((reopened3.get("token") or {}).get("generation"))
        st_p3 = wait_prompt_ready(helper, pid, esc_target, token_gen=gen3, timeout=8.0)
        checks["third_panel_prompts_again"] = st_p3 is not None
        if st_p3 is not None:
            locate_before_esc = helper.log().count("locate_start")
            control("key", str(pid), "53", "0", "100")
            time.sleep(0.8)
            esc_state = helper.wait(lambda s: s.get("promptVisible") is False and s.get("detectedPanel") is None, timeout=4.0)
            checks["esc_closes_without_navigation"] = esc_state is not None and helper.log().count("locate_start") == locate_before_esc
            save_state(run_dir, "esc_closed", esc_state or helper.state())
        return checks
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        close_own_finder_windows()


def run_browser_flow(name, launcher, run_dir, fixtures_order):
    run_dir.mkdir(parents=True)
    checks = {}
    pid = None
    helper = None
    try:
        close_own_finder_windows()
        pid, initial = launcher(run_dir, FIXTURE_DIRS[0])
        initial_dir = canonical((initial.get("directory") or {}).get("directoryPath"))
        candidates = [d for d in fixtures_order if canonical(d) != initial_dir]
        A, B = candidates[0], candidates[1]
        open_finder_window(A)
        helper = HelperSession(run_dir, onboarding_shown=True)
        activate_app(pid)
        stA = wait_prompt_ready(helper, pid, A, timeout=8.0)
        checks["initial_prompt_A"] = stA is not None
        token_gen = ((stA or {}).get("detectedPanel") or {}).get("token", {}).get("generation")
        save_state(run_dir, "initial_prompt_A", stA or helper.state(), {"target": str(A)})
        finder_goto(B)
        activate_app(pid)
        stB = wait_prompt_ready(helper, pid, B, token_gen=token_gen, timeout=8.0)
        checks["dynamic_sync_B"] = stB is not None
        save_state(run_dir, "dynamic_sync_B", stB or helper.state(), {"target": str(B)})
        if stB is not None:
            time.sleep(0.6)
            click_center(stB["yesButtonFrameTopLeft"])
            moved = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(B),
                timeout=12.0,
            )
            time.sleep(0.3)
            after = helper.state()
            _, insp = external_inspect(pid, B, run_dir / "after-yes-inspect.json")
            raw = ax_state(pid, run_dir / "after-yes-ax.json")
            checks.update({
                "yes_navigated_to_B": moved is not None and after.get("lastOutcomeState") == "succeeded",
                "prompt_hidden_after_yes": after.get("promptVisible") is False,
                "directory_B": canonical((insp.get("directory") or {}).get("directoryPath")) == canonical(B),
                "selected_zero_open_disabled": (insp.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw, dict) and raw.get("openButtonEnabled") is False and raw.get("selectedRowCount") == 0,
                "panel_open_frontmost_app": bool(insp.get("hasUniqueOpenPanel"))
                    and after.get("frontmostPID") == pid and after.get("helperIsFrontmost") is False,
            })
            save_state(run_dir, "after_yes_B", after)
        print(f"  simple confirm {name}: {all(checks.values())}", flush=True)
        return checks
    finally:
        if helper is not None:
            helper.close()
        cleanup_app(pid)
        close_own_finder_windows()


def claude_pid():
    r = run(["ps", "ax", "-o", "pid=,command="])
    for line in r.stdout.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and parts[1] == "/Applications/Claude.app/Contents/MacOS/Claude" and parts[0].isdigit():
            return int(parts[0])
    return None


def panel_open_for(pid, hint, output):
    rc, report = external_inspect(pid, hint, output)
    return rc == 0 and not report.get("error") and bool(report.get("hasUniqueOpenPanel")), report


def run_claude_flow(run_dir):
    run_dir.mkdir(parents=True)
    checks = {}
    pid = claude_pid()
    helper = None
    try:
        if pid is None:
            raise RuntimeError("Claude desktop is not running")
        checks["claude_present"] = True
        was_open, _ = panel_open_for(pid, FIXTURE_DIRS[0], run_dir / "before-open-panel.json")
        if was_open:
            raise RuntimeError("Claude open panel already open; refusing to touch user panel")
        close_own_finder_windows()
        activate_app(pid)
        time.sleep(0.4)
        r = run([PRESS_MENU, str(pid), "Open File…"], timeout=15)
        checks["claude_menu_open_file_pressed"] = r.returncode == 0
        opened = wait_until(
            lambda: panel_open_for(pid, FIXTURE_DIRS[0], run_dir / "initial-evidence.json")[0],
            timeout=6.0,
        )
        if not opened:
            raise RuntimeError(f"Claude open panel did not appear: {r.stdout} {r.stderr}")
        _, initial = panel_open_for(pid, FIXTURE_DIRS[0], run_dir / "initial-evidence.json")
        initial_dir = canonical((initial.get("directory") or {}).get("directoryPath"))
        candidates = [d for d in FIXTURE_DIRS if canonical(d) != initial_dir]
        A, B = candidates[0], candidates[1]
        open_finder_window(A)
        helper = HelperSession(run_dir, onboarding_shown=True)
        activate_app(pid)
        stA = wait_prompt_ready(helper, pid, A, timeout=8.0)
        checks["claude_initial_prompt_A"] = stA is not None
        token_gen = ((stA or {}).get("detectedPanel") or {}).get("token", {}).get("generation")
        save_state(run_dir, "initial_prompt_A", stA or helper.state(), {"target": str(A), "claudePID": pid})
        finder_goto(B)
        activate_app(pid)
        stB = wait_prompt_ready(helper, pid, B, token_gen=token_gen, timeout=8.0)
        checks["claude_dynamic_sync_B"] = stB is not None
        save_state(run_dir, "dynamic_sync_B", stB or helper.state(), {"target": str(B), "tokenGeneration": token_gen})
        if stB is not None:
            time.sleep(0.6)
            click_center(stB["yesButtonFrameTopLeft"])
            moved = helper.wait(
                lambda s: s.get("lastOutcomeState") == "succeeded"
                    and s.get("promptVisible") is False
                    and canonical((s.get("detectedPanel") or {}).get("directoryPath")) == canonical(B),
                timeout=12.0,
            )
            time.sleep(0.3)
            after = helper.state()
            _, insp = external_inspect(pid, B, run_dir / "after-yes-inspect.json")
            raw = ax_state(pid, run_dir / "after-yes-ax.json")
            checks.update({
                "claude_yes_navigated_to_B": moved is not None and after.get("lastOutcomeState") == "succeeded",
                "claude_prompt_hidden_after_yes": after.get("promptVisible") is False,
                "claude_directory_B": canonical((insp.get("directory") or {}).get("directoryPath")) == canonical(B),
                "claude_selected_zero_open_disabled": (insp.get("directory") or {}).get("selectedRowCount") == 0
                    and isinstance(raw, dict) and raw.get("openButtonEnabled") is False and raw.get("selectedRowCount") == 0,
                "claude_panel_open_frontmost_claude": bool(insp.get("hasUniqueOpenPanel"))
                    and after.get("frontmostPID") == pid and after.get("helperIsFrontmost") is False,
            })
            save_state(run_dir, "after_yes_B", after, {"target": str(B)})
        print(f"  generic confirm claude: {all(checks.values())}", flush=True)
        return checks
    finally:
        # Always close Claude's panel and our helper/Finder window without touching Claude's main window.
        if pid is not None:
            try:
                activate_app(pid)
                control("press-id", str(pid), "CancelButton")
            except Exception:
                pass
            time.sleep(0.4)
        if helper is not None:
            helper.close()
        close_own_finder_windows()
        if pid is not None:
            still_open, _ = panel_open_for(pid, FIXTURE_DIRS[0], run_dir / "cleanup-panel-check.json")
            if still_open:
                control("press-id", str(pid), "CancelButton")
                time.sleep(0.4)


def run_onboarding_launchservices(run_dir):
    run_dir.mkdir(parents=True)
    # LaunchServices app has no TCC access to ~/Documents; keep test settings/state/log in /tmp.
    temp_dir = Path(tempfile.mkdtemp(prefix="simple-onb-"))
    settings_dir = temp_dir / "settings"
    settings_dir.mkdir()
    state_file = temp_dir / "state.json"
    log_file = temp_dir / "helper.log"
    write_json(settings_dir / "settings.json", {"logDetailedPaths": False, "onboardingShown": False})
    checks = {}
    pid = None
    try:
        if run(["pgrep", "-f", str(HELPER_BIN)]).stdout.strip():
            time.sleep(1.0)
        r = run([
            "open", "-n", "-a", str(HELPER_APP),
            "--stdout", str(temp_dir / "helper.out"),
            "--stderr", str(temp_dir / "helper.err"),
            "--env", f"PANEL_HELPER_SETTINGS_DIR={settings_dir}",
            "--env", f"PANEL_HELPER_STATE_FILE={state_file}",
            "--env", f"PANEL_HELPER_LOG_FILE={log_file}",
        ], timeout=20)
        checks["launchservices_open_ok"] = r.returncode == 0
        deadline = time.time() + 25
        state = None
        while time.time() < deadline:
            if state_file.exists() and log_file.exists():
                try:
                    state = read_json(state_file)
                    if state.get("onboardingShown") is True and "onboarding_prompted" in log_file.read_text():
                        break
                except Exception:
                    pass
            time.sleep(0.1)
        if state is None and state_file.exists():
            try:
                state = read_json(state_file)
            except Exception:
                state = None
        if state is None:
            for line in run(["pgrep", "-f", str(HELPER_BIN)]).stdout.splitlines():
                if line.strip().isdigit():
                    kill_pid(int(line.strip()))
        if state:
            pid = state.get("helperPID")
            checks.update({
                "state_written": True,
                "ax_untrusted": state.get("axTrusted") is False,
                "no_screen_capture_preflight": state.get("screenCapturePreflight") is False,
                "onboarding_logged": "onboarding_prompted" in log_file.read_text(),
                "onboarding_persisted": state.get("onboardingShown") is True,
                "no_prompt_without_permission": state.get("floatingVisible") is False and state.get("promptVisible") is False,
            })
        else:
            checks["state_written"] = False
        return checks
    finally:
        if pid:
            kill_pid(pid)
        time.sleep(0.4)
        for name in ["helper.log", "state.json", "helper.out", "helper.err"]:
            source = temp_dir / name
            if source.exists():
                dest_name = "state.json" if name == "state.json" else name
                shutil.copy2(source, run_dir / dest_name)
        shutil.rmtree(temp_dir, ignore_errors=True)


def cleanup():
    for pid in list(LIVE_PIDS):
        kill_pid(pid)
    for profile in list(PROFILES):
        shutil.rmtree(profile, ignore_errors=True)
    if FINDER_PATHS_OPENED:
        try:
            close_own_finder_windows()
        except Exception:
            pass
    if PREV_FRONT is not None and PREV_FRONT > 0:
        try:
            control("activate", str(PREV_FRONT))
        except Exception:
            pass


def main():
    global PREV_FRONT
    if not HELPER_BIN.exists():
        print("missing PanelHelper", file=sys.stderr)
        return 2
    if OUT_ROOT.exists():
        print("output exists", file=sys.stderr)
        return 2
    OUT_ROOT.mkdir(parents=True)
    compile_tools()
    PREV_FRONT = frontmost()
    user_windows_before = preexisting_user_windows()
    close_own_finder_windows()
    existing_helpers = run(["pgrep", "-f", str(HELPER_BIN)]).stdout.split()
    for pid in existing_helpers:
        if pid.strip().isdigit():
            kill_pid(int(pid.strip()))
    time.sleep(0.3)
    print(f"simple confirm tools compiled; prev_front={PREV_FRONT}", flush=True)

    summary = {"sections": {}, "passed": False, "preexistingFinderWindowsBefore": user_windows_before}

    te_checks = run_graph_textedit(OUT_ROOT / "textedit")
    summary["sections"]["textedit"] = {"passed": all(te_checks.values()), "checks": te_checks}
    print(f"=== textedit confirm/sync: {'PASS' if all(te_checks.values()) else 'FAIL ' + str([k for k, v in te_checks.items() if not v])} ===", flush=True)

    chrome_checks = run_browser_flow("chrome", launch_chrome_panel, OUT_ROOT / "chrome", [FIXTURE_DIRS[2], FIXTURE_DIRS[1], FIXTURE_DIRS[0]])
    summary["sections"]["chrome"] = {"passed": all(chrome_checks.values()), "checks": chrome_checks}
    print(f"=== chrome confirm/sync: {'PASS' if all(chrome_checks.values()) else 'FAIL ' + str([k for k, v in chrome_checks.items() if not v])} ===", flush=True)

    safari_checks = run_browser_flow("safari", launch_safari_panel, OUT_ROOT / "safari", [FIXTURE_DIRS[3], FIXTURE_DIRS[2], FIXTURE_DIRS[0]])
    summary["sections"]["safari"] = {"passed": all(safari_checks.values()), "checks": safari_checks}
    print(f"=== safari confirm/sync: {'PASS' if all(safari_checks.values()) else 'FAIL ' + str([k for k, v in safari_checks.items() if not v])} ===", flush=True)

    claude_checks = run_claude_flow(OUT_ROOT / "claude")
    summary["sections"]["claude"] = {"passed": all(claude_checks.values()), "checks": claude_checks}
    print(f"=== claude generic confirm/sync: {'PASS' if all(claude_checks.values()) else 'FAIL ' + str([k for k, v in claude_checks.items() if not v])} ===", flush=True)

    onboarding_checks = run_onboarding_launchservices(OUT_ROOT / "onboarding")
    summary["sections"]["onboarding"] = {"passed": all(onboarding_checks.values()), "checks": onboarding_checks}
    print(f"=== onboarding: {'PASS' if all(onboarding_checks.values()) else 'FAIL ' + str([k for k, v in onboarding_checks.items() if not v])} ===", flush=True)

    summary["preexistingFinderWindowsAfter"] = preexisting_user_windows()
    summary["preexistingFinderWindowsPreserved"] = (
        sorted(str(w.get("pathDirectory")) for w in summary["preexistingFinderWindowsBefore"])
        == sorted(str(w.get("pathDirectory")) for w in summary["preexistingFinderWindowsAfter"])
    )
    summary["passed"] = all(v["passed"] for v in summary["sections"].values())
    write_json(OUT_ROOT / "summary.json", summary)
    print(f"SIMPLE CONFIRM INTEGRATION passed={summary['passed']}", flush=True)
    return 0 if summary["passed"] else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    finally:
        cleanup()
        shutil.rmtree(TOOLS, ignore_errors=True)
