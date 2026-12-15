pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "WorkspaceModel.js" as WM

// One monitor lane of 04 / WORKSPACES: header (name, logical size, layout chip,
// "this screen" marker, scrolling strip rail), a chrome-free stage drawn to the
// monitor's real aspect with every window at its real geometry (a captured
// WorkspaceFrame per window; the app icon only when there is no frame), and a
// filmstrip: each workspace tab carries an aspect-fit preview above its slot /
// label. Compact lanes (focus mode, unselected) collapse to one slim chip
// strip: the monitor name and its tabs as one-line chips, still clickable and
// still drop targets (no previews, no frames).
Rectangle {
  id: lane
  property var deck: null
  property var info: ({})
  property var box: ({})
  readonly property var pane: deck ? deck.pane : null
  readonly property var monitor: info.monitor || ({})
  readonly property bool compact: !!box.compact
  readonly property bool selected: !!deck && deck.selectedLaneName === info.name
  readonly property real pad: Style.space(8)
  readonly property int tiny: pane ? pane.tiny : 8
  // The workspace this lane previews inside Home (deck.previewWorkspaceByMonitor),
  // which need not be the one live on the monitor: previewing never switches.
  readonly property int shownId: deck ? deck.laneWorkspace(info) : 0
  readonly property var shown: deck ? WM.workspaceById(deck.snapshot, shownId) : null
  readonly property var shownDraft: deck ? deck.draftOf(shownId) : null
  readonly property bool shownLive: shownId > 0 && shownId === info.activeWorkspace
  // Same rule as Enter / Space / double-click / Switch ↗ (WM.switchable).
  readonly property bool shownSwitchable: !!deck && deck.canSwitch(shownId)
  readonly property string shownMode: shown ? shown.mode : info.mode || "dwindle"
  readonly property var windows: deck ? WM.windowsOn(deck.snapshot, shownId) : []
  // Local preview pan (monitor px) for scrolling strips: wheel / [ ].
  readonly property real pan: deck ? deck.panFor(info.name) : 0
  readonly property var viewMonitor: ({name: monitor.name, x: (monitor.x || 0) + pan, y: monitor.y || 0,
    width: monitor.width || 1, height: monitor.height || 1, reserved: monitor.reserved || [0, 0, 0, 0]})
  readonly property var layout: WM.columns(windows, viewMonitor)
  readonly property var panRange: {
    var start = Infinity, end = -Infinity, mx = monitor.x || 0, mw = monitor.width || 1
    for (var i = 0; i < windows.length; i++) {
      var w = windows[i]
      if (w.floating || w.hidden) continue
      start = Math.min(start, w.x); end = Math.max(end, w.x + w.w)
    }
    if (start === Infinity) return {min: 0, max: 0}
    return {min: Math.min(0, start - mx), max: Math.max(0, end - (mx + mw))}
  }
  readonly property bool scrolls: shownMode === "scrolling" && (panRange.min < 0 || panRange.max > 0)
  readonly property var tabsModel: info.tabs || []
  readonly property var tabMetrics: WM.tabWidth(tabsModel.length, tabRow.width, info.nextSlot > 0)
  // A wheel notch moves one workspace along this lane's filmstrip; a touchpad
  // accumulates smaller deltas until they reach a notch's worth.
  property real wheelAccumulator: 0
  // Keep a tab (keyboard cursor, drag target) scrolled into the tab row.
  function revealTab(item) {
    if (!item || !tabFlick.interactive) return
    if (item.x < tabFlick.contentX) tabFlick.contentX = item.x
    else if (item.x + item.width > tabFlick.contentX + tabFlick.width) tabFlick.contentX = Math.min(tabFlick.contentWidth - tabFlick.width, item.x + item.width - tabFlick.width)
  }
  function scrollTabs(delta) {
    if (!deck || deck.dragging || deck.renamingId > 0) { wheelAccumulator = 0; return false }
    var wheel = Util.wheelSteps(wheelAccumulator, delta)
    wheelAccumulator = wheel.remainder
    if (wheel.steps === 0) return false
    var ids = tabsModel.map(function(tab) { return tab.id })
    var next = WM.stepSelection(ids, shownId, -wheel.steps)
    if (next === null || next === shownId) return false
    return deck.selectWorkspace(next)
  }

  function stageSize() { return compact ? [0, 0] : [Math.round(stage.width), Math.round(stage.height)] }
  function panBy(direction) {
    if (!deck || !scrolls) return false
    var step = Math.round((monitor.width || 1) / 3)
    deck.setPan(info.name, Math.max(panRange.min, Math.min(panRange.max, pan + direction * step)))
    return true
  }
  function ratio(w, h) {
    var r = w / Math.max(1, h)
    var known = [[64 / 27, "21:9"], [16 / 9, "16:9"], [16 / 10, "16:10"], [3 / 2, "3:2"], [4 / 3, "4:3"], [5 / 4, "5:4"], [32 / 9, "32:9"]]
    for (var i = 0; i < known.length; i++) if (Math.abs(r - known[i][0]) < 0.03) return known[i][1]
    return r.toFixed(2) + ":1"
  }

  color: pane ? pane.cardFill : "transparent"
  radius: Style.space(8)
  border.width: Style.spacing.hairline
  border.color: !pane ? "transparent" : selected && deck.inConsole ? Util.alpha(Commons.Color.accent, 0.5) : pane.hairline
  Component.onCompleted: if (deck) deck.registerLane(lane)
  Component.onDestruction: if (deck) deck.unregisterLane(lane)

  component Label: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: lane.pane ? lane.pane.fg : "white"
    font.family: Style.font.menuFamily
    font.pixelSize: lane.tiny
  }

  // Compact strip head: status dot + monitor name; click to focus this lane.
  Item {
    id: compactHead
    visible: lane.compact
    x: lane.pad
    width: visible ? compactRow.implicitWidth + Style.space(4) : 0
    height: lane.height
    Row {
      id: compactRow
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(6)
      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(6); height: width; radius: width / 2
        color: lane.info.focused ? lane.pane.good : lane.pane.dim
      }
      Label {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        text: (lane.info.name || "") + (lane.info.here ? " ·" : "")
        font.pixelSize: Style.font.caption; font.weight: Font.Bold; elide: Text.ElideNone
        color: lane.info.here ? Commons.Color.accent : lane.pane.fg
      }
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      Accessible.role: Accessible.Button
      Accessible.name: "Show monitor " + (lane.info.name || "")
      onClicked: lane.deck.selectLane(lane.info.name)
    }
  }

  // Header
  Item {
    id: header
    visible: !lane.compact
    x: lane.pad
    width: lane.width - lane.pad * 2
    height: WM.LANE.header
    RowLayout {
      anchors.fill: parent
      anchors.topMargin: Style.space(3)
      spacing: Style.space(7)
      Rectangle {
        implicitWidth: Style.space(6); implicitHeight: implicitWidth; radius: implicitWidth / 2
        color: lane.info.focused ? lane.pane.good : lane.pane.dim
        border.width: Style.space(2.5)
        border.color: Util.alpha(lane.info.focused ? lane.pane.good : lane.pane.dim, 0.18)
      }
      Label { textFormat: Text.PlainText; text: lane.info.name || ""; font.pixelSize: Style.font.caption; font.weight: Font.Bold; elide: Text.ElideNone }
      // Monitor metadata drops whole trailing parts (position, refresh, ratio,
      // then size) when the row is tight, e.g. beside VIEWING · SWITCH ↗;
      // it never elides to "· …". Its own implicit width is zero, so the
      // chosen text never feeds back into the row layout.
      Item {
        id: metaBox
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitWidth: 0
        implicitHeight: laneMeta.implicitHeight
        clip: true
        readonly property var parts: [lane.monitor.width + "×" + lane.monitor.height, lane.ratio(lane.monitor.width, lane.monitor.height),
          lane.monitor.refresh ? Math.round(lane.monitor.refresh) + "Hz" : "", "@" + lane.monitor.x + "," + lane.monitor.y].filter(function(part) { return !!part })
        readonly property string fitted: {
          for (var n = parts.length; n > 0; n--) {
            var text = parts.slice(0, n).join("  ·  ")
            if (metaMetrics.advanceWidth(text) <= width) return text
          }
          return ""
        }
        FontMetrics { id: metaMetrics; font: laneMeta.font }
        Label {
          id: laneMeta
          textFormat: Text.PlainText
          objectName: "laneMeta"
          width: parent.width
          anchors.verticalCenter: parent.verticalCenter
          text: metaBox.fitted
          elide: Text.ElideNone
          color: lane.pane.dim
        }
      }
      // Live vs viewing: "● LIVE" when the stage shows what the monitor shows;
      // otherwise "VIEWING" plus the explicit Switch ↗ (switches the monitor
      // in Hyprland and closes Home).
      Rectangle {
        id: liveChip
        objectName: "liveChip"
        visible: lane.shownId > 0
        implicitWidth: liveRow.implicitWidth + Style.space(10)
        implicitHeight: liveRow.implicitHeight + Style.space(4)
        radius: Style.space(4)
        color: lane.shownLive ? lane.pane.accentSoft : switchArea.containsMouse ? lane.pane.cardHover : lane.pane.trackFill
        border.width: Style.spacing.hairline
        border.color: lane.shownLive ? Util.alpha(Commons.Color.accent, 0.4) : lane.deck.sand
        Accessible.role: lane.shownLive || !lane.shownSwitchable ? Accessible.StaticText : Accessible.Button
        Accessible.name: lane.shownLive ? "Live on " + lane.info.name : lane.shownSwitchable ? "Viewing in Home. Switch " + lane.info.name + " to this workspace" : "Viewing in Home"
        Row {
          id: liveRow
          anchors.centerIn: parent
          spacing: Style.space(4)
          Rectangle { visible: lane.shownLive; width: Style.space(5); height: width; radius: width / 2; color: Commons.Color.accent; anchors.verticalCenter: parent.verticalCenter }
          Label {
            textFormat: Text.PlainText
            objectName: "liveText"
            text: lane.shownLive ? "LIVE" : lane.shownSwitchable ? "VIEWING  ·  SWITCH ↗" : "VIEWING"
            color: lane.shownLive ? Commons.Color.accent : lane.deck.sand
            font.weight: Font.Bold; font.letterSpacing: Style.space(0.6); font.pixelSize: Math.max(7, lane.tiny - 1)
            elide: Text.ElideNone
          }
        }
        MouseArea {
          id: switchArea
          objectName: "switchArea"
          anchors.fill: parent
          enabled: !lane.shownLive && lane.shownSwitchable
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: lane.deck.switchTo(lane.info.name, lane.shownId, true)
        }
      }
      Rectangle {
        visible: !!lane.info.here
        implicitWidth: hereText.implicitWidth + Style.space(8)
        implicitHeight: hereText.implicitHeight + Style.space(2)
        radius: Style.space(3)
        color: lane.pane.accentSoft
        Label { id: hereText; textFormat: Text.PlainText; anchors.centerIn: parent; text: "THIS SCREEN"; color: Commons.Color.accent; font.weight: Font.Bold; font.letterSpacing: Style.space(0.6); font.pixelSize: Math.max(7, lane.tiny - 1) }
      }
      // Strip rail: the whole scrolling strip as column widths, the visible
      // viewport boxed in sand. Segments focus their column.
      Item {
        id: rail
        visible: lane.scrolls && !lane.compact && lane.width >= Style.space(300)
        implicitWidth: Style.space(92)
        implicitHeight: Style.space(8)
        Rectangle {
          anchors.fill: parent
          radius: Style.space(2)
          color: lane.pane.stageFill
          border.width: Style.spacing.hairline
          border.color: lane.pane.hairline
        }
        Repeater {
          model: lane.layout.strip.segments
          Rectangle {
            id: segment
            required property var modelData
            required property int index
            x: Style.space(1) + modelData.start * (rail.width - Style.space(2))
            y: Style.space(1)
            width: Math.max(Style.space(2), (modelData.end - modelData.start) * (rail.width - Style.space(2)) - Style.space(1))
            height: rail.height - Style.space(2)
            radius: Style.space(1)
            color: modelData.visibility === "full" ? Util.alpha(Commons.Color.accent, 0.65) : lane.pane.trackFill
            MouseArea {
              anchors.fill: parent
              anchors.topMargin: -Style.space(4); anchors.bottomMargin: -Style.space(4)
              cursorShape: Qt.PointingHandCursor
              Accessible.role: Accessible.Button
              Accessible.name: "Select column " + segment.modelData.index
              onClicked: lane.deck.focusColumn(lane.layout.columns[segment.index])
            }
          }
        }
        Rectangle {
          x: Style.space(1) + Math.max(0, lane.layout.strip.viewport.start) * (rail.width - Style.space(2))
          y: -Style.space(3)
          width: Math.max(Style.space(4), (Math.min(1, lane.layout.strip.viewport.end) - Math.max(0, lane.layout.strip.viewport.start)) * (rail.width - Style.space(2)))
          height: rail.height + Style.space(6)
          radius: Style.space(2)
          color: "transparent"
          border.width: Style.spacing.hairline
          border.color: lane.deck.sand
          Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
        }
      }
      Rectangle {
        id: layoutChip
        implicitWidth: chipText.implicitWidth + Style.space(12)
        implicitHeight: chipText.implicitHeight + Style.space(4)
        radius: Style.space(4)
        color: chipArea.containsMouse ? lane.pane.cardHover : lane.pane.trackFill
        border.width: Style.spacing.hairline
        border.color: lane.shownMode === "scrolling" ? Util.alpha(lane.deck.sand, 0.45) : lane.pane.hairline
        Accessible.role: Accessible.Button
        Accessible.name: "Layout " + WM.modeName(lane.shownMode) + ". Click to cycle"
        Label {
          id: chipText
          textFormat: Text.PlainText
          anchors.centerIn: parent
          text: WM.modeGlyph(lane.shownMode) + " " + WM.modeName(lane.shownMode).toUpperCase()
          color: lane.shownMode === "scrolling" ? lane.deck.sand : lane.pane.muted
          font.weight: Font.Bold
          font.letterSpacing: Style.space(0.8)
          font.pixelSize: Math.max(7, lane.tiny - 0.5)
        }
        MouseArea {
          id: chipArea
          anchors.fill: parent
          hoverEnabled: true
          enabled: lane.shownId >= 1
          cursorShape: Qt.PointingHandCursor
          onClicked: function(mouse) { lane.deck.cycleLayout(lane.shownId, mouse.modifiers & Qt.ShiftModifier) }
        }
      }
    }
  }

  // Stage
  Item {
    id: stageArea
    visible: !lane.compact
    x: lane.pad
    y: header.height + Style.space(2)
    width: lane.width - lane.pad * 2
    height: Math.max(0, lane.height - header.height - lane.box.tabs.height - Style.space(2))
    readonly property var fit: WM.fit(width, height, lane.monitor.width || 16, lane.monitor.height || 9)
    Rectangle {
      id: stage
      readonly property var dropInfo: ({type: "stage", monitor: lane.info.name, id: lane.shownId})
      readonly property bool hot: !!lane.deck && lane.deck.dropHover === stage
      x: stageArea.fit.x; y: stageArea.fit.y
      width: stageArea.fit.width; height: stageArea.fit.height
      radius: Style.space(6)
      color: lane.pane.stageFill
      border.width: hot ? Style.space(1.5) : Style.spacing.hairline
      border.color: hot ? lane.deck.sand : lane.pane.hairline
      clip: true
      Component.onCompleted: lane.deck.registerTarget(stage)
      Component.onDestruction: lane.deck.unregisterTarget(stage)
      readonly property real sx: width / Math.max(1, lane.monitor.width || 1)
      readonly property real sy: height / Math.max(1, lane.monitor.height || 1)
      // Stage px -> global logical px (the same mapping tiles are drawn with).
      function toGlobal(px, py) { return {x: lane.viewMonitor.x + px / Math.max(0.0001, sx), y: lane.viewMonitor.y + py / Math.max(0.0001, sy)} }
      WorkspaceBackground { visible: lane.windows.length > 0 }
      // Bar reservation band.
      Rectangle {
        width: parent.width
        height: Math.max(Style.space(9), (lane.monitor.reserved ? lane.monitor.reserved[1] : 0) * stage.sy)
        color: Util.alpha(lane.pane.fg, 0.04)
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: Style.spacing.hairline; color: lane.pane.gridLine }
        Label {
          textFormat: Text.PlainText
          x: Style.space(6); anchors.verticalCenter: parent.verticalCenter
          width: parent.width - Style.space(12)
          // Only where the bar band is tall enough to hold it without
          // running into the windows below.
          visible: parent.height >= Style.space(11) && stage.width >= Style.space(160)
          readonly property var ws: lane.shown || lane.shownDraft
          text: ws ? "WS " + lane.deck.numberOf(lane.shownId) + (lane.deck.labelFor(lane.shownId) ? " · " + lane.deck.labelFor(lane.shownId).toUpperCase() : "")
            + (lane.shownLive ? "  ·  LIVE" : lane.shownDraft ? "  ·  NEW · VIEWING" : "  ·  VIEWING") : "WS —"
          color: lane.pane.dim
          font.pixelSize: Math.max(7, lane.tiny - 1)
          font.weight: Font.Bold
          font.letterSpacing: Style.space(0.8)
        }
      }
      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        onClicked: lane.deck.selectWorkspace(lane.shownId, true)
        onWheel: function(wheel) {
          var delta = wheel.angleDelta.x !== 0 ? -wheel.angleDelta.x : wheel.angleDelta.y
          wheel.accepted = lane.panBy(delta > 0 ? 1 : -1)
        }
      }
      Repeater {
        model: lane.deck ? lane.deck.stageTiles(lane.windows, lane.viewMonitor, {width: stage.width, height: stage.height}) : []
        delegate: Rectangle {
          id: tile
          required property var modelData
          readonly property var win: modelData.window
          readonly property var rect: modelData.rect
          readonly property bool focusedWin: lane.deck.snapshot.focus && lane.deck.snapshot.focus.window === win.address
          readonly property bool chosen: lane.deck.selectedWindow === win.address
          readonly property var app: lane.deck.appInfo(win["class"])
          // Drop target: a tiled window of this workspace swaps with this one.
          readonly property var dropInfo: ({type: "window", address: win.address, workspace: win.workspace, monitor: lane.info.name, floating: !!win.floating})
          readonly property bool hot: lane.deck.dropHover === tile
          Component.onCompleted: lane.deck.registerTarget(tile)
          Component.onDestruction: lane.deck.unregisterTarget(tile)
          x: rect.x; y: rect.y
          width: Math.max(Style.space(6), rect.width); height: Math.max(Style.space(6), rect.height)
          z: modelData.order
          radius: Style.space(4)
          color: lane.deck.tileFill
          // Keep the focus accent visible inside the double selection ring.
          border.width: hot ? Style.space(2) : chosen ? Style.spacing.hairline : focusedWin ? Style.space(1.5) : Style.spacing.hairline
          border.color: hot ? lane.deck.sand : focusedWin ? Commons.Color.accent : chosen ? lane.deck.sand : win.floating ? Util.alpha(lane.deck.sand, 0.6) : lane.pane.hairlineStrong
          opacity: lane.deck.dragging && lane.deck.drag.address === win.address ? 0.35 : 1
          clip: true
          Accessible.role: Accessible.Button
          Accessible.name: tile.app.name + ", " + win.title + (focusedWin ? ", focused" : "") + (chosen ? ", selected" : "")
          WindowPreview {
            anchors.fill: parent
            anchors.margins: tile.border.width
            dataItem: tile.modelData
            drawn: !lane.compact
          }
          Rectangle {
            objectName: "swapWash"
            visible: tile.hot
            z: 4
            anchors.fill: parent
            color: Util.alpha(lane.deck.sand, 0.18)
            Label { textFormat: Text.PlainText; anchors.centerIn: parent; visible: parent.height >= Style.space(30); text: "⇄ SWAP"; color: lane.deck.sand; font.weight: Font.Bold; font.letterSpacing: Style.space(0.8) }
          }
          Rectangle {
            id: selectRing
            objectName: "selectRing"
            visible: tile.chosen
            z: 4
            anchors.fill: parent
            anchors.margins: Style.space(2.5)
            radius: Math.max(0, tile.radius - Style.space(2))
            color: "transparent"
            border.width: Style.spacing.hairline
            border.color: lane.deck.sand
          }
          // Hover or selection names the window (app, flags, float); never
          // a permanent title bar over the capture.
          Rectangle {
            id: pill
            objectName: "tilePill"
            readonly property bool wanted: (tileArea.containsMouse || tile.chosen) && tile.width >= Style.space(46) && tile.height >= Style.space(26)
            z: 5
            visible: opacity > 0
            opacity: wanted ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 140 } }
            x: Style.space(5); y: tile.height - height - Style.space(5)
            width: Math.max(0, Math.min(tile.width - Style.space(10), pillRow.implicitWidth + Style.space(12)))
            height: pillRow.implicitHeight + Style.space(5)
            radius: height / 2
            color: Util.alpha(lane.pane.bg, 0.84)
            border.width: Style.spacing.hairline
            border.color: tile.focusedWin ? Util.alpha(Commons.Color.accent, 0.6) : lane.pane.hairline
            RowLayout {
              id: pillRow
              anchors.fill: parent
              anchors.leftMargin: Style.space(5); anchors.rightMargin: Style.space(6)
              spacing: Style.space(4)
              Rectangle { visible: tile.focusedWin; Layout.preferredWidth: Style.space(5); Layout.preferredHeight: Style.space(5); radius: width / 2; color: Commons.Color.accent }
              Label { textFormat: Text.PlainText; Layout.fillWidth: true; text: tile.app.name; font.weight: Font.Bold; color: tile.focusedWin ? Commons.Color.accent : lane.pane.fg }
              Label {
                textFormat: Text.PlainText
                text: (tile.win.floating ? "FLOAT " : "") + tile.modelData.flags
                visible: text.length > 0 && tile.width >= Style.space(80)
                color: lane.deck.sand
                font.pixelSize: Math.max(7, lane.tiny - 1)
                font.weight: Font.Bold
                font.letterSpacing: Style.space(0.6)
                elide: Text.ElideNone
              }
            }
          }
          MouseArea {
            id: tileArea
            objectName: "tileArea"
            anchors.fill: parent
            hoverEnabled: true
            preventStealing: true
            cursorShape: lane.deck.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
            onPressed: function(mouse) { lane.deck.pointerPressed(tileArea, mouse.x, mouse.y) }
            onPositionChanged: function(mouse) {
              lane.deck.pointerMoved(tileArea, mouse.x, mouse.y, function() {
                return {kind: "window", address: tile.win.address, label: tile.app.name, app: tile.app,
                  grab: {x: lane.deck.gestureOrigin.x, y: lane.deck.gestureOrigin.y}}
              })
            }
            onReleased: function(mouse) { lane.deck.pointerReleased(tileArea, mouse.x, mouse.y) }
            onCanceled: lane.deck.pointerCanceled(tileArea)
            // Click selects inside Home only; double-click jumps (focuses in Hyprland, closes Home).
            onClicked: if (lane.deck.clickAllowed()) lane.deck.selectWindow(tile.win.address, tile.win.workspace)
            onDoubleClicked: if (lane.deck.clickAllowed()) lane.deck.focusWindow(tile.win.address, true)
          }
        }
      }
      // Scrolling: fade masks + hidden-column badges at the clipped edges.
      Rectangle {
        visible: lane.layout.left > 0 || lane.deck.clippedSide(lane.windows, lane.viewMonitor, "left")
        z: 6
        width: Style.space(28); height: parent.height
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0.0; color: lane.pane.stageFill }
          GradientStop { position: 1.0; color: Util.alpha(lane.pane.stageFill, 0) }
        }
      }
      Rectangle {
        visible: lane.layout.right > 0 || lane.deck.clippedSide(lane.windows, lane.viewMonitor, "right")
        z: 6
        x: parent.width - width
        width: Style.space(28); height: parent.height
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0.0; color: Util.alpha(lane.pane.stageFill, 0) }
          GradientStop { position: 1.0; color: lane.pane.stageFill }
        }
      }
      EdgeBadge { z: 7; visible: lane.layout.left > 0; x: Style.space(4); text: "◂ " + lane.layout.left }
      EdgeBadge { z: 7; visible: lane.layout.right > 0; x: parent.width - width - Style.space(4); text: lane.layout.right + " ▸" }
      Column {
        z: 5
        anchors.centerIn: parent
        visible: lane.windows.length === 0
        spacing: Style.space(3)
        Label { textFormat: Text.PlainText; anchors.horizontalCenter: parent.horizontalCenter; text: lane.shownId >= 1 ? "Empty workspace" : "No workspace"; color: lane.pane.muted; font.pixelSize: Style.font.caption }
        Label {
          textFormat: Text.PlainText
          objectName: "emptyHint"
          anchors.horizontalCenter: parent.horizontalCenter
          // Wraps inside a narrow stage instead of running past its edges.
          width: Math.min(implicitWidth, stage.width - Style.space(16))
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          visible: stage.height >= Style.space(80)
          text: lane.shownId >= 1 ? "drag a window here or press Shift+" + ((lane.shownId - 1) % 10 + 1) % 10 : "drop a window here"
          color: lane.pane.dim
        }
      }
      // A special workspace open on this monitor covers it: veil + Hide.
      Rectangle {
        z: 8
        anchors.fill: parent
        visible: !!lane.info.special
        color: Util.alpha("#000000", lane.pane.lightTheme ? 0.32 : 0.52)
        MouseArea { anchors.fill: parent }
        Label {
          textFormat: Text.PlainText
          x: Style.space(8); y: parent.height - height - Style.space(7)
          text: "SPECIAL:" + String(lane.info.special).toUpperCase() + " OPEN"
          color: lane.deck.sand
          font.weight: Font.Bold
          font.letterSpacing: Style.space(0.8)
        }
        Button {
          x: parent.width - width - Style.space(7); y: parent.height - height - Style.space(5)
          implicitHeight: Style.space(20)
          implicitWidth: hideText.implicitWidth + Style.space(16)
          padding: 0
          Accessible.name: "Hide special workspace " + lane.info.special
          onClicked: lane.deck.act("hideSpecial", {name: lane.info.special, monitor: lane.info.name}, false)
          background: Rectangle { radius: Style.space(5); color: lane.pane.trackFill; border.width: Style.spacing.hairline; border.color: lane.deck.sand }
          contentItem: Label { id: hideText; textFormat: Text.PlainText; text: "Hide"; color: lane.pane.fg; font.weight: Font.DemiBold; horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter }
        }
      }
    }
  }

  // Filmstrip: one tab per workspace, an aspect-fit preview above its slot /
  // label. Never truncates; scrolls sideways only when the tabs cannot fit at
  // their minimum width.
  Item {
    id: tabRow
    x: lane.compact ? compactHead.x + compactHead.width + Style.space(6) : lane.pad
    y: lane.compact ? Style.space(3) : lane.height - height - Style.space(4)
    width: lane.width - x - lane.pad
    height: lane.compact ? lane.height - Style.space(6) : lane.box.tabs.height - Style.space(8)
    readonly property var dropInfo: ({type: "lane", monitor: lane.info.name, id: 0})
    Component.onCompleted: lane.deck.registerTarget(tabRow)
    Component.onDestruction: lane.deck.unregisterTarget(tabRow)
    Flickable {
      id: tabFlick
      anchors.fill: parent
      contentWidth: tabContent.width
      contentHeight: height
      flickableDirection: Flickable.HorizontalFlick
      interactive: contentWidth > width + 1
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      WheelHandler {
        id: tabWheel
        objectName: "tabWheel"
        orientation: Qt.Horizontal | Qt.Vertical
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        target: null
        onWheel: function(event) {
          if (!lane.deck || lane.deck.dragging || lane.deck.renamingId > 0) {
            lane.wheelAccumulator = 0
            event.accepted = false
            return
          }
          var delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y) ? event.angleDelta.x : event.angleDelta.y
          if (delta === 0) { event.accepted = false; return }
          lane.scrollTabs(delta)
          event.accepted = true
        }
      }
      Row {
        id: tabContent
        spacing: lane.compact ? Style.space(4) : WM.TAB.gap
        height: tabFlick.height
        Repeater {
          model: lane.tabsModel
          delegate: Rectangle {
            id: tab
            required property var modelData
            required property int index
            readonly property var dropInfo: ({type: "tab", monitor: lane.info.name, id: modelData.id, draft: !!modelData.draft})
            readonly property bool cursor: !!lane.deck && lane.deck.selectedWorkspace === modelData.id && (lane.deck.inConsole || !lane.deck.following)
            // Viewing in Home (sand) vs live on the monitor (accent underline + dot).
            readonly property bool viewing: modelData.id === lane.shownId && !modelData.active
            readonly property bool hot: !!lane.deck && lane.deck.dropHover === tab
            readonly property bool renaming: !!lane.deck && lane.deck.renamingId === modelData.id
            readonly property bool truncated: tabLabel.truncated || tabMeta.truncated
            // A draft's × gets its own column on the right (compact and
            // regular), so it never sits on top of "new · empty".
            readonly property real dismissRoom: modelData.draft ? Style.space(16 + 3) : 0
            // The caption stays on one line so the thumbnail gets the rest of the tab.
            readonly property real content: Style.space(23) + dismissRoom + tabNumber.implicitWidth + tabMeta.implicitWidth
              + (tabLabel.text ? Style.space(5) + tabLabel.implicitWidth : 0) + (modelData.active && !lane.compact ? Style.space(10) : 0)
            readonly property var size: WM.tabSize(lane.tabMetrics.width, content)
            readonly property bool inView: !lane.compact && x + width > tabFlick.contentX && x < tabFlick.contentX + tabFlick.width
            width: lane.compact ? Math.max(Style.space(40), Math.min(WM.TAB.fit, Math.ceil(content))) : size.width
            height: tabFlick.height
            radius: Style.space(lane.compact ? 5 : 7)
            onCursorChanged: if (cursor) Qt.callLater(lane.revealTab, tab)
            color: modelData.active ? lane.pane.accentSoft : tabArea.containsMouse ? lane.pane.cardHover : modelData.draft ? "transparent" : lane.deck.wellFill
            border.width: hot || cursor || viewing ? Style.space(1.5) : Style.spacing.hairline
            border.color: hot || cursor || viewing ? lane.deck.sand : modelData.active ? Util.alpha(Commons.Color.accent, 0.48)
              : modelData.draft ? lane.pane.hairlineStrong : lane.pane.hairline
            opacity: lane.deck.dragging && lane.deck.drag.kind === "workspace" && lane.deck.drag.id === modelData.id ? 0.35 : 1
            Accessible.role: Accessible.PageTab
            Accessible.name: "Workspace " + modelData.number + (modelData.label ? " " + modelData.label : "")
              + (modelData.draft ? ", new and empty" : ", " + WM.modeName(modelData.mode) + ", " + modelData.count + " windows")
              + (modelData.active ? ", live" : viewing ? ", viewing" : "")
            Component.onCompleted: lane.deck.registerTarget(tab)
            Component.onDestruction: lane.deck.unregisterTarget(tab)
            Rectangle {
              objectName: "liveUnderline"
              visible: tab.modelData.active
              x: Style.space(10); y: parent.height - height
              width: parent.width - Style.space(20); height: Style.space(1.5)
              radius: height / 2
              color: Commons.Color.accent
            }
            ColumnLayout {
              anchors.fill: parent
              anchors.leftMargin: Style.space(6); anchors.rightMargin: Style.space(7)
              anchors.topMargin: lane.compact ? 0 : Style.space(4); anchors.bottomMargin: lane.compact ? 0 : Style.space(3)
              spacing: Style.space(3)
              // Aspect-fit preview of the workspace, built from the real
              // window rectangles; a window shows its captured frame, or its
              // app icon when it has none. Drafts are an empty outline.
              Item {
                id: thumbSlot
                objectName: "tabThumb"
                visible: !lane.compact
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 0
                readonly property var box: WM.fit(width, height, lane.monitor.width || 16, lane.monitor.height || 9)
                Rectangle {
                  id: thumb
                  visible: thumbSlot.box.width > 0
                  x: thumbSlot.box.x; y: thumbSlot.box.y
                  width: thumbSlot.box.width; height: thumbSlot.box.height
                  radius: Style.space(4)
                  color: tab.modelData.draft ? "transparent" : lane.pane.stageFill
                  clip: true
                  readonly property var tiles: visible && !tab.modelData.draft && lane.deck
                    ? lane.deck.stageTiles(WM.windowsOn(lane.deck.snapshot, tab.modelData.id), lane.monitor, {width: width - 2, height: height - 2}) : []
                  WorkspaceBackground { visible: tab.inView && tab.modelData.count > 0 }
                  Repeater {
                    model: thumb.tiles
                    delegate: Rectangle {
                      id: mini
                      required property var modelData
                      readonly property var win: modelData.window
                      readonly property bool focusedWin: !!lane.deck.snapshot.focus && lane.deck.snapshot.focus.window === win.address
                      x: 1 + modelData.rect.x; y: 1 + modelData.rect.y
                      width: Math.max(2, modelData.rect.width); height: Math.max(2, modelData.rect.height)
                      z: modelData.order
                      radius: Style.space(1.5)
                      color: lane.deck.tileFill
                      clip: true
                      WindowPreview {
                        anchors.fill: parent
                        dataItem: mini.modelData
                        drawn: tab.inView
                        miniature: true
                      }
                      Rectangle {
                        z: 2
                        anchors.fill: parent
                        radius: mini.radius
                        color: "transparent"
                        border.width: mini.focusedWin ? Style.space(1.2) : Style.spacing.hairline
                        border.color: mini.focusedWin ? Commons.Color.accent : mini.win.floating ? Util.alpha(lane.deck.sand, 0.7) : Util.alpha(lane.pane.fg, 0.16)
                      }
                    }
                  }
                  Label {
                    objectName: "tabThumbEmpty"
                    textFormat: Text.PlainText
                    anchors.centerIn: parent
                    visible: !tab.modelData.draft && !tab.modelData.count && parent.height >= Style.space(18) && implicitWidth <= parent.width
                    text: "empty"
                    color: lane.pane.dim
                    font.pixelSize: Math.max(7, lane.tiny - 1.5)
                    elide: Text.ElideNone
                  }
                  // Outline over the frames: live = accent, otherwise a hairline
                  // (a draft's is stronger, it has no content).
                  Rectangle {
                    objectName: "tabThumbEdge"
                    z: 12
                    anchors.fill: parent
                    radius: thumb.radius
                    color: "transparent"
                    border.width: tab.modelData.active ? Style.space(1.5) : Style.spacing.hairline
                    border.color: tab.modelData.active ? Util.alpha(Commons.Color.accent, 0.75) : tab.modelData.draft ? lane.pane.hairlineStrong : lane.pane.hairline
                  }
                }
              }
              RowLayout {
                id: caption
                Layout.fillWidth: true
                Layout.rightMargin: tab.dismissRoom
                spacing: Style.space(5)
                Label {
                  id: tabNumber
                  textFormat: Text.PlainText
                  text: tab.modelData.number || "·"
                  font.pixelSize: lane.compact ? Style.font.caption : Style.font.body
                  font.weight: Font.Bold
                  elide: Text.ElideNone
                  color: tab.modelData.focused || tab.modelData.active ? Commons.Color.accent : lane.pane.soft
                }
                Label {
                  id: tabLabel
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  visible: !tab.renaming
                  text: tab.modelData.label || (tab.modelData.guest ? "guest" : "")
                  color: tab.modelData.label ? lane.pane.fg : lane.pane.dim
                  font.pixelSize: Style.font.caption
                  font.weight: Font.DemiBold
                }
                Label {
                  id: tabMeta
                  textFormat: Text.PlainText
                  objectName: lane.compact ? "tabMetaInline" : "tabMeta"
                  text: tab.modelData.meta + (tab.modelData.hasFullscreen ? " FULL" : "")
                  color: lane.pane.muted
                  font.pixelSize: Math.max(7, lane.tiny - 0.5)
                  elide: Text.ElideNone
                }
                Rectangle {
                  objectName: "liveDot"
                  visible: tab.modelData.active && !lane.compact
                  implicitWidth: Style.space(5); implicitHeight: implicitWidth; radius: width / 2
                  color: Commons.Color.accent
                }
              }
            }
            MouseArea {
              id: tabArea
              objectName: "tabArea"
              anchors.fill: parent
              hoverEnabled: true
              preventStealing: true
              enabled: !tab.renaming
              cursorShape: Qt.PointingHandCursor
              onPressed: function(mouse) { lane.deck.pointerPressed(tabArea, mouse.x, mouse.y) }
              onPositionChanged: function(mouse) {
                if (tab.modelData.id < 1 || tab.modelData.draft) return
                lane.deck.pointerMoved(tabArea, mouse.x, mouse.y, function() {
                  return {kind: "workspace", id: tab.modelData.id, monitor: lane.info.name, label: "Workspace " + tab.modelData.number + (tab.modelData.label ? " " + tab.modelData.label : "")}
                })
              }
              onReleased: function(mouse) { lane.deck.pointerReleased(tabArea, mouse.x, mouse.y) }
              onCanceled: lane.deck.pointerCanceled(tabArea)
              // Click previews inside Home only; double-click is the live switch
              // (the monitor shows it in Hyprland, Home closes). Rename: R / F2.
              onClicked: if (lane.deck.clickAllowed()) lane.deck.selectWorkspace(tab.modelData.id)
              onDoubleClicked: if (lane.deck.canSwitch(tab.modelData.id) && lane.deck.clickAllowed()) lane.deck.switchTo(lane.info.name, tab.modelData.id, true)
            }
            // Draft tabs: × drops the reservation (nothing exists in Hyprland yet).
            Rectangle {
              id: dismiss
              objectName: "draftDismiss"
              visible: !!tab.modelData.draft && !tab.renaming
              z: 2
              width: Style.space(16); height: width; radius: width / 2
              x: parent.width - width - Style.space(3); y: lane.compact ? (parent.height - height) / 2 : parent.height - Style.space(3) - (caption.height + height) / 2
              color: dismissArea.containsMouse ? lane.pane.cardHover : "transparent"
              Accessible.role: Accessible.Button
              Accessible.name: "Discard new workspace " + tab.modelData.number
              Label { textFormat: Text.PlainText; anchors.centerIn: parent; text: "×"; color: dismissArea.containsMouse ? lane.pane.fg : lane.pane.dim; font.pixelSize: Style.font.caption; elide: Text.ElideNone }
              MouseArea { id: dismissArea; objectName: "draftDismissArea"; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: lane.deck.dismissDraft(tab.modelData.id) }
            }
            TextField {
              id: renameField
              visible: tab.renaming
              anchors.fill: parent
              anchors.margins: Style.space(3)
              text: tab.modelData.label
              maximumLength: 16
              color: lane.pane.fg
              selectByMouse: true
              placeholderText: "Label"
              placeholderTextColor: lane.pane.dim
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.caption
              leftPadding: Style.space(6)
              rightPadding: Style.space(6)
              verticalAlignment: TextInput.AlignVCenter
              background: Rectangle { radius: Style.space(5); color: lane.pane.bg; border.width: Style.spacing.hairline; border.color: lane.deck.sand }
              onVisibleChanged: if (visible) { text = tab.modelData.label; selectAll(); forceActiveFocus() }
              onActiveFocusChanged: if (!activeFocus && tab.renaming) lane.deck.commitRename(tab.modelData.id, text)
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) { lane.deck.commitRename(tab.modelData.id, text); event.accepted = true }
                else if (event.key === Qt.Key_Escape) {
                  if (lane.deck.dragging) lane.deck.abortDrag()
                  else lane.deck.cancelRename()
                  event.accepted = true
                }
              }
            }
          }
        }
        Rectangle {
          id: plus
          visible: lane.info.nextSlot > 0
          width: lane.compact ? Style.space(24) : WM.TAB.plus
          height: tabFlick.height
          radius: Style.space(7)
          color: plusArea.containsMouse ? lane.pane.cardHover : "transparent"
          border.width: Style.spacing.hairline
          border.color: plusArea.containsMouse ? Commons.Color.accent : lane.pane.hairlineStrong
          Accessible.role: Accessible.Button
          Accessible.name: "New empty workspace " + lane.info.nextSlot + " on " + lane.info.name + " (Home only until a window moves in)"
          Label { textFormat: Text.PlainText; anchors.centerIn: parent; text: "+"; font.pixelSize: lane.compact ? Style.font.body : Style.font.subtitle; color: plusArea.containsMouse ? Commons.Color.accent : lane.pane.muted }
          MouseArea {
            id: plusArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: lane.deck.newWorkspace(lane.info.name)
          }
        }
      }
    }
  }

  component WorkspaceBackground: Image {
    anchors.fill: parent
    anchors.margins: 1
    source: visible && lane.pane.active ? lane.pane.workspaceWallpaper : ""
    sourceSize: Qt.size(512, 512)
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    opacity: 0.38
  }

  component WindowPreview: Item {
    id: preview
    required property var dataItem
    required property bool drawn
    property bool miniature: false
    readonly property var crop: dataItem.rect.frame
    clip: true
    WorkspaceFrame {
      id: frame
      x: preview.crop ? preview.crop.x : 0
      y: preview.crop ? preview.crop.y : 0
      width: preview.crop ? preview.crop.width : preview.width
      height: preview.crop ? preview.crop.height : preview.height
      address: lane.deck.frameAddress(preview.dataItem.window, preview.drawn)
    }
    AppIcon {
      objectName: "frameFallback"
      anchors.centerIn: parent
      visible: !frame.hasContent && size >= Style.space(7)
      app: visible ? lane.deck.appInfo(preview.dataItem.window["class"]) : null
      size: Math.floor(Math.min(Style.space(preview.miniature ? 16 : 30), Math.min(preview.width, preview.height) * 0.6))
    }
  }

  component EdgeBadge: Rectangle {
    property alias text: badgeText.text
    y: parent.height - height - Style.space(4)
    width: badgeText.implicitWidth + Style.space(8)
    height: badgeText.implicitHeight + Style.space(2)
    radius: Style.space(4)
    color: lane.pane.stageFill
    border.width: Style.spacing.hairline
    border.color: Util.alpha(lane.deck.sand, 0.5)
    Label { id: badgeText; textFormat: Text.PlainText; anchors.centerIn: parent; color: lane.deck.sand; font.weight: Font.Bold }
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
      color: lane.pane ? lane.pane.accentSoft : "transparent"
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
}
