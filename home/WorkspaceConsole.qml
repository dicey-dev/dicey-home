pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "WorkspaceModel.js" as WM

// WORKSPACES: a live map of every monitor (lanes with real window
// geometry and workspace tabs) above an inspector (windows of the selected
// workspace, or all) and a specials panel (scratchpads, minimized, send-to).
// Everything runs through WorkspaceService -> workspaces.py, which validates
// each request against its latest snapshot before touching Hyprland.
Rectangle {
  id: deck
  property var pane: null
  property var controller: null
  // Item the drag proxy chip is drawn on (Home's overlay), so it can travel
  // over every card. Falls back to the deck itself.
  property Item dragLayer: null
  readonly property alias service: service
  readonly property var snapshot: service.snapshot
  readonly property bool ready: service.ready && snapshot && snapshot.ok !== false && !!snapshot.monitors
  readonly property string homeMonitor: pane ? String(pane.screenName || "") : ""
  property var localLabels: ({})
  readonly property var labels: controller && controller.workspaceLabels !== undefined ? controller.workspaceLabels : localLabels
  // Home-local state, never sent to Hyprland: the workspace each monitor's
  // stage previews (initialised to the live one when Home opens) and empty
  // draft workspaces reserved with + / N. Selecting, previewing and drafting
  // never switch a monitor; only the explicit Switch / Jump actions do.
  property var previewWorkspaceByMonitor: ({})
  property bool previewsInitialized: false
  property var draftWorkspaces: []
  property var knownWorkspaces: ({})
  // Workspaces Home moved to another monitor (moveWorkspace): Omarchy may
  // renumber them, so their old id is never retained as an empty draft.
  property var movedWorkspaces: ({})
  // Retention compares two snapshots received while Home is open: the one
  // left over from the previous session is never the "before" (anything that
  // vanished while Home was closed is simply gone).
  property int openedAtSnapshot: 0
  property int knownFromSnapshot: -1
  readonly property var drafts: ready ? WM.normalizeDrafts(snapshot, draftWorkspaces) : []
  readonly property var laneInfos: ready ? WM.lanes(snapshot, homeMonitor, labels, draftWorkspaces, previewWorkspaceByMonitor) : []
  readonly property int laneIndex: {
    for (var i = 0; i < laneInfos.length; i++) if (laneInfos[i].name === selectedLaneName) return i
    return 0
  }
  readonly property real deskMin: WM.deskMinimum(laneInfos.length)
  // Vertical budget shared by deskArea and lower inside `body` (top-down from
  // `body.height`, never reading `deskArea.height`, so there is no binding loop).
  readonly property real splitBudget: Math.max(0, Math.floor(body.height - (headerBar.height + headerRule.height + body.spacing * 3 - Style.space(2))))
  readonly property real baseLower: Math.round(Math.max(Style.space(112), Math.min(Style.space(250), deck.height * 0.4, splitBudget - deskMin)))
  readonly property real maxDeskHeight: Math.max(0, Math.floor(splitBudget - baseLower))
  readonly property var desk: WM.laneLayout(laneInfos.map(function(info) { return info.monitor }), deskArea.width, maxDeskHeight, laneIndex)
  readonly property var selectedLane: laneInfos.length ? laneInfos[laneIndex] : null
  readonly property var rows: ready ? WM.windowRows(snapshot, scope, selectedWorkspace) : []
  readonly property var targetWindow: windowByAddress(selectedWindow) || windowByAddress(snapshot && snapshot.focus ? snapshot.focus.window : "")
  readonly property bool inConsole: activeFocus
  readonly property int tiny: pane ? pane.tiny : 8
  readonly property color sand: pane ? pane.sand : Commons.Color.accent
  readonly property color wellFill: !pane ? "transparent" : pane.glassMode ? Util.alpha(pane.bg, 0.36) : Qt.tint(pane.bg, Util.alpha(pane.fg, 0.025))
  readonly property color tileFill: !pane ? "transparent" : pane.glassMode ? Util.alpha(Qt.tint(pane.bg, Util.alpha(pane.fg, 0.07)), 0.88) : Qt.tint(pane.bg, Util.alpha(pane.fg, 0.07))

  property string selectedLaneName: ""
  property int selectedWorkspace: 0
  property string selectedWindow: ""
  // Follow Hyprland's focus until the user moves the deck selection.
  property bool following: true
  property string scope: "workspace"
  property int renamingId: 0
  property string armedClose: ""
  property var pans: ({})
  property bool dragging: false
  property var drag: ({})
  property point dragPoint: Qt.point(0, 0)
  property var dropHover: null
  property bool suppressClick: false
  // One pointer gesture at a time, shared by every drag source. Esc latches
  // `dragCancelled` until the initiating button is released (or the grab is
  // cancelled): while latched no source may re-arm a drag. Clicks and
  // double-clicks are suppressed after any completed or cancelled drag.
  property Item gestureSource: null
  property point gestureOrigin: Qt.point(0, 0)
  property bool gestureDragged: false
  property bool dragCancelled: false
  property real dragEndedAt: 0
  property string errorText: ""
  property var targets: []
  property var laneItems: ({})
  property var appCache: ({})

  color: pane ? pane.panelFill : "transparent"
  radius: Style.space(11)
  border.width: Style.spacing.hairline
  border.color: !pane ? "transparent" : inConsole ? Util.alpha(Commons.Color.accent, 0.5) : pane.hairline
  clip: true
  activeFocusOnTab: false
  Accessible.role: Accessible.Grouping
  Accessible.name: "Workspaces"

  WorkspaceService {
    id: service
    active: !!deck.pane && deck.pane.active
    onResult: function(value) { if (!value.ok && value.error) deck.showError(value.error) }
  }
  onSnapshotChanged: normalizeSelection()
  onReadyChanged: normalizeSelection()
  Connections {
    target: deck.pane
    function onActiveChanged() {
      if (deck.pane.active) {
        deck.following = true; deck.scope = "workspace"; deck.pans = ({})
        deck.previewWorkspaceByMonitor = ({}); deck.previewsInitialized = false; deck.draftWorkspaces = []; deck.knownWorkspaces = ({})
        deck.movedWorkspaces = ({}); deck.openedAtSnapshot = deck.service.snapshots; deck.knownFromSnapshot = -1
        deck.normalizeSelection()
      } else {
        deck.cancelDrag(); deck.renamingId = 0; deck.armedClose = ""; deck.errorText = ""
        // Unused drafts (and their local labels) never outlive Home.
        deck.draftWorkspaces = []; deck.previewWorkspaceByMonitor = ({}); deck.previewsInitialized = false; deck.movedWorkspaces = ({})
      }
    }
  }

  // ---------------------------------------------------------------- model
  function windowByAddress(address) {
    var list = snapshot && snapshot.windows || []
    for (var i = 0; i < list.length; i++) if (list[i].address === address) return list[i]
    return null
  }
  function draftOf(id) { return WM.draftById(drafts, id) }
  function isDraft(id) { return !!draftOf(id) }
  function workspaceKnown(id) { return !!WM.workspaceById(snapshot, id) || isDraft(id) }
  function laneOf(id) {
    var ws = WM.workspaceById(snapshot, id)
    if (ws) return ws.monitor
    var draft = draftOf(id)
    return draft ? draft.monitor : ""
  }
  // The workspace a lane's stage shows: its local preview, else the live one.
  function laneWorkspace(info) { return info ? info.preview || info.activeWorkspace : 0 }
  function previewOf(name) {
    var info = laneInfos.filter(function(lane) { return lane.name === name })[0]
    return info ? laneWorkspace(info) : 0
  }
  function setPreview(monitor, id) {
    if (!monitor || !id || previewWorkspaceByMonitor[monitor] === id) return
    previewWorkspaceByMonitor = WM.setPreview(previewWorkspaceByMonitor, monitor, id)
  }
  function normalizeSelection() {
    if (!ready) return
    var focus = snapshot.focus || {}
    // A draft that just became a real workspace persists its local label now
    // (and only now: a discarded draft never leaves a label behind).
    var promoted = WM.promotedLabels(snapshot, draftWorkspaces)
    for (var p = 0; p < promoted.length; p++) persistLabel(promoted[p].id, promoted[p].label)
    // Any own-block workspace Hyprland dropped while Home is open (emptied, or
    // left behind while another tab is viewed) stays as an empty draft tab
    // instead of vanishing under the user.
    var vanished = knownFromSnapshot > openedAtSnapshot ? WM.retainVanished(knownWorkspaces, snapshot, movedWorkspaces) : []
    var known = {}
    for (var i = 0; i < snapshot.workspaces.length; i++) { var w = snapshot.workspaces[i]; known[w.id] = {id: w.id, monitor: w.monitor, windows: w.windows, guest: w.guest, slot: w.slot} }
    // Drop move exclusions once their workspace has actually vanished so a future
    // workspace reusing the same id is never silently excluded from draft retention.
    var remainingMoves = {}
    for (var mk in movedWorkspaces) if (movedWorkspaces[mk] && known[mk]) remainingMoves[mk] = true
    if (Object.keys(remainingMoves).length !== Object.keys(movedWorkspaces).length) movedWorkspaces = remainingMoves
    knownWorkspaces = known
    knownFromSnapshot = service.snapshots
    var nextDrafts = WM.normalizeDrafts(snapshot, draftWorkspaces.concat(vanished))
    if (JSON.stringify(nextDrafts) !== JSON.stringify(draftWorkspaces)) draftWorkspaces = nextDrafts
    if (!previewsInitialized) {
      var start = {}
      for (var m = 0; m < snapshot.monitors.length; m++) start[snapshot.monitors[m].name] = snapshot.monitors[m].activeWorkspace
      previewWorkspaceByMonitor = start
      previewsInitialized = true
    }
    if (following) {
      var focusedWs = WM.workspaceById(snapshot, focus.workspace)
      selectedLaneName = focus.monitor || (laneInfos.length ? laneInfos[0].name : "")
      var lane = laneInfos.filter(function(info) { return info.name === selectedLaneName })[0]
      selectedWorkspace = focusedWs ? focusedWs.id : lane ? lane.activeWorkspace : 0
      if (focusedWs) setPreview(focusedWs.monitor, focusedWs.id)
      if (!windowByAddress(selectedWindow)) selectedWindow = ""
      return
    }
    if (!laneInfos.some(function(info) { return info.name === selectedLaneName })) selectedLaneName = laneInfos.length ? laneInfos[0].name : ""
    if (!workspaceKnown(selectedWorkspace)) selectedWorkspace = previewOf(selectedLaneName)
    else selectedLaneName = laneOf(selectedWorkspace) || selectedLaneName
    if (selectedWindow && !windowByAddress(selectedWindow)) selectedWindow = ""
    if (armedClose && !windowByAddress(armedClose)) armedClose = ""
  }
  function labelFor(id) {
    var draft = draftOf(id)
    if (draft) return WM.draftLabel(draft, labels)
    return labels && labels[String(id)] ? labels[String(id)] : ""
  }
  // The number (or, for a named workspace, the name) a workspace is shown with
  // everywhere: tabs, "All" headers, kickers, the stage band, keycaps.
  function numberOf(id) {
    var ws = WM.workspaceById(snapshot, id)
    if (ws) return WM.displayText(ws, blockOf(ws.monitor))
    var draft = draftOf(id)
    return draft ? String(draft.slot) : ""
  }
  function blockOf(name) {
    var list = snapshot && snapshot.monitors || []
    for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i].block
    return undefined
  }
  // Enter / Space / double-click / Switch ↗ all ask this (see WM.switchable).
  function canSwitch(id) { return ready && WM.switchable(snapshot, id, drafts) }
  function panFor(name) { return pans[name] || 0 }
  function setPan(name, value) { var next = Object.assign({}, pans); next[name] = value; pans = next }
  function registerLane(item) { var next = Object.assign({}, laneItems); next[item.info.name] = item; laneItems = next }
  function unregisterLane(item) {
    var next = Object.assign({}, laneItems)
    for (var key in next) if (next[key] === item) delete next[key]
    laneItems = next
  }
  // App name + icon for a window class: Quickshell's DesktopEntries heuristic
  // first, then the launcher's library by StartupWMClass / desktop id.
  function appInfo(cls) {
    var key = String(cls || "").toLowerCase(), revision = pane ? pane.iconRevision : 0
    var cached = appCache[key]
    if (cached && cached.revision === revision) return cached
    var entry = null
    if (key) {
      try { entry = DesktopEntries.heuristicLookup(String(cls)) } catch (error) { entry = null }
      if (!entry) entry = matchEntry(DesktopEntries.applications ? DesktopEntries.applications.values || [] : [], key)
      // Last resort: the launcher's own app library (same StartupWMClass / id rules).
      if (!entry && pane && pane.menu && pane.menu.appLibrary) entry = matchEntry(libraryApps(pane.menu.appLibrary), key)
    }
    var name = entry && entry.name ? String(entry.name) : String(cls || "Window").split(".").pop()
    var iconName = entry && entry.icon ? entry.icon : key && pane && pane.menu ? libraryIcon(pane.menu.appLibrary, cls) : ""
    var value = {name: name.charAt(0).toUpperCase() + name.slice(1), icon: iconName && pane ? pane.resolveIcon(iconName) : "", revision: revision}
    appCache[key] = value
    return value
  }
  function matchEntry(apps, key) {
    for (var i = 0; i < apps.length; i++) {
      var app = apps[i]
      if (!app) continue
      var id = String(app.id || app.desktopId || app.appId || "").toLowerCase().replace(/\.desktop$/, "")
      var wm = String(app.startupClass || app.startupWMClass || app.wmClass || "").toLowerCase()
      if ((wm && wm === key) || (id && (id === key || id.split(".").pop() === key))) return app
    }
    return null
  }
  function libraryApps(library) {
    try {
      var raw = library.sortedEntries ? library.sortedEntries("") : []
      var rows = Array.isArray(raw) ? raw : (raw && Array.isArray(raw.values) ? raw.values : raw && raw.length !== undefined ? raw : [])
      var out = []
      for (var i = 0; i < rows.length; i++) if (rows[i]) out.push(rows[i].entry || rows[i])
      return out
    } catch (error) { return [] }
  }
  // Icon-only fallback: the launcher's app/device icon index by class name.
  function libraryIcon(library, cls) {
    var index = library && library.iconIndex ? library.iconIndex : null
    if (!index) return ""
    var raw = String(cls || ""), names = [raw, raw.toLowerCase(), raw.split(".").pop(), raw.split(".").pop().toLowerCase()]
    for (var i = 0; i < names.length; i++) if (names[i] && index[names[i]]) return names[i]
    return ""
  }
  // Frame source for WorkspaceFrame: the window's address while Home is open
  // on a live snapshot (never against a fixture), else "" so the tile keeps
  // its app-icon fallback. `drawn` is false for compact lanes; hidden windows
  // and the ones stageTiles drops as offscreen never get a frame.
  readonly property bool framesActive: ready && !!pane && pane.active && !service.fixture
  function frameAddress(win, drawn) {
    return framesActive && drawn && win && !win.hidden && !win.special ? String(win.address || "") : ""
  }
  // Stage tiles for `windows` on a stage of `stage` px: hidden and offscreen
  // windows drop out, a group draws once (its focused member), floating and
  // fullscreen windows stack on top.
  function stageTiles(windows, monitor, stage) {
    var out = [], groups = {}, focus = snapshot && snapshot.focus ? snapshot.focus.window : ""
    for (var i = 0; i < (windows || []).length; i++) {
      var w = windows[i]
      if (w.hidden) continue
      var group = w.group || [], key = group.length > 1 ? group.slice().sort().join(",") : ""
      if (key && groups[key] !== undefined) {
        if (w.address === focus) out[groups[key]].window = w
        continue
      }
      var rect = WM.project(w, monitor, stage)
      if (rect.offscreen || rect.width < 1 || rect.height < 1) continue
      var flags = [rect.fullscreen ? "FULL" : rect.maximized ? "MAX" : ""]
      if (w.pinned) flags.push("󰐃")
      if (group.length > 1) flags.push("⧉" + group.length)
      if (key) groups[key] = out.length
      out.push({window: w, rect: rect, order: rect.fullscreen ? 3 : w.floating ? 2 : 1, flags: flags.filter(function(flag) { return !!flag }).join(" ")})
    }
    // The snapshot is sorted by position. Within a layer put the most
    // recently focused window on top, including on inactive workspaces.
    function rank(w) {
      if (w.address === focus) return -1
      return w.focusHistory >= 0 ? w.focusHistory : Number.MAX_VALUE
    }
    out.sort(function(a, b) { return a.order - b.order || rank(b.window) - rank(a.window) })
    return out
  }
  function clippedSide(windows, monitor, side) {
    for (var i = 0; i < (windows || []).length; i++) {
      var w = windows[i]
      if (w.hidden || w.floating) continue
      var rect = WM.project(w, monitor, {width: 1, height: 1})
      if (side === "left" ? rect.clipLeft : rect.clipRight) return true
    }
    return false
  }

  // ---------------------------------------------------------------- actions
  readonly property var errorMessages: ({
    "full": "All ten slots on this monitor are in use",
    "stale": "That window or workspace just changed — try again",
    "not-floating": "Pin needs a floating window (press T first)",
    "not-open": "That special workspace is no longer open",
    "unsupported": "Layout switching needs omarchy-hyprland-workspace-layout-toggle",
    "command-failed": "Hyprland rejected the command",
    "ipc-unavailable": "Hyprland IPC is unavailable — retrying",
    "offline": "Workspace helper is not running",
    "no-window": "Select a window first",
    "floating": "Only tiled windows swap places — floating ones move freely",
    "not-same-workspace": "Those windows are on different workspaces",
    "fullscreen": "Leave fullscreen before moving that window",
    "exists": "That workspace already exists"
  })
  function showError(code) {
    errorText = errorMessages[code] || ("Workspace action failed (" + code + ")")
    errorTimer.restart()
  }
  // Run one helper op. `close` closes Home after a successful result (never
  // before: closing stops the helper). `then` receives the result.
  function act(op, args, close, then) {
    if (!ready) { showError(service.error || "offline"); return -1 }
    return service.request(op, args, function(result) {
      if (result.ok && close && deck.pane && deck.pane.menu) deck.pane.menu.cancel()
      if (then) then(result)
    })
  }
  function windowTarget() {
    if (targetWindow) return targetWindow
    showError("no-window")
    return null
  }
  function selectLane(name) {
    following = false
    selectedLaneName = name
    if (laneOf(selectedWorkspace) !== name) selectedWorkspace = previewOf(name)
    selectedWindow = ""
  }
  // Local only: select a workspace and preview it on its monitor's stage.
  // Never switches Hyprland (see switchTo for the explicit live switch).
  function selectWorkspace(id, keepWindow) {
    if (!workspaceKnown(id)) return false
    following = false
    selectedWorkspace = id
    selectedLaneName = laneOf(id)
    setPreview(selectedLaneName, id)
    if (!keepWindow || (windowByAddress(selectedWindow) || {}).workspace !== id) selectedWindow = ""
    armedClose = ""
    return true
  }
  // Local only: select a window (and preview its workspace). Never focuses it.
  function selectWindow(address, workspace) {
    var w = windowByAddress(address)
    if (!w) return false
    following = false
    if (w.workspace >= 1 && !w.special && workspace !== undefined) {
      selectedWorkspace = w.workspace
      selectedLaneName = laneOf(w.workspace) || selectedLaneName
      setPreview(selectedLaneName, w.workspace)
    }
    selectedWindow = address
    if (armedClose !== address) armedClose = ""
    return true
  }
  // Explicit live switch: the monitor shows `id` in Hyprland (Space keeps Home
  // open, Enter / double-click / Switch ↗ close it).
  function switchTo(monitor, id, close) {
    if (!canSwitch(id)) return -1
    selectWorkspace(id)
    return act("switchWorkspace", {monitor: monitor || laneOf(id) || selectedLaneName, id: id}, !!close)
  }
  // Explicit jump: focus the window in Hyprland (switching to its workspace).
  function focusWindow(address, close) {
    var w = windowByAddress(address)
    if (w && w.special === "minimized") return restoreWindow(address)
    return act("focusWindow", {address: address}, close)
  }
  function focusColumn(column) { if (column && column.windows && column.windows.length) selectWindow(column.windows[0], selectedWorkspace) }
  // + / N: reserve the lowest free slot as a local draft and preview it. The
  // monitor keeps its live workspace; Hyprland creates the real workspace when
  // a window is moved onto the draft.
  function newWorkspace(monitor, slot) {
    if (!ready || !monitor) { showError(service.error || "offline"); return 0 }
    var result = WM.addDraft(snapshot, draftWorkspaces, monitor, slot)
    if (result.error && result.error !== "exists") { showError(result.error); return 0 }
    draftWorkspaces = result.drafts
    selectWorkspace(result.id)
    return result.id
  }
  function dismissDraft(id) {
    if (!isDraft(id)) return false
    var monitor = laneOf(id)
    draftWorkspaces = WM.removeDraft(snapshot, draftWorkspaces, id)
    if (previewWorkspaceByMonitor[monitor] === id) {
      var info = laneInfos.filter(function(lane) { return lane.name === monitor })[0]
      setPreview(monitor, info ? info.activeWorkspace : 0)
    }
    if (selectedWorkspace === id) selectedWorkspace = previewOf(monitor)
    return true
  }
  function cycleLayout(id, back) {
    var ws = WM.workspaceById(snapshot, id)
    if (!ws || id < 1) return -1
    return act("setLayout", {id: id, mode: WM.nextMode(ws.mode, !!back)}, false)
  }
  function moveWorkspace(id, monitor) {
    var moved = Object.assign({}, movedWorkspaces)
    moved[id] = true
    movedWorkspaces = moved
    return act("moveWorkspace", {id: id, monitor: monitor}, false, function(result) {
      if (!result.ok || !result.newWorkspace) {
        var next = Object.assign({}, deck.movedWorkspaces)
        delete next[id]
        deck.movedWorkspaces = next
        return
      }
      if (result.newWorkspace !== id) deck.migrateLabel(id, result.newWorkspace)
      deck.following = false; deck.selectedLaneName = monitor; deck.selectedWorkspace = result.newWorkspace
    })
  }
  function migrateLabel(from, to) {
    if (controller && controller.migrateWorkspaceLabel) controller.migrateWorkspaceLabel(from, to)
    else localLabels = WM.migrateLabel(localLabels, from, to)
  }
  function moveWindowTo(address, monitor, slot, id) {
    var args = {address: address, monitor: monitor}
    if (slot) args.slot = slot; else args.id = id
    return act("moveWindow", args, false)
  }
  // Same-workspace drag: two tiled windows trade places in the layout.
  function swapWindows(address, target) { return act("swapWindows", {address: address, target: target}, false) }
  // Same-workspace drag of a floating window: move it to global logical (x, y).
  function repositionWindow(address, x, y) { return act("repositionWindow", {address: address, x: Math.round(x), y: Math.round(y)}, false) }
  function windowOp(op, close) {
    var w = windowTarget()
    if (!w) return -1
    if (op === "togglePin" && !w.floating) { showError("not-floating"); return -1 }
    return act(op, {address: w.address}, close)
  }
  function sendToSpecial(address, name) { return act("sendToSpecial", {address: address, name: name}, false) }
  // Restore from the dock: to its origin when tagged, else onto the selected
  // lane's active workspace (the backend picks the origin first).
  function restoreWindow(address) {
    var args = {address: address}
    if (selectedLaneName) args.monitor = selectedLaneName
    return act("restoreWindow", args, false)
  }
  function startRename(id) { if (!dragging && id >= 1 && selectWorkspace(id)) renamingId = id }
  function cancelRename() { renamingId = 0; if (pane && pane.active) deck.forceActiveFocus() }
  function commitRename(id, text) {
    if (renamingId !== id) return
    renamingId = 0
    setLabel(id, text)
    if (pane && pane.active) deck.forceActiveFocus()
  }
  // A draft keeps its label locally until a window makes it real (see
  // normalizeSelection); only real workspaces persist labels right away.
  function setLabel(id, text) {
    if (isDraft(id)) { draftWorkspaces = WM.setDraftLabel(draftWorkspaces, id, text); return "ok" }
    return persistLabel(id, text)
  }
  function persistLabel(id, text) {
    if (controller && controller.setWorkspaceLabel) return controller.setWorkspaceLabel(id, text)
    localLabels = WM.setLabel(localLabels, id, text)
    return "ok"
  }
  function closeArmed() {
    var w = windowByAddress(armedClose)
    armedClose = ""
    if (w) act("closeWindow", {address: w.address}, false)
  }
  // Home-wide Alt+1..0 (preview, like 1–0 in the console) / Alt+Shift+1..0
  // (silent send), dispatched directly from Home whatever has focus.
  function globalAction(key) {
    if (!key) return false
    if (key.action === "switch") { slotAction(key.slot, false); return true }
    if (key.action === "send") { slotAction(key.slot, true); return true }
    return false
  }
  // 1–0 / Alt+1..0 preview slot N of the selected lane inside Home (a free
  // slot becomes a draft); Shift (+Alt) sends the selected window there.
  // Neither switches the monitor.
  function slotAction(slot, send) {
    var lane = selectedLaneName || (snapshot && snapshot.focus ? snapshot.focus.monitor : "")
    var target = WM.slotTarget(snapshot, lane, slot, drafts)
    if (!target) return false
    if (send) {
      var w = windowTarget()
      if (!w) return false
      moveWindowTo(w.address, lane, slot, 0)
      return true
    }
    if (target.exists || target.draft) return selectWorkspace(target.id)
    return newWorkspace(lane, slot) > 0
  }

  // ---------------------------------------------------------------- drag & drop
  function registerTarget(item) { targets.push(item) }
  function unregisterTarget(item) {
    var index = targets.indexOf(item)
    if (index >= 0) targets.splice(index, 1)
    if (dropHover === item) dropHover = null
  }
  function pointerPressed(source, x, y) {
    gestureSource = source
    gestureOrigin = Qt.point(x, y)
    gestureDragged = false
    dragCancelled = false
    // The second press of a double-click right after a drag stays suppressed.
    suppressClick = Date.now() - dragEndedAt < Qt.styleHints.mouseDoubleClickInterval
  }
  function canStartDrag() { return !dragging && !dragCancelled }
  // `info` is a function so the payload is only built when a drag starts.
  function pointerMoved(source, x, y, info) {
    if (!source || source !== gestureSource || !source.pressed) return
    if (canStartDrag() && Math.hypot(x - gestureOrigin.x, y - gestureOrigin.y) >= Style.space(6)) beginDrag(info())
    if (dragging) moveDrag(source, x, y)
  }
  function pointerReleased(source, x, y) {
    if (source && source !== gestureSource) return
    if (dragging) {
      if (source && x !== undefined && y !== undefined) dragPoint = source.mapToItem(deck, x, y)
      endDrag()
    }
    finishGesture()
  }
  function pointerCanceled(source) {
    if (source && source !== gestureSource) return
    cancelDrag()
    finishGesture()
  }
  function finishGesture() {
    if (gestureDragged) { suppressClick = true; dragEndedAt = Date.now() }
    dragCancelled = false
    gestureSource = null
  }
  function clickAllowed() { return !suppressClick && !gestureDragged && !dragCancelled }
  function beginDrag(info) {
    if (!canStartDrag() || !info) return
    drag = info
    dragging = true
    gestureDragged = true
    suppressClick = true
    renamingId = 0
    deck.forceActiveFocus()
  }
  // Esc: drop the drag and latch until the button is released.
  function abortDrag() {
    cancelDrag()
    if (gestureSource) dragCancelled = true
  }
  function accepts(info) {
    if (!info || !dragging) return false
    if (drag.kind === "window") {
      var w = windowByAddress(drag.address)
      if (!w) return false
      // Same workspace: tiled windows swap onto another tile / row; a
      // floating window repositions anywhere on its own stage.
      if (info.type === "window") {
        if (info.address === w.address || !(info.workspace >= 1)) return false
        if (info.workspace === w.workspace && !w.special) return !w.floating && !info.floating
        return true
      }
      if (info.type === "tab" || info.type === "stage") {
        if (!(info.id >= 1)) return false
        if (info.id === w.workspace && !w.special) return info.type === "stage" && w.floating && !w.fullscreen
        return true
      }
      if (info.type === "keycap") return info.special ? w.special !== info.special : !(w.workspace === info.id && !w.special)
      if (info.type === "special") return w.special !== info.name
      return false
    }
    if (drag.kind === "workspace") return (info.type === "lane" || info.type === "stage" || info.type === "tab") && info.monitor !== drag.monitor
    return false
  }
  // A target's hit area in deck coordinates: its own rectangle intersected
  // with every clipping ancestor (tab Flickable, keycap row, special list,
  // the deck). A tab scrolled out of its row has no area at all, so it can
  // never capture a drop aimed at another monitor's lane.
  function visibleRect(item) {
    if (!item || !item.visible || item.width <= 0 || item.height <= 0) return null
    var r = item.mapToItem(deck, 0, 0, item.width, item.height)
    var left = r.x, top = r.y, right = r.x + r.width, bottom = r.y + r.height
    for (var p = item.parent; p; p = p.parent) {
      if (!p.visible) return null
      if (p.clip || p === deck) {
        var c = p.mapToItem(deck, 0, 0, p.width, p.height)
        left = Math.max(left, c.x); top = Math.max(top, c.y)
        right = Math.min(right, c.x + c.width); bottom = Math.min(bottom, c.y + c.height)
        if (right - left < 1 || bottom - top < 1) return null
      }
      if (p === deck) break
    }
    return {x: left, y: top, width: right - left, height: bottom - top}
  }
  function hitTest(point) {
    var best = null, area = Infinity
    for (var i = 0; i < targets.length; i++) {
      var item = targets[i]
      if (!item || !accepts(item.dropInfo)) continue
      var r = visibleRect(item)
      if (!r || point.x < r.x || point.y < r.y || point.x >= r.x + r.width || point.y >= r.y + r.height) continue
      if (r.width * r.height < area) { best = item; area = r.width * r.height }
    }
    return best
  }
  function moveDrag(source, x, y) {
    dragPoint = source.mapToItem(deck, x, y)
    dropHover = hitTest(dragPoint)
  }
  function cancelDrag() { dragging = false; drag = ({}); dropHover = null }
  function endDrag() {
    // Recompute on release: the hover may be stale after a scroll or relayout.
    var hit = dragging ? hitTest(dragPoint) : null
    var target = hit ? hit.dropInfo : null, info = drag, point = dragPoint
    cancelDrag()
    if (!target) return false
    if (info.kind === "workspace") { moveWorkspace(info.id, target.monitor); return true }
    var w = windowByAddress(info.address)
    var same = !!w && !w.special && (target.type === "window" ? target.workspace : target.id) === w.workspace
    if (target.type === "window" && same) swapWindows(info.address, target.address)
    else if (target.type === "window") moveWindowTo(info.address, target.monitor, 0, target.workspace)
    else if (target.type === "stage" && same) {
      // Floating reposition: the tile keeps the offset it was grabbed at (a
      // row drag centres the window on the drop point).
      var local = hit.mapFromItem(deck, point.x, point.y)
      var grab = info.grab || null
      var corner = hit.toGlobal(grab ? local.x - grab.x : local.x, grab ? local.y - grab.y : local.y)
      if (!grab) { corner.x -= w.w / 2; corner.y -= w.h / 2 }
      repositionWindow(info.address, corner.x, corner.y)
    }
    else if (target.type === "special") sendToSpecial(info.address, target.name)
    else if (target.type === "keycap" && target.special) sendToSpecial(info.address, target.special)
    else if (target.type === "keycap") moveWindowTo(info.address, target.monitor, target.slot, 0)
    else moveWindowTo(info.address, target.monitor, 0, target.id)
    return true
  }

  // ---------------------------------------------------------------- keyboard
  function enter() { following = false; deck.forceActiveFocus(); return true }
  function keyState() {
    return {inConsole: inConsole, renaming: renamingId > 0, armedClose: !!armedClose, panned: panFor(selectedLaneName) !== 0,
      dragging: dragging, atTop: !selectedWindow}
  }
  function allTabIds() {
    var ids = []
    for (var i = 0; i < laneInfos.length; i++) for (var j = 0; j < laneInfos[i].tabs.length; j++) ids.push(laneInfos[i].tabs[j].id)
    return ids
  }
  // Returns true when the deck consumed the key.
  function handleKey(event) {
    var key = WM.consoleKey(event, keyState())
    if (!key) return false
    switch (key.action) {
    case "enter": return enter()
    case "leave": selectedWindow = ""; if (pane) pane.focusSearch(); return true
    case "cancelRename": cancelRename(); return true
    case "disarm": armedClose = ""; return true
    case "resetPan": setPan(selectedLaneName, 0); return true
    case "cancelDrag": abortDrag(); return true
    case "escape": return false
    case "commitRename": return false
    case "switch": return slotAction(key.slot, false) || true
    case "slot": return slotAction(key.slot, false) || true
    case "send": slotAction(key.slot, true); return true
    case "prevTab": case "nextTab": {
      var next = WM.stepSelection(allTabIds(), selectedWorkspace, key.action === "prevTab" ? -1 : 1)
      if (next !== null) selectWorkspace(next)
      return true
    }
    case "prevWindow": case "nextWindow": {
      var addresses = rows.map(function(row) { return row.address })
      if (key.action === "prevWindow" && addresses.indexOf(selectedWindow) === 0) { selectedWindow = ""; return true }
      var address = WM.stepSelection(addresses, selectedWindow || null, key.action === "prevWindow" ? -1 : 1)
      if (address) { following = false; selectedWindow = address; armedClose = "" }
      return true
    }
    // Enter: jump to the selected window / switch the monitor, then close.
    // Space: the same, but Home stays open. These are the only keys that
    // change what Hyprland shows.
    case "go":
      if (selectedWindow) focusWindow(selectedWindow, true)
      else if (canSwitch(selectedWorkspace)) switchTo(laneOf(selectedWorkspace) || selectedLaneName, selectedWorkspace, true)
      return true
    case "act":
      if (selectedWindow) focusWindow(selectedWindow, false)
      else if (canSwitch(selectedWorkspace)) switchTo(laneOf(selectedWorkspace) || selectedLaneName, selectedWorkspace, false)
      return true
    case "toggleFloating": windowOp("toggleFloating"); return true
    case "toggleFullscreen": windowOp("toggleFullscreen"); return true
    case "togglePin": windowOp("togglePin"); return true
    case "toggleGroup": windowOp("toggleGroup"); return true
    case "sendScratch": { var w = windowTarget(); if (w) sendToSpecial(w.address, "scratchpad"); return true }
    case "layout": cycleLayout(selectedWorkspace, key.back); return true
    case "newWorkspace": newWorkspace(selectedLaneName); return true
    case "rename": startRename(selectedWorkspace); return true
    case "scope": scope = scope === "all" ? "workspace" : "all"; return true
    case "armClose": { var target = windowTarget(); if (target) armedClose = target.address; return true }
    case "close": closeArmed(); return true
    case "panLeft": { var left = laneItems[selectedLaneName]; if (left) left.panBy(-1); return true }
    case "panRight": { var right = laneItems[selectedLaneName]; if (right) right.panBy(1); return true }
    case "search": if (pane) pane.typeToSearch(key.text); return true
    }
    return false
  }
  Keys.onPressed: function(event) {
    if (deck.handleKey(event)) event.accepted = true
    else if (event.key === Qt.Key_Escape && deck.pane) deck.pane.handleKey(event)
  }
  function hint() {
    if (renamingId) return "type a label (16 max)  ·  ↵ save  ·  esc cancel"
    if (dragging) return "drop on a tab, stage, keycap or special  ·  on a window of the same workspace to swap  ·  esc cancel"
    if (armedClose) return "Delete again closes the window  ·  esc keep it"
    return "←→ 1–0 view  ·  ↑↓ windows  ·  ↵ switch/jump  ·  space live, stay  ·  ⇧1–0 send  ·  drag: move · swap · place  ·  T float  F full  P pin  G group  S scratch  L layout  N new  R rename  W scope  ·  ⇧Tab back"
  }
  function inspect() {
    var tabs = []
    for (var i = 0; i < targets.length; i++) {
      var item = targets[i]
      if (item && item.dropInfo && item.dropInfo.type === "tab")
        tabs.push({id: item.dropInfo.id, monitor: item.dropInfo.monitor, width: Math.round(item.width), visible: item.visible, truncated: !!item.truncated})
    }
    return {ready: ready, running: service.running, error: service.error, fixture: service.fixture, pending: service.pending,
      lastResult: service.lastResult, snapshots: service.snapshots, laneMode: desk.mode, selectedLane: selectedLaneName,
      selectedWorkspace: selectedWorkspace, selectedWindow: selectedWindow, scope: scope, inConsole: inConsole,
      renaming: renamingId, dragging: dragging, errorText: errorText, following: following,
      monitors: laneInfos.map(function(info) { return info.name }),
      workspaces: ready ? snapshot.workspaces.map(function(ws) { return ws.id }) : [],
      windows: ready ? snapshot.windows.length : 0, rows: rows.length, tabs: tabs,
      truncatedTabs: tabs.filter(function(tab) { return tab.truncated && tab.visible }).length,
      lowerBand: Math.round(lower.height), workspaceActions: workspaceActions.visible,
      size: [Math.round(width), Math.round(height)], desk: [Math.round(deskArea.width), Math.round(deskArea.height)],
      stage: selectedStage(), dragCancelled: dragCancelled,
      previews: previewWorkspaceByMonitor, drafts: drafts.map(function(d) { return d.id }),
      shown: laneInfos.map(function(info) { return [info.name, laneWorkspace(info), info.activeWorkspace] }),
      tabOrder: laneInfos.map(function(info) { return [info.name, info.tabs.map(function(tab) { return tab.number + (tab.draft ? "*" : "") })] }),
      strip: {visible: strip.visible, toggles: stripToggles.visible ? stripToggles.width : 0,
        togglesFit: strip.visible && strip.width <= inspector.width - Style.space(16) + 0.5 && stripToggles.x + stripToggles.width <= strip.width + 0.5,
        meta: stripMeta.visible, text: stripName.text, elided: stripName.truncated},
      keycaps: keycaps.inspect(), stashHint: stashHint.visible}
  }
  function selectedStage() {
    var item = laneItems[selectedLaneName]
    return item && item.stageSize ? item.stageSize() : [0, 0]
  }
  Timer { id: errorTimer; interval: 4000; onTriggered: deck.errorText = "" }
  Timer { id: disarmTimer; interval: 3500; running: !!deck.armedClose; onTriggered: deck.armedClose = "" }

  // ---------------------------------------------------------------- view
  component Label: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: deck.pane ? deck.pane.fg : "white"
    font.family: Style.font.menuFamily
    font.pixelSize: deck.tiny
  }
  component Kicker: Label {
    textFormat: Text.PlainText
    font.weight: Font.Bold
    font.letterSpacing: Style.space(0.9)
    color: deck.pane.muted
  }
  component Chip: Button {
    id: chip
    property bool lit: false
    property bool danger: false
    property real chipHeight: Style.space(20)
    implicitHeight: chipHeight
    implicitWidth: Math.max(chipHeight, chipText.implicitWidth + Style.space(12))
    padding: 0
    focusPolicy: Qt.NoFocus
    opacity: enabled ? 1 : 0.38
    Accessible.name: text
    background: Rectangle {
      radius: Style.space(5)
      color: chip.lit ? deck.pane.accentSoft : chip.hovered ? deck.pane.cardHover : deck.wellFill
      border.width: Style.spacing.hairline
      border.color: chip.danger ? "#c8675c" : chip.lit ? Util.alpha(Commons.Color.accent, 0.42) : chip.hovered ? deck.pane.hairlineStrong : deck.pane.hairline
    }
    contentItem: Text {
      id: chipText
      text: chip.text
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      font.family: Style.font.menuFamily
      font.pixelSize: deck.tiny
      font.weight: Font.DemiBold
      color: chip.danger ? "#e8a29a" : chip.lit ? Commons.Color.accent : chip.hovered ? deck.pane.fg : deck.pane.soft
    }
  }
  component AppIcon: Item {
    id: appIcon
    property var app: ({})
    property real size: Style.space(16)
    width: size; height: size
    Image {
      id: appImage
      anchors.fill: parent
      source: appIcon.app && appIcon.app.icon ? appIcon.app.icon : ""
      sourceSize.width: Math.ceil(Style.space(32) * Screen.devicePixelRatio)
      sourceSize.height: Math.ceil(Style.space(32) * Screen.devicePixelRatio)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      mipmap: true
      visible: status === Image.Ready
    }
    Rectangle {
      anchors.fill: parent
      visible: appImage.status !== Image.Ready
      radius: width * 0.3
      color: deck.pane ? deck.pane.accentSoft : "transparent"
      Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        text: String(appIcon.app && appIcon.app.name || "?").charAt(0).toUpperCase()
        color: Commons.Color.accent
        font.family: Style.font.menuFamily
        font.pixelSize: Math.max(6, Math.round(appIcon.size * 0.6))
        font.weight: Font.Bold
      }
    }
  }
  // Window chip used in the specials panel; draggable like any window.
  component WindowChip: Rectangle {
    id: windowChip
    property var win: ({})
    property bool minimized: false
    readonly property var app: deck.appInfo(win["class"])
    implicitWidth: chipRow.implicitWidth + Style.space(9)
    implicitHeight: Style.space(20)
    radius: Style.space(5)
    color: windowChipArea.containsMouse ? deck.pane.cardHover : deck.pane.cardFill
    border.width: deck.selectedWindow === win.address ? Style.space(1.5) : Style.spacing.hairline
    border.color: deck.selectedWindow === win.address ? deck.sand : deck.pane.hairline
    opacity: deck.dragging && deck.drag.address === win.address ? 0.35 : 1
    Accessible.role: Accessible.Button
    Accessible.name: app.name + (minimized ? ", double-click to restore" : ", double-click to jump")
    Row {
      id: chipRow
      x: Style.space(3); anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(4)
      AppIcon { app: windowChip.app; size: Style.space(13); anchors.verticalCenter: parent.verticalCenter }
      Label { textFormat: Text.PlainText; text: windowChip.app.name; color: deck.pane.soft; anchors.verticalCenter: parent.verticalCenter; width: Math.min(implicitWidth, Style.space(90)) }
    }
    MouseArea {
      id: windowChipArea
      anchors.fill: parent
      hoverEnabled: true
      preventStealing: true
      cursorShape: Qt.PointingHandCursor
      onPressed: function(mouse) { deck.pointerPressed(windowChipArea, mouse.x, mouse.y) }
      onPositionChanged: function(mouse) {
        deck.pointerMoved(windowChipArea, mouse.x, mouse.y, function() { return {kind: "window", address: windowChip.win.address, label: windowChip.app.name, app: windowChip.app} })
      }
      onReleased: function(mouse) { deck.pointerReleased(windowChipArea, mouse.x, mouse.y) }
      onCanceled: deck.pointerCanceled(windowChipArea)
      // Click selects (local); double-click restores a docked window or jumps to it.
      onClicked: if (deck.clickAllowed()) deck.selectWindow(windowChip.win.address)
      onDoubleClicked: {
        if (!deck.clickAllowed()) return
        if (windowChip.minimized) deck.restoreWindow(windowChip.win.address)
        else deck.focusWindow(windowChip.win.address, true)
      }
    }
  }

  component Keycap: Rectangle {
    id: keycap
    property var cap: ({})
    property string laneName: ""
    readonly property var dropInfo: cap.special ? ({type: "keycap", special: cap.special})
      : ({type: "keycap", monitor: laneName, slot: cap.slot, id: cap.id})
    readonly property bool hot: deck.dropHover === keycap
    radius: Style.space(6)
    color: capArea.containsMouse ? deck.pane.cardHover : deck.wellFill
    border.width: hot ? Style.space(1.5) : Style.spacing.hairline
    border.color: hot ? deck.sand : cap.here ? Util.alpha(Commons.Color.accent, 0.45) : deck.pane.hairline
    opacity: deck.targetWindow ? 1 : 0.55
    Accessible.role: Accessible.Button
    Accessible.name: cap.special ? "Send to scratchpad" : "Send to workspace " + cap.slot
    Component.onCompleted: deck.registerTarget(keycap)
    Component.onDestruction: deck.unregisterTarget(keycap)
    Rectangle { anchors.bottom: parent.bottom; x: Style.space(1); width: parent.width - Style.space(2); height: Style.space(1.5); radius: height; color: deck.pane.hairlineStrong }
    Column {
      anchors.centerIn: parent
      width: parent.width - Style.space(4)
      Label {
        textFormat: Text.PlainText
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: keycap.cap.special ? "S" : keycap.cap.fresh ? "+" + keycap.cap.number : String(keycap.cap.number)
        font.pixelSize: Style.font.bodySmall
        font.weight: Font.Bold
        color: keycap.cap.here ? Commons.Color.accent : deck.pane.fg
      }
      // The label shows whole or falls back to the mode / nothing; never "Design …".
      Label {
        id: capLabel
        textFormat: Text.PlainText
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        readonly property string fallback: keycap.cap.mode ? WM.modeGlyph(keycap.cap.mode) : ""
        text: capMetrics.width <= width ? keycap.cap.label || "" : fallback
        color: deck.pane.dim
        font.pixelSize: Math.max(7, deck.tiny - 1)
        elide: Text.ElideNone
        TextMetrics { id: capMetrics; font: capLabel.font; text: keycap.cap.label || "" }
      }
    }
    MouseArea {
      id: capArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: {
        var w = deck.windowTarget()
        if (!w) return
        if (keycap.cap.special) deck.sendToSpecial(w.address, keycap.cap.special)
        else deck.moveWindowTo(w.address, keycap.laneName, keycap.cap.slot, 0)
      }
    }
  }

  ColumnLayout {
    id: body
    anchors.fill: parent
    anchors.leftMargin: Style.space(12)
    anchors.rightMargin: Style.space(12)
    anchors.topMargin: Style.space(10)
    anchors.bottomMargin: Style.space(11)
    spacing: Style.space(8)

    // Header
    RowLayout {
      id: headerBar
      Layout.fillWidth: true
      Layout.fillHeight: false
      Layout.preferredHeight: Style.space(32)
      spacing: Style.space(8)
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(3)
        RowLayout {
          spacing: Style.space(7)
          Label {
            textFormat: Text.PlainText
            text: "WORKSPACES"
            font.pixelSize: Style.font.caption
            font.weight: Font.Bold
            font.letterSpacing: Style.space(1.2)
          }
          Rectangle {
            visible: deck.ready
            implicitWidth: tagText.implicitWidth + Style.space(10)
            implicitHeight: tagText.implicitHeight + Style.space(2)
            radius: Style.space(4)
            color: deck.pane.accentSoft
            border.width: Style.spacing.hairline
            border.color: Util.alpha(Commons.Color.accent, 0.3)
            Label {
              id: tagText
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: "Hyprland" + (deck.ready && deck.snapshot.hyprland.version ? " " + deck.snapshot.hyprland.version : "") + (deck.selectedLane ? " · " + WM.modeName(deck.selectedLane.mode).toLowerCase() : "") + (deck.service.fixture ? " · fixture" : "")
              color: Commons.Color.accent
              font.weight: Font.DemiBold
            }
          }
        }
        Label {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: !deck.ready ? (deck.service.error ? deck.errorMessages[deck.service.error] || deck.service.error : "Connecting to Hyprland…")
            : deck.laneInfos.length + (deck.laneInfos.length === 1 ? " output" : " outputs") + "  ·  " + deck.snapshot.workspaces.length + " workspaces  ·  "
              + deck.snapshot.windows.filter(function(w) { return !w.special }).length + " windows  ·  " + deck.snapshot.specials.filter(function(s) { return s.windows > 0 || s.always }).length + " special"
          color: deck.pane.muted
        }
      }
      Label {
        id: errorLine
        textFormat: Text.PlainText
        visible: deck.errorText.length > 0 || (deck.ready && !!deck.service.error)
        Layout.maximumWidth: deck.width * 0.42
        text: deck.errorText || deck.errorMessages[deck.service.error] || ""
        color: "#e8a29a"
        font.weight: Font.DemiBold
        Accessible.role: Accessible.AlertMessage
        Accessible.name: text
      }
      Chip {
        visible: deck.ready && !!deck.selectedLane && deck.selectedLane.nextSlot > 0
        chipHeight: Style.space(24)
        text: "+ New  N"
        Accessible.name: "New workspace on " + (deck.selectedLane ? deck.selectedLane.name : "")
        onClicked: deck.newWorkspace(deck.selectedLaneName)
      }
    }
    Rectangle { id: headerRule; Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; Layout.topMargin: -Style.space(2); color: deck.pane.hairline }

    // Monitor desk: hugs its fitted stages tightly; any leftover vertical room
    // on tall screens flows into the lower inspector + scratchpads band.
    Item {
      id: deskArea
      Layout.fillWidth: true
      Layout.fillHeight: !deck.ready
      Layout.preferredHeight: deck.ready ? deck.desk.height : 0
      Layout.minimumHeight: deck.ready ? Math.min(deck.desk.height, deck.deskMin) : deck.deskMin
      Layout.maximumHeight: deck.ready ? deck.desk.height : Number.POSITIVE_INFINITY
      Repeater {
        model: deck.desk.lanes
        delegate: WorkspaceLane {
          required property var modelData
          deck: deck
          box: modelData
          info: deck.laneInfos[modelData.index] || ({})
          x: modelData.x; y: modelData.y
          width: modelData.width; height: modelData.height
        }
      }
      Label {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: !deck.ready
        text: deck.service.error === "ipc-unavailable" ? "Hyprland IPC unavailable · retrying every second" : "Reading workspaces…"
        color: deck.pane.muted
        font.pixelSize: Style.font.caption
      }
    }

    // Lower band: inspector (1.62) + specials (1). Takes at least baseLower
    // (capped at 250 / 40% while the desk can use more height), plus any extra
    // height the desk leaves when its stages are width-limited on tall screens.
    RowLayout {
      id: lower
      Layout.fillWidth: true
      Layout.fillHeight: true
      readonly property bool tight: height < Style.space(150)
      Layout.minimumHeight: Style.space(112)
      Layout.preferredHeight: 0
      spacing: Style.space(10)
      visible: deck.ready

      // Inspector
      Rectangle {
        id: inspector
        Layout.fillHeight: true
        Layout.preferredWidth: Math.round((lower.width - lower.spacing) * 0.618)
        Layout.maximumWidth: Layout.preferredWidth
        color: deck.pane.cardFill
        radius: Style.space(8)
        border.width: Style.spacing.hairline
        border.color: deck.pane.hairline
        clip: true
        ColumnLayout {
          anchors.fill: parent
          anchors.margins: Style.space(8)
          spacing: Style.space(6)
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)
            Kicker {
              readonly property var ws: WM.workspaceById(deck.snapshot, deck.selectedWorkspace) || deck.draftOf(deck.selectedWorkspace)
              Layout.fillWidth: true
              Layout.minimumWidth: Style.space(48)
              Layout.preferredWidth: Math.ceil(implicitWidth) + 1
              Layout.maximumWidth: Math.ceil(implicitWidth) + 1
              elide: Text.ElideRight
              text: deck.scope === "all" ? "WINDOWS  ·  ALL" : "WINDOWS  ·  " + (ws ? deck.numberOf(ws.id) + (deck.labelFor(ws.id) ? " " + deck.labelFor(ws.id).toUpperCase() : "") : "—")
              color: deck.pane.fg
            }
            // Context: the full line when it fits, else just the count.
            Item {
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              Layout.preferredWidth: 0
              implicitHeight: scopeFull.implicitHeight
              clip: true
              readonly property var ws: WM.workspaceById(deck.snapshot, deck.selectedWorkspace)
              Label {
                id: scopeFull
                textFormat: Text.PlainText
                visible: implicitWidth <= parent.width
                text: deck.scope === "all" || !parent.ws ? deck.rows.length + " windows" : parent.ws.monitor + " · " + WM.modeName(parent.ws.mode).toLowerCase() + " · " + deck.rows.length + " windows"
                color: deck.pane.dim
                elide: Text.ElideNone
              }
              Label {
                textFormat: Text.PlainText
                visible: !scopeFull.visible && implicitWidth <= parent.width
                text: deck.rows.length + (deck.rows.length === 1 ? " window" : " windows")
                color: deck.pane.dim
                elide: Text.ElideNone
              }
            }
            Row {
              spacing: Style.space(2)
              Repeater {
                model: [{id: "workspace", label: "Workspace"}, {id: "all", label: "All"}]
                Chip {
                  required property var modelData
                  text: modelData.label
                  chipHeight: Style.space(19)
                  lit: deck.scope === modelData.id
                  onClicked: deck.scope = modelData.id
                }
              }
            }
          }
          ListView {
            id: windowList
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Style.space(2)
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: HomeScrollBar { tone: deck.pane.fg }
            model: {
              if (deck.scope !== "all") return deck.rows
              var out = [], last = null
              for (var i = 0; i < deck.rows.length; i++) {
                var row = deck.rows[i]
                if (row.workspace !== last) {
                  out.push({header: true, workspace: row.workspace, number: row.number, monitor: row.monitor, slot: row.slot, mode: row.mode})
                  last = row.workspace
                }
                out.push(row)
              }
              return out
            }
            currentIndex: -1
            Label {
              textFormat: Text.PlainText
              objectName: "emptyRows"
              anchors.centerIn: parent
              width: Math.min(implicitWidth, windowList.width - Style.space(16))
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              visible: windowList.count === 0
              text: deck.scope === "all" ? "No windows" : deck.isDraft(deck.selectedWorkspace) ? "New empty workspace — drag a window onto it or press ⇧" + (deck.draftOf(deck.selectedWorkspace) || {slot: ""}).slot % 10
                : "Empty workspace — drag a window onto its tab"
              color: deck.pane.muted
              font.pixelSize: Style.font.caption
            }
            delegate: Item {
              id: rowItem
              required property var modelData
              required property int index
              readonly property bool header: !!modelData.header
              readonly property bool chosen: !header && deck.selectedWindow === modelData.address
              readonly property var app: header ? ({}) : deck.appInfo(modelData.cls)
              readonly property bool armed: !header && deck.armedClose === modelData.address
              // A row is a drop target too: a tiled window of the same
              // workspace swaps with it, any other window moves to its workspace.
              readonly property var dropInfo: header ? null : ({type: "window", address: modelData.address, workspace: modelData.workspace,
                monitor: modelData.monitor, floating: !!modelData.floating})
              readonly property bool hot: !header && deck.dropHover === rowItem
              width: windowList.width - Style.space(6)
              height: header ? Style.space(18) : Style.space(26)
              onChosenChanged: if (chosen) windowList.positionViewAtIndex(index, ListView.Contain)
              Component.onCompleted: if (!header) deck.registerTarget(rowItem)
              Component.onDestruction: deck.unregisterTarget(rowItem)
              Label {
                textFormat: Text.PlainText
                visible: rowItem.header
                x: Style.space(6); anchors.bottom: parent.bottom; anchors.bottomMargin: Style.space(2)
                objectName: rowItem.header ? "allHeader" : ""
                text: rowItem.header ? ("WS " + rowItem.modelData.number + (deck.labelFor(rowItem.modelData.workspace) ? " · " + deck.labelFor(rowItem.modelData.workspace).toUpperCase() : "") + "   " + rowItem.modelData.monitor + " · " + WM.modeName(rowItem.modelData.mode).toLowerCase()) : ""
                color: deck.pane.dim
                font.letterSpacing: Style.space(0.8)
              }
              Rectangle {
                visible: !rowItem.header
                anchors.fill: parent
                radius: Style.space(6)
                color: rowItem.hot ? Util.alpha(deck.sand, 0.16) : rowItem.modelData.focused ? deck.pane.accentSoft : rowArea.containsMouse || rowItem.chosen ? deck.pane.cardHover : "transparent"
                border.width: rowItem.chosen || rowItem.hot ? Style.space(1.5) : Style.spacing.hairline
                border.color: rowItem.chosen || rowItem.hot ? deck.sand : rowItem.modelData.focused ? Util.alpha(Commons.Color.accent, 0.32) : "transparent"
                opacity: deck.dragging && deck.drag.address === rowItem.modelData.address ? 0.35 : 1
                MouseArea {
                  id: rowArea
                  anchors.fill: parent
                  hoverEnabled: true
                  preventStealing: true
                  cursorShape: Qt.PointingHandCursor
                  onPressed: function(mouse) { deck.pointerPressed(rowArea, mouse.x, mouse.y) }
                  onPositionChanged: function(mouse) {
                    deck.pointerMoved(rowArea, mouse.x, mouse.y, function() { return {kind: "window", address: rowItem.modelData.address, label: rowItem.app.name, app: rowItem.app} })
                  }
                  onReleased: function(mouse) { deck.pointerReleased(rowArea, mouse.x, mouse.y) }
                  onCanceled: deck.pointerCanceled(rowArea)
                  onClicked: if (deck.clickAllowed()) deck.selectWindow(rowItem.modelData.address, rowItem.modelData.workspace)
                  onDoubleClicked: if (deck.clickAllowed()) deck.focusWindow(rowItem.modelData.address, true)
                }
                RowLayout {
                  anchors.fill: parent
                  anchors.leftMargin: Style.space(6); anchors.rightMargin: Style.space(5)
                  spacing: Style.space(7)
                  Label { textFormat: Text.PlainText; text: "⠿"; color: deck.pane.dim; opacity: 0.7 }
                  AppIcon { app: rowItem.app; size: Style.space(16) }
                  Label {
                    textFormat: Text.PlainText
                    text: rowItem.app.name || ""
                    font.pixelSize: Style.font.caption
                    font.weight: Font.DemiBold
                    color: rowItem.modelData.focused ? Commons.Color.accent : deck.pane.fg
                    Layout.maximumWidth: Style.space(120)
                  }
                  Label { textFormat: Text.PlainText; Layout.fillWidth: true; Layout.minimumWidth: Style.space(20); text: rowItem.modelData.title || ""; color: deck.pane.muted }
                  Repeater {
                    model: rowItem.header ? [] : rowItem.modelData.chips
                    Rectangle {
                      required property string modelData
                      readonly property bool column: modelData.indexOf("col ") === 0
                      readonly property bool floaty: modelData === "float" || modelData === "full" || modelData === "max"
                      implicitWidth: chipLabel.implicitWidth + Style.space(9)
                      implicitHeight: chipLabel.implicitHeight + Style.space(2)
                      radius: Style.space(4)
                      color: deck.pane.trackFill
                      border.width: Style.spacing.hairline
                      border.color: floaty ? Util.alpha(Commons.Color.accent, 0.35) : deck.pane.hairline
                      Label {
                        id: chipLabel
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: parent.modelData.toUpperCase()
                        color: parent.column ? deck.sand : parent.floaty ? Commons.Color.accent : deck.pane.muted
                        font.pixelSize: Math.max(7, deck.tiny - 1)
                        font.weight: Font.Bold
                        font.letterSpacing: Style.space(0.6)
                        elide: Text.ElideNone
                      }
                    }
                  }
                  Row {
                    spacing: Style.space(3)
                    visible: rowArea.containsMouse || rowItem.chosen || rowItem.armed
                    Chip { chipHeight: Style.space(18); text: "↗"; Accessible.name: "Jump to window (focus it in Hyprland) and close Home"; onClicked: deck.focusWindow(rowItem.modelData.address, true) }
                    Chip { chipHeight: Style.space(18); text: "T"; lit: rowItem.modelData.floating; Accessible.name: "Toggle floating"; onClicked: deck.act("toggleFloating", {address: rowItem.modelData.address}, false) }
                    Chip { chipHeight: Style.space(18); text: "S"; Accessible.name: "Send to scratchpad"; onClicked: deck.sendToSpecial(rowItem.modelData.address, "scratchpad") }
                    Chip {
                      chipHeight: Style.space(18)
                      text: rowItem.armed ? "✕?" : "✕"
                      danger: rowItem.armed
                      Accessible.name: rowItem.armed ? "Confirm close window" : "Close window"
                      onClicked: { if (rowItem.armed) deck.closeArmed(); else { deck.selectWindow(rowItem.modelData.address); deck.armedClose = rowItem.modelData.address } }
                    }
                  }
                }
              }
            }
          }
          // Selected / focused window strip. Always shown: when the band is
          // tight or narrow only the secondary text (kicker, class, pid) goes;
          // the Float / Pin / Full / Group toggles never do.
          Rectangle {
            id: strip
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredWidth: 0
            Layout.preferredHeight: Style.space(lower.tight ? 24 : 28)
            radius: Style.space(7)
            color: deck.wellFill
            border.width: Style.spacing.hairline
            border.color: deck.pane.hairline
            clip: true
            readonly property var win: deck.targetWindow
            readonly property var app: win ? deck.appInfo(win["class"]) : ({})
            readonly property bool wide: width >= Style.space(460)
            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8); anchors.rightMargin: Style.space(3)
              spacing: Style.space(strip.wide ? 9 : 6)
              Kicker { visible: strip.wide; text: deck.selectedWindow ? "SELECTED" : "FOCUSED"; color: deck.sand; font.pixelSize: Math.max(7, deck.tiny - 1) }
              Label {
                id: stripName
                textFormat: Text.PlainText
                Layout.fillWidth: true
                Layout.minimumWidth: Style.space(32)
                Layout.preferredWidth: 0
                Layout.maximumWidth: strip.wide ? Math.ceil(implicitWidth) + 1 : 10000
                text: !strip.win ? "No window" : strip.app.name + "  ·  "
                  + (strip.win.special ? "special:" + strip.win.special : (deck.numberOf(strip.win.workspace) || strip.win.workspace) + " · " + strip.win.monitor)
                color: deck.selectedWindow && !strip.wide ? deck.sand : deck.pane.soft
              }
              // Class / pid only when they fit whole; never elided.
              Item {
                visible: strip.wide
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.fillHeight: true
                clip: true
                Label {
                  id: stripMeta
                  textFormat: Text.PlainText
                  anchors.verticalCenter: parent.verticalCenter
                  visible: !!strip.win && implicitWidth <= parent.width
                  text: strip.win ? "class " + strip.win["class"] + "   pid " + strip.win.pid : ""
                  color: deck.pane.dim
                  elide: Text.ElideNone
                }
              }
              Row {
                id: stripToggles
                Layout.minimumWidth: implicitWidth
                spacing: Style.space(3)
                Chip { text: "Float"; enabled: !!strip.win; lit: !!strip.win && strip.win.floating; onClicked: deck.windowOp("toggleFloating") }
                Chip { text: "Pin"; enabled: !!strip.win && strip.win.floating; lit: !!strip.win && strip.win.pinned; onClicked: deck.windowOp("togglePin") }
                Chip { text: "Full"; enabled: !!strip.win; lit: !!strip.win && strip.win.fullscreen > 0; onClicked: deck.windowOp("toggleFullscreen") }
                // Lit for any group Hyprland reports, including a one-member group.
                Chip { text: "Group"; enabled: !!strip.win && !strip.win.special; lit: !!strip.win && strip.win.group.length > 0; onClicked: deck.windowOp("toggleGroup") }
              }
            }
          }
        }
      }

      // Specials + send-to + workspace actions
      Rectangle {
        id: specials
        Layout.fillWidth: true
        Layout.fillHeight: true
        color: deck.pane.cardFill
        radius: Style.space(8)
        border.width: Style.spacing.hairline
        border.color: deck.pane.hairline
        clip: true
        readonly property var win: deck.targetWindow
        ColumnLayout {
          anchors.fill: parent
          anchors.margins: Style.space(8)
          spacing: Style.space(5)
          RowLayout {
            Layout.fillWidth: true
            Kicker { text: "SPECIAL  ·  SCRATCHPADS"; color: deck.pane.fg; elide: Text.ElideNone }
            // The hint shows whole or not at all.
            Item {
              Layout.fillWidth: true
              implicitHeight: stashHint.implicitHeight
              clip: true
              Label {
                id: stashHint
                textFormat: Text.PlainText
                anchors.right: parent.right
                visible: implicitWidth <= parent.width
                text: "drop to stash"
                color: deck.pane.dim
                elide: Text.ElideNone
              }
            }
          }
          ListView {
            id: wellList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Style.space(28)
            clip: true
            spacing: Style.space(4)
            boundsBehavior: Flickable.StopAtBounds
            model: deck.ready ? deck.snapshot.specials : []
            delegate: Rectangle {
              id: well
              required property var modelData
              readonly property var dropInfo: ({type: "special", name: modelData.name})
              readonly property bool hot: deck.dropHover === well
              readonly property bool minimized: modelData.name === "minimized"
              readonly property var members: deck.snapshot.windows.filter(function(w) { return w.special === well.modelData.name })
              width: wellList.width
              height: Style.space(28)
              radius: Style.space(7)
              color: deck.wellFill
              border.width: hot ? Style.space(1.5) : Style.spacing.hairline
              border.color: hot ? deck.sand : modelData.liveOn ? Util.alpha(deck.sand, 0.45) : deck.pane.hairline
              Component.onCompleted: deck.registerTarget(well)
              Component.onDestruction: deck.unregisterTarget(well)
              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8); anchors.rightMargin: Style.space(5)
                spacing: Style.space(7)
                Label {
                  textFormat: Text.PlainText
                  text: well.minimized ? "Minimized (dock)" : "special:" + well.modelData.name
                  font.pixelSize: Style.font.caption
                  font.weight: Font.DemiBold
                  elide: Text.ElideNone
                }
                Item {
                  Layout.fillWidth: true
                  Layout.fillHeight: true
                  clip: true
                  Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(4)
                    Repeater {
                      model: well.members
                      WindowChip { required property var modelData; win: modelData; minimized: well.minimized }
                    }
                    Label { textFormat: Text.PlainText; visible: well.members.length === 0; text: "empty"; color: deck.pane.dim; anchors.verticalCenter: parent.verticalCenter }
                  }
                }
                Chip {
                  visible: !!well.modelData.liveOn
                  text: "Hide"
                  Accessible.name: "Hide special:" + well.modelData.name
                  onClicked: deck.act("hideSpecial", {name: well.modelData.name, monitor: well.modelData.liveOn}, false)
                }
              }
            }
          }
          // Send-to keycaps for the selected lane.
          Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: deck.pane.hairline }
          RowLayout {
            Layout.fillWidth: true
            visible: !lower.tight
            Kicker { text: "SEND " + (specials.win ? deck.appInfo(specials.win["class"]).name.toUpperCase() : "WINDOW"); Layout.fillWidth: true }
            Label { textFormat: Text.PlainText; text: "⇧1–0 · or drag"; color: deck.pane.dim }
          }
          // Send-to keycaps for the selected lane: existing slots scroll
          // sideways when they do not fit; the next free slot (+N) and
          // Scratch are pinned on the right and never sliced away.
          Item {
            id: keycaps
            Layout.fillWidth: true
            Layout.preferredHeight: Style.space(lower.tight ? 28 : 32)
            readonly property real spacing: Style.space(4)
            readonly property var lane: deck.selectedLane
            readonly property string laneName: lane ? lane.name : ""
            // Own slots (real and draft) in slot order, as the tabs are.
            readonly property var slotCaps: !lane ? [] : lane.tabs.filter(function(tab) { return !tab.guest && tab.slot }).map(function(tab) {
              return {slot: tab.slot, number: tab.number, id: tab.id, label: deck.labelFor(tab.id) || (tab.draft ? "empty" : WM.modeName(tab.mode).toLowerCase()),
                mode: tab.draft ? "" : tab.mode, here: tab.active, draft: tab.draft}
            })
            readonly property var pinnedCaps: {
              var list = []
              if (lane && lane.nextSlot > 0) list.push({slot: lane.nextSlot, number: String(lane.nextSlot), id: lane.monitor.block * 10 + lane.nextSlot, label: "new", fresh: true})
              list.push({special: "scratchpad", label: "scratch"})
              return list
            }
            readonly property real minCap: Style.space(38)
            readonly property int count: slotCaps.length + pinnedCaps.length
            // Share the row evenly when everything fits, else keep the minimum and scroll the slots.
            readonly property real capWidth: Math.max(minCap, Math.floor((width - spacing * (count - 1)) / Math.max(1, count)))
            function inspect() {
              return {slots: slotCaps.map(function(cap) { return cap.slot }), pinned: pinnedCaps.map(function(cap) { return cap.special ? "S" : "+" + cap.number }),
                scrolls: capFlick.interactive, capWidth: Math.round(capWidth)}
            }
            Flickable {
              id: capFlick
              x: 0
              width: Math.max(0, pinnedRow.x - keycaps.spacing)
              height: keycaps.height
              contentWidth: capRow.width
              contentHeight: height
              flickableDirection: Flickable.HorizontalFlick
              boundsBehavior: Flickable.StopAtBounds
              interactive: contentWidth > width + 1
              clip: true
              Row {
                id: capRow
                height: capFlick.height
                spacing: keycaps.spacing
                Repeater {
                  model: keycaps.slotCaps
                  Keycap { required property var modelData; cap: modelData; laneName: keycaps.laneName; width: keycaps.capWidth; height: capRow.height }
                }
              }
            }
            Row {
              id: pinnedRow
              x: keycaps.width - width
              height: keycaps.height
              spacing: keycaps.spacing
              Repeater {
                model: keycaps.pinnedCaps
                Keycap { required property var modelData; cap: modelData; laneName: keycaps.laneName; width: keycaps.capWidth; height: pinnedRow.height }
              }
            }
          }
          ColumnLayout {
            id: workspaceActions
            Layout.fillWidth: true
            spacing: Style.space(5)
            visible: lower.height >= Style.space(200)
            readonly property var ws: WM.workspaceById(deck.snapshot, deck.selectedWorkspace)
            readonly property var draft: deck.draftOf(deck.selectedWorkspace)
            readonly property bool live: !!ws && ws.active
            readonly property var nextLane: {
              if (!ws || deck.laneInfos.length < 2) return null
              for (var i = 0; i < deck.laneInfos.length; i++) if (deck.laneInfos[i].name === ws.monitor) return deck.laneInfos[(i + 1) % deck.laneInfos.length]
              return null
            }
            Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: deck.pane.hairline }
            RowLayout {
              Layout.fillWidth: true
              Kicker {
                readonly property var shown: workspaceActions.ws || workspaceActions.draft
                text: "WORKSPACE " + (shown ? deck.numberOf(shown.id) + (deck.labelFor(shown.id) ? " " + deck.labelFor(shown.id).toUpperCase() : "") : "—")
                  + (workspaceActions.live ? "  ·  LIVE" : shown ? "  ·  VIEWING" : "")
                color: workspaceActions.live ? Commons.Color.accent : deck.pane.muted
                elide: Text.ElideNone
              }
              Item {
                Layout.fillWidth: true
                implicitHeight: wsMeta.implicitHeight
                clip: true
                Label {
                  id: wsMeta
                  textFormat: Text.PlainText
                  anchors.right: parent.right
                  visible: implicitWidth <= parent.width
                  text: workspaceActions.ws ? workspaceActions.ws.windows + " windows · " + workspaceActions.ws.monitor
                    : workspaceActions.draft ? "new · " + workspaceActions.draft.monitor : ""
                  color: deck.pane.dim
                  elide: Text.ElideNone
                }
              }
            }
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(4)
              // The explicit live switch: the monitor shows this workspace in
              // Hyprland and Home closes (Space does the same and stays open).
              Chip {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                chipHeight: Style.space(23)
                enabled: deck.canSwitch(deck.selectedWorkspace) && !workspaceActions.live
                lit: enabled
                text: workspaceActions.live ? "● Live" : "Switch ↗"
                Accessible.name: "Switch the monitor to this workspace and close Home"
                onClicked: deck.switchTo(deck.laneOf(deck.selectedWorkspace), deck.selectedWorkspace, true)
              }
              Chip {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                chipHeight: Style.space(23)
                enabled: !!workspaceActions.ws && workspaceActions.ws.id >= 1
                text: workspaceActions.ws ? WM.modeGlyph(workspaceActions.ws.mode) + " " + WM.modeName(workspaceActions.ws.mode) + "  L" : "Layout"
                Accessible.name: "Cycle layout"
                onClicked: deck.cycleLayout(deck.selectedWorkspace, false)
              }
              Chip {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                chipHeight: Style.space(23)
                enabled: !!workspaceActions.nextLane
                text: workspaceActions.nextLane ? "→ " + workspaceActions.nextLane.name : "→ monitor"
                Accessible.name: "Move workspace to the next monitor"
                onClicked: deck.moveWorkspace(workspaceActions.ws.id, workspaceActions.nextLane.name)
              }
              Chip {
                Layout.fillWidth: true; Layout.preferredWidth: 1
                chipHeight: Style.space(23)
                enabled: !!(workspaceActions.ws || workspaceActions.draft) && deck.selectedWorkspace >= 1
                text: "Rename  R"
                onClicked: deck.startRename(deck.selectedWorkspace)
              }
            }
          }
        }
      }
    }
  }

  // Drag proxy chip, drawn on Home's overlay so it can cross every card.
  Rectangle {
    id: proxy
    parent: deck.dragLayer || deck
    visible: deck.dragging
    z: 1000
    readonly property point at: deck.mapToItem(parent, deck.dragPoint.x, deck.dragPoint.y)
    x: at.x + Style.space(12); y: at.y + Style.space(10)
    width: proxyRow.implicitWidth + Style.space(14)
    height: Style.space(24)
    radius: Style.space(7)
    color: deck.pane ? Util.alpha(deck.pane.bg, 0.94) : "black"
    border.width: Style.space(1.5)
    border.color: deck.dropHover ? deck.sand : deck.pane ? deck.pane.hairlineStrong : "white"
    Row {
      id: proxyRow
      x: Style.space(7); anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)
      AppIcon { visible: deck.drag.kind === "window"; app: deck.drag.app || ({}); size: Style.space(14); anchors.verticalCenter: parent.verticalCenter }
      Label { textFormat: Text.PlainText; text: (deck.drag.label || "") + (deck.dropHover ? "  →" : ""); font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
    }
  }
}
