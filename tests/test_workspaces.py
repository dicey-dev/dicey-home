import copy
import importlib.util
import io
import json
import os
from pathlib import Path
import queue
import re
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "workspaces.py"
FIXTURES = ROOT / "tests/fixtures/hypr"
spec = importlib.util.spec_from_file_location("dicey_workspaces", SCRIPT)
ws = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ws)

NAMES = ["dual-stacked", "single", "triple", "quad", "scrolling-offscreen", "states", "specials", "degenerate"]
MONITOR_KEYS = {"name", "description", "x", "y", "width", "height", "scale", "transform", "refresh", "reserved",
                "focused", "block", "activeWorkspace", "special"}
WORKSPACE_KEYS = {"id", "name", "monitor", "slot", "block", "guest", "mode", "tiledLayout", "windows", "hasFullscreen",
                  "active", "focused"}
SPECIAL_KEYS = {"name", "windows", "liveOn", "always"}
WINDOW_KEYS = {"address", "workspace", "special", "monitor", "class", "title", "x", "y", "w", "h", "floating",
               "fullscreen", "pinned", "group", "hidden", "focusHistory", "pid", "minimizedFrom"}


def raw(name):
    return ws.load_fixture(FIXTURES / f"{name}.json")


def snap(name):
    return ws.normalize(raw(name))


def by(items, key, value):
    return next(item for item in items if item[key] == value)


def plan(name, request):
    result = ws.perform(request, snap(name), dry_run=True)
    return result


class FixtureNormalization(unittest.TestCase):
    """A1: every fixture normalizes to the v1 schema with exact fields and order."""

    def test_every_fixture_has_the_exact_v1_shape(self):
        for name in NAMES:
            with self.subTest(fixture=name):
                snapshot = snap(name)
                self.assertEqual(set(snapshot), {"type", "v", "ok", "error", "hyprland", "caps", "focus", "monitors",
                                                 "workspaces", "specials", "windows"})
                self.assertEqual((snapshot["type"], snapshot["v"], snapshot["ok"], snapshot["error"]), ("snapshot", 1, True, ""))
                self.assertEqual(set(snapshot["hyprland"]), {"version", "lua"})
                self.assertEqual(set(snapshot["caps"]), {"omarchyWorkspaces", "layoutToggle"})
                self.assertEqual(set(snapshot["focus"]), {"monitor", "workspace", "window"})
                for monitor in snapshot["monitors"]:
                    self.assertEqual(set(monitor), MONITOR_KEYS)
                    self.assertEqual(len(monitor["reserved"]), 4)
                for workspace in snapshot["workspaces"]:
                    self.assertEqual(set(workspace), WORKSPACE_KEYS)
                    self.assertIn(workspace["mode"], ws.MODES)
                for special in snapshot["specials"]:
                    self.assertEqual(set(special), SPECIAL_KEYS)
                for window in snapshot["windows"]:
                    self.assertEqual(set(window), WINDOW_KEYS)
                    self.assertRegex(window["address"], r"^0x[0-9a-f]{1,16}$")
                json.dumps(snapshot)  # serializable
                self.assertEqual(ws.normalize(copy.deepcopy(raw(name))), snapshot)  # deterministic

    def test_dual_stacked_logical_sizes_reading_order_and_focus(self):
        snapshot = snap("dual-stacked")
        self.assertEqual([(m["name"], m["x"], m["y"], m["width"], m["height"], m["block"]) for m in snapshot["monitors"]],
                         [("HDMI-A-1", 0, 0, 2560, 1080, 1), ("eDP-1", 320, 1080, 1536, 960, 0)])
        hdmi = snapshot["monitors"][0]
        self.assertEqual((hdmi["refresh"], hdmi["reserved"], hdmi["focused"], hdmi["activeWorkspace"], hdmi["special"]),
                         (144.0, [0, 31, 0, 0], True, 11, ""))
        self.assertEqual([w["id"] for w in snapshot["workspaces"]], [1, 11, 2, 12])  # by displayed number, ties by id
        self.assertEqual([(w["slot"], w["block"], w["guest"]) for w in snapshot["workspaces"]],
                         [(1, 0, False), (1, 1, False), (2, 0, False), (2, 1, False)])
        self.assertEqual([w["active"] for w in snapshot["workspaces"]], [True, True, False, False])
        self.assertEqual([w["focused"] for w in snapshot["workspaces"]], [False, True, False, False])
        self.assertEqual(snapshot["focus"], {"monitor": "HDMI-A-1", "workspace": 11, "window": "0x5615d03bd440"})
        self.assertEqual(snapshot["hyprland"], {"version": "0.56.2", "lua": True})
        self.assertEqual(snapshot["caps"], {"omarchyWorkspaces": True, "layoutToggle": True})
        # Windows: by workspace, then x, then y.
        self.assertEqual([(w["workspace"], w["x"]) for w in snapshot["windows"]],
                         [(1, 326), (2, 500), (11, 6), (11, 1286), (11, 2566), (12, 6), (12, 1286)])
        third = by(snapshot["windows"], "address", "0x5615d0236990")
        self.assertEqual((third["monitor"], third["w"], third["h"], third["pid"], third["focusHistory"]),
                         ("HDMI-A-1", 1270, 1037, 2103, 4))

    def test_workspaces_sort_by_displayed_number_never_insertion_or_text(self):
        state = copy.deepcopy(raw("dual-stacked"))
        base = next(w for w in state["workspaces"] if w["id"] == 12)
        # Inserted out of order: 20 (slot 10) before 13 (slot 3), a guest 5 from eDP's block, and two named workspaces.
        for identifier, name, monitor in ((20, "20", "HDMI-A-1"), (13, "13", "HDMI-A-1"), (5, "5", "HDMI-A-1"),
                                          (-1400, "name:zeta", "HDMI-A-1"), (-1300, "name:alpha", "HDMI-A-1"), (10, "10", "eDP-1")):
            state["workspaces"].insert(0, dict(base, id=identifier, name=name, monitor=monitor, windows=0))
        snapshot = ws.normalize(state)
        # Strictly by displayed number across monitors (slot for own-block, id for guests), ties by id, named last.
        self.assertEqual([w["id"] for w in snapshot["workspaces"]], [1, 11, 2, 12, 13, 5, 10, 20, -1300, -1400])

    def test_guests_and_multi_monitor_order_by_the_one_display_number(self):
        state = copy.deepcopy(raw("dual-stacked"))
        base = next(w for w in state["workspaces"] if w["id"] == 12)
        # Guest 21 (block 2) on eDP-1, guest 3 (eDP's block) on HDMI-A-1, own 19 (slot 9) on HDMI-A-1.
        for identifier, monitor in ((21, "eDP-1"), (3, "HDMI-A-1"), (19, "HDMI-A-1"), (-5, "eDP-1")):
            state["workspaces"].insert(0, dict(base, id=identifier, name="name:notes" if identifier < 0 else str(identifier),
                                               monitor=monitor, windows=0))
        snapshot = ws.normalize(state)
        numbers = [(w["id"], ws.display_number(w)) for w in snapshot["workspaces"]]
        self.assertEqual(numbers, [(1, 1), (11, 1), (2, 2), (12, 2), (3, 3), (19, 9), (21, 21), (-5, None)])
        self.assertEqual(by(snapshot["workspaces"], "id", 21)["guest"], True)
        self.assertEqual(ws.named_label("name:notes"), "notes")
        self.assertEqual(ws.named_label("notes"), "notes")

    def test_single_without_state_files_infers_blocks_and_disables_caps(self):
        snapshot = snap("single")
        self.assertEqual(snapshot["caps"], {"omarchyWorkspaces": False, "layoutToggle": False})
        self.assertFalse(snapshot["hyprland"]["lua"])
        self.assertEqual(snapshot["monitors"][0]["block"], 0)  # inferred from active workspace 3
        self.assertEqual([(w["id"], w["slot"], w["mode"]) for w in snapshot["workspaces"]], [(1, 1, "dwindle"), (3, 3, "scrolling")])

    def test_triple_skips_mirrors_rotates_portrait_and_marks_guests(self):
        snapshot = snap("triple")
        self.assertEqual([m["name"] for m in snapshot["monitors"]], ["DP-1", "DP-2", "eDP-1"])
        portrait = snapshot["monitors"][1]
        self.assertEqual((portrait["width"], portrait["height"], portrait["scale"], portrait["transform"]), (1080, 1920, 2, 1))
        self.assertEqual(snapshot["monitors"][2]["width"], 1920)  # 2880 / 1.5
        self.assertEqual(portrait["block"], 2)  # matched by identity, connector column empty
        guest = by(snapshot["workspaces"], "id", 5)
        self.assertEqual((guest["monitor"], guest["slot"], guest["block"], guest["guest"]), ("DP-1", 5, 0, True))
        # Own workspaces before guests within a monitor.
        self.assertEqual([w["id"] for w in snapshot["workspaces"]], [1, 11, 21, 5])  # slot 1 x3 (ties by id), guest 5

    def test_quad_reading_order_and_block_fallbacks(self):
        snapshot = snap("quad")
        self.assertEqual([(m["name"], m["block"]) for m in snapshot["monitors"]], [("DP-1", 0), ("DP-2", 1), ("DP-3", 2), ("DP-4", 3)])
        self.assertTrue(by(snapshot["workspaces"], "id", 31)["guest"])
        self.assertEqual(by(snapshot["workspaces"], "id", 41)["mode"], "scrolling")

    def test_scrolling_offscreen_keeps_global_coordinates(self):
        snapshot = snap("scrolling-offscreen")
        self.assertEqual([w["x"] for w in snapshot["windows"]], [-1800, -600, 610, 610, 900, 1820, 3030])
        self.assertEqual(snapshot["workspaces"][0]["mode"], "scrolling")

    def test_states_flags_skips_unmapped_and_invalid_and_cleans_titles(self):
        snapshot = snap("states")
        addresses = [w["address"] for w in snapshot["windows"]]
        self.assertNotIn("0xe7", addresses)  # unmapped
        self.assertNotIn("0xZZ", addresses)  # invalid address
        pip = by(snapshot["windows"], "address", "0xe1")
        self.assertEqual((pip["floating"], pip["pinned"]), (True, True))
        self.assertEqual(by(snapshot["windows"], "address", "0xe2")["fullscreen"], 2)
        self.assertEqual(by(snapshot["windows"], "address", "0xe3")["fullscreen"], 1)
        group = by(snapshot["windows"], "address", "0xe5")
        self.assertEqual((group["group"], group["hidden"]), (["0xe4", "0xe5", "0xe6"], True))
        self.assertEqual(by(snapshot["windows"], "address", "0xe6")["title"], "group three")
        self.assertEqual(by(snapshot["windows"], "address", "0xe2")["group"], [])
        # A one-member group stays a group (the Group toggle lights up); badges need two or more.
        self.assertEqual(by(snapshot["windows"], "address", "0xe3")["group"], ["0xe3"])
        self.assertTrue(snapshot["workspaces"][0]["hasFullscreen"])

    def test_degenerate_input_still_normalizes(self):
        snapshot = snap("degenerate")
        self.assertEqual([m["name"] for m in snapshot["monitors"]], ["eDP-1"])
        self.assertEqual(snapshot["monitors"][0]["width"], 1920)  # scale 0 treated as 1
        self.assertEqual(snapshot["monitors"][0]["reserved"], [1, 0, 0, 0])
        self.assertEqual(snapshot["hyprland"]["version"], "")
        self.assertFalse(snapshot["caps"]["omarchyWorkspaces"])  # garbage state file
        named = by(snapshot["workspaces"], "id", -1337)
        self.assertEqual((named["slot"], named["block"], named["guest"], named["mode"]), (None, None, True, "dwindle"))
        self.assertEqual([w["id"] for w in snapshot["workspaces"]], [1, -1337])  # bool and 0 ids dropped, named last
        self.assertEqual(by(snapshot["workspaces"], "id", 1)["mode"], "dwindle")  # broken own + default files
        self.assertEqual(ws.normalize(None)["monitors"], [])
        self.assertEqual(ws.normalize({"monitors": "x", "workspaces": 3, "clients": None})["specials"][0]["name"], "scratchpad")


class ModeResolution(unittest.TestCase):
    """A2: own file > default.lua > tiledLayout > dwindle."""

    def test_precedence(self):
        own = {"7": 'o.workspace_mode({ workspace = "7", mode = "floating" })', "default": 'o.workspace_mode({ default = "scrolling" })'}
        self.assertEqual(ws.resolve_mode(7, "dwindle", own), "floating")
        self.assertEqual(ws.resolve_mode(8, "dwindle", own), "scrolling")
        self.assertEqual(ws.resolve_mode(8, "scrolling", {}), "scrolling")
        self.assertEqual(ws.resolve_mode(8, "master", {}), "dwindle")
        self.assertEqual(ws.resolve_mode(8, "", None), "dwindle")
        # Named workspaces never read files (Omarchy reads only ids >= 1).
        self.assertEqual(ws.resolve_mode(-5, "dwindle", own), "dwindle")
        # Invalid modes in files fall through.
        self.assertEqual(ws.resolve_mode(7, "scrolling", {"7": 'mode = "spiral"', "default": 'default = "bogus"'}), "scrolling")

    def test_fixture_modes(self):
        dual = snap("dual-stacked")
        self.assertEqual({w["id"]: (w["mode"], w["tiledLayout"]) for w in dual["workspaces"]},
                         {11: ("scrolling", "scrolling"), 12: ("dwindle", "dwindle"), 1: ("dwindle", "dwindle"), 2: ("floating", "dwindle")})
        self.assertEqual({w["mode"] for w in snap("triple")["workspaces"]}, {"scrolling"})  # default.lua beats tiledLayout

    def test_live_gather_reads_layout_files(self):
        with tempfile.TemporaryDirectory() as directory:
            layouts = Path(directory) / "omarchy/workspace-layouts"
            layouts.mkdir(parents=True)
            (layouts / "3.lua").write_text('o.workspace_mode({ workspace = "3", mode = "floating" })\n')
            (layouts / "default.lua").write_text('o.workspace_mode({ default = "scrolling" })\n')
            (Path(directory) / "omarchy/monitor-workspaces").write_text("0\teDP-1\tPanel\n")
            fake = FakeHyprland(directory, raw("single"))
            try:
                env = {"XDG_STATE_HOME": directory, "XDG_RUNTIME_DIR": directory, "HYPRLAND_INSTANCE_SIGNATURE": "sig"}
                with patched_env(env):
                    snapshot = ws.normalize(ws.gather())
            finally:
                fake.close()
        self.assertEqual({w["id"]: w["mode"] for w in snapshot["workspaces"]}, {1: "scrolling", 3: "floating"})
        self.assertTrue(snapshot["caps"]["omarchyWorkspaces"])

    def gather_monitor_workspaces(self, **files):
        """gather()'s raw monitorWorkspaces text with the given state files ({relative path: content})."""
        with tempfile.TemporaryDirectory() as directory:
            for relative, content in files.items():
                target = Path(directory) / "omarchy" / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(content)
            fake = FakeHyprland(directory, raw("single"))
            try:
                env = {"XDG_STATE_HOME": directory, "XDG_RUNTIME_DIR": directory, "HYPRLAND_INSTANCE_SIGNATURE": "sig"}
                with patched_env(env):
                    return ws.gather()["monitorWorkspaces"]
            finally:
                fake.close()

    def test_gather_reads_the_omarchy_4_6_monitor_workspaces_path(self):
        self.assertEqual(self.gather_monitor_workspaces(**{"monitors/workspaces": "0\teDP-1\tPanel\n"}), "0\teDP-1\tPanel\n")
        # The 4.6 file wins while an older install's leftover is still on disk.
        self.assertEqual(self.gather_monitor_workspaces(**{"monitors/workspaces": "1\teDP-1\tPanel\n", "monitor-workspaces": "0\teDP-1\tOld\n"}),
                         "1\teDP-1\tPanel\n")
        # Older Omarchy releases keep the file one level up.
        self.assertEqual(self.gather_monitor_workspaces(**{"monitor-workspaces": "0\teDP-1\tOld\n"}), "0\teDP-1\tOld\n")
        self.assertIsNone(self.gather_monitor_workspaces())
        # The real Omarchy 4.6 file feeds the same normalizer, so blocks and the omarchyWorkspaces cap survive.
        base = copy.deepcopy(raw("single"))
        base["monitorWorkspaces"] = self.gather_monitor_workspaces(**{"monitors/workspaces": "0\teDP-1\tPanel\n"})
        self.assertTrue(ws.normalize(base)["caps"]["omarchyWorkspaces"])

    def test_layout_cycle_matches_the_installed_omarchy_toggle(self):
        self.assertEqual(ws.MODES, ("dwindle", "floating", "scrolling"))
        script = Path(os.environ.get("OMARCHY_PATH", "/usr/share/omarchy")) / "bin/omarchy-hyprland-workspace-layout-toggle"
        if not script.is_file():
            self.skipTest("Omarchy is not installed")
        text = script.read_text()

        def cycle(target):
            block = re.search(r'\[\[ \$TARGET == "%s" \]\]; then\n\s*case "\$CURRENT_MODE" in\n(.*?)\n\s*esac' % target, text, re.S)
            self.assertIsNotNone(block, target)
            return dict(re.findall(r"(\w+)\) NEW_MODE=(\w+) ;;", block[1]))
        forward, backward = cycle("next"), cycle("back")
        for mode in ws.MODES:
            step = lambda table: table.get(mode, "dwindle")  # the script's `*)` arm
            self.assertEqual(step(forward), ws.MODES[(ws.MODES.index(mode) + 1) % 3], mode)
            self.assertEqual(step(backward), ws.MODES[(ws.MODES.index(mode) - 1) % 3], mode)


class Blocks(unittest.TestCase):
    """A3: block map by connector, by identity, inferred, collision; guests; named."""

    def test_parse_blocks(self):
        connectors, identities = ws.parse_blocks("0\t\tLG\n1\tHDMI-A-1\tAcer\nbad line\n2\tDP-1\tDell #2\n")
        self.assertEqual(connectors, {"HDMI-A-1": 1, "DP-1": 2})
        self.assertEqual(identities, {"LG": 0, "Acer": 1, "Dell #2": 2})
        self.assertEqual(ws.parse_blocks(None), ({}, {}))

    def test_fallbacks(self):
        base = raw("quad")
        base["monitorWorkspaces"] = None
        self.assertEqual([m["block"] for m in ws.normalize(base)["monitors"]], [0, 1, 3, 4])  # all inferred
        base["monitors"][0]["activeWorkspace"] = {"id": 1, "name": "1"}  # DP-4 now collides with DP-1
        self.assertEqual({m["name"]: m["block"] for m in ws.normalize(base)["monitors"]}, {"DP-1": 0, "DP-2": 1, "DP-3": 3, "DP-4": 2})

    def test_logical_size(self):
        self.assertEqual(ws.logical_size(2880, 1800, 1.5, 0), (1920, 1200))
        self.assertEqual(ws.logical_size(3840, 2160, 2, 3), (1080, 1920))
        self.assertEqual(ws.logical_size(1920, 1080, 0, 0), (1920, 1080))
        self.assertEqual(ws.logical_size(1920, 1080, 1, 5), (1080, 1920))


class Specials(unittest.TestCase):
    """A4: scratchpad always present, liveOn, minimizedFrom only on special:minimized."""

    def test_specials(self):
        snapshot = snap("specials")
        self.assertEqual([s["name"] for s in snapshot["specials"]], ["scratchpad", "Weird Name", "minimized", "qconsole"])
        self.assertEqual(snapshot["specials"][0], {"name": "scratchpad", "windows": 0, "liveOn": "", "always": True})
        self.assertEqual(by(snapshot["specials"], "name", "qconsole"), {"name": "qconsole", "windows": 1, "liveOn": "HDMI-A-1", "always": False})
        self.assertEqual(by(snapshot["specials"], "name", "minimized")["windows"], 3)
        self.assertEqual(snapshot["monitors"][0]["special"], "qconsole")
        self.assertEqual({w["address"]: (w["special"], w["minimizedFrom"]) for w in snapshot["windows"]},
                         {"0xf1": ("", None), "0xf2": ("qconsole", None), "0xf3": ("minimized", 12),
                          "0xf4": ("minimized", 11), "0xf5": ("minimized", None)})
        # Regular windows first, then specials by name.
        self.assertEqual([w["address"] for w in snapshot["windows"]], ["0xf1", "0xf3", "0xf4", "0xf5", "0xf2"])
        self.assertNotIn(-98, [w["id"] for w in snapshot["workspaces"]])

    def test_scratchpad_from_hyprland_is_not_duplicated(self):
        base = raw("specials")
        base["workspaces"].append({"id": -99, "name": "special:scratchpad", "monitor": "eDP-1", "windows": 2})
        specials = ws.normalize(base)["specials"]
        self.assertEqual([s["name"] for s in specials].count("scratchpad"), 1)
        self.assertEqual(specials[0], {"name": "scratchpad", "windows": 2, "liveOn": "", "always": True})


class Events(unittest.TestCase):
    """A5: event filter, debounce timing and content-hash dedupe."""

    def test_ignore_list(self):
        for name in ("openlayer", "closelayer", "activelayout", "screencast", "screencastv2", "bell", "submap"):
            self.assertFalse(ws.relevant(name + ">>x,y"), name)
        for name in ("workspacev2", "openwindow", "closewindow", "movewindowv2", "activewindowv2", "monitoraddedv2",
                     "changefloatingmode", "fullscreen", "pin", "windowtitlev2", "createworkspacev2", "activespecialv2",
                     "custom", "configreloaded"):
            self.assertTrue(ws.relevant(name + ">>1"), name)
        self.assertFalse(ws.relevant(""))
        self.assertTrue(ws.relevant("configreloaded>>"))

    def test_trailing_debounce_and_max_wait(self):
        debouncer = ws.Debouncer()
        self.assertIsNone(debouncer.due())
        debouncer.event(10.0)
        self.assertAlmostEqual(debouncer.due(), 10.04)
        self.assertFalse(debouncer.ready(10.039))
        self.assertTrue(debouncer.ready(10.04))
        debouncer.reset()
        # A steady stream every 20ms keeps extending until the 160ms cap.
        for step in range(20):
            debouncer.event(20.0 + step * 0.02)
            if debouncer.ready(20.0 + step * 0.02 + 0.019):
                break
        self.assertAlmostEqual(debouncer.due(), 20.16)
        self.assertTrue(debouncer.ready(20.16))

    def test_emitter_dedupes_by_content_and_numbers_snapshots(self):
        stream = io.StringIO()
        emitter = ws.Emitter(stream)
        first = snap("single")
        self.assertTrue(emitter.snapshot(first))
        self.assertFalse(emitter.snapshot(copy.deepcopy(first)))
        self.assertFalse(emitter.snapshot(dict(first, seq=99)))  # seq never affects the hash
        changed = copy.deepcopy(first)
        changed["windows"][0]["title"] = "new title"
        self.assertTrue(emitter.snapshot(changed))
        self.assertTrue(emitter.snapshot(ws.error_snapshot()))
        self.assertFalse(emitter.snapshot(ws.error_snapshot()))
        lines = [json.loads(line) for line in stream.getvalue().splitlines()]
        self.assertEqual([line["seq"] for line in lines], [1, 2, 3])
        self.assertEqual(lines[2], {"type": "snapshot", "v": 1, "ok": False, "error": "ipc-unavailable", "seq": 3})


DUAL_T3, DUAL_GHOSTTY, DUAL_BTOP = "0x5615d03bd440", "0x5615d0236580", "0x5615d0236990"


def guard(workspace):
    return ["hyprctl", "eval", f'local active = hl.get_active_workspace(); if not (active and active.id == {workspace}) then error("dicey-stale") end']
DUAL_FLOAT = "0x5615d0aa0020"


def lua_move(address, workspace, monitor=None):
    statements = [f"local existed = hl.get_workspace({workspace}) ~= nil",
                  f'hl.dispatch(hl.dsp.window.move({{ workspace = "{workspace}", follow = false, window = "address:{address}" }}))']
    if monitor:
        statements += [f"local created = hl.get_workspace({workspace})",
                       f'if not existed and created and created.monitor and created.monitor.name ~= "{monitor}" then '
                       f'hl.dispatch(hl.dsp.workspace.move({{ workspace = "{workspace}", monitor = "{monitor}" }})) end']
    return ["hyprctl", "eval", "; ".join(statements)]


def restore_view(identifier, previous, window=DUAL_T3, monitor="HDMI-A-1"):
    """setLayout's restoration eval (S2): only while the monitor still shows `identifier`."""
    body = [f'hl.dispatch(hl.dsp.focus({{ workspace = "{previous}" }}))'] if previous else []
    to_monitor = (f'local m = hl.get_active_monitor(); if m and m.name ~= "{monitor}" then '
                  f'hl.dispatch(hl.dsp.focus({{ monitor = "{monitor}" }})) end')
    if window:
        body.append(f'local back = hl.get_window("address:{window}"); local active = hl.get_active_window(); '
                    f'if back and (not active or active.address ~= "{window}") then '
                    f'hl.dispatch(hl.dsp.focus({{ window = "address:{window}" }})) elseif not back then {to_monitor} end')
    else:
        body.append(to_monitor)
    return ["hyprctl", "eval", f"local target = hl.get_workspace({identifier}); local shown_on = target and target.monitor; "
            f"if shown_on and shown_on.active_workspace and shown_on.active_workspace.id == {identifier} then " + "; ".join(body) + " end"]


class DryRun(unittest.TestCase):
    """A6: the exact argv each op runs."""

    def check(self, request, commands, fixture="dual-stacked", new=None):
        result = plan(fixture, dict(request, rid=42))
        self.assertEqual(result, {"type": "result", "id": 42, "ok": True, "error": "", "newWorkspace": new,
                                  "dryRun": True, "commands": commands}, request)

    def test_focus_window(self):
        self.check({"op": "focusWindow", "address": DUAL_GHOSTTY},
                   [["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{DUAL_GHOSTTY}" }})']])

    def test_switch_workspace_uses_omarchy_slots_within_the_block(self):
        self.check({"op": "switchWorkspace", "monitor": "eDP-1", "id": 2}, [["hyprctl", "dispatch", 'o.workspaces.focus(2, "eDP-1")']])
        self.check({"op": "switchWorkspace", "monitor": "HDMI-A-1", "id": 20}, [["hyprctl", "dispatch", 'o.workspaces.focus(10, "HDMI-A-1")']])

    def test_switch_named_workspace_by_validated_name(self):
        state = copy.deepcopy(raw("dual-stacked"))
        base = next(w for w in state["workspaces"] if w["id"] == 12)
        state["workspaces"] += [
            dict(base, id=-1337, name="notes", windows=0),
            dict(base, id=-1338, name="name:my notes", windows=0),
            dict(base, id=-1339, name="a" * 65, windows=0),  # 65-char name must NOT be truncated to valid 64-char name
        ]
        snapshot = ws.normalize(state)
        result = ws.perform({"op": "switchWorkspace", "monitor": "HDMI-A-1", "id": -1337}, snapshot, True)
        self.assertEqual(result["commands"], [["hyprctl", "eval",
                         'local ws = hl.get_workspace(-1337); '
                         'if not (ws and ws.monitor and ws.monitor.name == "HDMI-A-1" and (ws.name == "notes" or ws.name == "name:notes")) '
                         'then error("dicey-stale") end; '
                         'hl.dispatch(hl.dsp.focus({ monitor = "HDMI-A-1" })); '
                         'hl.dispatch(hl.dsp.focus({ workspace = "name:notes" }))']])
        # A name that is not plain or exceeds 64 chars never reaches Lua; another monitor or unknown id is stale.
        self.assertEqual(ws.perform({"op": "switchWorkspace", "monitor": "HDMI-A-1", "id": -1338}, snapshot, True)["error"], "invalid-name")
        self.assertEqual(ws.perform({"op": "switchWorkspace", "monitor": "HDMI-A-1", "id": -1339}, snapshot, True)["error"], "invalid-name")
        self.assertEqual(ws.perform({"op": "switchWorkspace", "monitor": "eDP-1", "id": -1337}, snapshot, True)["error"], "stale")
        self.assertEqual(ws.perform({"op": "switchWorkspace", "monitor": "HDMI-A-1", "id": -9}, snapshot, True)["error"], "stale")

    def test_set_layout_restores_named_previous_workspace(self):
        state = copy.deepcopy(raw("dual-stacked"))
        base = next(w for w in state["workspaces"] if w["id"] == 12)
        state["workspaces"].append(dict(base, id=-1337, name="name:notes", windows=1))
        by(state["monitors"], "name", "HDMI-A-1")["activeWorkspace"] = {"id": -1337, "name": "name:notes"}
        snapshot = ws.normalize(state)
        result = ws.perform({"op": "setLayout", "id": 12, "mode": "floating"}, snapshot, True)
        self.assertTrue(result["ok"], result)
        restore = result["commands"][-1][2]
        self.assertIn(
            'local prev = hl.get_workspace(-1337); '
            'if prev and prev.monitor and prev.monitor.name == "HDMI-A-1" and (prev.name == "notes" or prev.name == "name:notes") '
            'then hl.dispatch(hl.dsp.focus({ workspace = "name:notes" })) end',
            restore,
        )

    def test_switch_workspace_guest_or_without_omarchy(self):
        self.check({"op": "switchWorkspace", "monitor": "DP-1", "id": 5}, [["hyprctl", "eval",
                   'hl.dispatch(hl.dsp.focus({ monitor = "DP-1" })); hl.dispatch(hl.dsp.focus({ workspace = "5" }))']], fixture="triple")
        self.check({"op": "switchWorkspace", "monitor": "eDP-1", "id": 3}, [["hyprctl", "eval",
                   'hl.dispatch(hl.dsp.focus({ monitor = "eDP-1" })); hl.dispatch(hl.dsp.focus({ workspace = "3" }))']], fixture="single")

    def test_new_workspace_takes_the_lowest_free_slot(self):
        self.check({"op": "newWorkspace", "monitor": "HDMI-A-1"}, [["hyprctl", "dispatch", 'o.workspaces.focus(3, "HDMI-A-1")']], new=13)
        self.check({"op": "newWorkspace", "monitor": "eDP-1"}, [["hyprctl", "dispatch", 'o.workspaces.focus(3, "eDP-1")']], new=3)

    def test_move_window_by_slot_or_id(self):
        self.check({"op": "moveWindow", "address": DUAL_GHOSTTY, "monitor": "eDP-1", "slot": 4},
                   [lua_move(DUAL_GHOSTTY, 4, "eDP-1")])
        # Existing target: no relocation clause.
        self.check({"op": "moveWindow", "address": DUAL_GHOSTTY, "monitor": "HDMI-A-1", "id": 12}, [lua_move(DUAL_GHOSTTY, 12)])

    def test_send_to_special(self):
        self.check({"op": "sendToSpecial", "address": DUAL_T3, "name": "scratchpad"}, [["hyprctl", "dispatch",
                   f'hl.dsp.window.move({{ workspace = "special:scratchpad", follow = false, window = "address:{DUAL_T3}" }})']])

    def test_restore_window_precedence(self):
        tag = '"-omarchy-minimized-from-12"'
        # minimizedFrom wins without an explicit id, and the origin tag is removed.
        self.check({"op": "restoreWindow", "address": "0xf3"}, [lua_move("0xf3", 12, "HDMI-A-1"),
                   ["hyprctl", "dispatch", f'hl.dsp.window.tag({{ tag = {tag}, window = "address:0xf3" }})']], fixture="specials")
        # Explicit id beats minimizedFrom.
        self.check({"op": "restoreWindow", "address": "0xf3", "id": 1}, [lua_move("0xf3", 1),
                   ["hyprctl", "dispatch", f'hl.dsp.window.tag({{ tag = {tag}, window = "address:0xf3" }})']], fixture="specials")
        # No origin: the selected lane's active workspace, else the focused monitor's.
        self.check({"op": "restoreWindow", "address": "0xf5", "monitor": "eDP-1"}, [lua_move("0xf5", 1)], fixture="specials")
        self.check({"op": "restoreWindow", "address": "0xf5"}, [lua_move("0xf5", 11)], fixture="specials")

    def test_window_toggles(self):
        target = f'window = "address:{DUAL_FLOAT}"'
        self.check({"op": "toggleFloating", "address": DUAL_FLOAT}, [["hyprctl", "dispatch", f'hl.dsp.window.float({{ action = "toggle", {target} }})']])
        self.check({"op": "togglePin", "address": DUAL_FLOAT}, [["hyprctl", "dispatch", f'hl.dsp.window.pin({{ action = "toggle", {target} }})']])
        self.check({"op": "toggleFullscreen", "address": DUAL_FLOAT},
                   [["hyprctl", "dispatch", f'hl.dsp.window.fullscreen({{ mode = "fullscreen", action = "toggle", {target} }})']])
        # group.toggle acts on the active window: the eval aborts unless focus landed on the target.
        self.check({"op": "toggleGroup", "address": DUAL_FLOAT},
                   [["hyprctl", "eval", f'hl.dispatch(hl.dsp.focus({{ {target} }})); local active = hl.get_active_window(); '
                     f'if not (active and active.address == "{DUAL_FLOAT}") then error("dicey-stale") end; hl.dispatch(hl.dsp.group.toggle())']])
        self.check({"op": "closeWindow", "address": DUAL_FLOAT}, [["hyprctl", "dispatch", f'hl.dsp.window.close({{ {target} }})']])

    def test_set_layout_is_one_toggle_step(self):
        focus = ["hyprctl", "dispatch", 'o.workspaces.focus(1, "HDMI-A-1")']
        self.check({"op": "setLayout", "id": 11, "mode": "scrolling"}, [])  # already scrolling: no-op
        # Omarchy 4.6 cycles next as dwindle -> floating -> scrolling -> dwindle (back is the reverse).
        self.check({"op": "setLayout", "id": 11, "mode": "floating"}, [focus, guard(11), ["omarchy-hyprland-workspace-layout-toggle", "back"]])
        self.check({"op": "setLayout", "id": 11, "mode": "dwindle"}, [focus, guard(11), ["omarchy-hyprland-workspace-layout-toggle"]])
        # Workspace 2 is only previewed (1 is live on eDP-1) and HDMI-A-1 has focus: afterwards eDP-1 goes back
        # to 1 and focus returns to HDMI-A-1's window, only while eDP-1 still shows 2.
        self.check({"op": "setLayout", "id": 2, "mode": "dwindle"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(2, "eDP-1")'], guard(2), ["omarchy-hyprland-workspace-layout-toggle", "back"],
                    restore_view(2, 1)])
        # Cross-monitor, already live: eDP-1 keeps 1, focus goes back to HDMI-A-1's window.
        self.check({"op": "setLayout", "id": 1, "mode": "floating"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(1, "eDP-1")'], guard(1), ["omarchy-hyprland-workspace-layout-toggle"],
                    restore_view(1, None)])
        self.check({"op": "setLayout", "id": 2, "mode": "scrolling"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(2, "eDP-1")'], guard(2), ["omarchy-hyprland-workspace-layout-toggle"],
                    restore_view(2, 1)])
        self.check({"op": "setLayout", "id": 1, "mode": "scrolling"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(1, "eDP-1")'], guard(1), ["omarchy-hyprland-workspace-layout-toggle", "back"],
                    restore_view(1, None)])
        # Nothing focused in the snapshot: the monitor focus comes back instead.
        snapshot = snap("dual-stacked")
        snapshot["focus"]["window"] = ""
        result = ws.perform({"op": "setLayout", "id": 2, "mode": "dwindle"}, snapshot, True)
        self.assertEqual(result["commands"][-1], restore_view(2, 1, window=""))

    def test_move_workspace_predicts_the_new_id(self):
        move = lambda workspace_id, target_mon: [
            "hyprctl", "eval",
            f'local active = hl.get_active_workspace(); if not (active and active.id == {workspace_id}) then error("dicey-stale") end; '
            f'hl.dispatch(o.workspaces.move_to_monitor("{target_mon}"))']
        self.check({"op": "moveWorkspace", "id": 12, "monitor": "eDP-1"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(2, "HDMI-A-1")'], move(12, "eDP-1")], new=3)  # slot 2 taken -> lowest free 3
        self.check({"op": "moveWorkspace", "id": 1, "monitor": "HDMI-A-1"},
                   [["hyprctl", "dispatch", 'o.workspaces.focus(1, "eDP-1")'], move(1, "HDMI-A-1")], new=13)
        self.check({"op": "moveWorkspace", "id": 11, "monitor": "HDMI-A-1"}, [], new=11)  # already there
        self.check({"op": "moveWorkspace", "id": 41, "monitor": "DP-2"},
                   [["hyprctl", "eval", 'hl.dispatch(hl.dsp.focus({ monitor = "DP-4" })); hl.dispatch(hl.dsp.focus({ workspace = "41" }))'],
                    move(41, "DP-2")], fixture="quad", new=12)  # 41 is a guest on DP-4

    def test_leaving_minimized_always_drops_the_origin_tag(self):
        tag = lambda origin, address: ["hyprctl", "dispatch", f'hl.dsp.window.tag({{ tag = "-omarchy-minimized-from-{origin}", window = "address:{address}" }})']
        # Drag-out (moveWindow) and send-to-scratchpad from the dock both clean up like restore does.
        self.check({"op": "moveWindow", "address": "0xf3", "monitor": "eDP-1", "id": 1}, [lua_move("0xf3", 1), tag(12, "0xf3")], fixture="specials")
        self.check({"op": "moveWindow", "address": "0xf4", "monitor": "eDP-1", "slot": 5}, [lua_move("0xf4", 5, "eDP-1"), tag(11, "0xf4")],
                   fixture="specials")
        self.check({"op": "sendToSpecial", "address": "0xf3", "name": "scratchpad"},
                   [["hyprctl", "dispatch", 'hl.dsp.window.move({ workspace = "special:scratchpad", follow = false, window = "address:0xf3" })'],
                    tag(12, "0xf3")], fixture="specials")
        # A regular window carrying a stray tag, or an untagged dock window, gets no tag command.
        self.check({"op": "moveWindow", "address": "0xf1", "monitor": "eDP-1", "id": 1}, [lua_move("0xf1", 1)], fixture="specials")
        self.check({"op": "moveWindow", "address": "0xf5", "monitor": "eDP-1", "id": 1}, [lua_move("0xf5", 1)], fixture="specials")

    PRESERVE_HEAD = ('local focus_before = hl.get_active_window(); local focus_address = focus_before and focus_before.address or ""; '
                     'local monitor_before = hl.get_active_monitor(); local monitor_name = monitor_before and monitor_before.name or ""; '
                     'local home = hl.get_window("address:{a}").monitor; '
                     'local shown = home and home.active_workspace and home.active_workspace.id or 0; local cursor = hl.get_cursor_pos(); ')
    PRESERVE_TAIL = ('; local after = hl.get_window("address:{a}"); local now = after and after.monitor; '
                     'if shown ~= 0 and now and now.active_workspace and now.active_workspace.id ~= shown then '
                     'hl.dispatch(hl.dsp.focus({{ workspace = tostring(shown) }})) end; '
                     # S3: cursor before focus — a cursor warp under follow_mouse may refocus; focus is restored last.
                     'local cursor_after = hl.get_cursor_pos(); '
                     'if cursor and cursor_after and (math.abs(cursor_after.x - cursor.x) > 0.5 or math.abs(cursor_after.y - cursor.y) > 0.5) then '
                     'hl.dispatch(hl.dsp.cursor.move({{ x = cursor.x, y = cursor.y }})) end; '
                     'local active = hl.get_active_window(); '
                     'if focus_address ~= "" and (not active or active.address ~= focus_address) then '
                     'hl.dispatch(hl.dsp.focus({{ window = "address:" .. focus_address }})) '
                     'elseif focus_address == "" and monitor_name ~= "" then local m = hl.get_active_monitor() '
                     'if m and m.name ~= monitor_name then hl.dispatch(hl.dsp.focus({{ monitor = monitor_name }})) end end')

    def test_view_restore_order_is_workspace_then_cursor_then_focus(self):
        for request in ({"op": "swapWindows", "address": "0x5615d01b46d0", "target": "0x5615d01b4aa0"},
                        {"op": "repositionWindow", "address": "0x5615d0aa0020", "x": 700, "y": 1200}):
            text = plan("dual-stacked", request)["commands"][0][2]
            at = [text.index(marker) for marker in ("workspace = tostring(shown)", "hl.dsp.cursor.move", 'window = "address:" .. focus_address',
                                                    "monitor = monitor_name")]
            self.assertEqual(at, sorted(at), request)

    def test_swap_windows_in_the_same_workspace_keeps_the_view(self):
        # Workspace 12 is not live on HDMI-A-1 (11 is): the swap names both windows, never needs focus,
        # and restores the monitor's workspace / focus / cursor if Hyprland moved them anyway.
        a, b = "0x5615d01b46d0", "0x5615d01b4aa0"
        expected = (f'local a = hl.get_window("address:{a}"); local b = hl.get_window("address:{b}"); '
                    'if not (a and b and a.workspace and b.workspace and a.workspace.id == 12 and b.workspace.id == 12 '
                    'and not a.floating and not b.floating) then error("dicey-stale") end; '
                    + self.PRESERVE_HEAD.format(a=a)
                    + f'hl.dispatch(hl.dsp.window.swap({{ target = "address:{b}", window = "address:{a}" }}))'
                    + self.PRESERVE_TAIL.format(a=a))
        self.check({"op": "swapWindows", "address": a, "target": b}, [["hyprctl", "eval", expected]])

    def test_swap_windows_refuses_anything_but_two_tiled_windows_of_one_workspace(self):
        for request, error in (({"address": "0x5615d03bd440", "target": "0x5615d03bd440"}, "invalid-target"),
                               ({"address": "0x5615d03bd440", "target": "0x5615d01b46d0"}, "not-same-workspace"),
                               ({"address": "0x5615d03bd440", "target": "0xdead"}, "stale"),
                               ({"address": "0x5615d03bd440", "target": "address:0x1"}, "invalid-address"),
                               ({"address": "0x5615d03bd440"}, "invalid-address")):
            self.assertEqual(plan("dual-stacked", dict(request, op="swapWindows"))["error"], error, request)
        floating = copy.deepcopy(raw("dual-stacked"))
        for client in floating["clients"]:
            if client["address"] == "0x5615d0236990":
                client["floating"] = True
        result = ws.perform({"op": "swapWindows", "address": "0x5615d03bd440", "target": "0x5615d0236990"}, ws.normalize(floating), True)
        self.assertEqual(result["error"], "floating")
        special = ws.perform({"op": "swapWindows", "address": "0xf1", "target": "0xf2"}, snap("specials"), True)
        self.assertFalse(special["ok"])

    def test_reposition_floating_window_clamps_to_the_work_area(self):
        # eDP-1: origin (320, 1080), 1536×960 logical, 31 px bar; the 800×600 window fits x 320..1056, y 1111..1440.
        a = "0x5615d0aa0020"
        def expected(x, y):
            return (f'local w = hl.get_window("address:{a}"); if not (w and w.floating and w.workspace and w.workspace.id == 2 and w.at) '
                    'then error("dicey-stale") end; ' + self.PRESERVE_HEAD.format(a=a)
                    + f'local dx = {x} - math.floor(w.at.x + 0.5); local dy = {y} - math.floor(w.at.y + 0.5); '
                    f'if dx ~= 0 or dy ~= 0 then hl.dispatch(hl.dsp.window.move({{ x = dx, y = dy, relative = true, window = "address:{a}" }})) end'
                    + self.PRESERVE_TAIL.format(a=a))
        self.check({"op": "repositionWindow", "address": a, "x": 700, "y": 1200}, [["hyprctl", "eval", expected(700, 1200)]])
        self.check({"op": "repositionWindow", "address": a, "x": 700.4, "y": 1199.6}, [["hyprctl", "eval", expected(700, 1200)]])
        self.check({"op": "repositionWindow", "address": a, "x": 99999, "y": -5}, [["hyprctl", "eval", expected(1056, 1111)]])
        self.check({"op": "repositionWindow", "address": a, "x": -400, "y": 5000}, [["hyprctl", "eval", expected(320, 1440)]])

    def test_reposition_refuses_tiled_special_and_bad_coordinates(self):
        for request, error in (({"address": "0x5615d03bd440", "x": 1, "y": 1}, "not-floating"),
                               ({"address": "0x5615d0aa0020", "x": "1", "y": 1}, "invalid-position"),
                               ({"address": "0x5615d0aa0020", "x": True, "y": 1}, "invalid-position"),
                               ({"address": "0x5615d0aa0020", "x": float("nan"), "y": 1}, "invalid-position"),
                               ({"address": "0x5615d0aa0020", "x": 1, "y": 2e7}, "invalid-position"),
                               ({"address": "0x5615d0aa0020", "y": 1}, "invalid-position")):
            self.assertEqual(plan("dual-stacked", dict(request, op="repositionWindow"))["error"], error, request)

    def test_hide_special(self):
        self.check({"op": "hideSpecial", "name": "qconsole", "monitor": "HDMI-A-1"}, [["hyprctl", "eval",
                   'hl.dispatch(hl.dsp.focus({ monitor = "HDMI-A-1" })); hl.dispatch(hl.dsp.workspace.toggle_special("qconsole"))']],
                   fixture="specials")

    def test_cli_dry_run(self):
        output = subprocess.run([sys.executable, "-B", str(SCRIPT), "--fixture", str(FIXTURES / "dual-stacked.json"), "--action",
                                 json.dumps({"rid": 7, "op": "closeWindow", "address": DUAL_BTOP})], capture_output=True, text=True, timeout=10)
        self.assertEqual(output.returncode, 0, output.stderr)
        self.assertEqual(json.loads(output.stdout)["commands"], [["hyprctl", "dispatch", f'hl.dsp.window.close({{ window = "address:{DUAL_BTOP}" }})']])
        failed = subprocess.run([sys.executable, "-B", str(SCRIPT), "--fixture", str(FIXTURES / "dual-stacked.json"), "--action", "not json"],
                                capture_output=True, text=True, timeout=10)
        self.assertEqual((failed.returncode, json.loads(failed.stdout)["error"]), (1, "invalid-request"))


class Rejections(unittest.TestCase):
    """A7: malformed, injected and stale requests never produce commands."""

    def error(self, request, fixture="dual-stacked"):
        result = plan(fixture, request)
        self.assertFalse(result["ok"], request)
        self.assertNotIn("commands", result)
        return result["error"]

    def test_requests_and_ops(self):
        for request in (None, [], "focusWindow", 3):
            self.assertEqual(self.error(request), "invalid-request")
        for op in (None, "", "rm -rf", "__init__", "plan", "focus_window", "x" * 40, 3):
            self.assertEqual(self.error({"op": op}), "unknown-op", op)

    def test_addresses(self):
        for address in (None, 1, "", "0x", "0X5615", "5615d03bd440", "0x5615D03BD440", "0x" + "a" * 17,
                        '0x1" }) os.execute("id', "0x1\n", " 0x1"):
            self.assertEqual(self.error({"op": "closeWindow", "address": address}), "invalid-address", address)
        self.assertEqual(self.error({"op": "closeWindow", "address": "0xabc"}), "stale")

    def test_monitors(self):
        for monitor in (None, 1, "", 'eDP-1")) os.execute(("id', "eDP 1", "eDP-1\n", "x" * 65):
            self.assertEqual(self.error({"op": "newWorkspace", "monitor": monitor}), "invalid-monitor", monitor)
        self.assertEqual(self.error({"op": "newWorkspace", "monitor": "DP-9"}), "stale")

    def test_ids_slots_names_modes(self):
        for value in (0, -1, True, "3", 3.0, None, 10000):
            # A negative id is a named workspace: unknown ones are stale, never Lua.
            self.assertEqual(self.error({"op": "switchWorkspace", "monitor": "eDP-1", "id": value}), "stale" if value == -1 else "invalid-id", value)
            self.assertEqual(self.error({"op": "setLayout", "id": value, "mode": "dwindle"}), "invalid-id", value)
        for value in (0, 11, True, "1", 1.5):
            self.assertEqual(self.error({"op": "moveWindow", "address": DUAL_BTOP, "monitor": "eDP-1", "slot": value}), "invalid-slot", value)
        for name in (None, "", "Scratchpad", "special:scratchpad", 'a")os.execute("x', "a" * 33, "a b"):
            self.assertEqual(self.error({"op": "sendToSpecial", "address": DUAL_BTOP, "name": name}), "invalid-name", name)
        for mode in (None, "tiling", "master", "Dwindle", 1):
            self.assertEqual(self.error({"op": "setLayout", "id": 11, "mode": mode}), "invalid-mode", mode)

    def test_state_rules(self):
        self.assertEqual(self.error({"op": "togglePin", "address": DUAL_BTOP}), "not-floating")
        self.assertEqual(self.error({"op": "setLayout", "id": 13, "mode": "dwindle"}), "stale")
        self.assertEqual(self.error({"op": "moveWorkspace", "id": 19, "monitor": "eDP-1"}), "stale")
        self.assertEqual(self.error({"op": "switchWorkspace", "monitor": "eDP-1", "id": 15}), "stale")  # HDMI's empty slot
        self.assertEqual(self.error({"op": "hideSpecial", "name": "scratchpad", "monitor": "HDMI-A-1"}, "specials"), "not-open")
        self.assertEqual(self.error({"op": "hideSpecial", "name": "qconsole", "monitor": "eDP-1"}, "specials"), "not-open")
        self.assertEqual(self.error({"op": "setLayout", "id": 3, "mode": "floating"}, "single"), "unsupported")
        full = raw("single")
        full["workspaces"] = [dict(full["workspaces"][0], id=i, name=str(i)) for i in range(1, 11)]
        self.assertEqual(ws.perform({"op": "newWorkspace", "monitor": "eDP-1"}, ws.normalize(full), True)["error"], "full")
        self.assertEqual(ws.perform({"op": "focusWindow", "address": "0x10"}, ws.error_snapshot(), True)["error"], "ipc-unavailable")
        self.assertEqual(ws.perform({"op": "focusWindow", "address": "0x10"}, None, True)["error"], "ipc-unavailable")

    def test_lua_literal_refuses_unsafe_values(self):
        self.assertEqual(ws.lua("address:0x1"), '"address:0x1"')
        for value in ('a"b', "a\\b", "a\nb", "a b", "]]", "", "é"):
            with self.assertRaises(ws.ActionError):
                ws.lua(value)
        # A snapshot monitor whose name slipped past normalization still cannot reach Lua.
        snapshot = snap("dual-stacked")
        snapshot["monitors"][0]["name"] = 'HDMI"x'
        self.assertEqual(ws.perform({"op": "newWorkspace", "monitor": 'HDMI"x'}, snapshot, True)["error"], "invalid-monitor")

    def test_reply_id_is_only_an_integer_rid(self):
        self.assertIsNone(plan("dual-stacked", {"op": "focusWindow", "address": DUAL_T3, "id": 5})["id"])
        self.assertIsNone(plan("dual-stacked", {"op": "focusWindow", "address": DUAL_T3, "rid": "5"})["id"])
        self.assertEqual(plan("dual-stacked", {"op": "focusWindow", "address": DUAL_T3, "rid": 5})["id"], 5)


class Execution(unittest.TestCase):
    def test_live_run_executes_in_order_and_stops_on_failure(self):
        calls = []

        class Done:
            def __init__(self, code, out): self.returncode, self.stdout = code, out

        def runner(argv, **kwargs):
            calls.append((argv, kwargs["timeout"]))
            return Done(0, "ok")
        result = ws.perform({"rid": 1, "op": "setLayout", "id": 11, "mode": "floating"}, snap("dual-stacked"), False, runner)
        self.assertEqual(result, {"type": "result", "id": 1, "ok": True, "error": "", "newWorkspace": None})
        self.assertEqual([c[0][0] for c in calls], ["hyprctl", "hyprctl", "omarchy-hyprland-workspace-layout-toggle"])
        self.assertEqual([c[1] for c in calls], [5, 5, 15])
        calls.clear()
        result = ws.perform({"op": "setLayout", "id": 11, "mode": "floating"}, snap("dual-stacked"), False,
                            lambda argv, **kwargs: calls.append(argv) or Done(7, "error: no"))
        self.assertEqual((result["ok"], result["error"], len(calls)), (False, "command-failed", 1))
        result = ws.perform({"op": "focusWindow", "address": DUAL_T3}, snap("dual-stacked"), False, lambda *a, **k: Done(0, "error: bad"))
        self.assertEqual(result["error"], "command-failed")

        def boom(*args, **kwargs):
            raise subprocess.TimeoutExpired("hyprctl", 5)
        self.assertEqual(ws.perform({"op": "focusWindow", "address": DUAL_T3}, snap("dual-stacked"), False, boom)["error"], "command-failed")

    def test_set_layout_restores_the_view_even_when_the_toggle_fails(self):
        calls = []

        def runner(argv, **kwargs):
            calls.append(argv)
            return subprocess.CompletedProcess(argv, 1 if argv[0] == ws.TOGGLE else 0, "ok", "")
        result = ws.perform({"op": "setLayout", "id": 2, "mode": "dwindle"}, snap("dual-stacked"), False, runner)
        self.assertEqual((result["ok"], result["error"]), (False, "command-failed"))
        # Toggle exited 1, yet the restoration (eDP-1 back to 1, focus back to HDMI-A-1's window) still ran, last.
        self.assertEqual(calls[-1], restore_view(2, 1))
        self.assertEqual([argv[0] for argv in calls], ["hyprctl", "hyprctl", ws.TOGGLE, "hyprctl"])

    def test_set_layout_restores_after_success_a_stale_guard_and_reports_a_failed_restore(self):
        calls = []

        def ok(argv, **kwargs):
            calls.append(argv)
            return subprocess.CompletedProcess(argv, 0, "ok", "")
        result = ws.perform({"op": "setLayout", "id": 1, "mode": "floating"}, snap("dual-stacked"), False, ok)
        self.assertEqual((result["ok"], calls[-1]), (True, restore_view(1, None)))  # cross-monitor: focus back to HDMI-A-1

        calls.clear()

        def stale_guard(argv, **kwargs):
            calls.append(argv)
            stale = argv[:2] == ["hyprctl", "eval"] and "dicey-stale" in argv[2]
            return subprocess.CompletedProcess(argv, 7 if stale else 0, "dicey-stale" if stale else "ok", "")
        result = ws.perform({"op": "setLayout", "id": 2, "mode": "dwindle"}, snap("dual-stacked"), False, stale_guard)
        self.assertEqual((result["ok"], result["error"]), (False, "stale"))
        self.assertNotIn([ws.TOGGLE], calls)
        self.assertEqual(calls[-1], restore_view(2, 1))

        def failed_restore(argv, **kwargs):
            restoring = argv[:2] == ["hyprctl", "eval"] and "hl.get_workspace(2)" in argv[2]
            return subprocess.CompletedProcess(argv, 1 if restoring else 0, "ok", "")
        result = ws.perform({"op": "setLayout", "id": 2, "mode": "dwindle"}, snap("dual-stacked"), False, failed_restore)
        self.assertEqual((result["ok"], result["error"]), (False, "command-failed"))

    def test_a_failed_focus_guard_reports_stale_and_stops(self):
        calls = []

        def runner(argv, **kwargs):
            calls.append(argv)
            stale = argv[:2] == ["hyprctl", "eval"] and "dicey-stale" in argv[2]
            return subprocess.CompletedProcess(argv, 7 if stale else 0, 'error: [string "..."]:1: dicey-stale' if stale else "ok", "")
        for request in ({"op": "setLayout", "id": 11, "mode": "floating"}, {"op": "moveWorkspace", "id": 12, "monitor": "eDP-1"},
                        {"op": "toggleGroup", "address": DUAL_FLOAT}):
            calls.clear()
            result = ws.perform(request, snap("dual-stacked"), False, runner)
            self.assertEqual((result["ok"], result["error"], result["newWorkspace"]), (False, "stale", None), request)
            # Nothing that acts on "the active workspace/window" ran as a separate command after the failed guard.
            self.assertFalse(any(argv[0] == ws.TOGGLE or (argv[:2] == ["hyprctl", "dispatch"] and "move_to_monitor" in argv[-1]) for argv in calls), calls)

    def move_workspace(self, change):
        ok = lambda *a, **k: subprocess.CompletedProcess(a[0], 0, "ok", "")
        with tempfile.TemporaryDirectory() as directory:
            state = raw("dual-stacked")
            change(state)
            fake = FakeHyprland(directory, state)
            try:
                with patched_env({"XDG_RUNTIME_DIR": directory, "HYPRLAND_INSTANCE_SIGNATURE": "sig"}):
                    return ws.perform({"op": "moveWorkspace", "id": 12, "monitor": "eDP-1"}, snap("dual-stacked"), False, ok)
            finally:
                fake.close()

    def test_move_workspace_reports_the_destination_monitors_own_workspace(self):
        def moved(state):
            # Omarchy renumbered 12 -> 4 on eDP-1; global active AND destination active switched elsewhere (14).
            state["activeworkspace"] = {"id": 11, "name": "11"}
            by(state["monitors"], "name", "eDP-1")["activeWorkspace"] = {"id": 14, "name": "14"}
            state["workspaces"] = [w for w in state["workspaces"] if w["id"] != 12] + [
                {"id": 4, "name": "4", "monitor": "eDP-1", "windows": 1},
                {"id": 14, "name": "14", "monitor": "eDP-1", "windows": 0},
            ]
            for client in state["clients"]:
                if (client.get("workspace") or {}).get("id") == 12:
                    client["workspace"] = {"id": 4, "name": "4"}
                    client["monitor"] = 0
        result = self.move_workspace(moved)
        self.assertEqual((result["ok"], result["newWorkspace"]), (True, 4))

    def test_move_workspace_unconfirmed_returns_no_new_id(self):
        def unmoved(state):  # move_to_monitor silently did nothing: 12 is still on HDMI-A-1
            state["activeworkspace"] = {"id": 4, "name": "4"}
        self.assertEqual(self.move_workspace(unmoved)["newWorkspace"], None)

        def unrelated_dest(state):  # 12 vanished and destination shows unrelated workspace 14 (no moved windows)
            state["workspaces"] = [w for w in state["workspaces"] if w["id"] != 12] + [{"id": 14, "name": "14", "monitor": "eDP-1", "windows": 0}]
            state["clients"] = [c for c in state["clients"] if (c.get("workspace") or {}).get("id") != 12]
            by(state["monitors"], "name", "eDP-1")["activeWorkspace"] = {"id": 14, "name": "14"}
        self.assertEqual(self.move_workspace(unrelated_dest)["newWorkspace"], None)

        def elsewhere(state):  # destination shows a workspace Hyprland files under another monitor
            state["workspaces"] = [w for w in state["workspaces"] if w["id"] != 12]
            by(state["monitors"], "name", "eDP-1")["activeWorkspace"] = {"id": 11, "name": "11"}
        self.assertEqual(self.move_workspace(elsewhere)["newWorkspace"], None)
        # Empty workspace renumbered to 4 while unrelated new workspace 5 becomes active: ambiguous -> None.
        with tempfile.TemporaryDirectory() as directory:
            state = raw("dual-stacked")
            state["workspaces"] = [w for w in state["workspaces"] if w["id"] != 12] + [
                {"id": 4, "name": "4", "monitor": "eDP-1", "windows": 0},
                {"id": 5, "name": "5", "monitor": "eDP-1", "windows": 0},
            ]
            by(state["monitors"], "name", "eDP-1")["activeWorkspace"] = {"id": 5, "name": "5"}
            fake = FakeHyprland(directory, state)
            try:
                with patched_env({"XDG_RUNTIME_DIR": directory, "HYPRLAND_INSTANCE_SIGNATURE": "sig"}):
                    self.assertEqual(ws.confirm_move((12, "HDMI-A-1", "eDP-1", frozenset(), frozenset({1, 2}))), None)
            finally:
                fake.close()
        self.assertEqual(ws.confirm_move((12, "HDMI-A-1", "eDP-1"), Path("/nonexistent/socket")), None)  # IPC gone


# ---------------------------------------------------------------- watch harness

class patched_env:
    def __init__(self, values):
        self.values, self.saved = values, {}

    def __enter__(self):
        for key, value in self.values.items():
            self.saved[key] = os.environ.get(key)
            os.environ[key] = value

    def __exit__(self, *exc):
        for key, value in self.saved.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


class FakeHyprland:
    """Serves .socket.sock JSON queries from a raw fixture and pushes .socket2.sock events."""
    COMMANDS = {"j/monitors all": "monitors", "j/monitors": "monitors", "j/workspaces": "workspaces", "j/clients": "clients",
                "j/activewindow": "activewindow", "j/activeworkspace": "activeworkspace", "j/version": "version"}

    def __init__(self, runtime, state, signature="sig"):
        self.directory = Path(runtime) / "hypr" / signature
        self.directory.mkdir(parents=True, exist_ok=True)
        self.state = copy.deepcopy(state)
        self.lock = threading.Lock()
        self.listeners = []
        self.queries = 0
        self.closed = threading.Event()
        self.start()

    def start(self):
        self.closed.clear()
        self.requests = self.listen(".socket.sock", self.serve_request)
        self.events = self.listen(".socket2.sock", self.serve_events)

    def listen(self, name, handler):
        path = self.directory / name
        if path.exists():
            path.unlink()
        server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        server.bind(str(path))
        server.listen(16)
        server.settimeout(0.1)

        def loop():
            while not self.closed.is_set():
                try:
                    client, _ = server.accept()
                except socket.timeout:
                    continue
                except OSError:
                    break
                threading.Thread(target=handler, args=(client,), daemon=True).start()
            server.close()
        threading.Thread(target=loop, daemon=True).start()
        return server

    def serve_request(self, client):
        with client:
            command = client.recv(4096).decode()
            with self.lock:
                self.queries += 1
                value = self.state.get(self.COMMANDS.get(command, ""), {})
            client.sendall(json.dumps(value).encode())

    def serve_events(self, client):
        with self.lock:
            self.listeners.append(client)

    def push(self, *lines):
        with self.lock:
            for client in list(self.listeners):
                try:
                    client.sendall("".join(line + "\n" for line in lines).encode())
                except OSError:
                    self.listeners.remove(client)

    def update(self, change):
        with self.lock:
            change(self.state)

    def close(self):
        self.closed.set()
        with self.lock:
            for client in self.listeners:
                try:
                    client.shutdown(socket.SHUT_RDWR)
                    client.close()
                except OSError:
                    pass
            self.listeners = []
        for name in (".socket.sock", ".socket2.sock"):
            try:
                (self.directory / name).unlink()
            except OSError:
                pass
        time.sleep(0.15)


class Process:
    def __init__(self, args, env=None):
        self.proc = subprocess.Popen([sys.executable, "-B", str(SCRIPT)] + args, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, text=True, bufsize=1, env=env)
        self.started = time.monotonic()
        self.lines = queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in self.proc.stdout:
            self.lines.put((time.monotonic(), json.loads(line)))
        self.lines.put((time.monotonic(), None))

    def next(self, timeout=3.0):
        try:
            return self.lines.get(timeout=timeout)
        except queue.Empty:
            return None, None

    def drain(self, seconds):
        values, end = [], time.monotonic() + seconds
        while True:
            left = end - time.monotonic()
            if left <= 0:
                return values
            _, value = self.next(left)
            if value is not None:
                values.append(value)

    def send(self, value):
        self.proc.stdin.write(json.dumps(value) + "\n")
        self.proc.stdin.flush()

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait(5)
        for stream in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
            try:
                stream.close()
            except OSError:
                pass


class StalledHyprland:
    """A request socket that accepts and reads but never answers (a wedged compositor)."""

    def __init__(self, runtime, signature="sig"):
        self.directory = Path(runtime) / "hypr" / signature
        self.directory.mkdir(parents=True, exist_ok=True)
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(str(self.directory / ".socket.sock"))
        self.server.listen(16)
        self.accepted = threading.Event()
        self.clients = []
        self.closed = False
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while not self.closed:
            try:
                client, _ = self.server.accept()
            except OSError:
                return
            self.clients.append(client)
            self.accepted.set()

    def close(self):
        self.closed = True
        for item in self.clients + [self.server]:
            try:
                item.close()
            except OSError:
                pass


class Shutdown(unittest.TestCase):
    """A8: shutdown stays well under one second even with stalled IPC or running commands."""

    def test_request_is_cancelled_by_the_wakeup(self):
        with tempfile.TemporaryDirectory() as directory:
            stalled = StalledHyprland(directory)
            wakeup = ws.Wakeup()
            try:
                threading.Timer(0.1, wakeup.set).start()
                started = time.monotonic()
                with self.assertRaises(ws.IpcUnavailable) as caught:
                    ws.request("j/monitors", stalled.directory / ".socket.sock", timeout=5.0, cancel=wakeup)
                self.assertLess(time.monotonic() - started, 0.3)
                self.assertIn("cancelled", str(caught.exception))
                # The whole round trip shares one deadline.
                started = time.monotonic()
                with self.assertRaises(ws.IpcUnavailable):
                    ws.request("j/monitors", stalled.directory / ".socket.sock", timeout=0.15)
                self.assertLess(time.monotonic() - started, 0.4)
            finally:
                wakeup.close()
                stalled.close()

    def test_sigterm_during_a_stalled_request_exits_fast(self):
        with tempfile.TemporaryDirectory() as directory:
            stalled = StalledHyprland(directory)
            env = dict(os.environ, XDG_RUNTIME_DIR=directory, HYPRLAND_INSTANCE_SIGNATURE="sig", XDG_STATE_HOME=directory)
            process = Process(["--watch"], env=env)
            try:
                self.assertTrue(stalled.accepted.wait(5), "watcher never queried Hyprland")
                time.sleep(0.1)  # now blocked inside the initial snapshot's first request
                self.assertIsNone(process.proc.poll())
                started = time.monotonic()
                process.proc.send_signal(signal.SIGTERM)
                self.assertEqual(process.proc.wait(2), 0)
                elapsed = time.monotonic() - started
                self.assertLess(elapsed, 0.5, f"exit took {elapsed:.3f}s")
                # A shutdown is never reported as an IPC loss.
                self.assertEqual(process.drain(0.05), [])
            finally:
                process.close()
                stalled.close()

    def test_stdin_eof_during_a_stalled_request_exits_fast(self):
        with tempfile.TemporaryDirectory() as directory:
            stalled = StalledHyprland(directory)
            env = dict(os.environ, XDG_RUNTIME_DIR=directory, HYPRLAND_INSTANCE_SIGNATURE="sig", XDG_STATE_HOME=directory)
            process = Process(["--watch"], env=env)
            try:
                self.assertTrue(stalled.accepted.wait(5))
                time.sleep(0.1)
                started = time.monotonic()
                process.proc.stdin.close()
                self.assertEqual(process.proc.wait(2), 0)
                self.assertLess(time.monotonic() - started, 0.5)
            finally:
                process.close()
                stalled.close()

    def test_runner_terminates_and_reaps_in_flight_commands(self):
        runner = ws.Runner()
        outcome = {}

        def run():
            try:
                outcome["result"] = runner(["sleep", "30"], timeout=30)
            except subprocess.SubprocessError as error:
                outcome["error"] = error
        thread = threading.Thread(target=run)
        thread.start()
        deadline = time.monotonic() + 2
        while not runner.active and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertEqual(len(runner.active), 1)
        started = time.monotonic()
        stopped = runner.shutdown()
        thread.join(2)
        self.assertLess(time.monotonic() - started, 0.5)
        self.assertEqual(len(stopped), 1)
        self.assertIsNotNone(stopped[0].returncode)  # reaped, not orphaned
        self.assertIn("error", outcome)
        with self.assertRaises(subprocess.SubprocessError):
            runner(["true"])  # no new commands after shutdown
        self.assertEqual(ws.run_commands.__name__, "run_commands")
        # A runner that refuses becomes a command-failed result, never an exception.
        self.assertEqual(ws.perform({"op": "focusWindow", "address": DUAL_T3}, snap("dual-stacked"), False, runner)["error"],
                         "command-failed")

    def test_runner_shutdown_kills_nested_descendants(self):
        with tempfile.TemporaryDirectory() as directory:
            pid_file = Path(directory) / "child.pid"
            runner = ws.Runner()
            outcome = {}

            def run():
                try:
                    outcome["result"] = runner(["sh", "-c", f"sleep 30 & echo $! > {pid_file}; wait"], timeout=30)
                except subprocess.SubprocessError as error:
                    outcome["error"] = error

            thread = threading.Thread(target=run)
            thread.start()
            deadline = time.monotonic() + 2
            while (not pid_file.exists() or not pid_file.read_text().strip()) and time.monotonic() < deadline:
                time.sleep(0.01)
            child_pid = int(pid_file.read_text().strip())
            started = time.monotonic()
            runner.shutdown()
            thread.join(2)
            self.assertLess(time.monotonic() - started, 0.5)
            self.assertFalse(thread.is_alive(), "worker thread stayed blocked on grandchild")
            self.assertIn("error", outcome)
            # Confirm the nested descendant was also terminated (not orphaned).
            deadline = time.monotonic() + 0.5
            alive = True
            while time.monotonic() < deadline:
                try:
                    os.kill(child_pid, 0)
                    time.sleep(0.01)
                except ProcessLookupError:
                    alive = False
                    break
            self.assertFalse(alive, f"descendant pid {child_pid} survived shutdown")


class Watch(unittest.TestCase):
    """A8: streaming, sequential actions, clean exits, debounce over a real socket, IPC loss and retry."""

    def test_initial_snapshot_is_immediate(self):
        stream = io.StringIO()
        watcher = ws.Watcher(raw("single"), stream=stream, stdin=io.StringIO(""))
        started = time.monotonic()
        watcher.run()  # stdin is already at EOF: emits the initial snapshot, then stops
        self.assertLess(time.monotonic() - started, 1.0)
        first = json.loads(stream.getvalue().splitlines()[0])
        self.assertEqual((first["type"], first["ok"], first["seq"]), ("snapshot", True, 1))

    def test_fixture_watch_runs_actions_sequentially_and_exits_on_eof(self):
        process = Process(["--watch", "--fixture", str(FIXTURES / "dual-stacked.json")])
        try:
            at, first = process.next()
            self.assertEqual((first["type"], first["seq"], first["ok"]), ("snapshot", 1, True))
            for rid in range(1, 6):
                process.send({"rid": rid, "op": "focusWindow", "address": DUAL_T3})
            process.proc.stdin.write("not json\n\n")
            process.proc.stdin.flush()
            process.send({"rid": 9, "op": "togglePin", "address": DUAL_T3})
            values = []
            while len(values) < 7:
                _, value = process.next()
                self.assertIsNotNone(value)
                values.append(value)
            self.assertEqual([v["id"] for v in values], [1, 2, 3, 4, 5, None, 9])
            self.assertTrue(all(v["type"] == "result" for v in values))
            self.assertEqual(values[0]["commands"], [["hyprctl", "dispatch", f'hl.dsp.focus({{ window = "address:{DUAL_T3}" }})']])
            self.assertEqual((values[5]["error"], values[6]["error"]), ("invalid-request", "not-floating"))
            self.assertEqual(process.drain(0.4), [])  # forced refresh after actions is deduplicated
            started = time.monotonic()
            process.proc.stdin.close()
            self.assertEqual(process.proc.wait(2), 0)
            self.assertLess(time.monotonic() - started, 1.0)
        finally:
            process.close()

    def test_sigterm_exits_cleanly(self):
        process = Process(["--watch", "--fixture", str(FIXTURES / "single.json")])
        try:
            self.assertIsNotNone(process.next()[1])
            started = time.monotonic()
            process.proc.send_signal(signal.SIGTERM)
            self.assertEqual(process.proc.wait(2), 0)
            self.assertLess(time.monotonic() - started, 1.0)
        finally:
            process.close()

    def test_snapshot_cli(self):
        output = subprocess.run([sys.executable, "-B", str(SCRIPT), "--snapshot", "--fixture", str(FIXTURES / "states.json")],
                                capture_output=True, text=True, timeout=10)
        value = json.loads(output.stdout)
        self.assertEqual((output.returncode, value["seq"], value["ok"]), (0, 1, True))
        with tempfile.TemporaryDirectory() as directory:
            env = dict(os.environ, XDG_RUNTIME_DIR=directory, HYPRLAND_INSTANCE_SIGNATURE="missing")
            output = subprocess.run([sys.executable, "-B", str(SCRIPT), "--snapshot"], capture_output=True, text=True, timeout=10, env=env)
            self.assertEqual(output.returncode, 1)
            self.assertEqual(json.loads(output.stdout), {"type": "snapshot", "v": 1, "ok": False, "error": "ipc-unavailable", "seq": 1})
            output = subprocess.run([sys.executable, "-B", str(SCRIPT), "--action", '{"op":"focusWindow","address":"0x1"}'],
                                    capture_output=True, text=True, timeout=10, env=env)
            self.assertEqual(json.loads(output.stdout)["error"], "ipc-unavailable")

    def test_live_events_debounce_filter_dedupe_and_ipc_retry(self):
        with tempfile.TemporaryDirectory() as directory:
            fake = FakeHyprland(directory, raw("dual-stacked"))
            env = dict(os.environ, XDG_RUNTIME_DIR=directory, HYPRLAND_INSTANCE_SIGNATURE="sig", XDG_STATE_HOME=directory)
            process = Process(["--watch"], env=env)
            try:
                at, first = process.next()
                self.assertTrue(first["ok"])
                self.assertLess(at - process.started, 2.0)
                time.sleep(0.3)  # socket2 connected (its connect triggers one deduplicated refresh)
                process.drain(0.2)

                # Ignored events never query Hyprland.
                before = fake.queries
                fake.push("openlayer>>x", "closelayer>>x", "activelayout>>kb,us", "screencast>>1,0", "screencastv2>>1",
                          "bell>>", "submap>>resize")
                time.sleep(0.3)
                self.assertEqual(fake.queries, before)

                # Relevant event without a content change: queried, but not emitted.
                fake.push("activewindowv2>>5615d03bd440")
                time.sleep(0.3)
                self.assertGreater(fake.queries, before)
                self.assertEqual(process.drain(0.1), [])

                # A burst of 30 events every 10ms with a real change -> trailing/max-wait batching.
                fake.update(lambda state: state["clients"][0].update(title="renamed"))
                for _ in range(30):
                    fake.push("windowtitlev2>>5615d03bd440,renamed")
                    time.sleep(0.01)
                snapshots = process.drain(0.5)
                self.assertGreaterEqual(len(snapshots), 1)
                self.assertLessEqual(len(snapshots), 3)
                self.assertEqual(by(snapshots[-1]["windows"], "address", DUAL_T3)["title"], "renamed")
                self.assertEqual(snapshots[0]["seq"], first["seq"] + 1)

                # IPC loss -> one error snapshot; recovery within the 1s retry.
                fake.close()
                lost = process.drain(1.6)
                self.assertIn({"type": "snapshot", "v": 1, "ok": False, "error": "ipc-unavailable", "seq": snapshots[-1]["seq"] + 1}, lost)
                self.assertEqual(len(lost), 1)
                process.send({"rid": 3, "op": "focusWindow", "address": DUAL_T3})
                _, result = process.next()
                self.assertEqual((result["id"], result["error"]), (3, "ipc-unavailable"))
                fake.update(lambda state: state["clients"][0].update(title="back"))
                fake.start()
                _, recovered = process.next(3.0)
                self.assertTrue(recovered["ok"])
                self.assertEqual(by(recovered["windows"], "address", DUAL_T3)["title"], "back")

                process.proc.stdin.close()
                self.assertEqual(process.proc.wait(2), 0)
            finally:
                process.close()
                fake.close()


if __name__ == "__main__":
    unittest.main()
