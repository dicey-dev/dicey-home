"""Live native check of the single-screen Home: opens the launcher, drives the
zero-scroll bento (search/calculator, app grid, glass toggle, hardware console,
WORKSPACES, relocated Currently Playing), uses a silent MPRIS fixture, then
restarts the shell to verify persistence.

Run on an idle desktop. Restores layout, glass, hardware and workspace-label
preferences and does not change audio, Wi-Fi, notifications, lock state,
windows or workspaces, or launch applications. Requires wtype, python-dbus and
python-gobject (media fixture). Workspace *actions* are covered separately by
tests/verify_workspaces.py with disposable windows.
"""
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = "org.mpris.MediaPlayer2.dicey_control_test"


def command(*args):
    return subprocess.run(args, capture_output=True, text=True, check=True, timeout=10).stdout.strip()


def call(method, argument=""):
    return command("omarchy-shell", "shell", "call", os.environ.get("DICEY_PLUGIN_ID", "dicey.home"), method, argument)


def state():
    return json.loads(call("inspect"))


def wait_for(predicate):
    latest = {}
    for _ in range(140):
        try:
            latest = state()
            if predicate(latest):
                return latest
        except (ValueError, subprocess.CalledProcessError):
            pass
        time.sleep(0.05)
    raise AssertionError(latest)


def action(name):
    return call("paneAction", name)


GRID_SHAPES = {(6, 2), (7, 2), (6, 3)}
HARDWARE_FIELDS = ("cpu", "cpuModel", "cpuCores", "cpuClockGHz", "loadAvg", "gpu", "memory", "storage", "network", "topProcesses")


def open_menu(route="root"):
    command("omarchy-shell", "shell", "summon", "omarchy.menu", json.dumps({"menu": route}))
    return wait_for(lambda current: current.get("opened") and current.get("enhanced") and current.get("layoutReady"))


REMOVED_ACTIONS = ("focus", "focus:reset", "focus:preset:15", "focus:extend:5", "quiet", "wifi", "lock")


def layout_file(current):
    return json.loads(Path(current["layoutStatePath"]).read_text())


original = None
fixture = None
labels_before = None
try:
    original = open_menu()
    labels_before = dict(original.get("workspaceLabels") or {})
    if original["hiddenTiles"]:
        call("restoreTiles")
    if not original["savedFullscreen"]:
        call("toggleHome")
    native = wait_for(lambda current: current.get("home", {}).get("ready") and current.get("home", {}).get("metrics", {}).get("cpu") is not None)
    home = native["home"]
    assert native["layout"] == "home" and home["native"], native
    assert native["width"] == native["screenWidth"] and native["height"] == native["screenHeight"], native
    # Single screen: nothing outside the feed / process list ever scrolls.
    assert home["overflowY"] is False, home
    assert home["geometry"]["height"] == native["screenHeight"] and sum(home["geometry"]["columns"]) < home["geometry"]["width"], home["geometry"]
    apps = home["apps"]
    assert (apps["columns"], apps["rows"]) in GRID_SHAPES and apps["cap"] == apps["columns"] * apps["rows"], apps
    assert 0 < apps["shown"] <= apps["cap"], apps
    assert home["navigationCount"] > 0, native
    print(f"Native bento: {apps['columns']}x{apps['rows']} app grid, zero outer scroll.")

    # Empty search: 02 shows the root menu options, not apps. Submenus,
    # Backspace and Esc stay inside Home (no switch to the normal card).
    resting = wait_for(lambda current: current["home"]["header"] == "COMMANDS" and current["home"]["tiles"])
    labels = [tile["label"] for tile in resting["home"]["tiles"]]
    assert labels == [row["label"] for row in resting["rows"][:len(labels)]] and "Install" in labels and "Apps" in labels, labels
    assert all(tile["kind"] != "app" for tile in resting["home"]["tiles"]), resting["home"]["tiles"]
    command("omarchy-shell", "shell", "summon", "omarchy.menu", json.dumps({"menu": "install"}))
    nested = wait_for(lambda current: current.get("route") == "install" and current["home"]["header"] == "INSTALL")
    assert nested["layout"] == "home" and nested["home"]["tiles"], nested["home"]["header"]
    command("wtype", "-k", "BackSpace")
    wait_for(lambda current: current.get("route") == "root" and current.get("layout") == "home")
    print("COMMANDS shows the root menu; Install opens and Backspace returns inside Home.")

    # Focus & Session is gone: no timer state, no stage twins, actions refused.
    assert "focusTimer" not in native and "stages" not in home["geometry"], (native.keys(), home["geometry"])
    assert all(action(name) == "unavailable" for name in REMOVED_ACTIONS), [action(name) for name in REMOVED_ACTIONS]
    print("Focus & Session removed: focus / quiet / wifi / lock actions report unavailable.")

    # Theme tokens keep their contrast floors in the live theme and mode.
    contrast = home["tokens"]["contrast"]
    assert contrast["sandStage"] >= 3.0 and contrast["fgCard"] >= 4.5, home["tokens"]
    print(f"Contrast: sand/stage {contrast['sandStage']}:1, fg/card {contrast['fgCard']}:1.")

    # WORKSPACES renders the live session without truncating any tab.
    ws = wait_for(lambda current: current["home"]["workspaces"].get("ready"))["home"]["workspaces"]
    assert ws["running"] and ws["monitors"] and ws["workspaces"], ws
    assert ws["laneMode"] in ("single", "row", "stack", "focus"), ws
    assert ws["truncatedTabs"] == 0, ws["tabs"]
    if native["screenWidth"] >= 1920:
        assert all(tab["width"] >= 92 for tab in ws["tabs"] if tab["visible"]), ws["tabs"]
    assert home["overflowY"] is False
    first_ws = next(identifier for identifier in ws["workspaces"] if identifier >= 1)
    assert action(f"ws:select:{first_ws}") == "ok"
    wait_for(lambda current: current["home"]["workspaces"]["selectedWorkspace"] == first_ws)
    assert action("ws:label:" + str(first_ws) + ":verify label") == "ok"
    wait_for(lambda current: current.get("workspaceLabels", {}).get(str(first_ws)) == "verify label")
    assert layout_file(state())["workspaceLabels"].get(str(first_ws)) == "verify label"
    assert action("ws:{not json") == "invalid"
    print(f"Workspaces: {len(ws['monitors'])} lane(s) in {ws['laneMode']} mode, {len(ws['tabs'])} tabs, no truncation; labels persist.")

    # Currently Playing: hidden while idle (notifications fill the column), one fixed height otherwise.
    media = home["media"]
    expected = 232 if native["screenHeight"] >= 950 else 196
    assert media["fixedHeight"] == expected and media["visible"] is media["active"] and media["height"] >= 0, media
    initially_active = media["active"]
    if not initially_active:
        assert media["notificationsY"] == 0, media
    idle_notifications_y = media["notificationsY"]
    audio = home["metrics"].get("audio") or {}
    if audio.get("available"):
        assert media["sinkName"] == audio.get("sinkName", "") and len(media["sinkName"]) <= 24, (media, audio)
    print(f"Currently Playing: visible={media['visible']}, {media['height']}px, sink {media['sinkName']!r} (shown: {media['sinkShown']}).")

    # Live hardware console telemetry.
    metrics = home["metrics"]
    missing = [field for field in HARDWARE_FIELDS if field not in metrics]
    assert not missing, missing
    assert metrics["memory"]["total"] > 0 and "cache" in metrics["memory"] and "available" in metrics["memory"], metrics["memory"]
    assert len(metrics["loadAvg"]) == 3 and metrics["cpuCores"].get("logical"), metrics
    assert "grouped" in metrics["topProcesses"] and "ungroupedByCpu" in metrics["topProcesses"], metrics["topProcesses"].keys()
    live = wait_for(lambda current: current["home"]["telemetry"]["history"] >= 2 and current["home"]["sampling"])
    assert not live["home"]["telemetry"]["paused"], live["home"]["telemetry"]
    plist = live["home"]["telemetry"]["processList"]
    assert plist["count"] > 0 and plist["height"] > 0, plist
    if plist["count"] > 25:
        assert plist["contentHeight"] > plist["height"], plist
    print(f"Hardware console: CPU trace, load, GPU, memory composition, I/O and top processes ({plist['count']} rows, {plist['contentHeight']}px/{plist['height']}px) are live.")

    # "Overwhelmed?" / Ctrl+Shift+F swaps to the compact launcher and back.
    command("wtype", "-M", "ctrl", "-M", "shift", "-k", "f", "-m", "shift", "-m", "ctrl")
    wait_for(lambda current: current.get("layout") == "normal")
    command("wtype", "-M", "ctrl", "-M", "shift", "-k", "f", "-m", "shift", "-m", "ctrl")
    wait_for(lambda current: current.get("layout") == "home")
    command("wtype", "-k", "Down")
    first = wait_for(lambda current: current.get("home", {}).get("focusedTile", "").startswith("result:"))
    command("wtype", "-k", "Right")
    wait_for(lambda current: current.get("home", {}).get("focusedTile") not in ("", first["home"]["focusedTile"]))
    print("Overwhelmed? toggle (Ctrl+Shift+F) and arrow navigation across the command grid work.")

    # Inline calculator: answer badge + counter, telemetry keeps sampling.
    call("search", "24 * 7")
    calculated = wait_for(lambda current: current["home"]["apps"]["calculator"] == "168")
    assert calculated["rows"][0]["label"] == "168", calculated["rows"][:2]
    assert "↵ copies 168" in calculated["home"]["apps"]["counter"], calculated["home"]["apps"]
    assert calculated["home"]["apps"]["shown"] <= calculated["home"]["apps"]["cap"], calculated["home"]["apps"]
    assert calculated["home"]["sampling"] and calculated["home"]["overflowY"] is False, calculated["home"]
    call("search", "")
    wait_for(lambda current: not current["home"]["apps"]["calculator"])
    print("Inline calculator (↵ copies the answer) and shared search work while telemetry stays live.")

    open_menu("setup")
    routed = wait_for(lambda current: current.get("route") == "setup" and current.get("layout") == "home")
    assert routed["savedFullscreen"] and routed["home"]["header"] == "SETUP", routed["home"]["header"]
    assert call("toggleHome") == "normal"
    wait_for(lambda current: current.get("route") == "setup" and current.get("layout") == "normal")
    assert call("toggleHome") == "home"
    wait_for(lambda current: current.get("route") == "setup" and current.get("layout") == "home")
    print("Other menu routes open in Home; the layout toggle keeps the route.")

    # Preferences that must survive a shell restart.
    hidden = "network" not in original["hiddenTiles"]
    if hidden:
        call("toggleTile", "network")
    wait_for(lambda current: "network" in current.get("hiddenTiles", []))
    glass = original["glassMode"]
    assert action("glass") == ("solid" if glass else "glass")
    wait_for(lambda current: current["glassMode"] is (not glass) and current["home"]["glassMode"] is (not glass))
    hardware = original.get("hardware", {"tempUnit": "C", "pollInterval": 1.2})
    temp = "F" if hardware["tempUnit"] == "C" else "C"
    poll = 2.5 if hardware["pollInterval"] == 1.2 else 1.2
    assert action("hardware:temp:" + temp) == temp
    assert action("hardware:poll:" + str(poll)) == str(poll)
    wait_for(lambda current: current["hardware"] == {"tempUnit": temp, "pollInterval": poll}
             and current["home"]["telemetry"]["tempUnit"] == temp and current["home"]["telemetry"]["interval"] == poll)
    command("omarchy-shell", "shell", "hide", "omarchy.menu")
    open_menu()
    assert "network" in state()["hiddenTiles"]

    hide_started = time.monotonic()
    command("omarchy-shell", "shell", "hide", "omarchy.menu")
    closed = wait_for(lambda current: not current.get("opened") and not current["home"]["sampling"]
                      and not current["home"]["workspaces"]["running"])
    assert time.monotonic() - hide_started < 1.5, "background helpers kept running after Home closed"
    open_menu()
    print("Telemetry and the workspace watcher stop when Home closes.")

    # Currently Playing: MPRIS metadata and transport via a silent fixture.
    fixture = subprocess.Popen([sys.executable, "-B", str(ROOT / "tests/control_mpris_fixture.py")], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    assert fixture.stdout.readline().strip() == "ready"
    wait_for(lambda current: current.get("home", {}).get("playerCount", 0) >= 1)
    call("paneAction", "player:" + FIXTURE)
    wait_for(lambda current: (current.get("home", {}).get("player") or {}).get("dbusName") == FIXTURE
             and (current.get("home", {}).get("player") or {}).get("canPlayPause"))
    assert call("paneAction", "media:playPause") == "ok"
    playing = wait_for(lambda current: (current.get("home", {}).get("player") or {}).get("playing") is True
                       and current["home"]["media"]["vinylRunning"])
    shown = playing["home"]["media"]
    assert shown["visible"] is True and shown["height"] == expected and shown["notificationsY"] >= expected, shown
    if not initially_active:
        assert shown["notificationsY"] > idle_notifications_y, shown
    # Shuffle and repeat round-trip through MPRIS (the fixture's properties are writable).
    assert call("paneAction", "media:shuffle") == "ok"
    wait_for(lambda current: current["home"]["player"]["shuffle"] is True)
    assert call("paneAction", "media:loop") == "ok"
    wait_for(lambda current: current["home"]["player"]["loop"] == "playlist")
    assert call("paneAction", "media:loop:track") == "ok"
    wait_for(lambda current: current["home"]["player"]["loop"] == "track")
    assert call("paneAction", "media:loop:none") == "ok" and call("paneAction", "media:shuffle") == "ok"
    wait_for(lambda current: current["home"]["player"]["loop"] == "none" and current["home"]["player"]["shuffle"] is False)
    assert call("paneAction", "media:loop:bogus") == "unavailable"
    assert call("paneAction", "media:next") == "ok"
    wait_for(lambda current: (current.get("home", {}).get("player") or {}).get("title") == "Dicey Home test track 2")
    assert call("paneAction", "media:seek:30") == "ok"
    wait_for(lambda current: (current.get("home", {}).get("player") or {}).get("position", 0) >= 29.9)
    assert call("paneAction", "media:playPause") == "ok"
    wait_for(lambda current: (current.get("home", {}).get("player") or {}).get("playing") is False
             and not current["home"]["media"]["vinylRunning"])
    paused = state()["home"]["media"]
    assert paused["visible"] is True and paused["height"] == expected and paused["notificationsY"] >= expected, paused
    if not initially_active:
        assert paused["notificationsY"] > idle_notifications_y, paused
    print("Currently Playing: metadata, playback, track switching, seek, shuffle / repeat round-trip, vinyl spin gating, fixed height and hide-when-idle verified.")

    command("omarchy-shell", "shell", "hide", "omarchy.menu")
    command("omarchy", "restart", "shell")
    time.sleep(2.5)
    restored = open_menu()
    assert restored["layout"] == "home" and "network" in restored["hiddenTiles"], restored
    assert restored["glassMode"] is (not glass) and restored["home"]["glassMode"] is (not glass), restored
    assert restored["hardware"] == {"tempUnit": temp, "pollInterval": poll}, restored["hardware"]
    assert restored["workspaceLabels"].get(str(first_ws)) == "verify label", restored["workspaceLabels"]
    assert "focusTimer" not in restored and not any(key.startswith("focus") for key in layout_file(restored)), layout_file(restored)
    command("omarchy-shell", "shell", "hide", "omarchy.menu")
    command("omarchy-shell", "shell", "summon", "omarchy.menu", '{"mode":"select","options":["One","Two"],"width":360}')
    compact = wait_for(lambda current: current.get("layout") == "compact")
    assert compact["width"] < compact["screenWidth"] and compact["savedFullscreen"], compact
    print("Layout, glass, workspace labels, temperature unit and poll rate survive restart; selection dialogs remain compact.")
finally:
    # Each cleanup step is guarded on its own: one failure never skips the rest.
    cleanup_errors = []

    def attempt(name, step):
        try:
            step()
        except Exception as error:  # noqa: BLE001 - report every failed step, keep cleaning up
            cleanup_errors.append(f"{name}: {error!r}")

    def stop_fixture():
        if fixture:
            fixture.terminate()
            try:
                fixture.communicate(timeout=5)
            except subprocess.TimeoutExpired:
                fixture.kill()
                fixture.communicate(timeout=5)

    def restore_tiles():
        current = state()
        for tile in set(current["hiddenTiles"]) ^ set(original["hiddenTiles"]):
            call("toggleTile", tile)

    def restore_glass():
        if state()["glassMode"] != original["glassMode"]:
            action("glass")

    def restore_hardware():
        saved = original.get("hardware")
        if saved:
            action("hardware:temp:" + saved["tempUnit"])
            action("hardware:poll:" + str(saved["pollInterval"]))

    def restore_labels():
        if labels_before is not None:
            labels = state().get("workspaceLabels") or {}
            for key in set(labels) | set(labels_before):
                if labels.get(key) != labels_before.get(key):
                    action(f"ws:label:{key}:{labels_before.get(key, '')}")

    def restore_fullscreen():
        if state()["savedFullscreen"] != original["savedFullscreen"]:
            call("toggleHome")

    attempt("stop MPRIS fixture", stop_fixture)
    attempt("hide menu", lambda: command("omarchy-shell", "shell", "hide", "omarchy.menu"))
    if original:
        attempt("reopen menu", open_menu)
        attempt("restore tiles", restore_tiles)
        attempt("restore glass", restore_glass)
        attempt("restore hardware settings", restore_hardware)
        attempt("restore workspace labels", restore_labels)
        attempt("restore Home layout", restore_fullscreen)
        attempt("hide menu", lambda: command("omarchy-shell", "shell", "hide", "omarchy.menu"))
    if cleanup_errors:
        print("Cleanup problems (state may need a manual check):\n  " + "\n  ".join(cleanup_errors), file=sys.stderr)
