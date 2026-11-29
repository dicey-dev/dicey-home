"""Live check of 04 / WORKSPACES against the running Hyprland session.

Acceptance criteria C14–C17 (see docs/home-plan.md):

  C14  every workspaces.py op works live on disposable windows: focus, float,
       pin, fullscreen, group, silent move, scratchpad + restore, close, new
       workspace, switch, setLayout (with the layout file restored), cross-monitor
       moveWorkspace (2+ monitors), and unsafe / stale requests are rejected.
  C15  Home's `ws:` actions keep Home open (Hyprland focus changes while Home
       stays up) and Dicey labels persist in layout.json.
  C16  keyboard go (Enter on a selected window) focuses it and closes Home.
  C17  the `workspaces.py --watch` helper stops within 1 s of Home closing.

Safety: it only ever acts on windows it spawned itself (tests/hypr_window_fixture.py,
class `dicey.ws.fixture`) on currently *free* workspace slots, never moves or
closes another window, and in `finally:` kills its fixtures, restores the
workspace-layout files it touched, the Dicey labels, each monitor's visible
workspace and the previously focused window. Run on an idle desktop.
Requires wtype and python-gobject (GTK 4).
"""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
HELPER = ROOT / "workspaces.py"
WINDOW = ROOT / "tests/hypr_window_fixture.py"
CLASS = "dicey.ws.fixture"
PLUGIN = os.environ.get("DICEY_PLUGIN_ID", "dicey.home")
STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "omarchy"
LAYOUTS = STATE / "workspace-layouts"


def run(*args, timeout=10):
    return subprocess.run(args, capture_output=True, text=True, timeout=timeout)


def snapshot():
    result = run(sys.executable, "-B", str(HELPER), "--snapshot")
    value = json.loads(result.stdout)
    assert value.get("ok"), value
    return value


def action(expect_ok=True, **request):
    result = run(sys.executable, "-B", str(HELPER), "--action", json.dumps(dict(request, rid=1)), timeout=30)
    value = json.loads(result.stdout)
    if expect_ok:
        assert value["ok"], (request, value)
    return value


def wait_for(predicate, timeout=5.0, what="condition"):
    deadline, latest = time.monotonic() + timeout, None
    while time.monotonic() < deadline:
        latest = snapshot()
        if predicate(latest):
            return latest
        time.sleep(0.1)
    raise AssertionError(f"timed out waiting for {what}: {json.dumps(latest)[:2000]}")


def window(snap, address):
    return next((w for w in snap["windows"] if w["address"] == address), None)


def workspace(snap, identifier):
    return next((w for w in snap["workspaces"] if w["id"] == identifier), None)


def fixtures(snap):
    return [w for w in snap["windows"] if w["class"] == CLASS]


def shell(method, argument=""):
    return run("omarchy-shell", "shell", "call", PLUGIN, method, argument).stdout.strip()


def inspect():
    return json.loads(shell("inspect"))


def wait_shell(predicate, timeout=7.0, what="shell state"):
    deadline, latest = time.monotonic() + timeout, {}
    while time.monotonic() < deadline:
        try:
            latest = inspect()
            if predicate(latest):
                return latest
        except (ValueError, subprocess.SubprocessError):
            pass
        time.sleep(0.05)
    raise AssertionError(f"timed out waiting for {what}: {json.dumps(latest)[:2000]}")


def open_home():
    run("omarchy-shell", "shell", "summon", "omarchy.menu", json.dumps({"menu": "root"}))
    current = wait_shell(lambda s: s.get("opened") and s.get("layoutReady"), what="menu open")
    if not current.get("savedFullscreen"):
        shell("toggleHome")
    return wait_shell(lambda s: s.get("layout") == "home" and s.get("home", {}).get("workspaces", {}).get("ready"), what="workspaces ready")


def hide_home():
    run("omarchy-shell", "shell", "hide", "omarchy.menu")


def watchers():
    result = run("pgrep", "-f", f"{HELPER} --watch")
    return [line for line in result.stdout.split() if line.strip()]


def free_ids(snap, monitor, count):
    taken = {w["id"] for w in snap["workspaces"]}
    ids = [monitor["block"] * 10 + slot for slot in range(1, 11) if monitor["block"] * 10 + slot not in taken]
    assert len(ids) >= count, f"need {count} free workspace slots on {monitor['name']}"
    return ids[:count]


def spawn(title, timeout=10.0):
    """Start a fixture window; it is registered for cleanup before we wait on it."""
    process = subprocess.Popen([sys.executable, "-B", str(WINDOW), "--title", title, "--lifetime", "240"],
                               stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    processes.append(process)  # registered at once: a hung or failed start is still killed in finally
    ready, _, _ = select.select([process.stdout], [], [], timeout)
    assert ready, f"fixture window {title!r} not ready within {timeout:.0f}s"
    line = process.stdout.readline().strip()
    assert line.startswith("ready"), f"fixture window failed to start: {line!r} (exit {process.poll()})"
    return process


original = snapshot()
assert not fixtures(original), "stale dicey.ws.fixture windows are open; close them first"
home_monitor = next(m for m in original["monitors"] if m["name"] == original["focus"]["monitor"])
visible = {m["name"]: m["activeWorkspace"] for m in original["monitors"]}
focused_window = original["focus"]["window"]
test_id, spare_id = free_ids(original, home_monitor, 2)
backups = {}
for identifier in (test_id, spare_id):
    path = LAYOUTS / f"{identifier}.lua"
    backups[path] = path.read_text() if path.exists() else None
processes = []
labels_before = None
mon = home_monitor["name"]

try:
    # ---------------------------------------------------------------- C14
    action(op="switchWorkspace", monitor=mon, id=test_id)
    wait_for(lambda s: s["focus"]["workspace"] == test_id, what="switch to free slot")
    spawn("fixture A")
    spawn("fixture B")
    snap = wait_for(lambda s: len([w for w in fixtures(s) if w["workspace"] == test_id]) == 2, what="two fixture windows")
    a, b = sorted((w["address"] for w in fixtures(snap)))
    assert all(w["class"] == CLASS for w in fixtures(snap))

    action(op="focusWindow", address=a)
    wait_for(lambda s: s["focus"]["window"] == a, what="focusWindow")
    action(op="toggleFloating", address=a)
    wait_for(lambda s: window(s, a)["floating"], what="float")
    action(op="togglePin", address=a)
    wait_for(lambda s: window(s, a)["pinned"], what="pin")
    action(op="togglePin", address=a)
    wait_for(lambda s: not window(s, a)["pinned"], what="unpin")
    action(op="toggleFloating", address=a)
    wait_for(lambda s: not window(s, a)["floating"], what="tile again")
    assert action(expect_ok=False, op="togglePin", address=a)["error"] == "not-floating"
    action(op="toggleFullscreen", address=a)
    wait_for(lambda s: window(s, a)["fullscreen"] > 0, what="fullscreen")
    action(op="toggleFullscreen", address=a)
    wait_for(lambda s: window(s, a)["fullscreen"] == 0, what="leave fullscreen")
    action(op="toggleGroup", address=a)
    action(op="toggleGroup", address=a)
    print("C14 focus / float / pin / fullscreen / group work on fixture windows; pin on a tiled window is refused.")

    action(op="moveWindow", address=b, monitor=mon, id=spare_id)
    wait_for(lambda s: window(s, b)["workspace"] == spare_id and s["focus"]["workspace"] == test_id, what="silent move")
    action(op="moveWindow", address=b, monitor=mon, slot=(test_id - 1) % 10 + 1)
    wait_for(lambda s: window(s, b)["workspace"] == test_id, what="move back by slot")
    action(op="sendToSpecial", address=b, name="scratchpad")
    wait_for(lambda s: window(s, b)["special"] == "scratchpad", what="scratchpad")
    action(op="restoreWindow", address=b, id=test_id)
    wait_for(lambda s: window(s, b)["workspace"] == test_id and not window(s, b)["special"], what="restore")
    print("C14 silent moves (id and slot), scratchpad send and restore keep Hyprland focus where it was.")

    mode = workspace(snapshot(), test_id)["mode"]
    for target in ("scrolling", "floating", mode):
        if target == workspace(snapshot(), test_id)["mode"]:
            continue
        action(op="setLayout", id=test_id, mode=target)
        wait_for(lambda s, target=target: workspace(s, test_id)["mode"] == target, what=f"layout {target}")
    print("C14 setLayout cycles the fixture workspace through scrolling / floating and back.")

    created = action(op="newWorkspace", monitor=mon)
    assert created["newWorkspace"] == spare_id, created
    wait_for(lambda s: s["focus"]["workspace"] == spare_id, what="new workspace")
    action(op="switchWorkspace", monitor=mon, id=test_id)
    wait_for(lambda s: s["focus"]["workspace"] == test_id, what="switch back")

    current = snapshot()
    taken = {w["id"] for w in current["workspaces"]}
    # Only a destination with a free slot of its own: else Omarchy keeps the number
    # as a guest and the round trip would not exercise adoption.
    others = [m for m in current["monitors"] if m["name"] != mon
              and any(m["block"] * 10 + slot not in taken for slot in range(1, 11))]
    if not others and len(current["monitors"]) > 1:
        print("C14 moveWorkspace skipped: no other monitor has a free workspace slot.")
    if others:
        moved = action(op="moveWorkspace", id=test_id, monitor=others[0]["name"])
        assert moved["newWorkspace"], f"moveWorkspace could not confirm the destination id: {moved}"
        wait_for(lambda s: workspace(s, moved["newWorkspace"]) and workspace(s, moved["newWorkspace"])["monitor"] == others[0]["name"],
                 what="workspace on other monitor")
        back = action(op="moveWorkspace", id=moved["newWorkspace"], monitor=mon)
        test_id = back["newWorkspace"]
        wait_for(lambda s: workspace(s, test_id) and workspace(s, test_id)["monitor"] == mon, what="workspace back")
        action(op="switchWorkspace", monitor=others[0]["name"], id=visible[others[0]["name"]])
        print("C14 moveWorkspace crosses monitors and returns.")

    for request, error in (({"op": "focusWindow", "address": '0x1"); os.execute("true'}, "invalid-address"),
                           ({"op": "focusWindow", "address": "0xdeadbeefdeadbeef"}, "stale"),
                           ({"op": "switchWorkspace", "monitor": 'X") hl.exec("true', "id": 1}, "invalid-monitor"),
                           ({"op": "sendToSpecial", "address": a, "name": "a b"}, "invalid-name"),
                           ({"op": "setLayout", "id": test_id, "mode": "spiral"}, "invalid-mode"),
                           ({"op": "unknownOp"}, "unknown-op")):
        result = action(expect_ok=False, **request)
        assert result["error"] == error, (request, result)
    print("C14 injection, stale and unknown requests are rejected before reaching Hyprland.")

    # ---------------------------------------------------------------- C15
    home = open_home()
    labels_before = dict(home.get("workspaceLabels") or {})
    assert shell("paneAction", f"ws:select:{test_id}") == "ok"
    reply = shell("paneAction", "ws:" + json.dumps({"op": "focusWindow", "address": b}))
    assert reply.startswith("queued:"), reply
    rid = int(reply.split(":", 1)[1])
    state = wait_shell(lambda s: (s["home"]["workspaces"].get("lastResult") or {}).get("id") == rid, what="ws result")
    assert state["home"]["workspaces"]["lastResult"]["ok"], state["home"]["workspaces"]
    wait_for(lambda s: s["focus"]["window"] == b, what="focus through Home")
    time.sleep(0.3)
    assert inspect()["opened"], "Home closed after a stay-open workspace action"
    assert shell("paneAction", f"ws:label:{test_id}:fixture lane") == "ok"
    saved = json.loads((STATE / ("dicey.home.dev" if PLUGIN.endswith(".dev") else "dicey.home") / "layout.json").read_text())
    assert saved["workspaceLabels"].get(str(test_id)) == "fixture lane", saved
    assert not any(key.startswith("focus") for key in saved), saved
    print("C15 ws: actions keep Home open; Dicey labels persist in layout.json (no focus keys).")

    # ---------------------------------------------------------------- C16
    assert shell("paneAction", f"ws:select:{test_id}") == "ok"
    assert shell("paneAction", "ws:enter") == "ok"
    run("wtype", "-k", "Down")
    selected = wait_shell(lambda s: s["home"]["workspaces"]["selectedWindow"] in (a, b), what="window selected")
    target = selected["home"]["workspaces"]["selectedWindow"]
    run("wtype", "-k", "Return")
    wait_shell(lambda s: not s.get("opened"), what="Home closes after Enter")
    wait_for(lambda s: s["focus"]["window"] == target, what="Enter focuses the selected window")
    print("C16 Enter on a selected window focuses it and closes Home.")

    # ---------------------------------------------------------------- C17
    open_home()
    assert watchers(), "workspaces.py --watch is not running while Home is open"
    hide_home()
    started = time.monotonic()
    while watchers() and time.monotonic() - started < 1.0:
        time.sleep(0.05)
    assert not watchers(), "workspaces.py --watch still running 1 s after Home closed"
    print(f"C17 the watcher stops {time.monotonic() - started:.2f}s after Home closes.")

    for address in (a, b):
        action(op="closeWindow", address=address)
    wait_for(lambda s: not fixtures(s), what="fixture windows closed")
    print("C14 closeWindow closes the fixture windows.")
finally:
    for process in processes:
        if process.poll() is None:
            process.terminate()
    for process in processes:
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill()
    for path, text in backups.items():
        if text is None:
            path.unlink(missing_ok=True)
        else:
            path.write_text(text)
    try:
        if labels_before is not None:
            current = inspect().get("workspaceLabels") or {}
            for key in set(current) | set(labels_before):
                if current.get(key) != labels_before.get(key):
                    shell("paneAction", f"ws:label:{key}:{labels_before.get(key, '')}")
    except (ValueError, subprocess.SubprocessError):
        pass
    hide_home()
    for name, identifier in visible.items():
        if identifier >= 1:
            action(expect_ok=False, op="switchWorkspace", monitor=name, id=identifier)
    if focused_window:
        action(expect_ok=False, op="focusWindow", address=focused_window)
