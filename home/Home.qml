pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import "HomeModel.js" as Model
import "WorkspaceModel.js" as WorkspaceModel
import ".." as Plugin

// Single-screen Home: a slim top bar, unified search, and a three-column
// bento (media + notifications · apps + workspaces · hardware) locked to the
// viewport. Nothing outside the command grid, the notification feed, the
// workspace inspector and the process list ever scrolls.
FocusScope {
  id: home
  readonly property var paneOwner: home
  property var menu: null
  property var controller: null
  property bool editing: false
  property var tiles: []
  property var focusedTile: null
  property int iconRevision: 0
  readonly property bool active: visible && !!menu && menu.opened
  readonly property string query: search.text
  readonly property bool allApps: !!menu && menu.activeMenu === "apps"
  // 02 renders the menu itself: root options at rest, any submenu, and a
  // dmenu question when Launcher hosts it here (see Launcher.drainOpen).
  readonly property string route: menu ? menu.activeMenu : "root"
  readonly property bool picker: !!menu && menu.dmenuActive
  readonly property bool resting: !picker && route === "root" && query.trim().length === 0
  readonly property bool resultsMode: !resting
  // Keyboard focus to restore once the next route's rows are published:
  // "first", "last" or a row id (Backspace lands on the submenu you left).
  property string pendingFocus: ""
  property int pendingFocusAfter: -1
  property int confirmChoice: 1
  readonly property var results: menu ? menu.diceyControlSnapshot : []
  readonly property var metrics: services.metrics
  // Connector of the monitor Home is shown on ("this screen" in WORKSPACES).
  readonly property string screenName: Screen.name
  // Tall desktops (≥ 950 logical px) get roomier tiles and controls.
  readonly property bool tall: height >= Style.space(950)
  readonly property var calculator: results.length && results[0].kind === "calculator" ? results[0] : null
  // Responsive grid (zero outer scroll): compact laptops 6×2, short
  // ultrawides 7×2, tall desktops 6×3. See Model.gridShape.
  readonly property var gridShape: Model.gridShape(width, height, Style.space(1850), Style.space(950))
  readonly property int appCap: gridShape.columns * gridShape.rows
  readonly property var idleApps: {
    var revision = iconRevision, library = menu ? menu.appLibrary : null
    if (!library || revision < 0) return []
    return library.sortedEntries("").slice(0, 4).map(function(row) {
      var entry = row.entry || row
      return {kind: "app", label: library.entryName(entry), appId: String(entry.id || ""), appIcon: entry.icon || "", itemId: "", index: -1}
    })
  }
  readonly property int pickerRowHeight: Style.space(30)
  readonly property int pageSize: picker ? 3 * Math.max(1, Math.floor(appGrid.height / pickerRowHeight)) : appCap
  readonly property var gridItems: results.filter(function(row) { return row && row.kind !== "calculator" })
  readonly property int gridColumns: picker ? 3 : appGrid.columns
  readonly property real gridRowHeight: picker ? pickerRowHeight : appGrid.cellHeight
  readonly property var activeGrid: picker ? pickerGrid : tileGrid
  readonly property bool gridScrollable: activeGrid ? activeGrid.contentHeight > activeGrid.height + 1 : gridItems.length > pageSize
  readonly property int gridVisibleOffset: activeGrid && gridRowHeight > 0 && gridItems.length > 0
    ? Math.min(gridItems.length - 1, Math.max(0, Math.floor((activeGrid.contentY - activeGrid.originY + gridRowHeight * 0.5) / gridRowHeight)) * gridColumns)
    : 0
  readonly property int gridVisibleEnd: activeGrid && activeGrid.contentHeight > activeGrid.height && activeGrid.contentY - activeGrid.originY >= activeGrid.contentHeight - activeGrid.height - 1
    ? gridItems.length : Math.min(gridItems.length, gridVisibleOffset + pageSize)
  readonly property int gridPages: Math.max(1, Math.ceil(gridItems.length / Math.max(1, pageSize)))
  readonly property int gridPageIndex: Math.min(gridPages - 1, Math.floor(gridVisibleOffset / Math.max(1, pageSize)))
  readonly property bool glassMode: controller ? controller.glassMode : true
  readonly property string wallpaperPath: services.wallpaperPath
  readonly property string wallpaperSource: Util.fileUrl(wallpaperPath) + "?v=" + services.wallpaperRevision
  readonly property string workspaceWallpaper: services.wallpaperStamp ? wallpaperSource : ""
  readonly property bool wallpaperReady: wallpaper.item ? wallpaper.item.ready : false

  // Theme tokens shared with HardwareConsole. Glass layers translucent
  // frosted fills over the blurred wallpaper; solid uses matte surfaces.
  readonly property color fg: Commons.Color.menu.text
  readonly property color bg: Commons.Color.menu.background
  readonly property color muted: Qt.tint(bg, Util.alpha(fg, 0.66))
  readonly property color soft: Qt.tint(bg, Util.alpha(fg, 0.86))
  // Light palettes get deeper dim ink so tiny axis/caption text stays ≥ 4.5:1.
  readonly property color dim: Qt.tint(bg, Util.alpha(fg, lightTheme ? 0.58 : 0.46))
  readonly property color onAccent: Model.ink(Commons.Color.accent)
  // Light palettes (e.g. Flexoki Light) need a milkier veil, a white specular
  // edge and deeper "good" ink; the fg-alpha hairlines already invert.
  readonly property bool lightTheme: Model.luminance(bg) > 0.5
  readonly property color cardFill: glassMode ? Util.alpha(bg, 0.46) : Qt.tint(bg, Util.alpha(fg, 0.045))
  readonly property color cardHover: glassMode ? Util.alpha(Qt.tint(bg, Util.alpha(fg, 0.08)), 0.66) : Qt.tint(bg, Util.alpha(fg, 0.075))
  readonly property color panelFill: glassMode ? Util.alpha(bg, 0.48) : Qt.tint(bg, Util.alpha(fg, 0.03))
  readonly property color trackFill: glassMode ? Util.alpha(bg, 0.44) : Qt.tint(bg, Util.alpha(fg, 0.09))
  // Recessed stage wells (sleeve well, workspace stages). Solid trackFill is
  // lighter than cardFill on dark themes, so solid stages sink below the card
  // instead: a deep accent-tinted bg on dark, a faint crisp tint on light.
  readonly property color stageFill: glassMode ? Qt.tint(trackFill, Util.alpha(Commons.Color.accent, 0.12))
    : lightTheme ? Qt.tint(Qt.tint(bg, Util.alpha(fg, 0.025)), Util.alpha(Commons.Color.accent, 0.045))
    : Qt.tint(bg, Util.alpha(Commons.Color.accent, 0.055))
  readonly property color specular: lightTheme ? Util.alpha("#ffffff", 0.8) : Util.alpha(fg, 0.14)
  readonly property color hairline: Util.alpha(fg, glassMode ? 0.14 : 0.11)
  readonly property color hairlineStrong: Util.alpha(fg, glassMode ? 0.24 : 0.2)
  readonly property color gridLine: Util.alpha(fg, 0.085)
  readonly property color accentSoft: Util.alpha(Commons.Color.accent, 0.18)
  readonly property color good: Qt.tint(Commons.Color.accent, Util.alpha(lightTheme ? "#2f8f4e" : "#8ed6a2", 0.7))
  readonly property color barHigh: Qt.tint(fg, Util.alpha(bg, 0.06))
  readonly property color barMid: Qt.tint(Commons.Color.accent, Util.alpha(bg, 0.42))
  // Sand: the workspace console's selection / drop-target ink. Tinted from the
  // accent, then pushed toward fg until it clears 3:1 against the stage well.
  readonly property color sand: {
    var base = Qt.tint(Commons.Color.accent, Util.alpha(lightTheme ? "#7a4a1e" : "#f0c39a", 0.38)), well = opaque(stageFill)
    for (var i = 0; i < 6 && WorkspaceModel.contrast(base, well) < 3.0; i++) base = Qt.tint(base, Util.alpha(fg, 0.3))
    return base
  }
  readonly property int tiny: Math.max(8, Math.round(Style.font.caption * 0.9))
  // A translucent token as it composites over the theme background.
  function opaque(color) { return Qt.tint(bg, color) }
  function hex(color) { return String(Qt.rgba(color.r, color.g, color.b, 1)) }

  focus: active
  onActiveChanged: {
    if (active) { syncFilter(); portrait.refresh(); Qt.callLater(focusSearch); if (menu && menu.appLibrary) menu.appLibrary.refreshIcons() }
    else { if (applyFilter) applyFilter.stop(); editing = false; notifications.reset(); themePopup.close(); hardware.closeSettings() }
  }
  function resetGridScroll() {
    tileWheel.stop()
    pickerWheel.stop()
    tileGrid.contentY = tileGrid.originY
    pickerGrid.contentY = pickerGrid.originY
  }
  onMenuChanged: Qt.callLater(syncFilter)
  onRouteChanged: resetGridScroll()
  onPickerChanged: resetGridScroll()
  onQueryChanged: resetGridScroll()
  onResultsChanged: if (pendingFocus) Qt.callLater(applyPendingFocus)
  function syncFilter() {
    if (!menu) return
    applyFilter.stop()
    if (search.text !== menu.filterText) search.text = menu.filterText
  }
  function flushFilter() {
    applyFilter.stop()
    if (!menu) return
    if (menu.filterText !== search.text) menu.setFilter(search.text)
    menu.diceyPublishControlRows()
  }
  function activateResult(id) {
    flushFilter()
    return menu ? menu.diceyActivateControlRow(id, true) : false
  }
  function activateItem(item) {
    if (!item || !menu || item.disabled) return false
    var keyboard = !!(focusedTile && focusedTile.activeFocus)
    // Stock Apps summons the dock; in Home it opens ALL APPS.
    if (item.itemId === "apps" && item.kind !== "app" && !picker) {
      flushFilter()
      menu.setActiveMenu("apps", true)
      if (keyboard) focusAfterPublish("first")
      return true
    }
    if (item.itemId) {
      // Remember where an action ran from, so its follow-up question (and a
      // second one after an answer) opens here and Esc can return there.
      if (controller && controller.noteHandoff) {
        if (picker) controller.noteHandoff(controller.handoffRoute)
        else if (item.kind === "action") controller.noteHandoff(route)
      }
      var opened = activateResult(item.itemId)
      if (opened && keyboard && (item.kind === "menu" || item.kind === "link")) focusAfterPublish("first")
      // A multi-select toggle republishes its rows; keep the cursor on it.
      else if (opened && keyboard && picker && menu.dmenuMultiple && menu.opened) focusAfterPublish(item.itemId)
      return opened
    }
    if (!menu.appLibrary || !item.appId) return false
    menu.appLibrary.launch(item.appId, item.label)
    menu.cancel()
    return true
  }
  function focusAfterPublish(target) {
    pendingFocus = target
    pendingFocusAfter = menu ? menu.diceyControlPublishCount : -1
  }
  function focusGridIndex(idx) {
    var grid = activeGrid
    if (!grid || grid.count <= 0) return false
    var wheel = picker ? pickerWheel : tileWheel
    wheel.stop()
    var clamped = Math.max(0, Math.min(grid.count - 1, idx))
    grid.currentIndex = clamped
    grid.positionViewAtIndex(clamped, GridView.Contain)
    if (grid.currentItem) grid.currentItem.forceActiveFocus()
    else Qt.callLater(function() { if (grid.currentItem) grid.currentItem.forceActiveFocus() })
    return true
  }
  function firstEnabledGridIndex() {
    for (var i = 0; i < gridItems.length; i++) if (!gridItems[i].disabled) return i
    return -1
  }
  function applyPendingFocus() {
    if (!pendingFocus || !active || !menu || menu.diceyControlPublishCount <= pendingFocusAfter) return
    var targetIndex = -1
    if (pendingFocus === "first") targetIndex = firstEnabledGridIndex()
    else if (pendingFocus === "last") {
      for (var k = gridItems.length - 1; k >= 0; k--) if (!gridItems[k].disabled) { targetIndex = k; break }
    } else {
      for (var j = 0; j < gridItems.length; j++) if (gridItems[j].itemId === pendingFocus) { targetIndex = j; break }
    }
    if (targetIndex < 0) targetIndex = firstEnabledGridIndex()
    pendingFocus = ""
    if (targetIndex >= 0) focusGridIndex(targetIndex)
  }
  function turnPage(delta) {
    var grid = activeGrid
    if (!grid || grid.count <= 0) return false
    var keyboard = !!(focusedTile && focusedTile.activeFocus && focusedTile.gridIndex >= 0)
    if (keyboard) {
      var target = Math.max(0, Math.min(grid.count - 1, focusedTile.gridIndex + delta * pageSize))
      var step = delta > 0 ? 1 : -1
      while (target >= 0 && target < gridItems.length && gridItems[target].disabled) target += step
      if (target < 0 || target >= gridItems.length || target === focusedTile.gridIndex) return false
      return focusGridIndex(target)
    }
    var wheel = picker ? pickerWheel : tileWheel
    if (grid.contentHeight <= grid.height + 1) return false
    return wheel.scrollBy(delta * grid.height)
  }
  // A hosted question returns nothing to its script, and Home goes back to
  // the menu the action was run from instead of closing.
  function cancelPicker() {
    var origin = controller && controller.handoffRoute ? controller.handoffRoute : "root"
    menu.finishRequest(null)
    menu.openRoute(origin)
  }
  function goBack() {
    if (!menu) return false
    if (picker) { cancelPicker(); return true }
    if (route === "root") return false
    if (focusedTile && focusedTile.activeFocus) focusAfterPublish(route)
    return menu.goBack()
  }
  function headerText() {
    if (!menu) return "COMMANDS"
    var matches = query.trim() ? " › MATCHES" : ""
    if (picker) {
      var origin = controller && controller.handoffRoute ? controller.handoffRoute : "root"
      return (origin !== "root" ? menu.pathFor(origin).toUpperCase() + " › " : "") + String(menu.dmenuPrompt).toUpperCase()
    }
    if (route === "root") return matches ? "MATCHES" : "COMMANDS"
    if (route === "apps") return "ALL APPS" + matches
    return menu.pathFor(route).toUpperCase() + matches
  }
  function clearQuery() { applyFilter.stop(); search.text = ""; if (menu) menu.setFilter("") }
  function resultDelegateCount() {
    var count = 0
    for (var i = 0; i < tiles.length; i++) if (tiles[i] && tiles[i].rowIndex >= 0 && tiles[i].visible) count++
    return count
  }
  function resolveIcon(icon) {
    return iconRevision >= 0 && icon && menu && menu.appLibrary ? String(menu.appLibrary.iconSource(icon)) : ""
  }
  function loadedIcons() {
    var result = []
    for (var i = 0; i < tiles.length; i++) {
      var tile = tiles[i]
      if (tile && tile.visible && tile.iconSource) result.push({id: tile.tileId || tile.resultId, label: tile.title, source: tile.iconSource, ready: tile.iconReady})
    }
    return result
  }
  function focusSearch() { if (active) search.forceActiveFocus() }
  // Unmapped printable keys typed in the workspace console land in search.
  function typeToSearch(text) {
    search.text = query + text; applyFilter.restart(); focusSearch()
    search.cursorPosition = search.text.length
  }
  function isPinned(id) { return !controller || controller.hiddenTiles.indexOf(id) < 0 }
  function registerTile(tile) { tiles.push(tile) }
  function unregisterTile(tile) {
    var idx = tiles.indexOf(tile)
    if (idx >= 0) tiles.splice(idx, 1)
    if (focusedTile === tile) focusedTile = null
  }
  function tileFocused(tile) {
    focusedTile = tile
    if (tile.gridIndex >= 0 && activeGrid) activeGrid.currentIndex = tile.gridIndex
    if (menu && tile.rowIndex >= 0) { menu.selectedIndex = tile.rowIndex; menu.cursorActive = true }
  }
  function visibleTiles() {
    return tiles.filter(function(tile) {
      return tile && tile.visible && tile.enabled && tile.width > 0 && tile.height > 0
    }).sort(function(a, b) {
      var left = a.mapToItem(home, 0, 0), right = b.mapToItem(home, 0, 0)
      return Math.abs(left.y - right.y) > Style.space(8) ? left.y - right.y : left.x - right.x
    })
  }
  function navigate(dx, dy) {
    if (resultsMode) flushFilter()
    var current = focusedTile && focusedTile.activeFocus ? focusedTile : null
    if (!current) {
      var first = firstEnabledGridIndex()
      if (first >= 0) focusGridIndex(first)
      else if (dy > 0) workspaces.enter()
      return
    }
    if (current.gridIndex >= 0) {
      var total = gridItems.length, cols = Math.max(1, gridColumns), idx = current.gridIndex
      var row = Math.floor(idx / cols), col = idx % cols, lastRow = Math.floor(Math.max(0, total - 1) / cols)
      if (dx !== 0) {
        var step = dx > 0 ? 1 : -1
        for (var c = col + step; c >= 0 && c < cols; c += step) {
          var hIdx = row * cols + c
          if (hIdx < total && !gridItems[hIdx].disabled) { focusGridIndex(hIdx); return }
        }
        return
      }
      if (dy !== 0) {
        var rStep = dy > 0 ? 1 : -1
        for (var r = row + rStep; r >= 0 && r <= lastRow; r += rStep) {
          var rowStart = r * cols, rowEnd = Math.min(total - 1, rowStart + cols - 1)
          var preferred = Math.min(rowEnd, rowStart + col)
          if (!gridItems[preferred].disabled) { focusGridIndex(preferred); return }
          for (var offset = 1; offset < cols; offset++) {
            if (preferred - offset >= rowStart && !gridItems[preferred - offset].disabled) { focusGridIndex(preferred - offset); return }
            if (preferred + offset <= rowEnd && !gridItems[preferred + offset].disabled) { focusGridIndex(preferred + offset); return }
          }
        }
        if (dy < 0) focusSearch()
        else if (dy > 0) workspaces.enter()
        return
      }
    }
    var values = visibleTiles()
    var origin = current.mapToItem(home, current.width / 2, current.height / 2)
    var candidates = values.filter(function(tile) { return tile !== current }).map(function(tile) {
      var center = tile.mapToItem(home, tile.width / 2, tile.height / 2)
      return {tile: tile, x: center.x, y: center.y}
    })
    var next = Model.nearest(origin, candidates, dx, dy)
    if (next) next.tile.forceActiveFocus()
    else if (dy < 0) focusSearch()
    else if (dy > 0) workspaces.enter()
  }
  function handleKey(event) {
    // Uninstall confirmation (Del on an app): Cancel is the default choice.
    if (menu && menu.deleteConfirmOpen) {
      if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) confirmChoice = 1 - confirmChoice
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { if (confirmChoice === 0) menu.confirmDelete(); else menu.cancelDelete() }
      else if (event.key === Qt.Key_Escape) menu.cancelDelete()
      event.accepted = true
      return
    }
    // Alt+1..0 / Alt+Shift+1..0 work anywhere in Home (preview / silent send),
    // dispatched directly so they never depend on console focus. While a tab
    // label is being edited they are left unaccepted and do nothing.
    var global = WorkspaceModel.homeKey(event, {renaming: workspaces.renamingId > 0})
    if (global) { workspaces.globalAction(global); event.accepted = true; return }
    // Tab (from search or the app grid) enters the workspace console.
    if (event.key === Qt.Key_Tab && event.modifiers === Qt.NoModifier && !notifications.activeFocus && !hardware.activeFocus && !workspaces.activeFocus && !themePopup.opened) {
      workspaces.enter(); event.accepted = true; return
    }
    if (event.key === Qt.Key_F && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier)) {
      if (!event.isAutoRepeat && controller) { flushFilter(); controller.toggleHome() }
      event.accepted = true
    } else if (event.key === Qt.Key_Escape) {
      if (themePopup.opened) themePopup.close()
      else if (hardware.closeSettings()) {}
      else if (notifications.confirmingClear) notifications.reset()
      else if (query) clearQuery()
      else if (goBack()) {}
      else menu.cancel()
      event.accepted = true
    } else if (event.key === Qt.Key_Slash && !search.activeFocus) { focusSearch(); event.accepted = true }
    else if (event.key === Qt.Key_Backspace && !search.activeFocus) {
      if (query) { search.text = query.slice(0, -1); applyFilter.restart(); focusSearch() }
      else goBack()
      event.accepted = true
    } else if ((event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) && !notifications.activeFocus && !hardware.activeFocus && !workspaces.activeFocus) {
      turnPage(event.key === Qt.Key_PageDown ? 1 : -1)
      event.accepted = true
    }
    else if (event.key === Qt.Key_Delete && focusedTile && focusedTile.activeFocus && focusedTile.rowIndex >= 0) {
      var id = focusedTile.resultId
      flushFilter()
      var index = menu.diceyControlIndex(id)
      if (index >= 0) { menu.selectedIndex = index; menu.cursorActive = true; menu.requestDeleteSelected() }
      event.accepted = true
    } else if (!search.activeFocus && [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down].indexOf(event.key) >= 0) {
      navigate(event.key === Qt.Key_Left ? -1 : event.key === Qt.Key_Right ? 1 : 0, event.key === Qt.Key_Up ? -1 : event.key === Qt.Key_Down ? 1 : 0)
      event.accepted = true
    } else if (!search.activeFocus && event.text && event.text.length === 1 && event.text !== " " && event.modifiers === Qt.NoModifier) {
      search.text = query + event.text; applyFilter.restart(); focusSearch(); event.accepted = true
    }
  }
  Keys.onPressed: function(event) { home.handleKey(event) }
  function launch(command) { Quickshell.execDetached(command); menu.cancel(); return "ok" }
  function runAction(action) {
    if (action.indexOf("notifications:") === 0) {
      var name = action.slice(14)
      if (name === "view") {
        clearQuery(); menu.setActiveMenu("root", false)
        Qt.callLater(function() { notifications.focusFeed() })
      }
      return notifications.action(name)
    }
    if (action === "activity") return launch(["omarchy", "launch", "tui", "btop"])
    if (action === "storage") return metrics.tools && metrics.tools.disktree ? launch(["uwsm-app", "--", "disktree", Quickshell.env("HOME")]) : metrics.tools && metrics.tools.ncdu ? launch(["omarchy", "launch", "tui", "ncdu", Quickshell.env("HOME")]) : launch(["uwsm-app", "--", "xdg-open", Quickshell.env("HOME")])
    if (action === "network") { menu.openRoute("setup.network"); return "ok" }
    if (action === "appearance") { menu.openRoute("appearance"); return "ok" }
    if (action === "theme") { themePopup.open(); return "ok" }
    if (action === "theme:cycle") return services.cycleTheme(1) ? "ok" : "unavailable"
    if (action.indexOf("theme:set:") === 0) return services.setGlobalTheme(action.slice(10)) ? "ok" : "unavailable"
    if (action === "glass") return controller ? controller.toggleGlass() : "unavailable"
    if (action === "telemetry") { services.paused = !services.paused; return services.paused ? "paused" : "live" }
    if (action.indexOf("hardware:temp:") === 0) return hardware.setTempUnit(action.slice(14))
    if (action.indexOf("hardware:poll:") === 0) return hardware.setPollInterval(Number(action.slice(14)))
    if (action.indexOf("ws:") === 0) return workspaceAction(action.slice(3))
    if (action === "media:cycle") return services.cyclePlayer() ? "ok" : "unavailable"
    if (action.indexOf("player:") === 0) { services.selectedPlayer = action.slice(7); return "ok" }
    if (/^media:seek:\d+(\.\d+)?$/.test(action)) return services.seek(Number(action.slice(11))) ? "ok" : "unavailable"
    if (action.indexOf("media:") === 0) return services.media(action.slice(6)) ? "ok" : "unavailable"
    if (action === "mute" && metrics.audio && metrics.audio.available) { services.mute(); return "ok" }
    return "unavailable"
  }
  // ws:select:<id> · ws:label:<id>:<text> · ws:<json request> (queued; the
  // reply lands in inspect().home.workspaces.lastResult).
  function workspaceAction(rest) {
    var label = /^label:([1-9][0-9]{0,3}):([\s\S]*)$/.exec(rest)
    if (label) return controller && controller.setWorkspaceLabel ? controller.setWorkspaceLabel(Number(label[1]), label[2]) : workspaces.setLabel(Number(label[1]), label[2])
    var select = /^select:([1-9][0-9]{0,3})$/.exec(rest)
    if (select) return workspaces.selectWorkspace(Number(select[1])) ? "ok" : "unavailable"
    if (rest === "enter") return workspaces.enter() ? "ok" : "unavailable"
    var request = null
    try { request = JSON.parse(rest) } catch (error) { return "invalid" }
    if (!request || typeof request !== "object" || Array.isArray(request) || typeof request.op !== "string") return "invalid"
    var args = {}
    for (var key in request) if (key !== "op" && key !== "rid") args[key] = request[key]
    var rid = workspaces.act(request.op, args, false)
    return rid > 0 ? "queued:" + rid : "unavailable"
  }
  function inspect() {
    return {active: active, native: true, sampling: services.sampling, ready: !!metrics.memory,
      pinnedCount: Model.tileIds.length - (controller ? controller.hiddenTiles.length : 0), editing: editing,
      metrics: metrics, player: services.player ? {name: services.player.identity, dbusName: services.player.dbusName,
        title: services.player.trackTitle, artist: services.player.trackArtist, playing: services.player.isPlaying,
        canSeek: services.player.canSeek, canPlayPause: services.player.canTogglePlaying,
        position: services.player.position, length: services.player.length,
        shuffle: services.player.shuffleSupported ? services.player.shuffle : null,
        loop: services.player.loopSupported ? services.loopName(services.player.loopState) : null,
        canControl: services.player.canControl, canRaise: services.player.canRaise} : null,
      playerCount: services.players.length, resultsCount: results.length, navigationCount: visibleTiles().length,
      focusedTile: focusedTile ? focusedTile.tileId || "result:" + focusedTile.rowIndex : "",
      input: search.text, appliedQuery: menu ? menu.filterText : "", inputPending: applyFilter.running,
      resultPublications: menu ? menu.diceyControlPublishCount : 0,
      liveResultDelegates: resultDelegateCount(),
      appIcons: loadedIcons(),
      notificationView: {focused: notifications.activeFocus, confirmingClear: notifications.confirmingClear, width: notifications.width, height: notifications.height, feed: notifications.inspectFeed()},
      geometry: {width: width, height: height, viewportHeight: board.height, dashboardHeight: board.height, tileUnit: appGrid.cellHeight,
        columns: [leftColumn.width, middleColumn.width, hardware.width]},
      media: {visible: media.visible, active: media.active, height: media.height, fixedHeight: media.fixedHeight, playing: media.playing, hasPlayer: media.hasPlayer,
        vinylRunning: media.vinylRunning, sinkName: metrics.audio ? metrics.audio.sinkName || "" : "", sinkShown: media.width >= Style.space(300),
        width: media.width, notificationsY: notificationCard.y},
      workspaces: workspaces.inspect(),
      tokens: {fg: hex(fg), bg: hex(bg), accent: hex(Commons.Color.accent), sand: hex(sand), stageFill: hex(opaque(stageFill)),
        cardFill: hex(opaque(cardFill)), panelFill: hex(opaque(panelFill)), muted: hex(muted), dim: hex(dim),
        contrast: {sandStage: WorkspaceModel.contrast(sand, opaque(stageFill)), fgCard: WorkspaceModel.contrast(fg, opaque(cardFill)),
          mutedCard: WorkspaceModel.contrast(muted, opaque(cardFill)), fgPanel: WorkspaceModel.contrast(fg, opaque(panelFill))}},
      glassMode: glassMode, wallpaper: {path: wallpaperPath, ready: wallpaperReady, revision: services.wallpaperRevision},
      theme: {current: services.currentTheme, count: services.themes.length, pending: services.pendingTheme},
      telemetry: {paused: services.paused, interval: services.pollInterval, history: services.cpuHistory.length, tempUnit: hardware.tempUnit, processList: hardware.processGeometry()},
      route: route, picker: picker, resting: resting, header: headerText(), confirmChoice: confirmChoice,
      pickerOptions: picker ? gridItems.map(function(row) { return {id: row.itemId, label: row.label, icon: row.icon} }) : [],
      tiles: gridItems.map(function(row) { return {id: row.itemId, kind: row.kind, label: row.label, icon: row.icon} }),
      apps: {shown: Math.min(gridItems.length, pageSize), total: gridItems.length, page: gridPageIndex, pages: gridPages,
        scrollable: gridScrollable, contentY: activeGrid ? Math.round(activeGrid.contentY) : 0,
        contentHeight: activeGrid ? Math.round(activeGrid.contentHeight) : 0, viewportHeight: activeGrid ? Math.round(activeGrid.height) : 0,
        calculator: calculator ? calculator.label : "",
        columns: gridShape.columns, rows: gridShape.rows, cap: appCap, counter: matchCounter.text},
      overflowY: overflowY(), overflow: overflowReport()}
  }
  // Real layout overflow: any visible child of the page, the board or a column
  // that ends past its container (or the page's laid-out content not fitting).
  function overflowReport() {
    var out = [], containers = [[layout, "layout"], [board, "board"], [leftColumn, "left"], [middleColumn, "middle"]]
    for (var i = 0; i < containers.length; i++) {
      var box = containers[i][0]
      for (var j = 0; j < box.children.length; j++) {
        var child = box.children[j]
        if (!child.visible || child.height <= 0) continue
        if (child.y < -1 || child.y + child.height > box.height + 1) out.push(containers[i][1] + ":" + j + ":" + Math.round(child.y + child.height - box.height))
      }
    }
    return out
  }
  function overflowY() { return overflowReport().length > 0 }

  Timer { id: applyFilter; interval: 35; onTriggered: home.flushFilter() }
  Connections {
    target: home.menu
    function onFilterTextChanged() { home.syncFilter() }
    function onDeleteConfirmOpenChanged() { home.confirmChoice = 1 }
  }
  Connections {
    target: home.menu ? home.menu.appLibrary : null
    function onAppsChanged() { home.iconRevision++ }
  }
  HomeServices {
    id: services
    active: home.active
    pollInterval: home.controller && home.controller.pollInterval !== undefined ? Model.pollInterval(home.controller.pollInterval) : 1.2
  }
  SystemClock { id: clock; precision: SystemClock.Seconds }

  component Label: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: home.fg
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.caption
  }
  component Card: Rectangle {
    id: card
    color: home.cardFill
    radius: Style.space(11)
    border.width: Style.spacing.hairline
    border.color: home.hairline
    clip: true
    // Frosted-glass specular edge: a 1px top highlight inset by the radius.
    Rectangle {
      visible: home.glassMode
      x: card.radius; y: Style.spacing.hairline
      width: Math.max(0, card.width - card.radius * 2)
      height: Style.spacing.hairline
      color: home.specular
    }
  }
  component Divider: Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: home.hairline }
  // Flexible row gap: equal shares of any spare height, never below 6px.
  component Gap: Item { Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: Style.space(6); Layout.preferredHeight: Style.space(8) }
  component CardHead: RowLayout {
    property string title
    property string glyph
    property string subtitle
    Layout.fillWidth: true
    spacing: Style.space(6)
    Label { textFormat: Text.PlainText; text: parent.glyph; color: home.muted; font.pixelSize: Style.font.body }
    Label { textFormat: Text.PlainText; text: parent.title; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold }
    Label { textFormat: Text.PlainText; text: parent.subtitle; color: home.muted; Layout.fillWidth: true; horizontalAlignment: Text.AlignRight }
  }
  component Pill: HomePill {
    fill: home.cardFill
    hairline: home.hairline
    pillHeight: Style.space(28)
    pillRadius: Style.space(7)
  }
  component Keycap: Rectangle {
    property alias text: keyText.text
    implicitWidth: keyText.implicitWidth + Style.space(10)
    implicitHeight: Style.space(18)
    width: implicitWidth; height: implicitHeight
    radius: Style.space(4)
    color: home.trackFill
    border.width: Style.spacing.hairline
    border.color: home.hairlineStrong
    Label { id: keyText; textFormat: Text.PlainText; anchors.centerIn: parent; color: home.muted; font.pixelSize: home.tiny; font.letterSpacing: Style.space(0.3) }
  }
  component SmallPill: HomePill {
    fill: home.trackFill
    hairline: home.hairline
    pillHeight: Style.space(24)
    fontSize: Style.font.caption
  }

  // Backdrop: blurred live wallpaper + frosted veil (glass) or matte (solid).
  // Keep an opaque matte fill (alpha 1 even on translucent menu themes) while
  // the wallpaper is decoding so glass mode never flashes raw transparency.
  Rectangle {
    id: backdropFallback
    objectName: "backdropFallback"
    anchors.fill: parent
    color: !home.glassMode ? home.bg : home.wallpaperReady ? "transparent" : Util.alpha(home.bg, 1)
  }
  Loader {
    id: wallpaper
    anchors.fill: parent
    active: home.glassMode
    sourceComponent: Item {
      id: backdrop
      readonly property bool ready: wallpaperImage.status === Image.Ready
      // The blur kernel reaches blurMax px past its source; overscanning both
      // the source and the effect by that much keeps transparent texels out of
      // the visible area (no edge halo), and clip trims the overscan.
      readonly property real overscan: 48
      clip: true
      Item {
        id: wallpaperSource
        anchors.fill: parent
        anchors.margins: -backdrop.overscan
        visible: false
        clip: true
        Image {
          id: wallpaperImage
          anchors.fill: parent
          source: home.wallpaperSource
          // Constant decode cap: blurred at blurMax 48, 1280 px is visually
          // identical to half-native and never changes across open, resize, or
          // monitor switch — so the cached texture stays Image.Ready on Frame 0.
          sourceSize: Qt.size(1280, 1280)
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          cache: true
        }
      }
      MultiEffect {
        anchors.fill: parent
        anchors.margins: -backdrop.overscan
        source: wallpaperSource
        autoPaddingEnabled: false
        visible: wallpaperImage.status === Image.Ready
        blurEnabled: true
        blur: 1.0
        blurMax: 48
        saturation: 0.2
      }
      Rectangle { anchors.fill: parent; visible: wallpaperImage.status === Image.Ready; color: Util.alpha(home.bg, home.lightTheme ? 0.58 : 0.48) }
    }
  }
  MouseArea { anchors.fill: parent; onClicked: home.focusSearch() }

  ColumnLayout {
    id: layout
    anchors.fill: parent
    anchors.leftMargin: Style.space(home.width < Style.space(1400) ? 16 : 22)
    anchors.rightMargin: anchors.leftMargin
    anchors.topMargin: Style.space(14)
    anchors.bottomMargin: Style.space(10)
    spacing: Style.space(10)
    clip: true

    // Top bar
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(36)
      spacing: Style.space(7)
      Row {
        Layout.fillWidth: true
        spacing: Style.space(10)
        clip: true
        Label {
          id: clockText
          textFormat: Text.PlainText
          text: Qt.formatDateTime(clock.date, "HH:mm")
          font.pixelSize: Math.round(Style.font.display * 0.88)
          font.weight: Font.DemiBold
          font.letterSpacing: -Style.space(0.8)
        }
        Label {
          textFormat: Text.PlainText
          anchors.baseline: clockText.baseline
          text: Qt.formatDateTime(clock.date, "dddd, d MMMM").toUpperCase()
          color: home.muted
          font.letterSpacing: Style.space(0.8)
        }
      }
      Pill {
        id: themeButton
        text: (home.width >= Style.space(1200) ? "THEME  " : "") + (services.currentTheme || "Theme") + "  ▾"
        leftPadding: Style.space(22)
        lit: themePopup.opened
        Accessible.name: "Global theme: " + (services.currentTheme || "unknown")
        onClicked: themePopup.opened ? themePopup.close() : themePopup.open()
        Rectangle {
          x: Style.space(10); anchors.verticalCenter: parent.verticalCenter
          width: Style.space(7); height: width; radius: width / 2
          color: Commons.Color.accent
        }
        Popup {
          id: themePopup
          y: themeButton.height + Style.space(6)
          x: themeButton.width - width
          width: Style.space(220)
          height: Math.min(themeList.contentHeight, Style.space(320)) + topPadding + bottomPadding
          padding: Style.space(5)
          closePolicy: Popup.CloseOnPressOutsideParent | Popup.CloseOnEscape
          focus: true
          onOpened: {
            services.refreshThemes()
            themeList.currentIndex = Math.max(0, services.themes.indexOf(services.currentTheme))
            themeList.positionViewAtIndex(themeList.currentIndex, ListView.Center)
            themeList.forceActiveFocus()
          }
          onClosed: home.focusSearch()
          background: Rectangle {
            radius: Style.space(10)
            color: Util.alpha(home.bg, 0.95)
            border.width: Style.spacing.hairline
            border.color: home.hairlineStrong
          }
          contentItem: ListView {
            id: themeList
            clip: true
            model: services.themes
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: HomeScrollBar { tone: home.fg }
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                if (themeList.currentIndex >= 0) { services.setGlobalTheme(services.themes[themeList.currentIndex]); themePopup.close() }
                event.accepted = true
              } else if (event.key === Qt.Key_Escape) { themePopup.close(); event.accepted = true }
            }
            Label {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              visible: !services.themes.length
              text: "Loading themes…"
              color: home.muted
            }
            delegate: Rectangle {
              id: themeRow
              required property string modelData
              required property int index
              readonly property bool current: modelData === services.currentTheme
              width: themeList.width
              height: Style.space(28)
              radius: Style.space(6)
              color: themeHover.containsMouse || themeList.currentIndex === index ? Util.alpha(home.fg, 0.08) : "transparent"
              Accessible.role: Accessible.MenuItem
              Accessible.name: modelData
              Rectangle {
                x: Style.space(9); anchors.verticalCenter: parent.verticalCenter
                width: Style.space(6); height: width; radius: width / 2
                color: themeRow.current ? Commons.Color.accent : "transparent"
                border.width: Style.spacing.hairline
                border.color: themeRow.current ? Commons.Color.accent : home.hairlineStrong
              }
              Label {
                textFormat: Text.PlainText
                x: Style.space(24); anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x - Style.space(8)
                text: themeRow.modelData + (themeRow.current && services.pendingTheme ? "  · applying…" : "")
                color: themeRow.current ? Commons.Color.accent : home.fg
                font.pixelSize: Style.font.bodySmall
                font.weight: themeRow.current ? Font.DemiBold : Font.Normal
              }
              MouseArea {
                id: themeHover
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { services.setGlobalTheme(themeRow.modelData); themePopup.close() }
              }
            }
          }
        }
      }
      Pill {
        text: home.glassMode ? "Glass: On" : "Glass: Off"
        lit: home.glassMode
        Accessible.name: home.glassMode ? "Switch to solid background" : "Switch to translucent glass background"
        onClicked: if (home.controller) home.controller.toggleGlass()
      }
      Pill {
        readonly property bool showKeys: home.width >= Style.space(1100)
        text: "Overwhelmed?"
        rightPadding: showKeys ? overwhelmedKeys.width + Style.space(15) : Style.space(9)
        Accessible.name: "Switch to the compact launcher"
        onClicked: { home.flushFilter(); if (home.controller) home.controller.toggleHome() }
        // Shortcut keycap, styled like the search bar's "/" badge.
        Keycap {
          id: overwhelmedKeys
          visible: parent.showKeys
          anchors.right: parent.right; anchors.rightMargin: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter
          text: "Ctrl+Shift+F"
        }
      }
      Plugin.Profile { id: portrait; Layout.leftMargin: Style.space(4); Layout.preferredWidth: Math.max(implicitWidth, Style.space(132)); Layout.preferredHeight: implicitHeight; visible: home.width >= Style.space(900) }
    }

    // Unified search
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(38)
      radius: Style.space(10)
      color: home.glassMode ? Util.alpha(home.bg, 0.5) : Qt.tint(home.bg, Util.alpha(home.fg, 0.04))
      border.width: Style.spacing.hairline
      border.color: search.activeFocus ? Util.alpha(Commons.Color.accent, 0.7) : home.hairline
      RowLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(12)
        anchors.rightMargin: Style.space(8)
        spacing: Style.space(8)
        Label { textFormat: Text.PlainText; text: "󰍉"; color: home.muted; font.pixelSize: Style.font.title }
        TextField {
          id: search
          Layout.fillWidth: true
          Layout.fillHeight: true
          text: ""
          onTextEdited: applyFilter.restart()
          readOnly: !!home.menu && home.menu.deleteConfirmOpen
          placeholderText: home.picker ? String(home.menu.dmenuPrompt) + "…"
            : home.route === "root" ? "Search apps, commands, web, or calculate…"
            : "Search " + String(home.menu && home.menu.item(home.route) ? home.menu.item(home.route).label : "menu").toLowerCase() + "…"
          color: home.fg
          placeholderTextColor: home.muted
          font.family: Style.font.menuFamily
          font.pixelSize: Style.font.body
          leftPadding: 0
          rightPadding: 0
          verticalAlignment: TextInput.AlignVCenter
          selectByMouse: true
          background: null
          Keys.onPressed: function(event) {
            if (home.menu && home.menu.deleteConfirmOpen) home.handleKey(event)
            else if (event.key === Qt.Key_Down) { home.navigate(0, 1); event.accepted = true }
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              home.flushFilter()
              if (home.picker && home.menu.mode === "input") {
                if (home.controller && home.controller.noteHandoff) home.controller.noteHandoff(home.controller.handoffRoute)
                home.menu.activateIndex(0, false)
              }
              else if (home.calculator) home.activateResult(home.calculator.itemId)
              else if (home.resultsMode && home.gridItems.length) home.activateItem(home.gridItems[0])
              event.accepted = true
            }
            else if (event.key === Qt.Key_Backspace && search.text.length === 0 && (home.picker || home.route !== "root")) { home.goBack(); event.accepted = true }
            else if (event.key === Qt.Key_Escape || (event.key === Qt.Key_F && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier))
              || event.key === Qt.Key_Tab || event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp
              || WorkspaceModel.globalKey(event)) home.handleKey(event)
          }
        }
        SmallPill {
          id: calculatorBadge
          visible: !!home.calculator
          text: "= " + (home.calculator ? home.calculator.label : "") + "   ⧉"
          lit: true
          Layout.maximumWidth: Style.space(260)
          Accessible.name: "Copy answer " + (home.calculator ? home.calculator.label : "")
          onClicked: if (home.calculator) home.activateResult(home.calculator.itemId)
        }
        SmallPill { visible: home.query.length > 0; text: "Clear"; onClicked: { home.clearQuery(); home.focusSearch() } }
        Keycap { text: "/" }
      }
    }

    // Three-column bento filling the remaining height exactly.
    RowLayout {
      id: board
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Style.space(12)
      readonly property real usable: width - spacing * 2

      // Left column: Currently Playing (fixed height, hidden when nothing is
      // playing or paused) above the notification card, which takes the rest.
      ColumnLayout {
        id: leftColumn
        Layout.fillHeight: true
        Layout.preferredWidth: Math.max(Style.space(240), board.usable * 0.22)
        Layout.maximumWidth: Layout.preferredWidth
        spacing: Style.space(10)
        MediaCard {
          id: media
          visible: active
          Layout.fillWidth: true
          Layout.preferredHeight: fixedHeight
          Layout.minimumHeight: fixedHeight
          Layout.maximumHeight: fixedHeight
          pane: home
          telemetry: services
        }
        Card {
          id: notificationCard
          Layout.fillWidth: true
          Layout.fillHeight: true
          NotificationCenter {
            id: notifications
            anchors.fill: parent
            anchors.margins: Style.space(12)
            anchors.topMargin: Style.space(11)
            feedHeight: Math.max(Style.space(72), height - chromeHeight)
            pillFill: home.trackFill
            frameFill: home.trackFill
            pinFill: home.opaque(home.trackFill)
            hairline: home.hairline
            onLaunchRequested: function(command) { home.launch(command) }
            onCloseRequested: home.menu.cancel()
          }
        }
      }

      ColumnLayout {
        id: middleColumn
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: Style.space(10)

        // Apps: borderless responsive icon grid, filtered in place by the search.
        ColumnLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Style.space(2)
            Layout.rightMargin: Style.space(2)
            Label {
              textFormat: Text.PlainText
              text: home.headerText()
              color: home.muted; font.pixelSize: home.tiny; font.letterSpacing: Style.space(0.8)
              Layout.fillWidth: true
            }
            Label {
              id: matchCounter
              textFormat: Text.PlainText
              color: home.muted
              readonly property string noun: home.picker ? "options" : home.query.trim() ? (home.gridItems.length === 1 ? "match" : "matches")
                : home.resting ? "commands" : home.allApps ? "apps" : "items"
              readonly property var target: home.focusedTile && home.focusedTile.activeFocus && home.focusedTile.rowIndex >= 0 ? home.focusedTile.modelData
                : home.gridItems.length ? home.gridItems[0] : null
              // Enter acts on the first published row: the calculator answer
              // (copied) whenever one exists, otherwise the first match.
              text: (home.gridScrollable
                  ? (home.gridVisibleOffset + 1) + "–" + home.gridVisibleEnd + " of " + home.gridItems.length
                  : home.gridItems.length + " " + noun)
                + (home.calculator ? " · ↵ copies " + home.calculator.label
                  : home.picker ? " · " + (home.menu.mode === "input" ? "↵ submits" : home.menu.dmenuMultiple ? "↵ toggles" : "↵ chooses") + " · esc back"
                  : home.query.trim() && home.gridItems.length ? " · " + Model.enterHint(home.gridItems[0])
                  : target ? " · " + Model.commandHint(target) : "")
            }
          }
          Item {
            id: appGrid
            Layout.fillWidth: true
            readonly property int columns: home.gridShape.columns
            readonly property real cellWidth: width / columns
            readonly property real iconSize: Style.space(home.tall ? 56 : 48)
            // Fixed height with room for a two-line label, so long names wrap
            // inside the cell instead of growing the grid or truncating early;
            // tall screens get a looser vertical rhythm.
            readonly property real cellHeight: iconSize + Style.space(home.tall ? 52 : 46)
            Layout.preferredHeight: cellHeight * home.gridShape.rows
            GridView {
              id: tileGrid
              anchors.fill: parent
              visible: !home.picker
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              cacheBuffer: Math.round(appGrid.cellHeight * 4)
              cellWidth: Math.max(1, Math.floor(width / appGrid.columns))
              cellHeight: appGrid.cellHeight
              model: home.picker ? [] : home.gridItems
              ScrollBar.vertical: HomeScrollBar { tone: home.fg; onPressedChanged: if (pressed) tileWheel.stop() }
              HomeWheelScroll { id: tileWheel; flickable: tileGrid; step: appGrid.cellHeight * 1.15 }
              delegate: FocusScope {
                id: app
                required property var modelData
                required property int index
                readonly property string tileId: ""
                readonly property int gridIndex: index
                readonly property int rowIndex: modelData.index !== undefined ? modelData.index : -1
                // Root Apps previews the first app icons; menu rows show their glyph.
                readonly property bool mosaic: modelData.itemId === "apps" && modelData.kind !== "app"
                readonly property bool glyph: !mosaic && modelData.kind !== "app" && String(modelData.kind).indexOf("web") !== 0 && !!modelData.icon
                readonly property string resultId: modelData.itemId || ""
                readonly property string title: Model.tileTitle(modelData)
                // Web search: the resolved engine/browser under the title.
                // Menu matches: their parent path, like the normal card.
                readonly property string caption: Model.tileCaption(modelData)
                readonly property bool badge: String(modelData.kind).indexOf("web") === 0
                readonly property string iconSource: modelData.kind === "app" ? home.resolveIcon(modelData.appIcon) : ""
                readonly property bool iconReady: appIcon.status === Image.Ready
                readonly property bool defaultTarget: home.resultsMode && index === 0 && !home.calculator && search.activeFocus
                width: tileGrid.cellWidth
                height: tileGrid.cellHeight
                enabled: !modelData.disabled
                opacity: enabled ? 1 : 0.4
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: title + (modelData.detail ? ", " + modelData.detail : "")
                Component.onCompleted: home.registerTile(app)
                Component.onDestruction: home.unregisterTile(app)
                onActiveFocusChanged: if (activeFocus) home.tileFocused(app)
                Keys.onPressed: function(event) {
                  if (home.menu && home.menu.deleteConfirmOpen) home.handleKey(event)
                  else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { home.activateItem(app.modelData); event.accepted = true }
                }
                // Frosted hover pad: borderless at rest, a soft lifted plate under
                // the pointer.
                Rectangle {
                  anchors.fill: parent
                  anchors.margins: Style.space(2)
                  radius: Style.space(10)
                  color: appHover.containsMouse ? Util.alpha(home.fg, 0.065) : "transparent"
                  border.width: appHover.containsMouse ? Style.spacing.hairline : 0
                  border.color: home.hairline
                  Behavior on color { ColorAnimation { duration: 120 } }
                }
                MouseArea {
                  id: appHover
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { tileGrid.currentIndex = app.index; app.forceActiveFocus(); home.activateItem(app.modelData) }
                }
                Item {
                  id: iconBox
                  anchors.horizontalCenter: parent.horizontalCenter
                  // The hover plate is inset 2px; resting at 8 and lifting to 6
                  // keeps every icon type (artwork, letter, glyph) 4px clear.
                  y: Style.space(8) - (appHover.containsMouse ? Style.space(2) : 0)
                  // A captioned (web-search) tile has no app icon, only the ↗
                  // badge: a smaller badge leaves the fixed cell room for a
                  // two-line title plus the engine caption.
                  width: app.badge ? Math.round(appGrid.iconSize * 0.62) : appGrid.iconSize; height: width
                  Behavior on y { NumberAnimation { duration: 120 } }
                  Image {
                    id: appIcon
                    anchors.fill: parent
                    source: app.iconSource
                    sourceSize.width: width * Screen.devicePixelRatio
                    sourceSize.height: height * Screen.devicePixelRatio
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    smooth: true
                    mipmap: true
                    visible: app.iconReady
                  }
                  // Inset slightly, like app artwork.
                  Rectangle {
                    anchors.fill: parent
                    anchors.margins: Style.space(2)
                    visible: app.glyph
                    radius: Style.space(13)
                    color: appHover.containsMouse ? home.cardHover : home.cardFill
                    border.width: Style.spacing.hairline
                    border.color: app.activeFocus ? Util.alpha(Commons.Color.accent, 0.6) : home.hairlineStrong
                    Label {
                      textFormat: Text.PlainText
                      anchors.centerIn: parent
                      text: app.glyph ? app.modelData.icon : ""
                      color: home.fg
                      font.family: app.modelData.iconFont || Style.font.menuFamily
                      font.pixelSize: Math.round(appGrid.iconSize * 0.45)
                      elide: Text.ElideNone
                    }
                  }
                  Grid {
                    anchors.fill: parent
                    visible: app.mosaic
                    columns: 2
                    spacing: Style.space(4)
                    Repeater {
                      model: app.mosaic ? home.idleApps : []
                      delegate: Image {
                        required property var modelData
                        width: (appGrid.iconSize - Style.space(4)) / 2; height: width
                        source: home.resolveIcon(modelData.appIcon)
                        sourceSize.width: width * Screen.devicePixelRatio
                        sourceSize.height: height * Screen.devicePixelRatio
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        smooth: true
                        mipmap: true
                      }
                    }
                  }
                  Rectangle {
                    anchors.fill: parent
                    visible: !app.iconReady && !app.glyph && !app.mosaic
                    radius: width / 2
                    color: home.accentSoft
                    border.width: Style.spacing.hairline
                    border.color: Util.alpha(Commons.Color.accent, 0.4)
                    Label {
                      textFormat: Text.PlainText
                      anchors.centerIn: parent
                      text: app.modelData.kind === "web-search" || app.modelData.kind === "web-result" ? "↗" : app.modelData.kind === "app" ? app.title.charAt(0).toUpperCase() : "›"
                      color: Commons.Color.accent
                      font.pixelSize: app.badge ? Style.font.body : Style.font.heading
                      font.weight: Font.DemiBold
                    }
                  }
                }
                Rectangle {
                  readonly property bool highlighted: app.activeFocus || app.defaultTarget
                  anchors.horizontalCenter: parent.horizontalCenter
                  y: iconBox.y + iconBox.height + Style.space(5)
                  width: Math.min(appLabel.width + Style.space(14), parent.width - Style.space(4))
                  height: appLabel.height + Style.space(4)
                  radius: Style.space(6)
                  color: highlighted ? Util.alpha(home.fg, 0.12) : "transparent"
                  border.width: highlighted ? Style.spacing.hairline : 0
                  border.color: app.activeFocus ? Commons.Color.accent : home.hairlineStrong
                  Label {
                    id: appLabel
                    textFormat: Text.PlainText
                    objectName: "tileTitle"
                    anchors.centerIn: parent
                    width: Math.min(implicitWidth, app.width - Style.space(app.badge ? 8 : 18))
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    // A path caption keeps the full icon, so the title gets one line.
                    maximumLineCount: app.caption && !app.badge ? 1 : 2
                    elide: Text.ElideRight
                    lineHeight: 0.92
                    text: app.title
                    color: parent.highlighted || appHover.containsMouse ? home.fg : home.soft
                    font.pixelSize: Math.round(Style.font.caption * 1.05)
                  }
                }
                Label {
                  id: tileCaption
                  textFormat: Text.PlainText
                  objectName: "tileCaption"
                  visible: !!app.caption
                  anchors.horizontalCenter: parent.horizontalCenter
                  y: iconBox.y + iconBox.height + Style.space(5) + appLabel.height + Style.space(5)
                  width: Math.min(implicitWidth, app.width - Style.space(14))
                  horizontalAlignment: Text.AlignHCenter
                  // Paths keep their nearest parent visible.
                  elide: app.badge ? Text.ElideRight : Text.ElideLeft
                  text: app.caption
                  color: home.muted
                  font.pixelSize: home.tiny
                }
              }
            }
            Label {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              visible: home.gridItems.length === 0
              text: home.calculator ? "No app matches · Enter copies " + home.calculator.label
                : home.picker && home.menu.mode === "input" ? "Type your answer, then press Enter."
                : home.query.trim() ? "No matches. Try another query." : home.resting ? "Loading commands…" : "Nothing here yet."
              color: home.muted
              font.pixelSize: Style.font.bodySmall
            }
            // A hosted dmenu question: three columns of options, checkmarks
            // for multi-select, and an Apply row when the script needs one.
            GridView {
              id: pickerGrid
              anchors.fill: parent
              visible: home.picker
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              cacheBuffer: Math.round(home.pickerRowHeight * 6)
              cellWidth: Math.max(1, Math.floor(width / 3))
              cellHeight: home.pickerRowHeight
              model: home.picker ? home.gridItems : []
              ScrollBar.vertical: HomeScrollBar { tone: home.fg; onPressedChanged: if (pressed) pickerWheel.stop() }
              HomeWheelScroll { id: pickerWheel; flickable: pickerGrid; step: home.pickerRowHeight * 3 }
              delegate: FocusScope {
                id: option
                required property var modelData
                required property int index
                readonly property string tileId: ""
                readonly property int gridIndex: index
                readonly property int rowIndex: modelData.index !== undefined ? modelData.index : -1
                readonly property string resultId: modelData.itemId || ""
                readonly property string title: modelData.label || ""
                readonly property string iconSource: ""
                readonly property bool iconReady: false
                readonly property bool apply: modelData.itemId === "dmenu.apply"
                readonly property bool checked: home.menu && home.menu.dmenuMultiple && modelData.icon === "✓"
                width: pickerGrid.cellWidth
                height: pickerGrid.cellHeight
                activeFocusOnTab: true
                Accessible.role: Accessible.Button
                Accessible.name: title + (modelData.detail ? ", " + modelData.detail : "")
                Component.onCompleted: home.registerTile(option)
                Component.onDestruction: home.unregisterTile(option)
                onActiveFocusChanged: if (activeFocus) home.tileFocused(option)
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) { home.activateItem(option.modelData); event.accepted = true }
                }
                Rectangle {
                  anchors.fill: parent
                  anchors.margins: Style.space(1)
                  anchors.rightMargin: Style.space(6)
                  radius: Style.space(6)
                  color: option.activeFocus ? Util.alpha(home.fg, 0.1) : optionHover.containsMouse ? Util.alpha(home.fg, 0.06) : "transparent"
                  border.width: option.activeFocus ? Style.spacing.hairline : 0
                  border.color: Util.alpha(Commons.Color.accent, 0.6)
                  Rectangle { visible: option.activeFocus; width: Style.space(2); height: parent.height - Style.space(8); anchors.verticalCenter: parent.verticalCenter; color: Commons.Color.accent }
                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    spacing: Style.space(8)
                    Rectangle {
                      visible: !!home.menu && home.menu.dmenuMultiple && !option.apply
                      Layout.preferredWidth: Style.space(13); Layout.preferredHeight: Style.space(13)
                      radius: Style.space(3)
                      color: option.checked ? Commons.Color.accent : "transparent"
                      border.width: Style.spacing.hairline
                      border.color: option.checked ? Commons.Color.accent : home.hairlineStrong
                      Label { textFormat: Text.PlainText; anchors.centerIn: parent; text: option.checked ? "✓" : ""; color: home.onAccent; font.pixelSize: home.tiny }
                    }
                    Label {
                      textFormat: Text.PlainText
                      visible: !home.menu.dmenuMultiple && !!option.modelData.icon
                      text: option.modelData.icon || ""
                      font.family: option.modelData.iconFont || Style.font.menuFamily
                      color: home.muted
                    }
                    Label {
                      textFormat: Text.PlainText
                      Layout.fillWidth: true
                      text: option.title
                      color: option.apply ? Commons.Color.accent : option.activeFocus ? home.fg : home.soft
                      font.pixelSize: Math.round(Style.font.caption * 1.05)
                    }
                    Label {
                      textFormat: Text.PlainText
                      visible: !!option.modelData.detail
                      Layout.maximumWidth: option.width * 0.45
                      text: option.modelData.detail || ""
                      color: home.dim
                      font.pixelSize: home.tiny
                    }
                  }
                }
                MouseArea {
                  id: optionHover
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { pickerGrid.currentIndex = option.index; option.forceActiveFocus(); home.activateItem(option.modelData) }
                }
              }
            }
            // Uninstall confirmation (Del on an app) stays in Home.
            Rectangle {
              id: uninstallConfirm
              visible: !!home.menu && home.menu.deleteConfirmOpen
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: Style.space(40)
              radius: Style.space(8)
              color: Util.alpha(home.bg, 0.96)
              border.width: Style.spacing.hairline
              border.color: home.hairlineStrong
              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(12)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(8)
                Label {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  text: Commons.I18n.t("common.uninstallConfirm").arg(home.menu && home.menu.deleteTarget ? home.menu.deleteTarget.label : "")
                  font.pixelSize: Style.font.bodySmall
                }
                SmallPill { text: Commons.I18n.t("common.cancel"); lit: home.confirmChoice === 1; onClicked: home.menu.cancelDelete() }
                SmallPill { text: Commons.I18n.t("common.uninstall"); lit: home.confirmChoice === 0; onClicked: home.menu.confirmDelete() }
              }
            }
          }
        }

        // WORKSPACES fills everything below the app grid.
        WorkspaceConsole {
          id: workspaces
          objectName: "workspaces"
          Layout.fillWidth: true
          Layout.fillHeight: true
          pane: home
          controller: home.controller
          dragLayer: overlay
        }
      }

      HardwareConsole {
        id: hardware
        Layout.fillHeight: true
        Layout.preferredWidth: Math.max(Style.space(360), board.usable * 0.34)
        Layout.maximumWidth: Layout.preferredWidth
        pane: home
        telemetry: services
        controller: home.controller
      }
    }

    // Footer
    RowLayout {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(16)
      Label {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        color: home.muted
        font.pixelSize: home.tiny
        text: workspaces.activeFocus || workspaces.renamingId ? workspaces.hint()
          : notifications.activeFocus ? "↑↓ select  ·  ←→ close/open group  ·  ↵ open app  ·  Del remove  ·  ⇧Del group  ·  Tab controls  ·  esc close"
          : hardware.processFocused ? "↑↓ / PgUp·PgDn processes  ·  ↵ btop  ·  / search  ·  esc close"
          : home.picker ? "↑↓←→ options  ·  ↵ " + (home.menu.dmenuMultiple ? "toggle" : "choose") + "  ·  ⌫ / esc back"
            + (home.gridScrollable ? "  ·  scroll / PgUp·PgDn" : "")
          : home.route !== "root" ? "↑↓←→ move  ·  ↵ open  ·  ⌫ back" + (home.gridScrollable ? "  ·  scroll / PgUp·PgDn" : "")
            + "  ·  Tab workspaces  ·  esc back"
          : "↑↓←→ commands  ·  ↵ open  ·  / search  ·  Tab workspaces  ·  Alt+1–0 preview  ·  esc close"
      }
      Label { textFormat: Text.PlainText; visible: home.width >= Style.space(780); text: "CONTROL PANE / LIVE SERVICES"; color: home.muted; font.pixelSize: home.tiny; font.letterSpacing: Style.space(0.6) }
    }
  }

  // Top layer for transient chrome that crosses cards (workspace drag proxy).
  Item { id: overlay; anchors.fill: parent; z: 100 }
}
