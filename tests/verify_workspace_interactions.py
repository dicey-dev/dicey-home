"""Offscreen pointer/keyboard checks of the 04 / WORKSPACES console (no live session needed).

Runs tests/workspace_interactions.qml in an offscreen Quickshell against the
workspace fixtures (dry-run helper) and asserts:

  drag     Esc cancels a drag and latches until release: moving the pointer
           afterwards never re-arms it, the release sends nothing, and the click
           and double-click after a drag are suppressed. A completed drag drops.
  clip     With an overflowing tab row, tabs scrolled out of view have no hit
           area: every point over the other monitor's visible tabs hits those
           tabs, and the drop goes to the visible one.
  keys     Alt+digit / Alt+Shift+digit fire from Home with search focused, and
           are ignored (left unaccepted) while a tab label is being renamed.
  layout   16-character labels never elide at 1920 px; at 1366×768 with two
           monitors the selected stage stays >= 96 px with the window toggles shown.
  restore  An originless dock restore lands on the selected lane; dragging a
           window out of special:minimized drops its origin tag.
  preview  Clicking a tab, ←/→, 1–0 and clicking a tile only preview/select
           inside Home (zero requests); live vs viewing indicators differ;
           Space focuses the selected window; double-click on a tab switches
           the monitor and closes Home.
  draft    N reserves slot 2 between 1 and 3 locally (sorted 1, 2, 3); the
           draft survives selecting another workspace, accepts a window drop
           (moveWindow creates it on that monitor), reconciles with the real
           workspace, can be dismissed, is cleared on close, and N reports
           "full" once all ten slots are taken.
  reorder  Same-workspace drag: tiled tile→tile and row→row swap; a floating
           window on a previewed (not live) workspace repositions to the drop
           point; a tiled window over its own empty stage is a no-op.
  escdrag  (S1) Esc during a drag cancels the drag first even while a close is
           armed or a preview pan is set; releasing on a valid tab sends nothing.
  retain   (S4) An own-block workspace that vanishes while Home is open stays as
           an empty draft: an empty one left behind by browsing to another tab,
           and one whose windows all moved away; one Home moved does not.
  draftlabel (S5) A draft's label is local: × (or closing Home) drops it, the
           next draft in that slot has no label, promotion persists it once.
  named    (S9) A plain-named workspace switches by name from Enter and
           double-click; an odd name is preview-only everywhere (zero requests,
           no SWITCH ↗).
  geometry (S8) Compact and regular draft tabs keep "new · empty" clear of ×;
           lane metadata drops whole parts beside VIEWING · SWITCH ↗.
  web      (S7) The web-search tile reads Search “q” with an engine caption,
           neither truncated nor leaving the cell, at 1366 and 1920; the
           counter names the engine Enter uses.

Requires quickshell and the Omarchy shell (Commons/services/Ui) installed.
"""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SHELL = Path("/usr/share/omarchy/shell")
FIXTURES = ROOT / "tests/fixtures/hypr"

EXPECTED = {
    "drag": {"dragStarted": True, "hoverTab2": True, "escCancels": {"used": True, "dragging": False, "latched": True},
             "noRearm": {"dragging": False, "hover": False},
             "releaseNoRequest": {"same": True, "clickAllowed": False, "latched": False},
             "doubleClickSuppressed": True, "freshPressClickable": True, "completedDragClick": False, "dropOnTab2": True},
    "clip": {"clippedNeverWins": {"wrong": [], "clippedOverlapsEdp": True}, "dropOnVisibleEdpTab": True,
             # Nine occupied slots: they scroll, while next-free (+10) and Scratch stay pinned.
             "keycapsPinned": {"slots": [1, 2, 3, 4, 5, 6, 7, 8, 9], "pinned": ["+10", "S"], "scrolls": True}},
    "layout": {"wide1920": {"truncatedTabs": 0, "overflowY": False},
               "filmstrip": {"stage": 2, "tab": 2, "inactiveTab": 2, "sized": True, "fallback": True, "fixtureSafe": True},
               "libraryFallback": True,
               "cjk1920": {"truncatedTabs": 0, "overflowY": False},
               "compact1366": {"controlsInside": True, "mode": "focus", "stageOk": True, "toggles": True, "togglesFit": True, "truncatedTabs": 0, "overflowY": False},
               "tall2560": {"mode": "row", "hugged": True, "lowerExpanded": True, "overflowY": False}},
    "keys": {"searchFocused": True, "altOutsideAccepted": True, "altSwitched": {"requests": 0, "preview": {"shown": 12, "live": 11}},
             "altShiftAccepted": True,
             "altShiftSent": True, "renamingIgnored": {"homeAccepted": False, "deckUsed": False, "renaming": 12, "same": True}},
    "restore": {"restoreToSelectedLane": True, "dragOutUntags": True},
    "preview": {"tabClickPreviews": {"requests": 0, "edp": {"shown": 2, "live": 1}, "hdmi": {"shown": 11, "live": 11}, "selected": 2},
                "keysPreview": {"requests": 0, "left": 1, "digit": 1, "now": {"shown": 2, "live": 1}},
                "wheelPreview": {"requests": 0, "bothAxes": True, "down": 12, "clamp": 12, "partial": 12, "accum": 11, "edp": 1, "blockedRename": True, "restored": 2},
                "tileClickSelects": {"requests": 0, "selected": "0x5615d0aa0020", "onPreviewStage": True},
                "indicators": {"viewingSand": True, "liveDotOn1": True, "liveDotOn2": False},
                "spaceFocuses": {"focus": True, "closed": 0},
                "doubleClickSwitches": {"focus": True, "closed": 1}},
    "draft": {"draftCreated": {"requests": 0, "drafts": [12], "selected": 12, "hdmi": {"shown": 12, "live": 11},
                               "tabs": ["1", "2*", "3"], "keycaps": [1, 2, 3]},
              "draftSurvivesSelection": {"drafts": [12], "tabs": ["1", "2*", "3"], "hdmi": {"shown": 11, "live": 11}, "requests": 0},
              "dropOnDraft": {"hover": True, "move": True, "onMonitor": True},
              "draftReconciles": {"drafts": [], "tabs": ["1", "2", "3"]},
              "draftDismissVisible": True,
              "draftLifecycle": {"dismissed": 3, "beforeClose": 1, "afterClose": 0},
              "fullError": {"text": "All ten slots on this monitor are in use", "drafts": 8}},
    "escdrag": {"escArmed": {"stateArmed": True, "used": True, "dragging": False, "latched": True, "armedKept": True},
                "escArmedNoRequest": {"requests": 0, "dragging": False},
                "escPanned": {"statePanned": True, "used": True, "dragging": False, "latched": True, "panKept": True},
                "escPannedNoRequest": {"requests": 0, "dragging": False}, "escThenPan": 0,
                "renameBlockedInDrag": {"renameOpened": False, "escUsed": True, "dragging": False, "requests": 0}},
    "retain": {"browsedAway": {"hdmi": {"shown": 12, "live": 11}, "tabs": ["1", "2", "4"]},
               "emptyRetained": {"drafts": [14], "tabs": ["1", "2", "4*"], "selected": 12},
               "lastWindowRetained": {"drafts": [12, 14], "tabs": ["1", "2*", "4*"], "hdmi": {"shown": 11, "live": 11}},
               "failedMoveStillRetained": True,
               "movedNotRetained": {"drafts": [1, 12, 14], "edp": ["1*"]}},
    "draftlabel": {"draftRenamed": {"id": 12, "tab": "Scratch Idea", "persisted": "", "calls": 0, "kicker": "Scratch Idea"},
                   "recreatedEmpty": {"same": True, "label": "", "tabLabel": "", "persisted": "", "calls": 0},
                   "promotedPersists": {"persisted": "Promoted", "calls": '[[12,"Promoted"]]', "drafts": []},
                   "closeDropsLabel": {"persisted": "", "label": ""}},
    "named": {"namedSwitchable": {"can": True, "chip": "VIEWING  ·  SWITCH ↗", "number": "notes"},
              "namedEnter": {"name": True, "closed": 1}, "namedDoubleClick": True,
              "oddNameInert": {"requests": 0, "can": False, "chip": "VIEWING", "chipEnabled": False, "switchResult": -1}},
    "geometry": {"compactDraft": {"compact": True, "metaText": "new · empty", "clear": True, "truncated": False},
                 "regularDraft": {"compact": False, "metaText": "new · empty", "clear": True, "truncated": False},
                 "laneMetaWhole": {"mode": "row", "viewing": True, "fits": True, "noEllipsis": True, "prefix": True, "dropped": True,
                                   "text": "2560×1080  ·  21:9"}},
    "web": {"web1366": {"title": "Search “test query”", "titleWhole": True, "caption": "Unduck · Chrome", "captionWhole": True, "inCell": True,
                        "counter": "1 match · ↵ Unduck · Google Chrome"},
            "web1920": {"title": "Search “test query”", "titleWhole": True, "caption": "Unduck · Chrome", "captionWhole": True, "inCell": True,
                        "counter": "1 match · ↵ Unduck · Google Chrome"}},
    "reorder": {"tiledSwap": {"hover": True, "swap": True}, "rowSwap": {"hover": True, "swap": True},
                "floatingReposition": {"hover": True, "relative": True, "xOk": True, "yOk": True, "noSwitch": True},
                "tiledOwnStageNoop": {"hover": None, "requests": 0}},
    "glass": {"glassInstant": {"before": True, "droppedOpen": 0, "droppedSwitch": 0, "ready": True, "revStable": True},
              "glassExternalReload": {"revBumped": True, "ready": True},
              "glassMissingRecovery": {"fallbackOpaque": True, "revBumped": True, "ready": True}},
}


def many_tabs(path):
    """dual-stacked with nine workspaces on HDMI-A-1, so its tab row overflows at 1920 px."""
    state = json.loads((FIXTURES / "dual-stacked.json").read_text())
    base = next(w for w in state["workspaces"] if w["id"] == 12)
    for identifier in range(13, 20):
        state["workspaces"].append(dict(base, id=identifier, name=str(identifier), windows=0))
    path.write_text(json.dumps(state))
    return path


def gap_tabs(path):
    """dual-stacked with HDMI-A-1's workspace 12 renumbered to 13: slots 1 and 3, slot 2 free."""
    state = json.loads((FIXTURES / "dual-stacked.json").read_text())
    for workspace in state["workspaces"]:
        if workspace["id"] == 12:
            workspace.update(id=13, name="13")
    for client in state["clients"]:
        if client["workspace"]["id"] == 12:
            client["workspace"] = {"id": 13, "name": "13"}
    path.write_text(json.dumps(state))
    return path


def named_tabs(path):
    """dual-stacked plus two named workspaces on eDP-1: "notes" (switchable) and "my notes" (not a plain name)."""
    state = json.loads((FIXTURES / "dual-stacked.json").read_text())
    base = next(w for w in state["workspaces"] if w["id"] == 2)
    state["workspaces"] += [dict(base, id=-1337, name="notes", windows=0), dict(base, id=-1338, name="my notes", windows=0)]
    path.write_text(json.dumps(state))
    return path


def run_case(directory, case, fixture):
    env = dict(os.environ, HARNESS_CASE=case, DICEY_WORKSPACES_FIXTURE=str(fixture), XDG_STATE_HOME=str(directory / "state"),
               QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="rhi", QSG_RHI_BACKEND="opengl")
    output = subprocess.run(["quickshell", "-p", str(directory / "shell.qml")], capture_output=True, text=True, timeout=90, env=env)
    text = output.stdout + output.stderr
    checks = {}
    for match in re.finditer(r"CHECK (\w+) (.+)", text):
        checks[match[1]] = json.loads(match[2])
    errors = [line for line in text.splitlines() if re.search(r"ReferenceError|TypeError|has crashed|shell\.qml:\d+", line)]
    return checks, errors


def main():
    failures = []
    with tempfile.TemporaryDirectory(prefix="dicey-ws-interactions-") as name:
        directory = Path(name)
        for link in ("Commons", "services", "Ui"):
            (directory / link).symlink_to(SHELL / link)
        (directory / "plugin").symlink_to(ROOT)
        (directory / "shell.qml").write_text((ROOT / "tests/workspace_interactions.qml").read_text())
        (directory / "state").mkdir()
        # Two tiny valid PNGs for the glass-mode preload and external-change test.
        import struct, zlib
        def tiny_png(rgb):
            def chunk(tag, data):
                return struct.pack("!I", len(data)) + tag + data + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)
            raw = b"\x00" + bytes(rgb)
            return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack("!IIBBBBB", 1, 1, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
        current_dir = directory / "state" / "omarchy" / "current"
        current_dir.mkdir(parents=True)
        (current_dir / "wall-a.png").write_bytes(tiny_png((40, 30, 50)))
        (current_dir / "wall-b.png").write_bytes(tiny_png((20, 60, 80)))
        (current_dir / "background").symlink_to(current_dir / "wall-a.png")
        fixtures = {"drag": FIXTURES / "dual-stacked.json", "clip": many_tabs(directory / "many-tabs.json"),
                    "keys": FIXTURES / "dual-stacked.json", "layout": FIXTURES / "dual-stacked.json",
                    "restore": FIXTURES / "specials.json", "preview": FIXTURES / "dual-stacked.json",
                    "draft": gap_tabs(directory / "gap-tabs.json"), "reorder": FIXTURES / "dual-stacked.json",
                    "escdrag": FIXTURES / "dual-stacked.json", "retain": FIXTURES / "dual-stacked.json",
                    "draftlabel": gap_tabs(directory / "gap-tabs-2.json"), "named": named_tabs(directory / "named-tabs.json"),
                    "geometry": FIXTURES / "dual-stacked.json", "web": FIXTURES / "dual-stacked.json",
                    "glass": FIXTURES / "dual-stacked.json"}
        for case, expected in EXPECTED.items():
            checks, errors = run_case(directory, case, fixtures[case])
            for key, value in expected.items():
                status = "ok" if checks.get(key) == value else "FAIL"
                print(f"{status:4} {case}.{key} = {json.dumps(checks.get(key))}")
                if status != "ok":
                    failures.append(f"{case}.{key}: expected {value}, got {checks.get(key)}")
            if case == "clip":
                print(f"     clip.overflowing = {json.dumps(checks.get('overflowing'))}")
                overflow = checks.get("overflowing") or {}
                if not overflow.get("clipped"):
                    failures.append("clip: the tab row did not overflow, so the regression was not exercised")
            for line in errors:
                failures.append(f"{case}: {line.strip()}")
    if failures:
        print("\n".join(["", "FAILED:"] + failures))
        return 1
    print("Workspace console interactions passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
