pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import "HomeModel.js" as Model

// Precision oscilloscope telemetry console: compute deck, memory band, twin
// I/O strip and a scrollable top-process list fed by activity.py.
Rectangle {
  id: hw
  property var pane: null
  property var telemetry: null
  // Persisted preferences live on the controller (Launcher.qml layout.json);
  // without one the console keeps session-local choices.
  property var controller: null
  property string localTempUnit: "C"
  readonly property string tempUnit: controller && controller.tempUnit !== undefined ? Model.tempUnit(controller.tempUnit) : localTempUnit
  property string sort: "ram"
  property bool grouped: true
  property bool settingsOpen: false
  property int hoverIndex: -1
  property var rxTrail: [0, 0]
  property var txTrail: [0, 0]
  readonly property var metrics: telemetry ? telemetry.metrics : ({})
  readonly property var history: telemetry ? telemetry.cpuHistory : []
  readonly property bool live: !!telemetry && !telemetry.paused
  readonly property var memory: metrics.memory || ({})
  readonly property var gpu: metrics.gpu || ({})
  readonly property var cores: metrics.cpuCores || ({})
  readonly property var loads: metrics.loadAvg || []
  readonly property var rows: Model.processList(metrics.topProcesses, sort, grouped)
  readonly property real rowScale: {
    var best = 0
    for (var i = 0; i < rows.length; i++) best = Math.max(best, sort === "cpu" ? rows[i].cpu || 0 : rows[i].rss || 0)
    return best
  }
  readonly property color fg: Commons.Color.menu.text
  readonly property int tiny: Math.max(8, Math.round(Style.font.caption * 0.9))
  readonly property real pad: Style.space(11)
  // Real oscilloscope span: history length × poll interval (see Model.scopeAxis).
  readonly property var axis: Model.scopeAxis(telemetry ? telemetry.historyLength : 60, telemetry ? telemetry.pollInterval : 1.2)
  // Keyboard focus on the process list (Home swaps its footer hint).
  readonly property bool processFocused: processList.activeFocus
  function processGeometry() { return {count: processList.count, height: processList.height, contentHeight: processList.contentHeight} }
  readonly property bool btopReady: !!(metrics.tools && metrics.tools.btop)
  function openBtop() { if (!btopReady || !pane) return false; pane.runAction("activity"); return true }

  color: pane ? pane.panelFill : Commons.Color.menu.background
  radius: Style.space(11)
  border.width: Style.spacing.hairline
  border.color: pane ? pane.hairline : Util.alpha(fg, 0.14)
  clip: true

  // Frosted-glass specular edge: a 1px highlight inset by the corner radius.
  Rectangle {
    visible: !!hw.pane && hw.pane.glassMode
    x: hw.radius; y: Style.spacing.hairline
    width: Math.max(0, hw.width - hw.radius * 2)
    height: Style.spacing.hairline
    color: hw.pane ? hw.pane.specular : Util.alpha(hw.fg, 0.14)
  }

  onMetricsChanged: {
    var network = metrics.network || {}
    rxTrail = [Number(network.rx) || 0, rxTrail[0]]
    txTrail = [Number(network.tx) || 0, txTrail[0]]
  }
  function setTempUnit(unit) {
    if (controller && controller.setTempUnit) return controller.setTempUnit(unit)
    localTempUnit = Model.tempUnit(unit)
    return localTempUnit
  }
  function setPollInterval(seconds) {
    if (controller && controller.setPollInterval) return controller.setPollInterval(seconds)
    if (telemetry) telemetry.pollInterval = Model.pollInterval(seconds)
    return String(Model.pollInterval(seconds))
  }
  function closeSettings() { if (!settingsOpen) return false; settingsOpen = false; return true }
  function pulse(rate) { return Math.max(Style.space(2), Math.min(1, Math.log(1 + Math.max(0, rate)) / Math.log(1 + 20e6)) * Style.space(10)) }
  function num(value, digits) { return value === null || value === undefined || !isFinite(value) ? "—" : Number(value).toFixed(digits) }
  function shortBytes(value) {
    if (value === null || value === undefined || !isFinite(value)) return "—"
    var gib = value / 1073741824
    return gib >= 1 ? gib.toFixed(gib >= 100 ? 0 : 1) + "G" : Math.round(value / 1048576) + "M"
  }
  function rate(value) {
    if (value === null || value === undefined || !isFinite(value)) return "—"
    var units = ["B/s", "KB/s", "MB/s", "GB/s"], number = Math.max(0, value), index = 0
    while (number >= 1000 && index < units.length - 1) { number /= 1000; index++ }
    return (number >= 100 || index === 0 ? number.toFixed(0) : number.toFixed(1)) + " " + units[index]
  }

  component Caption: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: hw.pane ? hw.pane.muted : hw.fg
    font.family: Style.font.menuFamily
    font.pixelSize: hw.tiny
    font.letterSpacing: Style.space(0.6)
  }
  component Value: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: hw.fg
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.caption
    font.weight: Font.DemiBold
  }
  component Section: Rectangle {
    color: hw.pane ? hw.pane.cardFill : "transparent"
    radius: Style.space(8)
    border.width: Style.spacing.hairline
    border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
  }
  component MemoryChip: RowLayout {
    id: chip
    property string label
    property string key
    property color swatch
    // Chips without a bar segment (Avail) render as a plain readout.
    property bool swatched: true
    spacing: Style.space(4)
    Rectangle {
      visible: chip.swatched
      implicitWidth: Style.space(6); implicitHeight: implicitWidth; radius: Style.space(1.5)
      color: chip.swatch
    }
    Caption { text: chip.label; font.letterSpacing: 0 }
    Value { text: hw.shortBytes(hw.memory[chip.key]); font.pixelSize: hw.tiny; color: hw.pane ? hw.pane.soft : hw.fg }
  }
  component Segment: HomePill {
    pillHeight: Style.space(20)
    pillRadius: Style.space(4)
    leftPadding: Style.space(6)
    rightPadding: Style.space(6)
    fontSize: hw.tiny
    fill: "transparent"
    hairline: "transparent"
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.margins: hw.pad
    spacing: Style.space(8)

    // 1. Header: identity, live toggle, settings
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(2)
        RowLayout {
          spacing: Style.space(6)
          Text { textFormat: Text.PlainText; text: "HARDWARE"; color: hw.fg; font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption; font.weight: Font.Bold; font.letterSpacing: Style.space(1.2) }
          Rectangle {
            visible: !!(hw.gpu.name || hw.gpu.driver)
            implicitWidth: gpuTag.implicitWidth + Style.space(10)
            implicitHeight: gpuTag.implicitHeight + Style.space(3)
            radius: Style.space(4)
            color: hw.pane ? hw.pane.accentSoft : "transparent"
            border.width: Style.spacing.hairline
            border.color: Util.alpha(Commons.Color.accent, 0.4)
            Text {
              id: gpuTag
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: hw.gpu.name && hw.gpu.name !== hw.gpu.driver ? hw.gpu.name + " · " + hw.gpu.driver : (hw.gpu.driver || "")
              color: Commons.Color.accent
              font.family: Style.font.menuFamily
              font.pixelSize: hw.tiny
              font.weight: Font.DemiBold
            }
          }
        }
        Caption {
          Layout.fillWidth: true
          font.letterSpacing: 0
          text: (hw.metrics.cpuModel || "Sampling…") + (hw.cores.physical ? " · " + hw.cores.physical + "C/" + hw.cores.logical + "T" : "")
        }
      }
      HomePill {
        id: liveButton
        pillHeight: Style.space(24)
        fontSize: hw.tiny
        text: hw.live ? "LIVE" : "PAUSED"
        leftPadding: Style.space(22)
        foreground: hw.live ? hw.fg : (hw.pane ? hw.pane.muted : hw.fg)
        fill: hw.pane ? hw.pane.cardFill : "transparent"
        Accessible.name: hw.live ? "Pause telemetry" : "Resume telemetry"
        onClicked: if (hw.telemetry) hw.telemetry.paused = !hw.telemetry.paused
        Rectangle {
          id: beacon
          x: Style.space(9); anchors.verticalCenter: parent.verticalCenter
          width: Style.space(6); height: width; radius: width / 2
          color: hw.live ? (hw.pane ? hw.pane.good : Commons.Color.accent) : Util.alpha(hw.fg, 0.35)
          Rectangle {
            anchors.centerIn: parent
            width: parent.width; height: width; radius: width / 2
            color: "transparent"
            border.width: Style.spacing.hairline
            border.color: beacon.color
            visible: hw.live
            SequentialAnimation on scale {
              running: hw.live && hw.visible
              loops: Animation.Infinite
              NumberAnimation { from: 0.8; to: 2.2; duration: 1500; easing.type: Easing.OutCubic }
              PauseAnimation { duration: 400 }
            }
            SequentialAnimation on opacity {
              running: hw.live && hw.visible
              loops: Animation.Infinite
              NumberAnimation { from: 0.8; to: 0; duration: 1500; easing.type: Easing.OutCubic }
              PauseAnimation { duration: 400 }
            }
          }
        }
      }
      HomePill {
        id: gearButton
        pillHeight: Style.space(24)
        implicitWidth: Style.space(24)
        leftPadding: 0; rightPadding: 0
        text: "󰒓"
        lit: hw.settingsOpen
        fill: hw.pane ? hw.pane.cardFill : "transparent"
        Accessible.name: "Hardware monitor settings"
        onClicked: hw.settingsOpen = !hw.settingsOpen
      }
    }
    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12) }

    // 2. Compute deck
    Section {
      Layout.fillWidth: true
      Layout.preferredHeight: deck.implicitHeight + Style.space(17)
      ColumnLayout {
        id: deck
        anchors.fill: parent
        anchors.leftMargin: Style.space(10); anchors.rightMargin: Style.space(10)
        anchors.topMargin: Style.space(9); anchors.bottomMargin: Style.space(8)
        spacing: Style.space(7)
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(9)
          MouseArea {
            id: cpuHover
            Layout.preferredWidth: cpuFigure.implicitWidth
            Layout.preferredHeight: cpuFigure.implicitHeight
            enabled: !!(hw.metrics.tools && hw.metrics.tools.btop)
            hoverEnabled: true
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (hw.pane) hw.pane.runAction("activity")
            Accessible.name: "Open btop"
            Rectangle {
              anchors.fill: parent
              anchors.leftMargin: -Style.space(5); anchors.rightMargin: -Style.space(5)
              anchors.topMargin: -Style.space(2); anchors.bottomMargin: -Style.space(2)
              radius: Style.space(6)
              visible: cpuHover.containsMouse
              color: hw.pane ? hw.pane.cardHover : Util.alpha(hw.fg, 0.06)
              border.width: Style.spacing.hairline
              border.color: hw.pane ? hw.pane.hairlineStrong : Util.alpha(hw.fg, 0.24)
            }
            Row {
              id: cpuFigure
              spacing: Style.space(1)
              Text {
                id: cpuValue
                textFormat: Text.PlainText
                text: hw.metrics.cpu === null || hw.metrics.cpu === undefined ? "—" : (Math.round(hw.metrics.cpu) < 10 ? "0" : "") + Math.round(hw.metrics.cpu)
                color: hw.fg; font.family: Style.font.menuFamily; font.pixelSize: Math.round(Style.font.display * 1.05); font.weight: Font.Bold; font.letterSpacing: -Style.space(1)
              }
              Text { textFormat: Text.PlainText; text: "%"; anchors.baseline: cpuValue.baseline; color: Commons.Color.accent; font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption; font.weight: Font.DemiBold }
            }
          }
          Rectangle { Layout.preferredWidth: Style.spacing.hairline; Layout.fillHeight: true; color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12) }
          ColumnLayout {
            spacing: Style.space(3)
            RowLayout {
              spacing: Style.space(5)
              Caption { text: "TMP"; Layout.preferredWidth: Style.space(24); color: hw.pane ? hw.pane.dim : hw.fg }
              Value { text: Model.temperature(hw.metrics.temperature, hw.tempUnit); font.pixelSize: hw.tiny + 1 }
              Row {
                spacing: Style.space(2)
                Repeater {
                  model: 4
                  Rectangle {
                    required property int index
                    readonly property bool lit: index < Model.thermalCells(hw.metrics.temperature)
                    width: Style.space(3); height: Style.space(8); radius: Style.space(1)
                    color: !lit ? (hw.pane ? hw.pane.trackFill : "transparent") : hw.metrics.temperature >= 75 ? Commons.Color.urgent : index >= 2 ? Commons.Color.accent : (hw.pane ? hw.pane.good : Commons.Color.accent)
                    border.width: lit ? 0 : Style.spacing.hairline
                    border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
                  }
                }
              }
            }
            RowLayout {
              spacing: Style.space(5)
              Caption { text: "CLK"; Layout.preferredWidth: Style.space(24); color: hw.pane ? hw.pane.dim : hw.fg }
              Value { text: hw.metrics.cpuClockGHz ? hw.num(hw.metrics.cpuClockGHz, 2) + " GHz" : "—"; font.pixelSize: hw.tiny + 1 }
            }
          }
          Item { Layout.fillWidth: true }
          ColumnLayout {
            spacing: Style.space(4)
            RowLayout {
              Layout.alignment: Qt.AlignRight
              spacing: Style.space(5)
              Caption { text: "GPU" + (hw.gpu.name ? " · " + hw.gpu.name : ""); Layout.maximumWidth: Style.space(120) }
              Value { text: hw.gpu.load === null || hw.gpu.load === undefined ? "—" : Math.round(hw.gpu.load) + "%" }
            }
            Rectangle {
              Layout.alignment: Qt.AlignRight
              implicitWidth: rail.implicitWidth + Style.space(8)
              implicitHeight: rail.implicitHeight + Style.space(6)
              radius: Style.space(4)
              color: hw.pane ? hw.pane.trackFill : "transparent"
              border.width: Style.spacing.hairline
              border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
              Accessible.name: "GPU load rail"
              Row {
                id: rail
                anchors.centerIn: parent
                spacing: Style.space(2)
                Repeater {
                  model: 10
                  Rectangle {
                    required property int index
                    readonly property real lit: Model.segments(hw.gpu.load, 10) - index
                    width: Style.space(6.5); height: Style.space(9); radius: Style.space(1.5)
                    color: lit >= 1 ? Commons.Color.accent : lit > 0 ? Util.alpha(Commons.Color.accent, 0.5) : (hw.pane ? hw.pane.gridLine : Util.alpha(hw.fg, 0.08))
                  }
                }
              }
            }
          }
        }
        // Oscilloscope over the real sample span
        Rectangle {
          id: scope
          Layout.fillWidth: true
          // Taller on roomy consoles; the plot band always clears the labels.
          Layout.preferredHeight: hw.height >= Style.space(820) ? Style.space(86) : Style.space(62)
          radius: Style.space(6)
          color: hw.pane ? hw.pane.trackFill : "transparent"
          border.width: Style.spacing.hairline
          border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
          clip: true
          Canvas {
            id: trace
            anchors.fill: parent
            anchors.margins: Style.spacing.hairline
            property var values: hw.history
            property int hover: hw.hoverIndex
            property color line: Commons.Color.accent
            property color grid: hw.pane ? hw.pane.gridLine : Util.alpha(hw.fg, 0.08)
            // Auto-scaled ceiling and label-safe plot band (see Model.scopeMax).
            readonly property real yMax: Model.scopeMax(values)
            readonly property real padTop: Style.space(14)
            readonly property real padBot: Style.space(12)
            readonly property real base: height - padBot
            onYMaxChanged: requestPaint()
            onValuesChanged: requestPaint()
            onHoverChanged: requestPaint()
            onLineChanged: requestPaint()
            onGridChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            function px(index, count) { return width * (index + 60 - count) / 59 }
            function py(value) { return base - Math.max(0, Math.min(yMax, Number(value) || 0)) * (base - padTop) / yMax }
            onPaint: {
              var ctx = getContext("2d"), count = values.length, i
              ctx.reset()
              ctx.lineWidth = 1
              ctx.strokeStyle = grid
              ctx.setLineDash([2, 3])
              for (i = 0; i < 3; i++) { var gy = Math.round(padTop + (base - padTop) * i / 2) + 0.5; ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(width, gy); ctx.stroke() }
              ctx.setLineDash([])
              for (i = 1; i < 4; i++) { ctx.beginPath(); ctx.moveTo(Math.round(width * i / 4) + 0.5, 0); ctx.lineTo(Math.round(width * i / 4) + 0.5, height); ctx.stroke() }
              if (count < 2) return
              var gradient = ctx.createLinearGradient(0, padTop, 0, base)
              gradient.addColorStop(0, Qt.rgba(line.r, line.g, line.b, 0.32))
              gradient.addColorStop(1, Qt.rgba(line.r, line.g, line.b, 0.01))
              ctx.beginPath()
              ctx.moveTo(px(0, count), base)
              for (i = 0; i < count; i++) ctx.lineTo(px(i, count), py(values[i]))
              ctx.lineTo(px(count - 1, count), base)
              ctx.closePath()
              ctx.fillStyle = gradient
              ctx.fill()
              ctx.beginPath()
              for (i = 0; i < count; i++) { if (i === 0) ctx.moveTo(px(i, count), py(values[i])); else ctx.lineTo(px(i, count), py(values[i])) }
              ctx.strokeStyle = line
              ctx.lineWidth = 1.6
              ctx.lineJoin = "round"
              ctx.stroke()
              var last = count - 1
              var focus = hover >= 0 && hover < count ? hover : last
              if (hover >= 0 && hover < count) {
                ctx.strokeStyle = Qt.rgba(line.r, line.g, line.b, 0.5)
                ctx.lineWidth = 1
                ctx.beginPath(); ctx.moveTo(px(focus, count) + 0.5, 0); ctx.lineTo(px(focus, count) + 0.5, height); ctx.stroke()
              }
              ctx.fillStyle = Qt.rgba(line.r, line.g, line.b, 0.25)
              ctx.beginPath(); ctx.arc(Math.min(width - 4.5, px(focus, count)), py(values[focus]), 4.5, 0, Math.PI * 2); ctx.fill()
              ctx.fillStyle = line
              ctx.beginPath(); ctx.arc(Math.min(width - 4.5, px(focus, count)), py(values[focus]), 2.2, 0, Math.PI * 2); ctx.fill()
            }
          }
          MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.CrossCursor
            onPositionChanged: function(mouse) {
              var count = hw.history.length
              if (count < 1) { hw.hoverIndex = -1; return }
              var index = Math.round(mouse.x * 59 / Math.max(1, width)) - (60 - count)
              hw.hoverIndex = index >= 0 && index < count ? index : -1
            }
            onExited: hw.hoverIndex = -1
          }
          RowLayout {
            anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
            anchors.leftMargin: Style.space(6); anchors.rightMargin: Style.space(6); anchors.topMargin: Style.space(3)
            Caption { text: "CPU " + hw.axis.title.toUpperCase() + " TRACE"; color: hw.pane ? hw.pane.dim : hw.fg; Layout.fillWidth: true }
            Caption {
              readonly property bool scrubbing: hw.hoverIndex >= 0 && hw.hoverIndex < hw.history.length
              text: scrubbing ? "-" + Math.round((hw.history.length - 1 - hw.hoverIndex) * (hw.telemetry ? hw.telemetry.pollInterval : 1.2)) + "s · " + Math.round(hw.history[hw.hoverIndex]) + "%"
                : "pk " + Math.round(Model.peak(hw.history)) + "%  ·  ↕" + trace.yMax + "%"
              color: scrubbing ? Commons.Color.accent : (hw.pane ? hw.pane.muted : hw.fg)
              font.weight: scrubbing ? Font.DemiBold : Font.Normal
            }
          }
          RowLayout {
            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
            anchors.leftMargin: Style.space(6); anchors.rightMargin: Style.space(6); anchors.bottomMargin: Style.space(2)
            Caption { text: hw.axis.full; color: hw.pane ? hw.pane.dim : hw.fg }
            Item { Layout.fillWidth: true }
            Caption { text: hw.axis.mid; color: hw.pane ? hw.pane.dim : hw.fg }
            Item { Layout.fillWidth: true }
            Caption { text: "now"; color: hw.pane ? hw.pane.dim : hw.fg }
          }
        }
        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12) }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)
          Caption { text: "LOAD AVG"; font.weight: Font.Bold; color: hw.pane ? hw.pane.dim : hw.fg; Layout.fillWidth: true }
          Repeater {
            model: [["1m", 0], ["5m", 1], ["15m", 2]]
            Item {
              id: loadItem
              required property var modelData
              readonly property var load: hw.loads.length > modelData[1] ? hw.loads[modelData[1]] : null
              implicitWidth: loadRow.implicitWidth
              implicitHeight: loadRow.implicitHeight + Style.space(3)
              Layout.leftMargin: Style.space(4)
              Row {
                id: loadRow
                spacing: Style.space(4)
                Caption { text: loadItem.modelData[0] + ":"; font.letterSpacing: 0 }
                Value { text: hw.num(loadItem.load, 2); font.pixelSize: hw.tiny + 1; color: hw.pane ? hw.pane.soft : hw.fg }
              }
              Rectangle {
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: Style.space(1.5); radius: height / 2
                color: hw.pane ? hw.pane.trackFill : "transparent"
                Rectangle { width: parent.width * Model.loadShare(loadItem.load, hw.cores.logical); height: parent.height; radius: parent.radius; color: Commons.Color.accent }
              }
            }
          }
        }
      }
    }

    // 3. Memory composition band
    Section {
      id: memorySection
      Layout.fillWidth: true
      Layout.preferredHeight: memoryBand.implicitHeight + Style.space(16)
      readonly property real total: hw.memory.total || 0
      readonly property real usedShare: total > 0 ? Math.min(1, (hw.memory.used || 0) / total) : 0
      readonly property real cacheShare: total > 0 ? Math.min(1 - usedShare, (hw.memory.cache || 0) / total) : 0
      ColumnLayout {
        id: memoryBand
        anchors.fill: parent
        anchors.leftMargin: Style.space(10); anchors.rightMargin: Style.space(10)
        anchors.topMargin: Style.space(8); anchors.bottomMargin: Style.space(8)
        spacing: Style.space(5)
        RowLayout {
          Layout.fillWidth: true
          Caption { text: "MEMORY"; font.weight: Font.Bold; Layout.fillWidth: true }
          Value { text: Model.bytesPair(hw.memory.used, hw.memory.total); color: hw.pane ? hw.pane.soft : hw.fg }
          Value { text: Math.round(memorySection.usedShare * 100) + "%"; color: Commons.Color.accent; font.weight: Font.Bold }
        }
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(9)
          radius: Style.space(4)
          color: hw.pane ? hw.pane.trackFill : "transparent"
          border.width: Style.spacing.hairline
          border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
          Accessible.name: "Memory allocation"
          Row {
            anchors.fill: parent
            anchors.margins: Style.space(1.5)
            spacing: Style.space(1.5)
            Rectangle { width: Math.max(0, parent.width * memorySection.usedShare); height: parent.height; radius: Style.space(2); color: hw.pane ? hw.pane.barHigh : hw.fg }
            Rectangle { width: Math.max(0, parent.width * memorySection.cacheShare - Style.space(1.5)); height: parent.height; radius: Style.space(2); color: hw.pane ? hw.pane.barMid : Commons.Color.accent }
          }
          Repeater {
            model: 3
            Rectangle { required property int index; x: parent.width * (index + 1) / 4; width: Style.spacing.hairline; height: parent.height; color: Util.alpha(hw.pane ? hw.pane.bg : Commons.Color.menu.background, 0.55) }
          }
        }
        // Legend: the two bar segments carry swatches; Avail (which includes
        // reclaimable cache, so it overlaps the Cache segment) is a plain
        // secondary readout on the right rather than a third bar colour.
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(12)
          MemoryChip { label: "Used"; key: "used"; swatch: hw.pane ? hw.pane.barHigh : hw.fg }
          MemoryChip { label: "Cache"; key: "cache"; swatch: hw.pane ? hw.pane.barMid : Commons.Color.accent }
          Item { Layout.fillWidth: true }
          MemoryChip { label: "Avail"; key: "available"; swatched: false }
        }
      }
    }

    // 4. Twin I/O strip
    RowLayout {
      Layout.fillWidth: true
      spacing: Style.space(8)
      Section {
        id: networkCell
        Layout.fillWidth: true
        Layout.preferredWidth: 118
        Layout.preferredHeight: netColumn.implicitHeight + Style.space(14)
        readonly property var network: hw.metrics.network || ({})
        color: networkHover.containsMouse && hw.pane ? hw.pane.cardHover : (hw.pane ? hw.pane.cardFill : "transparent")
        border.color: networkHover.containsMouse ? (hw.pane ? hw.pane.hairlineStrong : Util.alpha(hw.fg, 0.24)) : (hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12))
        Accessible.role: Accessible.Button
        Accessible.name: "Network settings"
        MouseArea { id: networkHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: if (hw.pane) hw.pane.runAction("network") }
        ColumnLayout {
          id: netColumn
          anchors.fill: parent
          anchors.leftMargin: Style.space(9); anchors.rightMargin: Style.space(9)
          anchors.topMargin: Style.space(7); anchors.bottomMargin: Style.space(7)
          spacing: Style.space(5)
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(5)
            Rectangle { implicitWidth: Style.space(5); implicitHeight: implicitWidth; radius: width / 2; color: networkCell.network.interface ? (hw.pane ? hw.pane.good : Commons.Color.accent) : Util.alpha(hw.fg, 0.3) }
            Caption { text: networkCell.network.interface || "Offline"; font.weight: Font.DemiBold; font.letterSpacing: 0; Layout.fillWidth: true }
            Row {
              spacing: Style.space(1.5)
              Layout.preferredHeight: Style.space(10)
              Repeater {
                model: [hw.rxTrail[0], hw.rxTrail[1], hw.txTrail[0], hw.txTrail[1]]
                Rectangle {
                  required property var modelData
                  required property int index
                  anchors.bottom: parent.bottom
                  width: Style.space(2); height: hw.pulse(modelData); radius: Style.space(1)
                  color: index < 2 ? Commons.Color.accent : (hw.pane ? hw.pane.barMid : hw.fg)
                }
              }
            }
          }
          // Two plain-text runs instead of StyledText markup: bold download, regular upload.
          RowLayout {
            Layout.fillWidth: true
            spacing: 0
            Text {
              textFormat: Text.PlainText
              font.family: Style.font.menuFamily
              font.pixelSize: hw.tiny + 1
              font.bold: true
              color: hw.pane ? hw.pane.soft : hw.fg
              text: "↓ " + hw.rate(networkCell.network.rx)
            }
            Text {
              Layout.fillWidth: true
              textFormat: Text.PlainText
              elide: Text.ElideRight
              font.family: Style.font.menuFamily
              font.pixelSize: hw.tiny + 1
              color: hw.pane ? hw.pane.soft : hw.fg
              text: "  ·  ↑ " + hw.rate(networkCell.network.tx)
            }
          }
        }
      }
      Section {
        id: storageCell
        Layout.fillWidth: true
        Layout.preferredWidth: 100
        Layout.preferredHeight: netColumn.implicitHeight + Style.space(14)
        readonly property var storage: hw.metrics.storage || ({})
        readonly property real usedShare: storage.total > 0 ? Math.max(0, Math.min(1, 1 - storage.free / storage.total)) : 0
        color: storageHover.containsMouse && hw.pane ? hw.pane.cardHover : (hw.pane ? hw.pane.cardFill : "transparent")
        border.color: storageHover.containsMouse ? (hw.pane ? hw.pane.hairlineStrong : Util.alpha(hw.fg, 0.24)) : (hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12))
        Accessible.role: Accessible.Button
        Accessible.name: "Open home folder usage"
        MouseArea { id: storageHover; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: if (hw.pane) hw.pane.runAction("storage") }
        ColumnLayout {
          anchors.fill: parent
          anchors.leftMargin: Style.space(9); anchors.rightMargin: Style.space(9)
          anchors.topMargin: Style.space(7); anchors.bottomMargin: Style.space(7)
          spacing: Style.space(5)
          RowLayout {
            Layout.fillWidth: true
            Caption { text: "HOME"; font.weight: Font.Bold; Layout.fillWidth: true }
            Value { text: Model.bytes(storageCell.storage.free) + " free"; font.pixelSize: hw.tiny + 1 }
          }
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)
            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: Style.space(5)
              radius: Style.space(3)
              color: hw.pane ? hw.pane.trackFill : "transparent"
              border.width: Style.spacing.hairline
              border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
              Rectangle { x: Style.spacing.hairline; y: Style.spacing.hairline; width: Math.max(0, (parent.width - Style.spacing.hairline * 2) * storageCell.usedShare); height: parent.height - Style.spacing.hairline * 2; radius: Style.space(1.5); color: Commons.Color.accent }
            }
            Caption { text: Model.bytes(storageCell.storage.total); font.letterSpacing: 0 }
          }
        }
      }
    }

    // 5. Scrollable top processes (keyboard: ↑↓, PgUp/PgDn, ↵ opens btop)
    Section {
      Layout.fillWidth: true
      border.color: processList.activeFocus ? Commons.Color.accent : (hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12))
      Layout.fillHeight: true
      Layout.minimumHeight: Style.space(60)
      ColumnLayout {
        anchors.fill: parent
        anchors.leftMargin: Style.space(10); anchors.rightMargin: Style.space(6)
        anchors.topMargin: Style.space(8); anchors.bottomMargin: Style.space(6)
        spacing: Style.space(6)
        RowLayout {
          Layout.fillWidth: true
          Layout.rightMargin: Style.space(4)
          spacing: Style.space(6)
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(1)
            Caption { text: "TOP PROCESSES"; font.weight: Font.Bold }
            Caption {
              Layout.fillWidth: true
              font.letterSpacing: 0
              color: hw.pane ? hw.pane.dim : hw.fg
              text: "by " + (hw.sort === "cpu" ? "CPU" : "RAM") + " · " + (hw.telemetry && hw.telemetry.sampledAt ? Qt.formatDateTime(new Date(hw.telemetry.sampledAt), "HH:mm:ss") : "—")
                + " · " + hw.rows.length + (hw.grouped ? " apps" : " procs")
            }
          }
          Rectangle {
            implicitWidth: sortRow.implicitWidth + Style.space(3)
            implicitHeight: sortRow.implicitHeight + Style.space(3)
            radius: Style.space(5)
            color: hw.pane ? hw.pane.trackFill : "transparent"
            border.width: Style.spacing.hairline
            border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
            Row {
              id: sortRow
              anchors.centerIn: parent
              spacing: Style.space(1.5)
              Segment { text: "RAM"; accented: hw.sort === "ram"; onClicked: hw.sort = "ram" }
              Segment { text: "CPU"; accented: hw.sort === "cpu"; onClicked: hw.sort = "cpu" }
            }
          }
          HomePill {
            text: "Group"
            lit: hw.grouped
            pillHeight: Style.space(22)
            pillRadius: Style.space(5)
            leftPadding: Style.space(7); rightPadding: Style.space(7)
            fontSize: hw.tiny
            fill: hw.pane ? hw.pane.trackFill : "transparent"
            Accessible.name: hw.grouped ? "Show individual processes" : "Group processes by application"
            onClicked: hw.grouped = !hw.grouped
          }
        }
        ListView {
          id: processList
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: Style.space(2)
          boundsBehavior: Flickable.StopAtBounds
          cacheBuffer: Style.space(32) * 8
          model: []
          activeFocusOnTab: true
          keyNavigationEnabled: true
          // Rows are re-sorted every sample; keep both the keyboard cursor and
          // the wheel/scrollbar scroll offset instead of snapping back to top,
          // and defer model swaps while scrolling so momentum never stutters.
          property int keptIndex: 0
          property real keptContentY: 0
          property bool syncPending: false
          readonly property bool scrollBusy: moving || dragging || processWheel.active || processBar.pressed
          onScrollBusyChanged: if (!scrollBusy && syncPending) syncRows()
          function syncRows() {
            if (count > 0 && scrollBusy) { syncPending = true; return }
            syncPending = false
            if (count > 0) {
              if (currentIndex >= 0) keptIndex = currentIndex
              keptContentY = contentY
            }
            model = hw.rows
            Qt.callLater(processList.restoreScroll)
          }
          function restoreScroll() {
            if (count <= 0) return
            currentIndex = Math.min(keptIndex, count - 1)
            var maxY = Math.max(0, contentHeight - height)
            contentY = originY + Math.max(0, Math.min(keptContentY - originY, maxY))
          }
          Connections { target: hw; function onRowsChanged() { processList.syncRows() } }
          Component.onCompleted: syncRows()
          function page(direction) {
            processWheel.stop()
            var rows = Math.max(1, Math.floor(height / (Style.space(30) + spacing)) - 1)
            currentIndex = Math.max(0, Math.min(count - 1, currentIndex + direction * rows))
            keptIndex = currentIndex
          }
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
              if (count > 0) page(event.key === Qt.Key_PageDown ? 1 : -1)
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              event.accepted = hw.openBtop()
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) {
              processWheel.stop()
              // Stay in the list at its ends rather than leaking to app navigation.
              if (count > 0) currentIndex = Math.max(0, Math.min(count - 1, currentIndex + (event.key === Qt.Key_Down ? 1 : -1)))
              keptIndex = currentIndex
              event.accepted = true
            }
          }
          onActiveFocusChanged: if (activeFocus && count > 0) positionViewAtIndex(currentIndex, ListView.Contain)
          Accessible.name: "Top processes"
          ScrollBar.vertical: HomeScrollBar { id: processBar; tone: hw.fg; onPressedChanged: if (pressed) processWheel.stop() }
          HomeWheelScroll { id: processWheel; flickable: processList; step: Style.space(32) * 3 }
          delegate: Rectangle {
            id: process
            required property var modelData
            required property int index
            readonly property string iconSource: hw.pane ? hw.pane.resolveIcon(modelData.icon) : ""
            readonly property bool genericIcon: !iconSource || iconSource.indexOf("application-x-executable") >= 0
            readonly property real share: hw.rowScale > 0 ? (hw.sort === "cpu" ? modelData.cpu || 0 : modelData.rss || 0) / hw.rowScale : 0
            readonly property bool keyed: processList.activeFocus && ListView.isCurrentItem
            width: processList.width - Style.space(8)
            height: Style.space(30)
            radius: Style.space(6)
            color: keyed ? Util.alpha(Commons.Color.accent, 0.12) : rowHover.containsMouse ? (hw.pane ? hw.pane.cardHover : Util.alpha(hw.fg, 0.06)) : "transparent"
            border.width: keyed ? Style.spacing.hairline : 0
            border.color: Util.alpha(Commons.Color.accent, 0.55)
            Accessible.role: Accessible.ListItem
            Accessible.name: modelData.name + ", " + Model.bytes(modelData.rss) + ", " + modelData.cpu + "% CPU"
            MouseArea {
              id: rowHover
              anchors.fill: parent
              hoverEnabled: true
              onClicked: { processList.currentIndex = process.index; processList.keptIndex = process.index }
              onDoubleClicked: hw.openBtop()
            }
            Rectangle {
              id: processIcon
              x: Style.space(6); anchors.verticalCenter: parent.verticalCenter
              width: Style.space(22); height: width; radius: Style.space(5)
              color: hw.pane ? hw.pane.trackFill : "transparent"
              border.width: Style.spacing.hairline
              border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
              Image {
                id: processImage
                anchors.centerIn: parent
                width: Style.space(16); height: width
                source: process.genericIcon ? "" : process.iconSource
                sourceSize.width: width * Screen.devicePixelRatio
                sourceSize.height: height * Screen.devicePixelRatio
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                visible: status === Image.Ready
              }
              Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                visible: processImage.status !== Image.Ready
                text: String(process.modelData.name || "?").charAt(0).toUpperCase()
                color: Commons.Color.accent
                font.family: Style.font.menuFamily
                font.pixelSize: Style.font.caption
                font.weight: Font.Bold
              }
            }
            Row {
              anchors.left: processIcon.right; anchors.leftMargin: Style.space(8)
              anchors.right: metricsRow.left; anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(5)
              clip: true
              Value { id: processName; text: process.modelData.name; width: Math.min(implicitWidth, parent.width - processSub.implicitWidth - parent.spacing); font.pixelSize: hw.tiny + 1 }
              Caption { id: processSub; anchors.baseline: processName.baseline; font.letterSpacing: 0; color: hw.pane ? hw.pane.dim : hw.fg; text: process.modelData.count > 1 ? "×" + process.modelData.count : "pid " + process.modelData.pid }
            }
            Row {
              id: metricsRow
              anchors.right: parent.right; anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(6)
              Value {
                width: Style.space(58); horizontalAlignment: Text.AlignRight
                color: Commons.Color.accent; font.weight: Font.Bold
                text: hw.sort === "cpu" ? Number(process.modelData.cpu || 0).toFixed(1) + "%" : Model.bytes(process.modelData.rss)
              }
              Caption {
                width: Style.space(46); horizontalAlignment: Text.AlignRight; font.letterSpacing: 0
                anchors.verticalCenter: parent.verticalCenter
                text: hw.sort === "cpu" ? hw.shortBytes(process.modelData.rss) : Number(process.modelData.cpu || 0).toFixed(1) + "%"
              }
            }
            Rectangle {
              anchors.left: processIcon.right; anchors.leftMargin: Style.space(6)
              anchors.right: parent.right; anchors.rightMargin: Style.space(6)
              anchors.bottom: parent.bottom; anchors.bottomMargin: Style.space(1)
              height: Style.space(1.5); radius: height / 2
              color: hw.pane ? hw.pane.gridLine : Util.alpha(hw.fg, 0.08)
              Rectangle { width: parent.width * Math.max(0, Math.min(1, process.share)); height: parent.height; radius: parent.radius; color: Commons.Color.accent; opacity: 0.78 }
            }
          }
          Caption {
            anchors.centerIn: parent
            visible: !hw.rows.length
            text: hw.telemetry && hw.telemetry.paused ? "Telemetry paused" : "Sampling processes…"
          }
        }
      }
    }
  }

  // Floating settings popover: overlays the console, never shifts layout.
  MouseArea {
    anchors.fill: parent
    visible: hw.settingsOpen
    z: 49
    onClicked: hw.settingsOpen = false
  }
  Rectangle {
    id: popover
    visible: hw.settingsOpen
    z: 50
    x: hw.width - width - hw.pad
    y: hw.pad + gearButton.height + Style.space(6)
    width: Style.space(200)
    height: popoverColumn.implicitHeight + Style.space(20)
    radius: Style.space(10)
    color: Util.alpha(Commons.Color.menu.background, 0.94)
    border.width: Style.spacing.hairline
    border.color: hw.pane ? hw.pane.hairlineStrong : Util.alpha(hw.fg, 0.24)
    MouseArea { anchors.fill: parent }
    ColumnLayout {
      id: popoverColumn
      anchors.fill: parent
      anchors.margins: Style.space(10)
      spacing: Style.space(8)
      Repeater {
        model: [{label: "TEMP UNIT", options: [["°C", "C"], ["°F", "F"]], key: "temp"}, {label: "POLL RATE", options: [["1.2s", 1.2], ["2.5s", 2.5]], key: "rate"}]
        RowLayout {
          id: settingRow
          required property var modelData
          Layout.fillWidth: true
          Caption { text: settingRow.modelData.label; Layout.fillWidth: true }
          Rectangle {
            implicitWidth: optionRow.implicitWidth + Style.space(4)
            implicitHeight: optionRow.implicitHeight + Style.space(4)
            radius: Style.space(5)
            color: hw.pane ? hw.pane.trackFill : "transparent"
            border.width: Style.spacing.hairline
            border.color: hw.pane ? hw.pane.hairline : Util.alpha(hw.fg, 0.12)
            Row {
              id: optionRow
              anchors.centerIn: parent
              spacing: Style.space(2)
              Repeater {
                model: settingRow.modelData.options
                Segment {
                  required property var modelData
                  text: modelData[0]
                  accented: settingRow.modelData.key === "temp" ? hw.tempUnit === modelData[1] : !!hw.telemetry && Math.abs(hw.telemetry.pollInterval - modelData[1]) < 0.01
                  Accessible.name: (settingRow.modelData.key === "temp" ? "Temperature unit " : "Poll rate ") + modelData[0]
                  onClicked: {
                    if (settingRow.modelData.key === "temp") hw.setTempUnit(modelData[1])
                    else hw.setPollInterval(modelData[1])
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
