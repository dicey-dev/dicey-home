import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.services as Services
import "Makeover.js" as Makeover
import "home/HomeModel.js" as HomeModel
import "home/WorkspaceModel.js" as WorkspaceModel
import "home" as Home

// Adapt the installed menu rather than freeze a fork of its application engine,
// routing, providers, selection protocol, keyboard handling, and theme bindings.
Item {
  id: host
  property string omarchyPath: Quickshell.env("OMARCHY_PATH") || "/usr/share/omarchy"
  property var shell: null
  property var manifest: null
  property var menu: null
  property bool opened: menu ? menu.opened : false
  property bool enhanced: false
  property string compatibilityError: ""
  property string pendingPayload: ""
  property bool pendingOpen: false
  property bool fullscreen: false
  property bool layoutReady: false
  property bool layoutDirectoryReady: false
  property bool layoutDirty: false
  property var hiddenTiles: []
  // Dicey workspace labels keyed by Hyprland workspace id (max 40, 16 chars).
  property var workspaceLabels: ({})
  // Glass renders the blurred desktop wallpaper behind translucent cards;
  // solid keeps opaque matte surfaces. Persisted with the layout.
  property bool glassMode: true
  // Hardware console preferences: temperature unit and sampling cadence.
  property string tempUnit: "C"
  property real pollInterval: 1.2
  // The route of the last action run from Home. Its follow-up dmenu question
  // (e.g. Remove › Theme asking which theme) opens inside Home, not compact.
  property string handoffRoute: "root"
  property real handoffAt: 0
  readonly property int handoffWindow: 5000
  readonly property string layoutStateDirectory: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/dicey.home"
  readonly property string layoutStatePath: layoutStateDirectory + "/layout.json"
  readonly property var applicationApi: host.shell && host.shell.appLibrary ? host.shell.appLibrary : localApps.item
  readonly property var menuApi: ({appLibrary: host.applicationApi, launcherFullscreen: host.fullscreen,
    summon: function(id, payload) { return !!(host.shell && host.shell.summon && host.shell.summon(id, payload)) },
    homeController: host, toggleLauncherLayout: function() { return host.toggleHome() }})

  onFullscreenChanged: {
    if (!layoutReady) return
    layoutDirty = true
    saveLayout()
  }

  function restoreLayout(raw) {
    // The initial read must finish before opening. Subsequent StateFile load
    // notifications must not overwrite a preference changed in this session.
    if (layoutReady) return
    try {
      var saved = JSON.parse(raw || "{}")
      if (saved && typeof saved.fullscreen === "boolean") fullscreen = saved.fullscreen
      else if (saved && typeof saved.fullWidth === "boolean") fullscreen = saved.fullWidth
      hiddenTiles = HomeModel.normalizeHidden(saved && saved.hiddenTiles)
      if (saved && typeof saved.glassMode === "boolean") glassMode = saved.glassMode
      if (saved && saved.tempUnit !== undefined) tempUnit = HomeModel.tempUnit(saved.tempUnit)
      if (saved && saved.pollInterval !== undefined) pollInterval = HomeModel.pollInterval(saved.pollInterval)
      // Retired Focus & Session keys (focusDeadline/Paused/Duration) are
      // ignored here and dropped on the next save.
      workspaceLabels = WorkspaceModel.normalizeLabels(saved && saved.workspaceLabels)
    } catch (error) {
      console.warn("Dicey Home: could not read saved layout:", String(error))
    }
    layoutReady = true
    Qt.callLater(host.drainOpen)
  }

  function saveLayout() {
    // A toggle during first-run directory creation is saved when mkdir exits.
    if (!layoutReady || !layoutDirectoryReady || !layoutDirty) return
    layoutStateFile.save(JSON.stringify({version: 2, fullscreen: fullscreen, hiddenTiles: hiddenTiles,
      glassMode: glassMode, tempUnit: tempUnit, pollInterval: pollInterval,
      workspaceLabels: WorkspaceModel.normalizeLabels(workspaceLabels)}) + "\n")
    layoutDirty = false
  }

  function toggleHome() {
    if (!layoutReady) return "loading"
    if (menu && menu.opened && (menu.dmenuActive || menu.deleteConfirmOpen)) return "unavailable"
    // Home renders every menu route, so switching keeps the current one.
    fullscreen = !fullscreen
    return fullscreen ? "home" : "normal"
  }
  function toggleFullscreen() { return toggleHome() }
  function toggleTile(id) {
    if (HomeModel.tileIds.indexOf(id) < 0) return "unknown"
    var next = hiddenTiles.slice(), index = next.indexOf(id)
    if (index < 0) next.push(id); else next.splice(index, 1)
    hiddenTiles = next
    layoutDirty = true; saveLayout()
    return "ok"
  }
  function restoreTiles() { hiddenTiles = []; layoutDirty = true; saveLayout(); return "ok" }
  function toggleGlass() {
    glassMode = !glassMode
    layoutDirty = true; saveLayout()
    return glassMode ? "glass" : "solid"
  }
  function setTempUnit(unit) {
    var next = HomeModel.tempUnit(unit)
    if (next !== unit) return "unknown"
    if (tempUnit !== next) { tempUnit = next; layoutDirty = true; saveLayout() }
    return next
  }
  function setPollInterval(seconds) {
    var value = Number(seconds), next = HomeModel.pollInterval(value)
    if (Math.abs(next - value) > 0.001) return "unknown"
    if (pollInterval !== next) { pollInterval = next; layoutDirty = true; saveLayout() }
    return String(next)
  }
  function setWorkspaceLabel(id, text) {
    var key = String(id)
    if (!/^[1-9][0-9]{0,3}$/.test(key)) return "unknown"
    var next = WorkspaceModel.setLabel(workspaceLabels, Number(key), String(text === undefined ? "" : text))
    if (JSON.stringify(next) === JSON.stringify(workspaceLabels)) return next[key] ? "ok" : "cleared"
    workspaceLabels = next
    layoutDirty = true; saveLayout()
    return next[key] ? "ok" : "cleared"
  }
  // A moved workspace keeps its label under the id Omarchy gave it.
  function migrateWorkspaceLabel(fromId, toId) {
    var next = WorkspaceModel.migrateLabel(workspaceLabels, fromId, toId)
    if (JSON.stringify(next) === JSON.stringify(workspaceLabels)) return "ok"
    workspaceLabels = next
    layoutDirty = true; saveLayout()
    return "ok"
  }
  function noteHandoff(route) {
    handoffRoute = route || "root"
    handoffAt = Date.now()
  }
  function paneAction(action) { return enhanced && menu ? menu.diceyHomeAction(action) : "unavailable" }

  function mount(source) {
    var modelUrl = Util.fileUrl(host.omarchyPath + "/shell/plugins/menu/MenuModel.js")
    var original = source.replace('import "MenuModel.js" as MenuModel', 'import "' + modelUrl + '" as MenuModel')
    try {
      var decorated = Makeover.transform(original, String(Qt.resolvedUrl("Search.js")), String(Qt.resolvedUrl("web-results.py")))
      host.menu = Qt.createQmlObject(decorated, host, Qt.resolvedUrl("DiceyMenu.qml"))
      host.enhanced = true
    } catch (error) {
      host.compatibilityError = String(error)
      console.warn("Dicey Home: using the stock menu:", host.compatibilityError)
      host.menu = Qt.createQmlObject(original, host, Qt.resolvedUrl("StockMenu.qml"))
    }
    host.menu.omarchyPath = host.omarchyPath
    host.menu.shell = Qt.binding(function() { return host.menuApi })
    host.menu.manifest = host.manifest
    host.drainOpen()
  }

  function open(payload) {
    pendingPayload = payload || "{}"
    pendingOpen = true
    drainOpen()
  }
  function drainOpen() {
    // The stock keepLoaded menu is normally ready before its first summon.
    // Our lazily mounted instance must wait for its JSONC sources, otherwise
    // a first 'apps' or dmenu request is incorrectly resolved against 'root'.
    if (!pendingOpen || !layoutReady || !menu || !menu.rowsLoaded || !menu.defaultMenuItems.length || !applicationApi) return
    pendingOpen = false
    var notifications = false, picker = false
    try {
      var payload = JSON.parse(pendingPayload)
      notifications = payload.view === "notifications" && !payload.mode
      picker = payload.mode === "select" || payload.mode === "input"
    } catch (error) {}
    if (notifications && enhanced) fullscreen = true
    // Pickers from keybindings and scripts keep the compact card.
    if (enhanced) menu.diceyHostDmenu = picker && fullscreen && handoffAt > 0 && Date.now() - handoffAt < handoffWindow
    if (picker) handoffAt = 0
    menu.open(pendingPayload)
    if (notifications && enhanced) Qt.callLater(function() { host.paneAction("notifications:view") })
  }
  function close() {
    pendingOpen = false
    if (menu) menu.close()
  }
  function ping() { return menu ? "ok" : "loading" }
  function refresh() { return menu ? menu.refresh() : "loading" }
  function search(query) {
    if (!menu || !opened) return "closed"
    menu.setFilter(query)
    return "ok"
  }
  function inspect() {
    var state = enhanced && menu ? menu.diceyState() : ({opened: opened})
    state.enhanced = enhanced
    state.compatibilityError = compatibilityError
    state.pendingOpen = pendingOpen
    state.hasShell = !!host.shell
    state.hasAppLibrary = !!(host.menu && host.menu.appLibrary)
    state.localAppLibrary = !!localApps.item
    state.savedFullscreen = fullscreen
    state.layoutReady = layoutReady
    state.layoutStatePath = layoutStatePath
    state.hiddenTiles = hiddenTiles
    state.workspaceLabels = workspaceLabels
    state.glassMode = glassMode
    state.hardware = {tempUnit: tempUnit, pollInterval: pollInterval}
    state.notifications = Home.NotificationStore.inspect()
    state.appCount = host.menu && host.menu.appLibrary ? host.menu.appLibrary.sortedEntries("").length : 0
    return JSON.stringify(state)
  }

  Connections {
    target: host.menu
    function onDefaultMenuItemsChanged() { Qt.callLater(host.drainOpen) }
    function onRowsLoadedChanged() { Qt.callLater(host.drainOpen) }
  }

  // The host can also revoke the injected facade after shell-config changes.
  // A missing facade must activate the fallback, rather than leave pending
  // opens waiting forever. Reuse the installed AppLibrary type, including
  // hidden filters, icons, launch OSD, and uninstall behavior.
  Loader {
    id: localApps
    active: !host.shell || !host.shell.appLibrary
    sourceComponent: Services.AppLibrary { omarchyPath: host.omarchyPath }
    onLoaded: Qt.callLater(host.drainOpen)
  }

  // Symlink-safe read and atomic replace; FileView's QSaveFile would follow a
  // symlink planted at layout.json and overwrite its target.
  StateFile {
    id: layoutStateFile
    directory: host.layoutStateDirectory
    name: "layout.json"
    onLoaded: function(content) { host.restoreLayout(content) }
    onLoadFailed: host.restoreLayout("")
    onSaveFailed: console.warn("Dicey Home: could not save layout preference")
  }

  Process {
    command: ["mkdir", "-p", host.layoutStateDirectory]
    running: true
    onExited: function(code, status) {
      host.layoutDirectoryReady = code === 0 && status === 0
      if (host.layoutDirectoryReady) host.saveLayout()
      else console.warn("Dicey Home: could not create layout state directory")
    }
  }

  FileView {
    path: host.omarchyPath + "/shell/plugins/menu/Menu.qml"
    onLoaded: host.mount(text())
    onLoadFailed: console.warn("Dicey Home: could not read installed Omarchy menu")
  }
}
