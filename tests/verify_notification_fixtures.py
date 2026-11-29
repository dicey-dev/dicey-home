"""Native UI proof with isolated notification state in the existing shell.

Run with NO active dev session. Temporarily stages a real runtime source
snapshot via scripts/dev.py, substituting only a test NotificationStore. Real
notification service/data are never called. No second Quickshell is launched.
"""
import importlib.util
import json
import os
from pathlib import Path
import selectors
import shutil
import signal
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("dev", ROOT / "scripts/dev.py")
dev = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dev)


def command(*args):
    # A shell restart alone can take over ten seconds.
    timeout = 60 if args[:2] == ("omarchy", "restart") else 15
    return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout).stdout.strip()


def call(method, argument=""):
    return command("omarchy-shell", "shell", "call", "dicey.home.dev", method, argument)


def shot(variable):
    if os.environ.get(variable):
        time.sleep(.4)
        command("grim", os.environ[variable])


def settle():
    """The feed once queued input has been handled: unchanged for half a second."""
    previous, since = None, time.monotonic()
    deadline = since + 15
    while time.monotonic() < deadline:
        feed = json.loads(call("inspect"))["home"]["notificationView"]["feed"]
        if feed != previous:
            previous, since = feed, time.monotonic()
        elif time.monotonic() - since > .5:
            return feed
        time.sleep(.05)
    raise AssertionError(previous)


def wait(predicate):
    deadline = time.monotonic() + 15
    state = {}
    while time.monotonic() < deadline:
        try:
            state = json.loads(call("inspect"))
            if predicate(state):
                return state
        except (ValueError, subprocess.SubprocessError):
            pass
        time.sleep(.05)
    raise AssertionError(state)


if (Path.home() / ".local/state/omarchy/development/dicey.home.json").exists():
    raise SystemExit("Stop the active dev session before running isolated fixtures.")

with tempfile.TemporaryDirectory(prefix="dicey-notification-ui-", dir="/tmp/opencode") as directory:
    source = Path(directory)
    for relative, data in dev.snapshot(ROOT).items():
        path = source / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    (source / "home/NotificationStore.qml").write_bytes((ROOT / "tests/notification_store_fixture.qml").read_bytes())
    (source / "scripts").mkdir()
    shutil.copy2(ROOT / "scripts/dev.py", source / "scripts/dev.py")
    process = subprocess.Popen(["python3", "-B", str(source / "scripts/dev.py"), "start"],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    selector = selectors.DefaultSelector()
    selector.register(process.stdout, selectors.EVENT_READ)
    try:
        deadline = time.monotonic() + 40
        startup = []
        while time.monotonic() < deadline:
            if selector.select(timeout=1):
                line = process.stdout.readline()
                startup.append(line)
                if "Development active:" in line:
                    break
                if not line:
                    raise AssertionError("Development fixture failed to start: " + "".join(startup))
        else:
            raise AssertionError("Development fixture startup timed out")
        command("omarchy", "restart", "shell")
        wait(lambda s: s["notifications"].get("count") == 60)
        command("omarchy-shell", "shell", "summon", "dicey.home.dev", '{"menu":"root","view":"notifications"}')
        state = wait(lambda s: s.get("home", {}).get("notificationView", {}).get("focused"))
        groups = state["notifications"]["groups"]
        assert groups[0] == "app:synthetic-mail" and "site:news.example.com" in groups and "webapp:web.whatsapp.com" in groups, groups
        keys = state["notifications"]["keys"]
        assert keys[0] == "synthetic-0" and keys[1] == "synthetic-4", keys  # Grouped, newest first.
        feed = state["home"]["notificationView"]["feed"]
        assert feed["items"] == ["group:" + g for g in groups] and feed["expanded"] == [], feed
        assert feed["currentKey"] == "group:app:synthetic-mail", feed
        print("PASS grouping: apps, browser sites and web apps form newest-first groups, all collapsed by default.")
        shot("DICEY_FIXTURE_COLLAPSED_SCREENSHOT")
        command("wtype", "-k", "Return")  # Opens the selected group.
        feed = wait(lambda s: s["home"]["notificationView"]["feed"]["expanded"] == ["app:synthetic-mail"])["home"]["notificationView"]["feed"]
        assert feed["items"][1:3] == ["synthetic-0", "synthetic-4"] and feed["items"][16] == "group:" + groups[1], feed["items"]
        assert call("paneAction", "notifications:expand:site:news.example.com") == "ok"
        for bad in ("expand:__proto__", "expand:app:missing", "collapse:toString"):
            assert call("paneAction", "notifications:" + bad) == "unavailable", bad
        # The payload focuses the feed itself. Read older entries, then arrive.
        command("wtype", "-k", "Right", "-k", "Down")  # Right enters the open group.
        wait(lambda s: s["home"]["notificationView"]["feed"]["currentKey"] == "synthetic-4")
        command("wtype", "-k", "Next")
        before = settle()
        assert before["topKey"] not in ("", "group:app:synthetic-mail") and before["pinned"] == "app:synthetic-mail", before
        shot("DICEY_FIXTURE_EXPANDED_SCREENSHOT")
        call("paneAction", "notifications:dndOn")  # Fixture-only arrival + live-to-history update.
        after = wait(lambda s: s["notifications"]["count"] == 61)["home"]["notificationView"]["feed"]
        assert after["topKey"] == before["topKey"] and abs(after["offset"] - before["offset"]) < 1, (before, after)
        assert after["currentKey"] == before["currentKey"] and after["items"][0] == "group:app:synthetic-arrival", (before, after)
        print("PASS native scroll/current-key preservation and pinned group header across arrival + live-to-history update.")
        # Delete removes the selected entry; Left collapses its group onto the
        # header; Delete on a collapsed header clears the group.
        selected = after["currentKey"]
        successor = after["items"][after["items"].index(selected) + 1]
        command("wtype", "-k", "Delete")
        state = wait(lambda s: s["notifications"]["count"] == 60)
        assert selected not in state["notifications"]["keys"], state["notifications"]
        assert state["home"]["notificationView"]["feed"]["currentKey"] == successor, (successor, state["home"]["notificationView"]["feed"])
        command("wtype", "-k", "Left")
        feed = wait(lambda s: "app:synthetic-mail" not in s["home"]["notificationView"]["feed"]["expanded"])["home"]["notificationView"]["feed"]
        assert feed["currentKey"] == "group:app:synthetic-mail", feed
        command("wtype", "-k", "Delete")
        state = wait(lambda s: "app:synthetic-mail" not in s["notifications"]["groups"])
        current = state["home"]["notificationView"]["feed"]["currentKey"]
        assert current.startswith("group:"), current
        # Shift+Delete on an entry clears its group.
        target = current[6:]
        assert call("paneAction", "notifications:expand:" + target) == "ok"
        command("wtype", "-k", "Down")
        wait(lambda s: s["home"]["notificationView"]["feed"]["currentKey"] in s["notifications"]["keys"])
        command("wtype", "-M", "shift", "-k", "Delete", "-m", "shift")
        state = wait(lambda s: target not in s["notifications"]["groups"])
        assert target not in state["home"]["notificationView"]["feed"]["expanded"], state["home"]["notificationView"]["feed"]
        print("PASS keyboard: Delete removes an entry, Left collapses, Delete on a collapsed header and Shift+Delete clear a group.")
        assert call("paneAction", "notifications:remove:missing") == "unavailable"
        assert call("paneAction", "notifications:clearGroup:app:missing") == "unavailable"
        assert call("paneAction", "notifications:clearGroup:__proto__") == "unavailable"
        first = state["notifications"]["keys"][0]
        assert call("paneAction", "notifications:remove:" + first) == "ok"
        site = next(g for g in state["notifications"]["groups"] if g.startswith(("site:", "webapp:")))
        assert call("paneAction", "notifications:clearGroup:" + site) == "ok"
        state = wait(lambda s: site not in s["notifications"]["groups"])
        assert first not in state["notifications"]["keys"]
        call("paneAction", "notifications:dndOff")
        wait(lambda s: s["notifications"]["dnd"] is False)
        shot("DICEY_FIXTURE_SCREENSHOT")
        assert call("paneAction", "notifications:clearAll") == "ok"
        state = wait(lambda s: s["notifications"]["count"] == 0)
        assert state["notifications"]["total"] == 61 and call("paneAction", "notifications:clearAll") == "unavailable"
        print("PASS isolated per-entry/group/all removal, DND toggle and empty state; fixture rows are only hidden.")
        shot("DICEY_FIXTURE_EMPTY_SCREENSHOT")
    finally:
        command("omarchy-shell", "shell", "hide", "dicey.home.dev")
        process.send_signal(signal.SIGTERM)
        output, _ = process.communicate(timeout=40)
        selector.close()
        assert process.returncode == 0, output
        command("omarchy", "restart", "shell")
        print("Fixture dev activation restored; real notification service was not called.")
