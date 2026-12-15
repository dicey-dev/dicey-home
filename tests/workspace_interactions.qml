import QtQuick
import Quickshell
import qs.Commons
import qs.services as Services
import "plugin/home" as DH

// Offscreen interaction checks for the workspace console (run by
// tests/verify_workspace_interactions.py): drag-cancel latch, clipped drop targets,
// global Alt+digit outside the console / while renaming, originless restore.
ShellRoot {
  id: root
  readonly property string which: Quickshell.env("HARNESS_CASE") || "drag"
  Services.AppLibrary { id: apps; omarchyPath: "/usr/share/omarchy" }
  QtObject {
    id: controller
    property bool glassMode: root.which === "glass"
    property var hiddenTiles: []
    property real pollInterval: 1.2
    property string tempUnit: "C"
    // Valid 16-character labels must never elide in a tab.
    property var workspaceLabels: ({"11": "Design Review 16", "2": "Weekly Planning!"})
    // Persists like the real controller, and records every call, so a draft
    // label leaking into persistence (S5) is visible.
    property var labelCalls: []
    function setWorkspaceLabel(id, text) {
      var next = Object.assign({}, workspaceLabels)
      if (text) next[String(id)] = text; else delete next[String(id)]
      workspaceLabels = next
      labelCalls = labelCalls.concat([[id, text]])
      return "ok"
    }
    function migrateWorkspaceLabel(from, to) { return "ok" }
  }
  QtObject {
    id: menu
    property bool opened: root.which !== "glass"
    property string activeMenu: "root"
    property string filterText: ""
    property var diceyControlSnapshot: []
    property var appLibrary: apps
    property int selectedIndex: -1
    property bool cursorActive: false
    property int diceyControlPublishCount: 0
    property int cancels: 0
    function setFilter(text) { filterText = text }
    function diceyPublishControlRows() {}
    function diceyActivateControlRow(id, close) { return false }
    function diceyControlIndex(id) { return -1 }
    function requestDeleteSelected() {}
    function cancel() { cancels++ }
    function setActiveMenu(name, keep) { activeMenu = name }
    function openRoute(route) {}
  }
  FloatingWindow {
    implicitWidth: 1920; implicitHeight: 1080; visible: true; color: "black"
    DH.Home {
      id: home
      width: root.which === "glass" ? 0 : 1920
      height: root.which === "glass" ? 0 : 1080
      menu: menu; controller: controller
      onWallpaperReadyChanged: {
        if (root.glassPhase === "open" && !wallpaperReady) root.glassDroppedOpen++
        if (root.glassPhase === "switch" && !wallpaperReady) root.glassDroppedSwitch++
      }
    }
  }
  property string glassPhase: "init"
  property int glassDroppedOpen: 0
  property int glassDroppedSwitch: 0
  function find(item, name) {
    if (!item) return null
    if (item.objectName === name) return item
    var kids = item.children || []
    for (var i = 0; i < kids.length; i++) { var hit = find(kids[i], name); if (hit) return hit }
    var res = item.resources || []
    for (var j = 0; j < res.length; j++) { var rhit = find(res[j], name); if (rhit) return rhit }
    return null
  }
  function ev(key, mods, scan, text) { return {key: key, modifiers: mods || 0, nativeScanCode: scan || 0, text: text || "", accepted: false, isAutoRepeat: false} }
  function log(name, value) { console.log("CHECK " + name + " " + JSON.stringify(value)) }
  property var deck: null
  property int keysRid: 0
  property int rid0: 0
  property int cancels0: 0
  property var memo: ({})
  property var fake: null
  property var results: []
  function tab(id) { return deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "tab" && t.dropInfo.id === id })[0] }
  function tile(address) { return deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "window" && t.dropInfo.address === address && t.objectName !== "row" && t.rect !== undefined })[0] }
  function stageOf(monitor) { return deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "stage" && t.dropInfo.monitor === monitor })[0] }
  function area(item, name) { return find(item, name) }
  function frames(item) {
    if (item instanceof DH.WorkspaceFrame) return [item]
    var result = []
    for (var child of item.children || []) result = result.concat(frames(child))
    return result
  }
  // Requests sent so far (pending + settled) — a pure preview must not add one.
  function fingerprint() { return deck.service.nextRid }
  function shownOn(monitor) { var row = deck.inspect().shown.filter(function(entry) { return entry[0] === monitor })[0]; return row ? {shown: row[1], live: row[2]} : null }
  function tabsOf(monitor) { var row = deck.inspect().tabOrder.filter(function(entry) { return entry[0] === monitor })[0]; return row ? row[1] : [] }
  function command() { var r = deck.service.lastResult; return r && r.ok && r.commands ? JSON.stringify(r.commands) : "" }
  // Drag `address` from `source` (an Item inside the deck) along deck points, releasing on the last.
  function dragAlong(source, address, points, grab) {
    var start = source.mapToItem(deck, grab ? grab.x : source.width / 2, grab ? grab.y : source.height / 2)
    var local = fake.parent === source ? null : null
    fake.parent = source; fake.x = 0; fake.y = 0
    var origin = fake.mapFromItem(deck, start.x, start.y)
    deck.dragEndedAt = 0
    deck.pointerPressed(fake, origin.x, origin.y)
    var info = function() { return {kind: "window", address: address, label: "W", app: {}, grab: grab || null} }
    deck.pointerMoved(fake, origin.x + 30, origin.y, info)
    var hover = null
    for (var i = 0; i < points.length; i++) {
      var p = fake.mapFromItem(deck, points[i].x, points[i].y)
      deck.pointerMoved(fake, p.x, p.y, info)
      hover = deck.dropHover
    }
    var last = fake.mapFromItem(deck, points[points.length - 1].x, points[points.length - 1].y)
    deck.pointerReleased(fake, last.x, last.y)
    return hover
  }
  function laneItem(name) { return deck.laneItems[name] }
  // Start a window drag from the HDMI-A-1 stage with the fake pointer.
  function startDrag() {
    var stage = stageOf("HDMI-A-1")
    if (!fake) fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', stage)
    fake.parent = stage; fake.x = 0; fake.y = 0
    deck.dragEndedAt = 0
    deck.pointerPressed(fake, 5, 5)
    deck.pointerMoved(fake, 30, 5, function() { return {kind: "window", address: "0x5615d0236580", label: "Ghostty", app: {}} })
  }
  function releaseOn(item) { var c = center(item), local = fake.mapFromItem(deck, c.x, c.y); deck.pointerReleased(fake, local.x, local.y) }
  // A snapshot copy with workspace `id` dropped (its windows moved to `to`).
  function without(id, to) {
    var next = JSON.parse(JSON.stringify(deck.snapshot))
    next.workspaces = next.workspaces.filter(function(w) { return w.id !== id })
    for (var i = 0; i < next.windows.length; i++) if (next.windows[i].workspace === id) next.windows[i].workspace = to
    for (var j = 0; j < next.workspaces.length; j++) if (next.workspaces[j].id === to) next.workspaces[j].windows += 1
    return next
  }
  // Right edge of `item` (its painted text when it is a Text) in `space` coordinates.
  function rightIn(item, space) { var w = item.contentWidth !== undefined ? Math.min(item.width, item.contentWidth) : item.width; return item.mapToItem(space, w, 0).x }
  function webTile() {
    var title = find(home, "tileTitle"), caption = find(home, "tileCaption"), cell = title ? title.parent.parent : null
    var bottom = caption ? caption.mapToItem(cell, 0, caption.height).y : 0
    return {title: title ? title.text : null, titleWhole: !!title && !title.truncated, caption: caption && caption.visible ? caption.text : null,
      captionWhole: !!caption && !caption.truncated, inCell: !!cell && bottom <= cell.height + 0.5,
      counter: home.inspect().apps.counter}
  }
  function center(item) { var r = deck.visibleRect(item); return r ? Qt.point(r.x + r.width / 2, r.y + r.height / 2) : null }
  // Move the fake pointer to a deck point.
  function moveTo(point) { var local = fake.mapFromItem(deck, point.x, point.y); deck.pointerMoved(fake, local.x, local.y, function() { return {kind: "window", address: "0x5615d0236580", label: "Ghostty", app: {}} }) }
  property int step: 0
  property var steps: ({
    drag: [
      function() {
        deck = find(home, "workspaces")
        var stage = deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "stage" && t.dropInfo.monitor === "HDMI-A-1" })[0]
        fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', stage)
        deck.pointerPressed(fake, 5, 5)
        deck.pointerMoved(fake, 30, 5, function() { return {kind: "window", address: "0x5615d0236580", label: "Ghostty", app: {}} })
        root.log("dragStarted", deck.dragging)
        moveTo(center(tab(2)))
        root.log("hoverTab2", deck.dropHover === tab(2))
        deck.forceActiveFocus()
        var esc = ev(0x01000000); var used = deck.handleKey(esc)
        root.log("escCancels", {used: used, dragging: deck.dragging, latched: deck.dragCancelled})
        moveTo(center(tab(1)))
        moveTo(center(tab(12)))
        root.log("noRearm", {dragging: deck.dragging, hover: deck.dropHover !== null})
        var before = deck.service.pending + ":" + JSON.stringify(deck.service.lastResult)
        deck.pointerReleased(fake)
        root.log("releaseNoRequest", {same: before === deck.service.pending + ":" + JSON.stringify(deck.service.lastResult), clickAllowed: deck.clickAllowed(), latched: deck.dragCancelled})
        // Second press of a double-click right after the cancelled drag stays suppressed.
        deck.pointerPressed(fake, 5, 5)
        root.log("doubleClickSuppressed", !deck.clickAllowed())
        deck.pointerReleased(fake)
        // A completed drag uses the RELEASE coordinates, not stale last-move coordinates.
        deck.dragEndedAt = 0
        deck.pointerPressed(fake, 5, 5)
        root.log("freshPressClickable", deck.clickAllowed())
        deck.pointerMoved(fake, 30, 5, function() { return {kind: "window", address: "0x5615d0236580", label: "Ghostty", app: {}} })
        moveTo(center(tab(12)))
        var rel = fake.mapFromItem(deck, center(tab(2)).x, center(tab(2)).y)
        deck.pointerReleased(fake, rel.x, rel.y)
        root.log("completedDragClick", deck.clickAllowed())
      },
      function() {
        var r = deck.service.lastResult
        root.log("dropOnTab2", r && r.ok && JSON.stringify(r.commands).indexOf('workspace = \\"2\\"') >= 0)
        Qt.quit()
      }
    ],
    clip: [
      function() {
        deck = find(home, "workspaces")
        var hdmi = deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "tab" && t.dropInfo.monitor === "HDMI-A-1" })
        var clipped = hdmi.filter(function(t) { return deck.visibleRect(t) === null })
        root.log("overflowing", {tabs: hdmi.length, clipped: clipped.length})
        var caps = deck.inspect().keycaps
        root.log("keycapsPinned", {slots: caps.slots, pinned: caps.pinned, scrolls: caps.scrolls})
        var stage = deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "stage" && t.dropInfo.monitor === "HDMI-A-1" })[0]
        fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', stage)
        deck.pointerPressed(fake, 5, 5)
        deck.pointerMoved(fake, 30, 5, function() { return {kind: "window", address: "0x5615d0236580", label: "Ghostty", app: {}} })
        // Every visible eDP tab point must hit that eDP tab, never a clipped HDMI tab geometrically under it.
        var edp = [tab(1), tab(2)], wrong = []
        for (var i = 0; i < edp.length; i++) {
          var r = deck.visibleRect(edp[i])
          for (var fx = 0.1; fx < 1; fx += 0.2) for (var fy = 0.2; fy < 1; fy += 0.3) {
            var p = Qt.point(r.x + r.width * fx, r.y + r.height * fy), hit = deck.hitTest(p)
            if (hit !== edp[i]) wrong.push([edp[i].dropInfo.id, hit ? hit.dropInfo.id : null])
          }
        }
        // Old rule (delegate bounds + visible) would have let a clipped HDMI tab overlap eDP's tabs.
        var overlap = clipped.some(function(t) {
          var a = t.mapToItem(deck, 0, 0, t.width, t.height), b = edp[0].mapToItem(deck, 0, 0, edp[0].width, edp[0].height)
          return a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
        })
        root.log("clippedNeverWins", {wrong: wrong, clippedOverlapsEdp: overlap})
        moveTo(center(tab(1)))
        deck.pointerReleased(fake)
      },
      function() {
        var r = deck.service.lastResult
        root.log("dropOnVisibleEdpTab", r && r.ok && JSON.stringify(r.commands).indexOf('workspace = \\"1\\"') >= 0)
        Qt.quit()
      }
    ],
    keys: [
      function() {
        deck = find(home, "workspaces")
        home.focusSearch()
        root.log("searchFocused", !deck.activeFocus)
        root.keysRid = deck.service.nextRid
        var e = ev(0x32, 0x08000000, 11, "2"); home.handleKey(e)
        root.log("altOutsideAccepted", e.accepted)
      },
      function() {
        // Alt+2 previews slot 2 of the selected lane (HDMI-A-1 → 12) inside Home: no Hyprland request.
        root.log("altSwitched", {requests: deck.service.nextRid - root.keysRid, preview: root.shownOn("HDMI-A-1")})
        deck.selectWindow("0x5615d0236580", 11)
        home.focusSearch()
        var e = ev(0x33, 0x08000000 | 0x02000000, 12, "#"); home.handleKey(e)
        root.log("altShiftAccepted", e.accepted)
      },
      function() {
        var r = deck.service.lastResult
        root.log("altShiftSent", r && r.ok && JSON.stringify(r.commands).indexOf('workspace = \\"13\\"') >= 0)
        deck.startRename(12)
        var before = JSON.stringify(deck.service.lastResult)
        var e = ev(0x31, 0x08000000, 10, "1"); home.handleKey(e)
        var d = ev(0x31, 0x08000000, 10, "1"); var used = deck.handleKey(d)
        root.log("renamingIgnored", {homeAccepted: e.accepted, deckUsed: used, renaming: deck.renamingId, same: before === JSON.stringify(deck.service.lastResult)})
        deck.cancelRename()
        Qt.quit()
      }
    ],
    layout: [
      function() {
        deck = find(home, "workspaces")
        var w = deck.inspect()
        // The third scrolling column is outside the monitor on both maps.
        // A fixture must never capture a real client with a matching address.
        var stageFrames = root.frames(root.stageOf("HDMI-A-1"))
        var stripFrames = root.frames(root.tab(11))
        root.log("filmstrip", {stage: stageFrames.length, tab: stripFrames.length,
          inactiveTab: root.frames(root.tab(12)).length,
          sized: stageFrames.concat(stripFrames).every(function(f) { return f.width > 0 && f.height > 0 }),
          fallback: root.find(root.tile("0x5615d03bd440"), "frameFallback").visible,
          fixtureSafe: root.frames(deck).every(function(f) { return !f.address && !f.hasContent })})
        root.log("wide1920", {truncatedTabs: w.truncatedTabs, overflowY: home.inspect().overflowY})
        // Also verify 16 full-width CJK characters do not elide at 1920 px, and appLibrary fallback unwraps {entry}.
        controller.workspaceLabels = Object.assign({}, controller.workspaceLabels, {"11": "測測測測測測測測測測測測測測測測"})
        var fakeLib = {sortedEntries: function() { return [{entry: {id: "custom.fallback.desktop", startupWMClass: "custom.fallback", name: "Custom Fallback", icon: "utilities-terminal"}}] }}
        var apps = deck.libraryApps(fakeLib)
        var matched = deck.matchEntry(apps, "custom.fallback")
        root.log("libraryFallback", !!(matched && matched.icon === "utilities-terminal" && matched.name === "Custom Fallback"))
      },
      function() {
        var w = deck.inspect()
        root.log("cjk1920", {truncatedTabs: w.truncatedTabs, overflowY: home.inspect().overflowY})
        home.width = 1366; home.height = 768
      },
      function() {
        var w = deck.inspect()
        var scratch = deck.targets.find(function(t) { return t.dropInfo && t.dropInfo.type === "keycap" && t.dropInfo.special })
        var inside = scratch && scratch.mapToItem(deck, 0, scratch.height).y < deck.height - 4
        root.log("compact1366", {controlsInside: inside, mode: w.laneMode, stageOk: w.stage[1] >= 96, toggles: w.strip.toggles > 0, togglesFit: w.strip.togglesFit, truncatedTabs: w.truncatedTabs,
          overflowY: home.inspect().overflowY})
        home.width = 2560; home.height = 1440
      },
      function() {
        var w = deck.inspect()
        var lanes = deck.desk.lanes
        var tight = lanes.every(function(l) {
          var s = root.stageOf(deck.laneInfos[l.index].name)
          var lane = root.laneItem(deck.laneInfos[l.index].name)
          var top = s.mapToItem(lane, 0, 0).y
          var bottom = lane.height - l.tabs.height - (top + s.height)
          return Math.abs(top - 28) <= 1 && Math.abs(bottom) <= 1 && Math.abs(s.mapToItem(lane, 0, 0).x - 8) <= 1
        })
        root.log("tall2560", {mode: w.laneMode, hugged: w.desk[1] < 420 && tight, lowerExpanded: w.lowerBand > 450,
          overflowY: home.inspect().overflowY})
        Qt.quit()
      }
    ],
    preview: [
      function() {
        deck = find(home, "workspaces")
        fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', deck)
        root.rid0 = root.fingerprint()
        // Single click on eDP-1's tab 2 (1 is live there): preview only.
        root.area(root.tab(2), "tabArea").clicked(null)
        root.log("tabClickPreviews", {requests: root.fingerprint() - root.rid0, edp: root.shownOn("eDP-1"), hdmi: root.shownOn("HDMI-A-1"),
          selected: deck.selectedWorkspace})
        // ← / → and 1–0 inside the console move the preview, never the monitor.
        deck.forceActiveFocus()
        deck.handleKey(ev(0x01000012)); var left = root.shownOn("eDP-1").shown
        deck.handleKey(ev(0x31, 0, 10, "1")); var digit = root.shownOn("eDP-1").shown
        deck.handleKey(ev(0x32, 0, 11, "2"))
        root.log("keysPreview", {requests: root.fingerprint() - root.rid0, left: left, digit: digit, now: root.shownOn("eDP-1")})
        // Scrolling over a lane's filmstrip steps that monitor's workspaces (wheel + touchpad accumulation, clamped at ends, blocked while renaming).
        var hdmiLane = root.laneItem("HDMI-A-1"), edpLane = root.laneItem("eDP-1")
        var wheelHandler = root.find(hdmiLane, "tabWheel")
        hdmiLane.scrollTabs(-120); var wDown = root.shownOn("HDMI-A-1").shown
        hdmiLane.scrollTabs(-120); var wClamp = root.shownOn("HDMI-A-1").shown
        hdmiLane.scrollTabs(50); hdmiLane.scrollTabs(50); var wPartial = root.shownOn("HDMI-A-1").shown
        hdmiLane.scrollTabs(40); var wAccum = root.shownOn("HDMI-A-1").shown
        edpLane.scrollTabs(120); var wEdp = root.shownOn("eDP-1").shown
        deck.startRename(1); var wRename = edpLane.scrollTabs(-120); deck.cancelRename()
        edpLane.scrollTabs(-120)
        root.log("wheelPreview", {requests: root.fingerprint() - root.rid0, bothAxes: !!wheelHandler && wheelHandler.orientation === (Qt.Horizontal | Qt.Vertical),
          down: wDown, clamp: wClamp, partial: wPartial, accum: wAccum, edp: wEdp, blockedRename: !wRename, restored: root.shownOn("eDP-1").shown})
        // Stage tiles of the previewed workspace (2) are drawn on eDP-1's stage; clicking one only selects it.
        var floater = root.tile("0x5615d0aa0020")
        root.area(floater, "tileArea").clicked(null)
        root.log("tileClickSelects", {requests: root.fingerprint() - root.rid0, selected: deck.selectedWindow, onPreviewStage: !!floater})
        // Live vs viewing indicators.
        var two = root.tab(2), one = root.tab(1)
        root.log("indicators", {viewingSand: two.viewing && two.border.color === deck.sand, liveDotOn1: root.find(one, "liveDot").visible,
          liveDotOn2: root.find(two, "liveDot").visible})
        // Explicit Space with a window selected: focus it, Home stays open.
        root.cancels0 = menu.cancels
        deck.handleKey(ev(0x20, 0, 65, " "))
      },
      function() {
        root.log("spaceFocuses", {focus: root.command().indexOf('hl.dsp.focus({ window = \\"address:0x5615d0aa0020\\" })') >= 0, closed: menu.cancels - root.cancels0})
        // Double-click on a tab: the one explicit live switch by pointer; Home closes.
        deck.selectedWindow = ""
        root.area(root.tab(2), "tabArea").doubleClicked(null)
      },
      function() {
        root.log("doubleClickSwitches", {focus: root.command().indexOf('o.workspaces.focus(2, \\"eDP-1\\")') >= 0, closed: menu.cancels - root.cancels0})
        Qt.quit()
      }
    ],
    draft: [
      function() {
        deck = find(home, "workspaces")
        fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', deck)
        root.rid0 = root.fingerprint()
        // HDMI-A-1 holds 11 and 13: N reserves slot 2 (id 12) between them, locally.
        deck.selectLane("HDMI-A-1")
        deck.forceActiveFocus()
        deck.handleKey(ev(0x4e, 0, 57, "n"))
        root.log("draftCreated", {requests: root.fingerprint() - root.rid0, drafts: deck.inspect().drafts, selected: deck.selectedWorkspace,
          hdmi: root.shownOn("HDMI-A-1"), tabs: root.tabsOf("HDMI-A-1"), keycaps: deck.inspect().keycaps.slots})
        // Select workspace 11 to grab a window: the draft stays.
        root.area(root.tab(11), "tabArea").clicked(null)
        root.log("draftSurvivesSelection", {drafts: deck.inspect().drafts, tabs: root.tabsOf("HDMI-A-1"), hdmi: root.shownOn("HDMI-A-1"),
          requests: root.fingerprint() - root.rid0})
      },
      function() {
        // Let the Row position the newly created tabs before measuring a drop point.
        // Drag a window of 11 onto the draft tab: moveWindow creates workspace 12 on HDMI-A-1.
        var source = root.tile("0x5615d0236580")
        var hover = root.dragAlong(source, "0x5615d0236580", [root.center(root.tab(12))])
        root.memo = {hoverDraft: hover === root.tab(12)}
      },
      function() {
        var c = root.command()
        root.log("dropOnDraft", {hover: root.memo.hoverDraft, move: c.indexOf('workspace = \\"12\\", follow = false') >= 0,
          onMonitor: c.indexOf('monitor = \\"HDMI-A-1\\"') >= 0})
        // The next snapshot shows the real workspace 12 with the window: the draft reconciles away.
        var next = JSON.parse(JSON.stringify(deck.snapshot))
        next.workspaces.push({id: 12, name: "12", monitor: "HDMI-A-1", slot: 2, block: 1, guest: false, mode: "scrolling", tiledLayout: "scrolling",
          windows: 1, hasFullscreen: false, active: false, focused: false})
        for (var i = 0; i < next.windows.length; i++) if (next.windows[i].address === "0x5615d0236580") next.windows[i].workspace = 12
        deck.service.snapshot = next
        root.log("draftReconciles", {drafts: deck.inspect().drafts, tabs: root.tabsOf("HDMI-A-1")})
        // A second draft can be dismissed with ×; Home closing clears the rest.
        var id = deck.newWorkspace("eDP-1")
        var dismiss = root.find(root.tab(id), "draftDismiss")
        root.log("draftDismissVisible", dismiss ? dismiss.visible : null)
        deck.dismissDraft(id)
        deck.newWorkspace("eDP-1")
        var before = deck.inspect().drafts.length
        menu.opened = false
        root.log("draftLifecycle", {dismissed: id, beforeClose: before, afterClose: deck.inspect().drafts.length})
        menu.opened = true
      },
      function() {
        // All ten slots taken (real + draft): N reports "full".
        for (var s = 0; s < 10; s++) deck.newWorkspace("eDP-1")
        root.log("fullError", {text: deck.errorText, drafts: deck.inspect().drafts.length})
        Qt.quit()
      }
    ],
    reorder: [
      function() {
        deck = find(home, "workspaces")
        fake = Qt.createQmlObject('import QtQuick; Item { property bool pressed: true; width: 10; height: 10 }', deck)
        // Tiled → tiled on HDMI-A-1's live workspace 11: swap.
        var a = root.tile("0x5615d03bd440"), b = root.tile("0x5615d0236580")
        var hover = root.dragAlong(a, "0x5615d03bd440", [root.center(b)])
        root.memo = {hoverTile: hover === b, hotWash: !!root.find(b, "swapWash")}
      },
      function() {
        var c = root.command()
        root.log("tiledSwap", {hover: root.memo.hoverTile, swap: c.indexOf('hl.dsp.window.swap({ target = \\"address:0x5615d0236580\\", window = \\"address:0x5615d03bd440\\" })') >= 0})
        // Inspector rows of the same workspace are swap targets too.
        deck.selectWorkspace(11)
        var rows = deck.targets.filter(function(t) { return t.dropInfo && t.dropInfo.type === "window" && t.rect === undefined })
        var rowB = rows.filter(function(t) { return t.dropInfo.address === "0x5615d0236990" })[0]
        var rowA = rows.filter(function(t) { return t.dropInfo.address === "0x5615d03bd440" })[0]
        root.memo = {rowHover: root.dragAlong(rowA, "0x5615d03bd440", [root.center(rowB)]) === rowB}
      },
      function() {
        root.log("rowSwap", {hover: root.memo.rowHover, swap: root.command().indexOf('target = \\"address:0x5615d0236990\\", window = \\"address:0x5615d03bd440\\"') >= 0})
        // Floating window on the previewed (not live) workspace 2 of eDP-1: drag it 60 px right / 20 px down on the stage.
        deck.selectWorkspace(2)
        var t = root.tile("0x5615d0aa0020"), stage = root.stageOf("eDP-1")
        var grab = Qt.point(10, 10), start = t.mapToItem(deck, grab.x, grab.y)
        root.memo = {sx: stage.sx, sy: stage.sy, hover: root.dragAlong(t, "0x5615d0aa0020", [Qt.point(start.x + 60, start.y + 20)], grab) === stage}
      },
      function() {
        var c = root.command(), m = /local dx = (-?\d+) - .*local dy = (-?\d+) - /.exec(c)
        var ex = 500 + 60 / root.memo.sx, ey = 1300 + 20 / root.memo.sy
        root.log("floatingReposition", {hover: root.memo.hover, relative: c.indexOf("relative = true") >= 0,
          xOk: !!m && Math.abs(Number(m[1]) - ex) <= 1.5, yOk: !!m && Math.abs(Number(m[2]) - ey) <= 1.5,
          noSwitch: c.indexOf("o.workspaces.focus") < 0})
        // A tiled window over its own stage background is not a drop target (no-op).
        deck.selectWorkspace(11)
        var a = root.tile("0x5615d03bd440"), stage = root.stageOf("HDMI-A-1")
        var r = deck.visibleRect(stage)
        root.memo = {rid: root.fingerprint(), hover: root.dragAlong(a, "0x5615d03bd440", [Qt.point(r.x + 4, r.y + r.height - 4)])}
      },
      function() {
        root.log("tiledOwnStageNoop", {hover: root.memo.hover, requests: root.fingerprint() - root.memo.rid})
        Qt.quit()
      }
    ],
    escdrag: [
      function() {
        // S1: Esc during a drag cancels the drag first, even with a close armed / a pan set; the release sends nothing.
        deck = find(home, "workspaces")
        deck.forceActiveFocus()
        root.rid0 = root.fingerprint()
        root.startDrag()
        deck.armedClose = "0x5615d0236990"
        var key = deck.keyState()
        var used = deck.handleKey(ev(0x01000000))
        root.log("escArmed", {stateArmed: key.armedClose && key.dragging, used: used, dragging: deck.dragging, latched: deck.dragCancelled,
          armedKept: deck.armedClose === "0x5615d0236990"})
        root.moveTo(root.center(root.tab(2)))
        root.releaseOn(root.tab(2))
        deck.armedClose = ""
      },
      function() {
        root.log("escArmedNoRequest", {requests: root.fingerprint() - root.rid0, dragging: deck.dragging})
        root.rid0 = root.fingerprint()
        root.startDrag()
        deck.setPan(deck.selectedLaneName, 400)
        var key = deck.keyState()
        var used = deck.handleKey(ev(0x01000000))
        root.log("escPanned", {statePanned: key.panned && key.dragging, used: used, dragging: deck.dragging, latched: deck.dragCancelled,
          panKept: deck.panFor(deck.selectedLaneName) === 400})
        root.moveTo(root.center(root.tab(2)))
        root.releaseOn(root.tab(2))
      },
      function() {
        root.log("escPannedNoRequest", {requests: root.fingerprint() - root.rid0, dragging: deck.dragging})
        // Esc again (no drag): now it resets the pan, as before.
        deck.handleKey(ev(0x01000000))
        root.log("escThenPan", deck.panFor(deck.selectedLaneName))
        // S1 edge case: pressing R mid-drag must NOT open rename; Esc cancels the drag cleanly.
        deck.dragEndedAt = 0
        root.rid0 = root.fingerprint()
        root.startDrag()
        deck.forceActiveFocus()
        deck.handleKey(ev(0x52, 0, 0, "r"))
        var renameOpened = deck.renamingId > 0
        var escUsed = deck.handleKey(ev(0x01000000))
        root.moveTo(root.center(root.tab(2)))
        root.releaseOn(root.tab(2))
        root.log("renameBlockedInDrag", {renameOpened: renameOpened, escUsed: escUsed, dragging: deck.dragging, requests: root.fingerprint() - root.rid0})
        Qt.quit()
      }
    ],
    retain: [
      function() {
        // S4: an empty real workspace that vanishes while another tab of its lane is viewed stays as a draft.
        deck = find(home, "workspaces")
        var next = JSON.parse(JSON.stringify(deck.snapshot))
        var base = next.workspaces.filter(function(w) { return w.id === 12 })[0]
        next.workspaces.push(Object.assign({}, base, {id: 14, name: "14", slot: 4, windows: 0, active: false, focused: false}))
        deck.service.snapshot = next
        deck.selectWorkspace(14)
        deck.selectWorkspace(12)
        root.log("browsedAway", {hdmi: root.shownOn("HDMI-A-1"), tabs: root.tabsOf("HDMI-A-1")})
        deck.service.snapshot = root.without(14, 0)
        root.log("emptyRetained", {drafts: deck.inspect().drafts, tabs: root.tabsOf("HDMI-A-1"), selected: deck.selectedWorkspace})
        // The 1-window (here 2) -> missing transition: 12 loses its windows to 11 and vanishes while 11 is viewed.
        deck.selectWorkspace(11)
        deck.service.snapshot = root.without(12, 11)
        root.log("lastWindowRetained", {drafts: deck.inspect().drafts, tabs: root.tabsOf("HDMI-A-1"), hdmi: root.shownOn("HDMI-A-1")})
        // S4 edge case: a failed moveWorkspace must clear its exclusion so a later vanish is still retained.
        deck.moveWorkspace(1, "HDMI-A-1-NONEXISTENT")
      },
      function() {
        deck.service.snapshot = root.without(1, 0)
        root.log("failedMoveStillRetained", deck.inspect().drafts.indexOf(1) >= 0)
        // A workspace Home moves to another monitor is never retained under its old id.
        deck.moveWorkspace(2, "HDMI-A-1")
        deck.service.snapshot = root.without(2, 0)
        root.log("movedNotRetained", {drafts: deck.inspect().drafts, edp: root.tabsOf("eDP-1")})
        Qt.quit()
      }
    ],
    draftlabel: [
      function() {
        // S5: a draft's label is local until the draft becomes real; × leaves nothing behind.
        deck = find(home, "workspaces")
        controller.labelCalls = []
        var id = deck.newWorkspace("HDMI-A-1")
        deck.startRename(id)
        deck.commitRename(id, "Scratch Idea")
        root.log("draftRenamed", {id: id, tab: deck.laneInfos[0].tabs.filter(function(t) { return t.id === id })[0].label,
          persisted: controller.workspaceLabels[String(id)] || "", calls: controller.labelCalls.length, kicker: deck.labelFor(id)})
        root.find(root.tab(id), "draftDismissArea").clicked(null)
        var again = deck.newWorkspace("HDMI-A-1")
        root.log("recreatedEmpty", {same: again === id, label: deck.labelFor(again), tabLabel: deck.laneInfos[0].tabs.filter(function(t) { return t.id === again })[0].label,
          persisted: controller.workspaceLabels[String(id)] || "", calls: controller.labelCalls.length})
        // Rename again, then a window makes it real: the label is persisted exactly once.
        deck.startRename(again)
        deck.commitRename(again, "Promoted")
        var next = JSON.parse(JSON.stringify(deck.snapshot))
        next.workspaces.push({id: again, name: String(again), monitor: "HDMI-A-1", slot: 2, block: 1, guest: false, mode: "scrolling", tiledLayout: "scrolling",
          windows: 1, hasFullscreen: false, active: false, focused: false})
        for (var i = 0; i < next.windows.length; i++) if (next.windows[i].address === "0x5615d0236580") next.windows[i].workspace = again
        deck.service.snapshot = next
        root.log("promotedPersists", {persisted: controller.workspaceLabels[String(again)] || "", calls: JSON.stringify(controller.labelCalls), drafts: deck.inspect().drafts})
        // Closing Home drops an unpromoted draft's label too.
        var third = deck.newWorkspace("eDP-1")
        deck.startRename(third); deck.commitRename(third, "Gone")
        menu.opened = false
        menu.opened = true
        root.log("closeDropsLabel", {persisted: controller.workspaceLabels[String(third)] || "", label: deck.labelFor(third)})
        Qt.quit()
      }
    ],
    named: [
      function() {
        // S9: a plain-named workspace switches by name from Enter, Space, double-click and Switch ↗ alike.
        deck = find(home, "workspaces")
        deck.forceActiveFocus()
        deck.selectWorkspace(-1337)
        root.cancels0 = menu.cancels
        var lane = root.laneItem("eDP-1")
        root.log("namedSwitchable", {can: deck.canSwitch(-1337), chip: root.find(lane, "liveText").text, number: deck.numberOf(-1337)})
        deck.handleKey(ev(0x01000004))
      },
      function() {
        root.log("namedEnter", {name: root.command().indexOf('workspace = \\"name:notes\\"') >= 0, closed: menu.cancels - root.cancels0})
        menu.opened = true
        deck.selectWorkspace(-1337)
        root.area(root.tab(-1337), "tabArea").doubleClicked(null)
      },
      function() {
        root.log("namedDoubleClick", root.command().indexOf('workspace = \\"name:notes\\"') >= 0)
        // A name the helper refuses: preview-only everywhere, zero requests.
        menu.opened = true
        deck.forceActiveFocus()
        deck.selectWorkspace(-1338)
        root.rid0 = root.fingerprint()
        deck.handleKey(ev(0x01000004)); deck.handleKey(ev(0x20, 0, 65, " "))
        root.area(root.tab(-1338), "tabArea").doubleClicked(null)
        var lane = root.laneItem("eDP-1")
        var chip = root.find(lane, "liveChip")
        root.log("oddNameInert", {requests: root.fingerprint() - root.rid0, can: deck.canSwitch(-1338), chip: root.find(chip, "liveText").text,
          chipEnabled: root.find(chip, "switchArea").enabled, switchResult: deck.switchTo("eDP-1", -1338, true)})
        Qt.quit()
      }
    ],
    geometry: [
      function() {
        // S8: lane metadata drops whole parts beside VIEWING · SWITCH ↗ (1920: two lanes share the row) …
        deck = find(home, "workspaces")
        deck.selectWorkspace(12)
      },
      function() {
        var lane = root.laneItem("HDMI-A-1"), laneMeta = root.find(lane, "laneMeta"), chip = root.find(lane, "liveChip")
        root.log("laneMetaWhole", {mode: deck.inspect().laneMode, viewing: chip.visible && root.find(chip, "liveText").text === "VIEWING  ·  SWITCH ↗",
          fits: laneMeta.contentWidth <= laneMeta.width + 0.5, noEllipsis: laneMeta.text.indexOf("…") < 0 && !/·\s*$/.test(laneMeta.text),
          prefix: laneMeta.parent.parts.join("  ·  ").indexOf(laneMeta.text) === 0, dropped: laneMeta.text !== laneMeta.parent.parts.join("  ·  "),
          text: laneMeta.text})
        // … and compact (1366×768 focus mode) / regular draft tabs keep "new · empty" clear of ×.
        home.width = 1366; home.height = 768
      },
      function() {
        var id = deck.newWorkspace("eDP-1")
        deck.selectLane("HDMI-A-1")
        root.memo = {id: id}
      },
      function() {
        var t = root.tab(root.memo.id), dismiss = root.find(t, "draftDismiss"), meta = root.find(t, "tabMetaInline")
        root.log("compactDraft", {compact: root.laneItem("eDP-1").compact, metaText: meta.text, clear: root.rightIn(meta, t) <= dismiss.x + 0.5,
          truncated: t.truncated})
        deck.selectWorkspace(root.memo.id)
      },
      function() {
        var t = root.tab(root.memo.id), dismiss = root.find(t, "draftDismiss"), meta = root.find(t, "tabMeta")
        root.log("regularDraft", {compact: root.laneItem("eDP-1").compact, metaText: meta.text, clear: root.rightIn(meta, t) <= dismiss.x + 0.5,
          truncated: t.truncated})
        Qt.quit()
      }
    ],
    web: [
      function() {
        // S7: the web-search tile shows the query and the engine, the counter names the Enter target.
        home.width = 1366; home.height = 768
        home.typeToSearch("test query")
        menu.diceyControlSnapshot = [{index: 0, kind: "web-search", label: "Search the web for “test query”", detail: "Unduck · Google Chrome",
          appId: "", appIcon: "", itemId: "dicey.web-search.x"}]
      },
      function() { root.log("web1366", root.webTile()); home.width = 1920; home.height = 1080 },
      function() { root.log("web1920", root.webTile()); Qt.quit() }
    ],
    glass: [
      function() {
        // Glass mode opens from 0x0 -> 1920x1080 -> 1366x768 without ever dropping wallpaperReady.
        root.glassPhase = "open"
        var before = home.wallpaperReady
        menu.opened = true
        home.width = 1920; home.height = 1080
        root.memo = {before: before, rev0: home.inspect().wallpaper.revision}
      },
      function() {
        root.glassPhase = "switch"
        home.width = 1366; home.height = 768
      },
      function() {
        root.log("glassInstant", {before: root.memo.before, droppedOpen: root.glassDroppedOpen, droppedSwitch: root.glassDroppedSwitch,
          ready: home.wallpaperReady, revStable: home.inspect().wallpaper.revision === root.memo.rev0})
        // Swap the wallpaper symlink target externally and reopen: wallpaperProbe bumps revision cleanly.
        menu.opened = false
        Quickshell.execDetached(["ln", "-sfn", Quickshell.env("XDG_STATE_HOME") + "/omarchy/current/wall-b.png",
          Quickshell.env("XDG_STATE_HOME") + "/omarchy/current/background"])
      },
      function() {
        menu.opened = true
      },
      function() {
        root.memo.rev1 = home.inspect().wallpaper.revision
        root.log("glassExternalReload", {revBumped: root.memo.rev1 > root.memo.rev0, ready: home.wallpaperReady})
        // Missing -> present transition & opaque fallback even on translucent menu.background-alpha.
        menu.opened = false
        Quickshell.execDetached(["rm", "-f", Quickshell.env("XDG_STATE_HOME") + "/omarchy/current/background"])
      },
      function() {
        menu.opened = true
      },
      function() {
        var fb = root.find(home, "backdropFallback")
        // Verify fallback stays alpha 1 even when the underlying bg color is translucent.
        root.memo.fallbackOpaque = !!fb && !home.wallpaperReady && Math.abs(fb.color.a - 1.0) < 0.01 && Math.abs(Util.alpha(Qt.rgba(0.1, 0.1, 0.1, 0.5), 1).a - 1.0) < 0.01
        root.memo.revMissing = home.inspect().wallpaper.revision
        menu.opened = false
        Quickshell.execDetached(["ln", "-sfn", Quickshell.env("XDG_STATE_HOME") + "/omarchy/current/wall-a.png",
          Quickshell.env("XDG_STATE_HOME") + "/omarchy/current/background"])
      },
      function() {
        menu.opened = true
      },
      function() {
        root.log("glassMissingRecovery", {fallbackOpaque: root.memo.fallbackOpaque,
          revBumped: home.inspect().wallpaper.revision > root.memo.revMissing, ready: home.wallpaperReady})
        Qt.quit()
      }
    ],
    restore: [
      function() {
        deck = find(home, "workspaces")
        deck.selectLane("eDP-1")
        deck.restoreWindow("0xf5")
      },
      function() {
        var r = deck.service.lastResult
        root.log("restoreToSelectedLane", r && r.ok && JSON.stringify(r.commands).indexOf('workspace = \\"1\\"') >= 0)
        deck.act("moveWindow", {address: "0xf3", monitor: "eDP-1", id: 1}, false)
      },
      function() {
        var r = deck.service.lastResult
        root.log("dragOutUntags", r && r.ok && JSON.stringify(r.commands).indexOf("-omarchy-minimized-from-12") >= 0)
        Qt.quit()
      }
    ]
  })
  Timer { interval: 4500; running: true; onTriggered: root.next() }
  Timer { id: stepTimer; interval: 900; onTriggered: root.next() }
  function next() { var list = steps[which]; if (step >= list.length) { Qt.quit(); return }; list[step++](); stepTimer.restart() }
}
