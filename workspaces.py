#!/usr/bin/env python3
"""Hyprland workspace snapshots and validated window/workspace actions for Dicey Home.

Read side: Hyprland 0.56 `.socket.sock` JSON queries plus Omarchy's per-monitor
workspace blocks (`monitors/workspaces`, `monitor-workspaces` before Omarchy 4.6) and per-workspace modes
(`workspace-layouts/<id>.lua`, `default.lua`). Write side: `hyprctl dispatch` /
`hyprctl eval` with fixed Lua templates. Untrusted request values never reach
Lua unless they match a strict pattern and the latest snapshot.

  --snapshot [--fixture PATH]   print one v1 snapshot and exit
  --watch [--fixture PATH]      stream changed snapshots; read JSON actions on stdin
  --action JSON [--fixture PATH] run one action (dry run with a fixture)

Requests are {"rid": N, "op": "...", ...}; results are
{"type": "result", "id": N, "ok": bool, "error": "", "newWorkspace": int|null}.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import queue
import re
import selectors
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time

VERSION = 1
SLOTS = 10
MODES = ("dwindle", "floating", "scrolling")  # Omarchy 4.6 toggle order: `next` steps forward, `back` reverse
IGNORED_EVENTS = frozenset({"openlayer", "closelayer", "activelayout", "screencast", "screencastv2", "bell", "submap"})
DEBOUNCE = 0.04
MAX_WAIT = 0.16
FORCE_AFTER_ACTION = 0.12
RETRY = 1.0
ADDRESS = re.compile(r"^0x[0-9a-f]{1,16}$")
SPECIAL = re.compile(r"^[a-z0-9_-]{1,32}$")
MONITOR = re.compile(r"^[A-Za-z0-9._-]{1,64}$")
NAMED = re.compile(r"^[A-Za-z0-9._-]{1,64}$")  # a named workspace Home may switch to (WorkspaceModel.js NAMED)
LUA_SAFE = re.compile(r"^[A-Za-z0-9:._-]{1,80}$")
MINIMIZED_TAG = re.compile(r"^omarchy-minimized-from-([1-9][0-9]{0,8})\*?$")
TOGGLE = "omarchy-hyprland-workspace-layout-toggle"
STALE_MARK = "dicey-stale"


class IpcUnavailable(Exception):
    pass


class ActionError(Exception):
    pass


# ---------------------------------------------------------------- reading

def state_dir():
    # Omarchy's Lua side writes under paths.state_home; the shell scripts honour XDG_STATE_HOME.
    return Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "omarchy"


def socket_dir():
    runtime, signature = os.environ.get("XDG_RUNTIME_DIR"), os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not runtime or not signature or "/" in signature:
        return None
    return Path(runtime) / "hypr" / signature


class Wakeup:
    """A self-pipe that interrupts blocking socket I/O: set() from a signal handler or any thread."""

    def __init__(self):
        self.read_fd, self.write_fd = os.pipe()
        os.set_blocking(self.read_fd, False)
        os.set_blocking(self.write_fd, False)
        self.flag = threading.Event()

    def set(self):
        self.flag.set()
        try:
            os.write(self.write_fd, b"x")
        except OSError:  # pipe full or closed: already awake
            pass

    def is_set(self):
        return self.flag.is_set()

    def close(self):
        for fd in (self.read_fd, self.write_fd):
            try:
                os.close(fd)
            except OSError:
                pass


def request(command, path=None, timeout=1.0, cancel=None):
    """One Hyprland request socket round trip; raises IpcUnavailable on any transport failure.

    The whole round trip shares one `timeout` deadline, and a set `cancel` Wakeup aborts it at once,
    so a stalled compositor never holds the watcher past shutdown.
    """
    path = path or (socket_dir() / ".socket.sock" if socket_dir() else None)
    if not path:
        raise IpcUnavailable("no Hyprland instance")
    if cancel is not None and cancel.is_set():
        raise IpcUnavailable("cancelled")
    deadline = time.monotonic() + timeout
    chunks = []
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client, selectors.DefaultSelector() as selector:
            client.setblocking(False)
            if cancel is not None:
                selector.register(cancel.read_fd, selectors.EVENT_READ, "cancel")

            def wait(events):
                selector.register(client, events, "socket")
                try:
                    while True:
                        left = deadline - time.monotonic()
                        if left <= 0:
                            raise IpcUnavailable("timed out")
                        for key, _ in selector.select(left):
                            if key.data == "cancel":
                                raise IpcUnavailable("cancelled")
                            return
                finally:
                    selector.unregister(client)

            try:
                client.connect(str(path))
            except (BlockingIOError, InterruptedError):
                wait(selectors.EVENT_WRITE)
                code = client.getsockopt(socket.SOL_SOCKET, socket.SO_ERROR)
                if code:
                    raise OSError(code, os.strerror(code))
            payload = command.encode()
            while payload:
                try:
                    payload = payload[client.send(payload):]
                except (BlockingIOError, InterruptedError):
                    wait(selectors.EVENT_WRITE)
            while True:
                try:
                    chunk = client.recv(65536)
                except (BlockingIOError, InterruptedError):
                    wait(selectors.EVENT_READ)
                    continue
                if not chunk:
                    break
                chunks.append(chunk)
    except OSError as error:
        raise IpcUnavailable(str(error)) from error
    try:
        return json.loads(b"".join(chunks).decode("utf-8", "replace"))
    except ValueError as error:
        raise IpcUnavailable("bad reply to " + command) from error


def read_text(path, limit=65536):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            return handle.read(limit)
    except OSError:
        return None


def gather(path=None, cancel=None):
    """Raw Hyprland + Omarchy state in the same shape fixtures use."""
    raw = {}
    for key, command in (("monitors", "j/monitors all"), ("workspaces", "j/workspaces"), ("clients", "j/clients"),
                         ("activewindow", "j/activewindow"), ("activeworkspace", "j/activeworkspace"),
                         ("version", "j/version")):
        raw[key] = request(command, path, cancel=cancel)
    state = state_dir()
    raw["monitorWorkspaces"] = read_text(state / "monitors" / "workspaces")
    if raw["monitorWorkspaces"] is None:  # Omarchy < 4.6
        raw["monitorWorkspaces"] = read_text(state / "monitor-workspaces")
    layouts = {}
    for workspace in raw["workspaces"] if isinstance(raw["workspaces"], list) else []:
        identifier = workspace.get("id") if isinstance(workspace, dict) else None
        if isinstance(identifier, int) and not isinstance(identifier, bool) and identifier >= 1:
            text = read_text(state / "workspace-layouts" / f"{identifier}.lua", 4096)
            if text is not None:
                layouts[str(identifier)] = text
    default = read_text(state / "workspace-layouts" / "default.lua", 4096)
    if default is not None:
        layouts["default"] = default
    raw["layouts"] = layouts
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "hypr"
    raw["lua"] = (config / "hyprland.lua").exists()
    raw["layoutToggle"] = bool(shutil.which(TOGGLE))
    return raw


def load_fixture(path):
    with open(path, encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValueError("fixture must be an object")
    return value


# ---------------------------------------------------------------- normalization

def integer(value, default=0):
    if isinstance(value, bool):
        return default
    if isinstance(value, int):
        return value
    if isinstance(value, float) and value == value and abs(value) < 1e12:
        return int(round(value))
    return default


def number(value, default=0.0):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value != value or abs(value) > 1e12:
        return default
    return value


def clean(value, limit):
    """Plain text without control or bidi-override characters."""
    if not isinstance(value, str):
        return ""
    return "".join(c for c in value[:limit] if ord(c) >= 32 and not 0x7f <= ord(c) <= 0x9f
                   and not 0x202a <= ord(c) <= 0x202e and not 0x2066 <= ord(c) <= 0x2069)


def listed(value):
    return value if isinstance(value, list) else []


def logical_size(width, height, scale, transform):
    scale = number(scale, 1.0) or 1.0
    width, height = round(integer(width) / scale), round(integer(height) / scale)
    return (height, width) if integer(transform) % 2 else (width, height)


def parse_blocks(text):
    """monitors/workspaces lines: block<TAB>connector<TAB>identity -> ({connector: block}, {identity: block})."""
    by_connector, by_identity = {}, {}
    for line in (text or "").splitlines():
        match = re.fullmatch(r"(\d{1,4})\t([^\t]*)\t(.+)", line)
        if match:
            block = int(match[1])
            if match[2]:
                by_connector[match[2]] = block
            by_identity.setdefault(match[3], block)
    return by_connector, by_identity


def file_mode(text, key):
    match = re.search(key + r'\s*=\s*"([a-z]*)"', text or "")
    return match[1] if match and match[1] in MODES else None


def resolve_mode(identifier, tiled, layouts):
    """omarchy-hyprland-workspace-layout-current: own file, then default.lua, then tiledLayout, then dwindle."""
    layouts = layouts if isinstance(layouts, dict) else {}
    if identifier >= 1:
        mode = file_mode(layouts.get(str(identifier)), "mode")
        if mode:
            return mode
        mode = file_mode(layouts.get("default"), "default")
        if mode:
            return mode
    return tiled if tiled in MODES else "dwindle"


def special_name(name):
    return name[len("special:"):] if isinstance(name, str) and name.startswith("special:") else ""


def named_label(name):
    """Bare name of a named workspace: "name:notes" or "notes" -> "notes"."""
    return name[len("name:"):] if isinstance(name, str) and name.startswith("name:") else (name or "")


def display_number(workspace):
    """The one display-number projection (WorkspaceModel.js `displayNumber`): an own-block workspace shows
    its slot, a guest (or out-of-block) workspace its raw id, a named workspace no number (None)."""
    if workspace["id"] < 1:
        return None
    return workspace["id"] if workspace["guest"] or workspace["slot"] is None else workspace["slot"]


def workspace_order(workspace, lane=0):
    """Sort key strictly by displayed number (1, 1, 2, ... 10, 21; never "1, 10, 2" or insertion order);
    ties by numeric id, then monitor reading order (`lane`); named workspaces last, alphabetically."""
    number = display_number(workspace)
    if number is None:
        return (1, 0, 0, lane, named_label(workspace["name"]))
    return (0, number, workspace["id"], lane, "")


def normalize(raw):
    """Raw IPC/fixture state -> v1 snapshot (without seq)."""
    raw = raw if isinstance(raw, dict) else {}
    monitors_raw = [item for item in listed(raw.get("monitors")) if isinstance(item, dict)]
    workspaces_raw = [item for item in listed(raw.get("workspaces")) if isinstance(item, dict)]
    clients_raw = [item for item in listed(raw.get("clients")) if isinstance(item, dict)]
    active_window = raw.get("activewindow") if isinstance(raw.get("activewindow"), dict) else {}
    active_workspace = raw.get("activeworkspace") if isinstance(raw.get("activeworkspace"), dict) else {}
    version = raw.get("version") if isinstance(raw.get("version"), dict) else {}
    layouts = raw.get("layouts") if isinstance(raw.get("layouts"), dict) else {}
    by_connector, by_identity = parse_blocks(raw.get("monitorWorkspaces"))

    names_by_id = {integer(m.get("id"), -1): clean(m.get("name"), 64) for m in monitors_raw}
    enabled = [m for m in monitors_raw if not m.get("disabled") and str(m.get("mirrorOf") or "none") == "none"
               and clean(m.get("name"), 64)]
    enabled.sort(key=lambda m: (integer(m.get("y")), integer(m.get("x")), clean(m.get("name"), 64)))

    # Blocks: Omarchy's state file by connector, then by identity (description), then
    # inferred from the visible workspace, then the lowest unused block.
    blocks, used = {}, set()
    for monitor in enabled:
        name = clean(monitor.get("name"), 64)
        block = by_connector.get(name)
        if block is None:
            block = by_identity.get(clean(monitor.get("description"), 160) or name)
        if block is not None and block not in used:
            blocks[name] = block
            used.add(block)
    for monitor in enabled:
        name = clean(monitor.get("name"), 64)
        if name in blocks:
            continue
        active = integer((monitor.get("activeWorkspace") or {}).get("id"), 0)
        guess = (active - 1) // SLOTS if active >= 1 else None
        if guess is None or guess in used:
            guess = 0  # Omarchy's free_block(): skip blocks any known monitor owns.
            while guess in used or guess in by_identity.values() or guess in by_connector.values():
                guess += 1
        blocks[name] = guess
        used.add(guess)

    focused_monitor = next((clean(m.get("name"), 64) for m in enabled if m.get("focused")), "")
    focused_workspace = integer(active_workspace.get("id"), 0)
    focused_window = active_window.get("address") if isinstance(active_window.get("address"), str) else ""
    if not ADDRESS.fullmatch(focused_window):
        focused_window = ""

    monitors, visible = [], set()
    for monitor in enabled:
        name = clean(monitor.get("name"), 64)
        width, height = logical_size(monitor.get("width"), monitor.get("height"), monitor.get("scale"), monitor.get("transform"))
        reserved = monitor.get("reserved") if isinstance(monitor.get("reserved"), list) else []
        reserved = [integer(value) for value in reserved[:4]] + [0] * (4 - len(reserved[:4]))
        active = integer((monitor.get("activeWorkspace") or {}).get("id"), 0)
        visible.add(active)
        monitors.append({"name": name, "description": clean(monitor.get("description"), 160),
                         "x": integer(monitor.get("x")), "y": integer(monitor.get("y")),
                         "width": width, "height": height, "scale": number(monitor.get("scale"), 1.0),
                         "transform": integer(monitor.get("transform")),
                         "refresh": round(number(monitor.get("refreshRate")), 2), "reserved": reserved,
                         "focused": bool(monitor.get("focused")), "block": blocks[name], "activeWorkspace": active,
                         "special": special_name((monitor.get("specialWorkspace") or {}).get("name"))})
    order = {monitor["name"]: index for index, monitor in enumerate(monitors)}
    block_of = {monitor["name"]: monitor["block"] for monitor in monitors}

    workspaces, specials = [], {}
    for workspace in workspaces_raw:
        identifier = integer(workspace.get("id"), 0)
        raw_name = workspace.get("name")
        # Preserve more than NAMED's 64-char cap so overly long names are never truncated into valid ones.
        name = clean(raw_name, 128)
        count = max(0, integer(workspace.get("windows")))
        special = special_name(name)
        if special:
            specials[special] = {"name": special, "windows": count, "liveOn": "", "always": special == "scratchpad"}
            continue
        if identifier == 0:
            continue
        monitor = clean(workspace.get("monitor"), 64)
        tiled = clean(workspace.get("tiledLayout"), 32)
        if identifier >= 1:
            slot, block = (identifier - 1) % SLOTS + 1, (identifier - 1) // SLOTS
            guest = block_of.get(monitor) != block
        else:  # named workspace: no slot, never part of a block
            slot, block, guest = None, None, True
        workspaces.append({"id": identifier, "name": name, "monitor": monitor, "slot": slot, "block": block,
                           "guest": guest, "mode": resolve_mode(identifier, tiled, layouts),
                           "tiledLayout": tiled, "windows": count, "hasFullscreen": bool(workspace.get("hasfullscreen")),
                           "active": identifier in visible, "focused": identifier == focused_workspace})
    workspaces.sort(key=lambda w: workspace_order(w, order.get(w["monitor"], len(order))))

    specials.setdefault("scratchpad", {"name": "scratchpad", "windows": 0, "liveOn": "", "always": True})
    for monitor in monitors:
        if monitor["special"] and monitor["special"] in specials:
            specials[monitor["special"]]["liveOn"] = monitor["name"]
    specials = sorted(specials.values(), key=lambda s: (not s["always"], s["name"]))

    windows = []
    for client in clients_raw:
        address = client.get("address")
        if client.get("mapped") is False or not isinstance(address, str) or not ADDRESS.fullmatch(address):
            continue
        at = client.get("at") if isinstance(client.get("at"), list) and len(client.get("at")) == 2 else [0, 0]
        size = client.get("size") if isinstance(client.get("size"), list) and len(client.get("size")) == 2 else [0, 0]
        workspace = client.get("workspace") if isinstance(client.get("workspace"), dict) else {}
        special = special_name(workspace.get("name"))
        minimized = None
        if special == "minimized":
            for tag in listed(client.get("tags")):
                match = MINIMIZED_TAG.fullmatch(tag) if isinstance(tag, str) else None
                if match:
                    minimized = int(match[1])
        # A one-member group is still a group to Hyprland (the Group toggle lights up); only
        # groups of two or more get the ⧉N badge and group i/n chip.
        group = [value for value in listed(client.get("grouped")) if isinstance(value, str) and ADDRESS.fullmatch(value)]
        windows.append({"address": address, "workspace": integer(workspace.get("id"), 0), "special": special,
                        "monitor": names_by_id.get(integer(client.get("monitor"), -1), ""),
                        "class": clean(client.get("class"), 128), "title": clean(client.get("title"), 256),
                        "x": integer(at[0]), "y": integer(at[1]), "w": integer(size[0]), "h": integer(size[1]),
                        "floating": bool(client.get("floating")), "fullscreen": max(0, min(3, integer(client.get("fullscreen")))),
                        "pinned": bool(client.get("pinned")), "group": group,
                        "hidden": bool(client.get("hidden")), "focusHistory": integer(client.get("focusHistoryID"), -1),
                        "pid": integer(client.get("pid"), -1), "minimizedFrom": minimized})
    windows.sort(key=lambda w: (bool(w["special"]), w["special"], w["workspace"], w["x"], w["y"], w["address"]))

    if focused_window and not any(w["address"] == focused_window for w in windows):
        focused_window = ""
    return {"type": "snapshot", "v": VERSION, "ok": True, "error": "",
            "hyprland": {"version": clean(version.get("version") or version.get("tag"), 32), "lua": bool(raw.get("lua"))},
            "caps": {"omarchyWorkspaces": bool(by_connector or by_identity), "layoutToggle": bool(raw.get("layoutToggle"))},
            "focus": {"monitor": focused_monitor, "workspace": focused_workspace, "window": focused_window},
            "monitors": monitors, "workspaces": workspaces, "specials": specials, "windows": windows}


def error_snapshot(error="ipc-unavailable"):
    return {"type": "snapshot", "v": VERSION, "ok": False, "error": error}


def content_hash(snapshot):
    body = {key: value for key, value in snapshot.items() if key != "seq"}
    return hashlib.sha256(json.dumps(body, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


# ---------------------------------------------------------------- actions

def lua(value):
    """A Lua string literal for a value that already passed validation; refuses anything else."""
    value = str(value)
    if not LUA_SAFE.fullmatch(value):
        raise ActionError("invalid-value")
    return '"' + value + '"'


def dispatch(expression):
    return ["hyprctl", "dispatch", expression]


def evaluate(*statements):
    return ["hyprctl", "eval", "; ".join(statements)]


def target(address):
    return "window = " + lua("address:" + address)


def stale_unless(condition):
    """A Lua statement that aborts the eval (hyprctl exits non-zero) unless `condition` holds."""
    return f"if not ({condition}) then error({lua(STALE_MARK)}) end"


def guard_workspace(identifier):
    """Fails unless Hyprland's active workspace is `identifier` right now."""
    return evaluate("local active = hl.get_active_workspace()", stale_unless(f"active and active.id == {int(identifier)}"))


def preserving_view(window_lua, statements):
    """Run `statements` without leaving any visible trace of focus: the monitor of `window_lua`
    keeps the workspace it showed, the cursor position and the focused window (or monitor) are
    restored if a dispatcher moved them. One atomic eval, so nothing flickers in between.

    Order matters: workspace, then cursor, then focus last. Warping the cursor under
    `follow_mouse` can refocus whatever window is under the pointer, so focus is restored after it."""
    return ["local focus_before = hl.get_active_window()",
            "local focus_address = focus_before and focus_before.address or \"\"",
            "local monitor_before = hl.get_active_monitor()",
            "local monitor_name = monitor_before and monitor_before.name or \"\"",
            f"local home = {window_lua}.monitor",
            "local shown = home and home.active_workspace and home.active_workspace.id or 0",
            "local cursor = hl.get_cursor_pos()",
            *statements,
            f"local after = {window_lua}",
            "local now = after and after.monitor",
            "if shown ~= 0 and now and now.active_workspace and now.active_workspace.id ~= shown then "
            "hl.dispatch(hl.dsp.focus({ workspace = tostring(shown) })) end",
            "local cursor_after = hl.get_cursor_pos()",
            "if cursor and cursor_after and (math.abs(cursor_after.x - cursor.x) > 0.5 or math.abs(cursor_after.y - cursor.y) > 0.5) then "
            "hl.dispatch(hl.dsp.cursor.move({ x = cursor.x, y = cursor.y })) end",
            "local active = hl.get_active_window()",
            "if focus_address ~= \"\" and (not active or active.address ~= focus_address) then "
            "hl.dispatch(hl.dsp.focus({ window = \"address:\" .. focus_address })) "
            "elseif focus_address == \"\" and monitor_name ~= \"\" then local m = hl.get_active_monitor() "
            "if m and m.name ~= monitor_name then hl.dispatch(hl.dsp.focus({ monitor = monitor_name })) end end"]


class Planner:
    """Validates one action against a snapshot and returns the argv commands to run."""

    def __init__(self, snapshot):
        if not snapshot or not snapshot.get("ok"):
            raise ActionError("ipc-unavailable")
        self.snapshot = snapshot
        self.monitors = {m["name"]: m for m in snapshot["monitors"]}
        self.workspaces = {w["id"]: w for w in snapshot["workspaces"]}
        self.windows = {w["address"]: w for w in snapshot["windows"]}
        self.specials = {s["name"]: s for s in snapshot["specials"]}
        self.new_workspace = None
        self.move_check = None  # (id, source monitor, destination monitor) for moveWorkspace
        # Commands perform() runs after the plan whatever happened to it (success, failure or stale):
        # setLayout's restoration of the monitor's workspace and of the focused window/monitor.
        self.cleanup = []

    # validation ------------------------------------------------------
    def window(self, request):
        address = request.get("address")
        if not isinstance(address, str) or not ADDRESS.fullmatch(address):
            raise ActionError("invalid-address")
        if address not in self.windows:
            raise ActionError("stale")
        return self.windows[address]

    def monitor(self, request, key="monitor"):
        name = request.get(key)
        if not isinstance(name, str) or not MONITOR.fullmatch(name):
            raise ActionError("invalid-monitor")
        if name not in self.monitors:
            raise ActionError("stale")
        return self.monitors[name]

    @staticmethod
    def identifier(value):
        if isinstance(value, bool) or not isinstance(value, int) or not 1 <= value <= 9999:
            raise ActionError("invalid-id")
        return value

    @staticmethod
    def slot(value):
        if isinstance(value, bool) or not isinstance(value, int) or not 1 <= value <= SLOTS:
            raise ActionError("invalid-slot")
        return value

    @staticmethod
    def special(value):
        if not isinstance(value, str) or not SPECIAL.fullmatch(value):
            raise ActionError("invalid-name")
        return value

    def owner(self, identifier):
        block = (identifier - 1) // SLOTS
        return next((m for m in self.snapshot["monitors"] if m["block"] == block), None)

    # building blocks -------------------------------------------------
    def switch(self, monitor, identifier):
        workspace = self.workspaces.get(identifier)
        if self.snapshot["caps"]["omarchyWorkspaces"] and (identifier - 1) // SLOTS == monitor["block"]:
            slot = (identifier - 1) % SLOTS + 1
            return [dispatch(f"o.workspaces.focus({slot}, {lua(monitor['name'])})")]
        if workspace is None and self.owner(identifier) not in (None, monitor):
            raise ActionError("stale")
        return [evaluate(f"hl.dispatch(hl.dsp.focus({{ monitor = {lua(monitor['name'])} }}))",
                         f"hl.dispatch(hl.dsp.focus({{ workspace = {lua(identifier)} }}))")]

    def move(self, window, identifier, monitor=None):
        """Silent move; a workspace that did not exist yet is created on the intended monitor."""
        statements = [f"local existed = hl.get_workspace({identifier}) ~= nil",
                      f"hl.dispatch(hl.dsp.window.move({{ workspace = {lua(identifier)}, follow = false, {target(window['address'])} }}))"]
        if monitor is not None and identifier not in self.workspaces:
            statements.append(f"local created = hl.get_workspace({identifier})")
            statements.append(f"if not existed and created and created.monitor and created.monitor.name ~= {lua(monitor['name'])} then "
                              f"hl.dispatch(hl.dsp.workspace.move({{ workspace = {lua(identifier)}, monitor = {lua(monitor['name'])} }})) end")
        return [evaluate(*statements)]

    def free_slot(self, monitor):
        for slot in range(1, SLOTS + 1):
            if monitor["block"] * SLOTS + slot not in self.workspaces:
                return slot
        return None

    # operations ------------------------------------------------------
    def plan(self, request):
        if not isinstance(request, dict):
            raise ActionError("invalid-request")
        op = request.get("op")
        handler = getattr(self, "op_" + op, None) if isinstance(op, str) and re.fullmatch(r"[a-zA-Z]{1,32}", op) else None
        if handler is None:
            raise ActionError("unknown-op")
        return handler(request)

    def op_focusWindow(self, request):
        window = self.window(request)
        return [dispatch(f"hl.dsp.focus({{ {target(window['address'])} }})")]

    def op_switchWorkspace(self, request):
        monitor = self.monitor(request)
        value = request.get("id")
        if isinstance(value, int) and not isinstance(value, bool) and -10 ** 9 < value < 0:
            return self.switch_named(monitor, value)
        return self.switch(monitor, self.identifier(value))

    def switch_named(self, monitor, identifier):
        """Named workspaces (negative ids) switch by `name:<name>`, only when the full compositor name
        is plain (NAMED) and the workspace still lives on the requested monitor with that exact name."""
        workspace = self.workspaces.get(identifier)
        if workspace is None or workspace["monitor"] != monitor["name"]:
            raise ActionError("stale")
        name = named_label(workspace["name"])
        if not NAMED.fullmatch(name):
            raise ActionError("invalid-name")
        selector = "name:" + name
        return [evaluate(
            f"local ws = hl.get_workspace({int(identifier)})",
            stale_unless(f"ws and ws.monitor and ws.monitor.name == {lua(monitor['name'])} "
                         f"and (ws.name == {lua(name)} or ws.name == {lua(selector)})"),
            f"hl.dispatch(hl.dsp.focus({{ monitor = {lua(monitor['name'])} }}))",
            f"hl.dispatch(hl.dsp.focus({{ workspace = {lua(selector)} }}))")]

    def op_newWorkspace(self, request):
        monitor = self.monitor(request)
        slot = self.free_slot(monitor)
        if slot is None:
            raise ActionError("full")
        self.new_workspace = monitor["block"] * SLOTS + slot
        return self.switch(monitor, self.new_workspace)

    @staticmethod
    def unminimize(window, destination_special=""):
        """Omarchy's dock tags a minimized window with its origin; leaving special:minimized drops the tag."""
        if window["special"] != "minimized" or not window["minimizedFrom"] or destination_special == "minimized":
            return []
        return [dispatch(f"hl.dsp.window.tag({{ tag = {lua('-omarchy-minimized-from-' + str(window['minimizedFrom']))}, "
                         f"{target(window['address'])} }})")]

    def op_moveWindow(self, request):
        window = self.window(request)
        monitor = self.monitor(request)
        if "slot" in request and request.get("slot") is not None:
            identifier = monitor["block"] * SLOTS + self.slot(request.get("slot"))
        else:
            identifier = self.identifier(request.get("id"))
        return self.move(window, identifier, monitor) + self.unminimize(window)

    def same_workspace_pair(self, request):
        """Two distinct tiled windows of one regular workspace (validated against the snapshot)."""
        window = self.window(request)
        other = self.window({"address": request.get("target")})
        if other["address"] == window["address"]:
            raise ActionError("invalid-target")
        if window["special"] or other["special"] or window["workspace"] < 1 or window["workspace"] != other["workspace"]:
            raise ActionError("not-same-workspace")
        if window["floating"] or other["floating"]:
            raise ActionError("floating")
        return window, other

    def op_swapWindows(self, request):
        """Swap two tiled windows of the same workspace in its layout (dwindle tree or scrolling columns).

        Hyprland 0.56 `hl.dsp.window.swap({ target = A, window = B })` (Config::Actions::swapWith) takes both
        windows explicitly, so the workspace never has to be active; the view is restored if it moved anyway.
        """
        window, other = self.same_workspace_pair(request)
        identifier = int(window["workspace"])
        a, b = lua("address:" + window["address"]), lua("address:" + other["address"])
        return [evaluate(f"local a = hl.get_window({a})", f"local b = hl.get_window({b})",
                         stale_unless(f"a and b and a.workspace and b.workspace and a.workspace.id == {identifier} "
                                      f"and b.workspace.id == {identifier} and not a.floating and not b.floating"),
                         *preserving_view(f"hl.get_window({a})",
                                          [f"hl.dispatch(hl.dsp.window.swap({{ target = {b}, window = {a} }}))"]))]

    @staticmethod
    def coordinate(value):
        if isinstance(value, bool) or not isinstance(value, (int, float)) or value != value or abs(value) > 1000000:
            raise ActionError("invalid-position")
        return int(round(value))

    def op_repositionWindow(self, request):
        """Move a floating window of a regular workspace to global logical (x, y), clamped inside the
        work area of its workspace's monitor. Relative to the live position read inside the same eval,
        so it holds whatever origin Hyprland's absolute move uses; the workspace need not be active."""
        window = self.window(request)
        if window["special"] or window["workspace"] < 1:
            raise ActionError("not-same-workspace")
        if not window["floating"]:
            raise ActionError("not-floating")
        if window["fullscreen"]:
            raise ActionError("fullscreen")
        x, y = self.coordinate(request.get("x")), self.coordinate(request.get("y"))
        workspace = self.workspaces.get(window["workspace"])
        monitor = self.monitors.get(workspace["monitor"]) if workspace else None
        if monitor is None:
            raise ActionError("stale")
        left, top, right, bottom = monitor["reserved"]
        area_x, area_y = monitor["x"] + left, monitor["y"] + top
        area_w, area_h = monitor["width"] - left - right, monitor["height"] - top - bottom
        x = max(area_x, min(x, area_x + area_w - window["w"]))
        y = max(area_y, min(y, area_y + area_h - window["h"]))
        address, identifier = lua("address:" + window["address"]), int(window["workspace"])
        return [evaluate(f"local w = hl.get_window({address})",
                         stale_unless(f"w and w.floating and w.workspace and w.workspace.id == {identifier} and w.at"),
                         *preserving_view(f"hl.get_window({address})", [
                             f"local dx = {int(x)} - math.floor(w.at.x + 0.5)",
                             f"local dy = {int(y)} - math.floor(w.at.y + 0.5)",
                             f"if dx ~= 0 or dy ~= 0 then hl.dispatch(hl.dsp.window.move({{ x = dx, y = dy, relative = true, window = {address} }})) end"]))]

    def op_sendToSpecial(self, request):
        window = self.window(request)
        name = self.special(request.get("name"))
        return [dispatch(f"hl.dsp.window.move({{ workspace = {lua('special:' + name)}, follow = false, {target(window['address'])} }})")] \
            + self.unminimize(window, name)

    def op_restoreWindow(self, request):
        window = self.window(request)
        if request.get("id") is not None:
            identifier = self.identifier(request.get("id"))
        elif window["minimizedFrom"]:
            identifier = window["minimizedFrom"]
        else:
            monitor = self.monitor(request) if request.get("monitor") is not None else \
                self.monitors.get(self.snapshot["focus"]["monitor"])
            if not monitor or monitor["activeWorkspace"] < 1:
                raise ActionError("stale")
            identifier = monitor["activeWorkspace"]
        return self.move(window, identifier, self.owner(identifier)) + self.unminimize(window)

    def op_toggleFloating(self, request):
        window = self.window(request)
        return [dispatch(f"hl.dsp.window.float({{ action = \"toggle\", {target(window['address'])} }})")]

    def op_togglePin(self, request):
        window = self.window(request)
        if not window["floating"]:
            raise ActionError("not-floating")
        return [dispatch(f"hl.dsp.window.pin({{ action = \"toggle\", {target(window['address'])} }})")]

    def op_toggleFullscreen(self, request):
        window = self.window(request)
        return [dispatch(f"hl.dsp.window.fullscreen({{ mode = \"fullscreen\", action = \"toggle\", {target(window['address'])} }})")]

    def op_toggleGroup(self, request):
        # group.toggle acts on the active window: only toggle once focus really landed on the target.
        window = self.window(request)
        return [evaluate(f"hl.dispatch(hl.dsp.focus({{ {target(window['address'])} }}))",
                         "local active = hl.get_active_window()",
                         stale_unless(f"active and active.address == {lua(window['address'])}"),
                         "hl.dispatch(hl.dsp.group.toggle())")]

    def op_closeWindow(self, request):
        window = self.window(request)
        return [dispatch(f"hl.dsp.window.close({{ {target(window['address'])} }})")]

    def op_setLayout(self, request):
        identifier = self.identifier(request.get("id"))
        mode = request.get("mode")
        if mode not in MODES:
            raise ActionError("invalid-mode")
        workspace = self.workspaces.get(identifier)
        if workspace is None or workspace["monitor"] not in self.monitors:
            raise ActionError("stale")
        step = (MODES.index(mode) - MODES.index(workspace["mode"])) % len(MODES)
        if step == 0:
            return []
        if not self.snapshot["caps"]["layoutToggle"]:
            raise ActionError("unsupported")
        toggle = [TOGGLE] if step == 1 else [TOGGLE, "back"]
        monitor = self.monitors[workspace["monitor"]]
        # The toggle script acts on the active workspace: confirm the switch landed first. Afterwards
        # (also when the toggle or the guard failed) perform() runs the restoration: a workspace Home was
        # only previewing goes back behind the one that was live, and focus returns to the window or
        # monitor that had it, so changing a layout from Home never switches or refocuses anything.
        previous = monitor["activeWorkspace"]
        prev_ws = self.workspaces.get(previous) if previous and previous != identifier else None
        prev_selector = None
        if prev_ws is not None:
            if previous >= 1:
                prev_selector = str(previous)
            else:
                prev_name = named_label(prev_ws["name"])
                if NAMED.fullmatch(prev_name):
                    prev_selector = "name:" + prev_name
        if prev_selector is not None or self.snapshot["focus"]["monitor"] != monitor["name"]:
            self.cleanup = [self.restore_view(identifier, prev_selector, previous if prev_selector is not None else None, monitor["name"])]
        return self.switch(monitor, identifier) + [guard_workspace(identifier), toggle]

    def restore_view(self, identifier, previous, previous_id=None, monitor_name=""):
        """One eval that undoes setLayout's switch, but only while the monitor still shows `identifier`
        (the workspace setLayout switched to): if anything else moved it since, the user navigated and
        nothing is touched. Then the monitor shows `previous` again (regular id or validated `name:...`
        verified by live id, monitor, and exact name so sanitized/control-char names never spawn a
        different workspace), and the window (else the monitor) focused in the snapshot gets focus back."""
        body = []
        if previous is not None:
            if previous_id is not None and previous_id < 0:
                bare = named_label(previous)
                body.append(f"local prev = hl.get_workspace({int(previous_id)}); "
                            f"if prev and prev.monitor and prev.monitor.name == {lua(monitor_name)} "
                            f"and (prev.name == {lua(bare)} or prev.name == {lua(previous)}) then "
                            f"hl.dispatch(hl.dsp.focus({{ workspace = {lua(previous)} }})) end")
            else:
                body.append(f"hl.dispatch(hl.dsp.focus({{ workspace = {lua(previous)} }}))")
        focus = self.snapshot["focus"]
        window = focus["window"] if ADDRESS.fullmatch(focus["window"] or "") else ""
        name = focus["monitor"] if MONITOR.fullmatch(focus["monitor"] or "") else ""
        to_monitor = (f"local m = hl.get_active_monitor(); if m and m.name ~= {lua(name)} then "
                      f"hl.dispatch(hl.dsp.focus({{ monitor = {lua(name)} }})) end") if name else ""
        if window:
            body.append(f"local back = hl.get_window({lua('address:' + window)}); local active = hl.get_active_window(); "
                        f"if back and (not active or active.address ~= {lua(window)}) then "
                        f"hl.dispatch(hl.dsp.focus({{ window = {lua('address:' + window)} }}))"
                        + (f" elseif not back then {to_monitor}" if to_monitor else "") + " end")
        elif to_monitor:
            body.append(to_monitor)
        return evaluate(f"local target = hl.get_workspace({int(identifier)})", "local shown_on = target and target.monitor",
                        f"if shown_on and shown_on.active_workspace and shown_on.active_workspace.id == {int(identifier)} then "
                        + "; ".join(body) + " end")

    def op_moveWorkspace(self, request):
        identifier = self.identifier(request.get("id"))
        monitor = self.monitor(request)
        workspace = self.workspaces.get(identifier)
        if workspace is None or workspace["monitor"] not in self.monitors:
            raise ActionError("stale")
        if workspace["monitor"] == monitor["name"]:
            self.new_workspace = identifier
            return []
        # Predict Omarchy's adopt(): same slot when free in the target block, else the lowest free one.
        wanted = monitor["block"] * SLOTS + (identifier - 1) % SLOTS + 1
        free = self.free_slot(monitor)
        if wanted not in self.workspaces:
            self.new_workspace = wanted
        elif free is not None:
            self.new_workspace = monitor["block"] * SLOTS + free
        else:
            self.new_workspace = identifier
        source_windows = frozenset(w["address"] for w in self.snapshot["windows"] if w["workspace"] == identifier and not w["special"])
        dest_before = frozenset(w["id"] for w in self.snapshot["workspaces"] if w["monitor"] == monitor["name"])
        self.move_check = (identifier, workspace["monitor"], monitor["name"], source_windows, dest_before)
        # Check active workspace and dispatch move_to_monitor in one atomic Lua eval (zero focus gap).
        return self.switch(self.monitors[workspace["monitor"]], identifier) + [
            evaluate("local active = hl.get_active_workspace()",
                     stale_unless(f"active and active.id == {int(identifier)}"),
                     f"hl.dispatch(o.workspaces.move_to_monitor({lua(monitor['name'])}))")]

    def op_hideSpecial(self, request):
        name = self.special(request.get("name"))
        monitor = self.monitor(request)
        if monitor["special"] != name:
            raise ActionError("not-open")
        return [evaluate(f"hl.dispatch(hl.dsp.focus({{ monitor = {lua(monitor['name'])} }}))",
                         f"hl.dispatch(hl.dsp.workspace.toggle_special({lua(name)}))")]


class Runner:
    """Runs action commands as owned subprocesses so shutdown can terminate and reap them."""

    def __init__(self):
        self.lock = threading.Lock()
        self.active = set()
        self.closed = False

    def __call__(self, argv, capture_output=True, text=True, timeout=5):
        with self.lock:
            if self.closed:
                raise subprocess.SubprocessError("shutting down")
            process = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                       text=text, start_new_session=True)
            self.active.add(process)
        try:
            stdout, stderr = process.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            self.kill(process)
            raise
        except (OSError, ValueError) as error:
            if self.closed:
                raise subprocess.SubprocessError("shutting down") from error
            raise
        finally:
            for pipe in (process.stdout, process.stderr):
                if pipe is not None:
                    try:
                        pipe.close()
                    except OSError:
                        pass
            with self.lock:
                self.active.discard(process)
        if self.closed:
            raise subprocess.SubprocessError("shutting down")
        return subprocess.CompletedProcess(argv, process.returncode, stdout, stderr)

    @staticmethod
    def kill(process, grace=0.2):
        # Signal the entire session process group (start_new_session=True) so nested descendants
        # cannot outlive shutdown or hold stdout/stderr pipes open.
        def signal_group(sig):
            try:
                os.killpg(process.pid, sig)
            except (ProcessLookupError, PermissionError, OSError):
                pass
        signal_group(signal.SIGTERM)
        if process.poll() is None:
            try:
                process.wait(grace)
            except subprocess.TimeoutExpired:
                pass
            except OSError:
                pass
        else:
            # Direct child may have exited while a descendant still holds pipes open; give it a brief grace.
            time.sleep(min(grace, 0.05))
        signal_group(signal.SIGKILL)
        try:
            process.wait(1.0)
        except (subprocess.TimeoutExpired, OSError):
            pass

    def shutdown(self):
        """Refuse new commands; terminate (then kill) and reap every command still running."""
        with self.lock:
            self.closed = True
            running = list(self.active)
        for process in running:
            self.kill(process)
        return running


def run_commands(commands, runner=None):
    runner = runner or subprocess.run
    for argv in commands:
        try:
            result = runner(argv, capture_output=True, text=True, timeout=15 if argv[0] == TOGGLE else 5)
        except (OSError, subprocess.SubprocessError) as error:
            raise ActionError("command-failed") from error
        output = (result.stdout or "").strip()
        if STALE_MARK in output or STALE_MARK in (getattr(result, "stderr", "") or ""):
            raise ActionError("stale")  # a focus guard saw the compositor change under us
        if result.returncode != 0 or output.startswith("error"):
            raise ActionError("command-failed")


def confirm_move(check, path=None, cancel=None):
    """The id a moved workspace now has on the destination monitor, verified by moved window
    ownership (or new-workspace identity when empty), never trusting an unrelated active workspace."""
    identifier, source, destination = check[:3]
    source_windows = check[3] if len(check) > 3 else frozenset()
    dest_before = check[4] if len(check) > 4 else frozenset()
    try:
        monitors = request("j/monitors", path, cancel=cancel)
        workspaces = request("j/workspaces", path, cancel=cancel)
        clients = request("j/clients", path, cancel=cancel) if source_windows else []
    except IpcUnavailable:
        return None
    monitor = next((m for m in listed(monitors) if isinstance(m, dict) and m.get("name") == destination), None)
    active = integer(((monitor or {}).get("activeWorkspace") or {}).get("id"), 0)
    by_id = {integer(w.get("id"), 0): clean(w.get("monitor"), 64) for w in listed(workspaces) if isinstance(w, dict)}
    if source_windows:
        dest_ws_ids = set()
        for c in listed(clients):
            if not isinstance(c, dict):
                continue
            addr = str(c.get("address", "")).lower()
            if addr not in source_windows:
                continue
            ws_id = integer((c.get("workspace") or {}).get("id"), 0)
            if ws_id >= 1 and by_id.get(ws_id) == source:
                return None  # a moved window is still on the source monitor
            if ws_id >= 1 and by_id.get(ws_id) == destination:
                dest_ws_ids.add(ws_id)
        return next(iter(dest_ws_ids)) if len(dest_ws_ids) == 1 else None
    if by_id.get(identifier) == destination:
        return identifier
    if by_id.get(identifier) == source:
        return None  # the original workspace never left: whatever is shown there is not ours
    new_on_dest = [ws_id for ws_id, mon in by_id.items() if mon == destination and ws_id >= 1 and ws_id not in dest_before]
    # For an empty workspace that was renumbered, only confirm when exactly one new workspace appeared on destination.
    return new_on_dest[0] if len(new_on_dest) == 1 else None


def perform(request, snapshot, dry_run, runner=None, path=None, cancel=None):
    """Validate and run one action; returns the result object (never raises)."""
    # `id` is a workspace id for several ops, so requests carry their correlation id as `rid`.
    reply_id = request.get("rid") if isinstance(request, dict) else None
    result = {"type": "result", "id": reply_id if isinstance(reply_id, int) and not isinstance(reply_id, bool) else None,
              "ok": False, "error": "", "newWorkspace": None}
    try:
        planner = Planner(snapshot)
        commands = planner.plan(request)
        if dry_run:
            result.update(dryRun=True, commands=commands + planner.cleanup)
        else:
            failure = None
            try:
                run_commands(commands, runner)
            except ActionError as error:
                failure = error
            finally:
                # Restoration runs on success and on failure; a failed plan keeps its own error,
                # a failed restoration after a successful plan is reported as command-failed.
                if planner.cleanup:
                    try:
                        run_commands(planner.cleanup, runner)
                    except ActionError as error:
                        failure = failure or error
            if failure is not None:
                raise failure
            if planner.move_check and commands:
                # Omarchy may renumber differently than predicted: report the id the destination
                # monitor really shows, or none (no label migration) when it cannot be confirmed.
                planner.new_workspace = confirm_move(planner.move_check, path, cancel)
        result.update(ok=True, newWorkspace=planner.new_workspace)
    except ActionError as error:
        result["error"] = str(error)
    return result


# ---------------------------------------------------------------- watching

def relevant(line):
    """True when a socket2 event line should schedule a refresh."""
    name = line.split(">>", 1)[0].strip()
    return bool(name) and name not in IGNORED_EVENTS


class Debouncer:
    """40 ms trailing debounce that never waits longer than 160 ms after the first event."""

    def __init__(self, delay=DEBOUNCE, max_wait=MAX_WAIT):
        self.delay, self.max_wait = delay, max_wait
        self.first = self.last = None

    def event(self, now):
        if self.first is None:
            self.first = now
        self.last = now

    def due(self):
        if self.first is None:
            return None
        return min(self.last + self.delay, self.first + self.max_wait)

    def ready(self, now):
        due = self.due()
        return due is not None and now >= due

    def reset(self):
        self.first = self.last = None


class Emitter:
    """Writes snapshots only when their content changes, numbering each emitted one."""

    def __init__(self, stream=None):
        self.stream = stream or sys.stdout
        self.lock = threading.Lock()
        self.seq = 0
        self.last = None

    def write(self, value):
        with self.lock:
            self.stream.write(json.dumps(value, ensure_ascii=True, separators=(",", ":")) + "\n")
            self.stream.flush()

    def snapshot(self, snapshot):
        digest = content_hash(snapshot)
        if digest == self.last:
            return False
        self.last = digest
        self.seq += 1
        self.write(dict(snapshot, seq=self.seq))
        return True


class Watcher:
    def __init__(self, fixture=None, stream=None, stdin=None, runner=None):
        self.fixture = fixture
        self.emitter = Emitter(stream)
        self.stdin = stdin or sys.stdin
        self.processes = Runner()
        self.runner = runner or self.processes
        self.stop = threading.Event()
        self.wakeup = Wakeup()  # interrupts any blocked Hyprland request the moment we stop
        self.cond = threading.Condition()
        self.debouncer = Debouncer()
        self.force_at = None
        self.actions = queue.Queue()
        self.latest = None
        self.events = None

    def shutdown(self):
        """Signal-safe: stop every loop and abort in-flight socket I/O."""
        self.stop.set()
        self.wakeup.set()
        self.poke()

    def poke(self, now=None, force_at=None):
        with self.cond:
            if force_at is not None:
                self.force_at = force_at if self.force_at is None else min(self.force_at, force_at)
            else:
                self.debouncer.event(time.monotonic() if now is None else now)
            self.cond.notify()

    def refresh(self):
        try:
            raw = self.fixture if self.fixture is not None else gather(cancel=self.wakeup)
            snapshot = normalize(raw)
        except IpcUnavailable:
            snapshot = error_snapshot()
        if not snapshot["ok"] and self.stop.is_set():
            return False  # cancelled mid-read: never report a shutdown as an IPC loss
        self.latest = snapshot
        try:
            self.emitter.snapshot(snapshot)
        except (BrokenPipeError, ValueError, OSError):
            self.stop.set()
        return snapshot["ok"]

    def read_events(self):
        """socket2 reader; reconnects every second and refreshes after reconnecting."""
        while not self.stop.is_set():
            directory = socket_dir()
            try:
                if not directory:
                    raise OSError("no Hyprland instance")
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
                    client.connect(str(directory / ".socket2.sock"))
                    client.settimeout(0.5)
                    self.events = client
                    self.poke()
                    buffer = b""
                    while not self.stop.is_set():
                        try:
                            chunk = client.recv(65536)
                        except socket.timeout:
                            continue
                        if not chunk:
                            break
                        buffer += chunk
                        *lines, buffer = buffer.split(b"\n")
                        if any(relevant(line.decode("utf-8", "replace")) for line in lines):
                            self.poke()
            except OSError:
                pass
            self.events = None
            self.poke()  # lost the stream: refresh now (reports ipc-unavailable if Hyprland is gone)
            self.stop.wait(RETRY)

    def read_stdin(self):
        try:
            for line in self.stdin:
                if self.stop.is_set():
                    break
                line = line.strip()
                if not line:
                    continue
                try:
                    value = json.loads(line)
                except ValueError:
                    value = None
                self.actions.put(value)
        except (OSError, ValueError):
            pass
        self.shutdown()

    def work(self):
        while not self.stop.is_set():
            try:
                value = self.actions.get(timeout=0.2)
            except queue.Empty:
                continue
            result = perform(value, self.latest, self.fixture is not None, self.runner, cancel=self.wakeup)
            if self.stop.is_set():
                break
            try:
                self.emitter.write(result)
            except (BrokenPipeError, ValueError, OSError):
                self.stop.set()
            self.poke(force_at=time.monotonic() + FORCE_AFTER_ACTION)

    def run(self):
        # stdin first: EOF must stop us even while the initial snapshot is stuck on a stalled socket.
        threading.Thread(target=self.read_stdin, daemon=True).start()
        ok = self.refresh()
        retry_at = None if ok else time.monotonic() + RETRY
        threads = [threading.Thread(target=self.work, daemon=True)]
        if self.fixture is None:
            threads.append(threading.Thread(target=self.read_events, daemon=True))
        for thread in threads:
            thread.start()
        while not self.stop.is_set():
            with self.cond:
                now = time.monotonic()
                deadlines = [t for t in (self.debouncer.due(), self.force_at, retry_at) if t is not None]
                wait = max(0.0, min(deadlines) - now) if deadlines else 0.5
                if wait > 0:
                    self.cond.wait(min(wait, 0.5))
                now = time.monotonic()
                due = self.debouncer.ready(now) or (self.force_at is not None and now >= self.force_at) or \
                    (retry_at is not None and now >= retry_at)
                if due:
                    self.debouncer.reset()
                    self.force_at = None
            if due and not self.stop.is_set():
                ok = self.refresh()
                retry_at = None if ok else time.monotonic() + RETRY
        events = self.events
        if events is not None:
            try:
                events.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        self.wakeup.set()
        self.processes.shutdown()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--watch", action="store_true")
    mode.add_argument("--snapshot", action="store_true")
    mode.add_argument("--action")
    parser.add_argument("--fixture")
    args = parser.parse_args(argv)
    fixture = load_fixture(args.fixture) if args.fixture else None

    if args.snapshot:
        try:
            snapshot = normalize(fixture if fixture is not None else gather())
        except IpcUnavailable:
            snapshot = error_snapshot()
        print(json.dumps(dict(snapshot, seq=1), ensure_ascii=True, separators=(",", ":")), flush=True)
        return 0 if snapshot["ok"] else 1
    if args.action is not None:
        try:
            value = json.loads(args.action)
        except ValueError:
            value = None
        try:
            snapshot = normalize(fixture if fixture is not None else gather())
        except IpcUnavailable:
            snapshot = error_snapshot()
        result = perform(value, snapshot, fixture is not None)
        print(json.dumps(result, ensure_ascii=True, separators=(",", ":")), flush=True)
        return 0 if result["ok"] else 1

    watcher = Watcher(fixture)
    signal.signal(signal.SIGTERM, lambda *_: watcher.shutdown())
    signal.signal(signal.SIGINT, lambda *_: watcher.shutdown())
    try:
        watcher.run()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
