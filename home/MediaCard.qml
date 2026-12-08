pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell.Services.Mpris
import qs.Commons
import qs.Commons as Commons
import "HomeModel.js" as Model

// Currently Playing, pinned to the top of Home's left column. The card has one
// fixed height (232 px tall desktops / 196 px compact) while it is shown, and
// Home hides it entirely (`active` is false) when there is no player or the
// player is Stopped, so Notifications then fills the whole column. Paused keeps
// it visible so playback can be resumed.
// Playing: a record sleeve (real cover, or a placeholder until art loads) with
// a vinyl peeking out that spins while playback runs. Paused: the same sleeve
// with the vinyl at rest.
Rectangle {
  id: card
  property var pane: null
  property var telemetry: null
  readonly property bool tall: !!pane && pane.tall
  readonly property real fixedHeight: Style.space(tall ? 232 : 196)
  readonly property real art: Style.space(tall ? 112 : 84)
  readonly property var player: telemetry ? telemetry.player : null
  readonly property bool hasPlayer: !!player
  readonly property bool active: hasPlayer && player.playbackState !== MprisPlaybackState.Stopped
  readonly property bool playing: hasPlayer && player.isPlaying
  readonly property bool live: !!pane && pane.active
  readonly property bool controllable: hasPlayer && player.canControl
  readonly property bool narrow: width < Style.space(300)
  readonly property bool artReady: hasPlayer && artImage.status === Image.Ready
  readonly property bool vinylRunning: spin.running && !spin.paused
  onPlayingChanged: syncSpin()
  function syncSpin() {
    if (!spin.running) { if (spin.paused) spin.paused = false; return }
    if (spin.paused !== !playing) spin.paused = !playing
  }
  readonly property color fg: Commons.Color.menu.text
  readonly property color accent: Commons.Color.accent
  readonly property int tiny: pane ? pane.tiny : Math.max(8, Math.round(Style.font.caption * 0.9))
  readonly property string status: !hasPlayer ? "No player" : (player.identity || "Player") + " · " + (playing ? "Playing" : "Paused")
  readonly property int loopState: hasPlayer && player.loopSupported ? player.loopState : MprisLoopState.None

  implicitHeight: fixedHeight
  color: pane ? pane.cardFill : Commons.Color.menu.background
  radius: Style.space(11)
  border.width: Style.spacing.hairline
  border.color: pane ? pane.hairline : Util.alpha(fg, 0.14)
  clip: true
  Accessible.role: Accessible.Grouping
  Accessible.name: "Currently playing"

  function raisePlayer() {
    if (!hasPlayer || !player.canRaise) return false
    player.raise()
    if (pane && pane.menu) pane.menu.cancel()
    return true
  }

  // Frosted-glass specular edge (matches Home's Card).
  Rectangle {
    visible: !!card.pane && card.pane.glassMode
    x: card.radius; y: Style.spacing.hairline
    width: Math.max(0, card.width - card.radius * 2)
    height: Style.spacing.hairline
    color: card.pane ? card.pane.specular : Util.alpha(card.fg, 0.14)
  }

  component Label: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: card.fg
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.caption
  }
  // Transport key: neutral, ghost (shuffle / repeat) or accent (play/pause).
  // Unsupported controls stay in place at 0.38 opacity instead of vanishing.
  component TransportButton: Button {
    id: key
    property bool primary: false
    property bool ghost: false
    property bool lit: false
    property bool available: true
    readonly property real size: Style.space(card.tall ? 27 : 24)
    implicitHeight: size
    implicitWidth: primary ? Style.space(card.tall ? 34 : 30) : ghost ? Style.space(card.tall ? 22 : 20) : size
    padding: 0
    enabled: available
    opacity: available ? 1 : 0.38
    focusPolicy: Qt.StrongFocus
    Accessible.name: text
    background: Rectangle {
      radius: Style.space(7)
      color: key.primary ? (key.available ? (key.hovered ? Qt.tint(card.accent, Util.alpha("#ffffff", 0.14)) : card.accent) : card.pane.trackFill)
        : key.ghost ? (key.hovered ? card.pane.trackFill : "transparent")
        : key.hovered ? card.pane.cardHover : card.pane.trackFill
      border.width: key.ghost && !key.activeFocus ? 0 : Style.spacing.hairline
      border.color: key.activeFocus ? card.accent : key.primary && key.available ? card.accent : key.hovered ? card.pane.hairlineStrong : card.pane.hairline
    }
    contentItem: Text {
      text: key.text
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      font.family: Style.font.menuFamily
      font.pixelSize: key.primary ? Style.font.body : Style.font.caption
      color: key.primary && key.available ? card.pane.onAccent : key.lit ? card.accent : key.ghost ? card.pane.muted : card.pane.soft
    }
  }
  // Hairline scrubber: 3 px track, accent fill, small ringed knob.
  component HairSlider: Slider {
    id: hair
    implicitHeight: Style.space(14)
    padding: 0
    opacity: enabled ? 1 : 0.55
    background: Rectangle {
      x: hair.leftPadding
      y: hair.topPadding + hair.availableHeight / 2 - height / 2
      width: hair.availableWidth
      height: Style.space(3)
      radius: height / 2
      color: card.pane.trackFill
      Rectangle { width: hair.visualPosition * parent.width; height: parent.height; radius: parent.radius; color: card.accent; visible: hair.enabled }
    }
    handle: Rectangle {
      x: hair.leftPadding + hair.visualPosition * (hair.availableWidth - width)
      y: hair.topPadding + hair.availableHeight / 2 - height / 2
      width: Style.space(9); height: width; radius: width / 2
      color: hair.enabled ? card.fg : card.pane.dim
      border.width: Style.space(hair.activeFocus ? 2 : 1.5)
      border.color: hair.activeFocus ? card.accent : Util.alpha(card.accent, 0.7)
    }
  }

  ColumnLayout {
    anchors.fill: parent
    anchors.leftMargin: Style.space(12)
    anchors.rightMargin: Style.space(12)
    anchors.topMargin: Style.space(11)
    anchors.bottomMargin: Style.space(10)
    spacing: 0

    // Header: glyph + title, equalizer, status (opens the player switcher).
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: false
      Layout.preferredHeight: Style.space(18)
      spacing: Style.space(6)
      Label { textFormat: Text.PlainText; text: "󰝚"; color: card.pane.muted; font.pixelSize: Style.font.body }
      Label { textFormat: Text.PlainText; text: card.narrow ? "Playing" : "Currently Playing"; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold; elide: Text.ElideNone }
      Row {
        id: equalizer
        visible: card.hasPlayer
        spacing: Style.space(1.5)
        Layout.preferredHeight: Style.space(9)
        Layout.alignment: Qt.AlignVCenter
        Repeater {
          model: [5, 8, 4, 7]
          Rectangle {
            id: bar
            required property int modelData
            required property int index
            width: Style.space(2)
            height: Style.space(card.playing ? 3 : modelData * 0.6)
            y: equalizer.height - height
            radius: Style.space(1)
            color: card.accent
            opacity: card.playing ? 1 : 0.55
            SequentialAnimation on height {
              running: card.playing && card.live
              loops: Animation.Infinite
              NumberAnimation { to: Style.space(9); duration: 320 + bar.index * 110; easing.type: Easing.InOutSine }
              NumberAnimation { to: Style.space(3); duration: 380 + bar.index * 70; easing.type: Easing.InOutSine }
            }
          }
        }
      }
      Label {
        id: statusLabel
        textFormat: Text.PlainText
        text: card.status + (card.telemetry && card.telemetry.players.length > 1 ? "  ▾" : "")
        color: switcherArea.containsMouse ? card.fg : card.pane.muted
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        horizontalAlignment: Text.AlignRight
        MouseArea {
          id: switcherArea
          anchors.fill: parent
          anchors.margins: -Style.space(4)
          enabled: !!card.telemetry && card.telemetry.players.length > 1
          hoverEnabled: true
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          Accessible.role: Accessible.Button
          Accessible.name: "Choose media player"
          onClicked: switcher.opened ? switcher.close() : switcher.open()
        }
        Popup {
          id: switcher
          y: statusLabel.height + Style.space(6)
          x: statusLabel.width - width
          width: Style.space(220)
          padding: Style.space(5)
          closePolicy: Popup.CloseOnPressOutsideParent | Popup.CloseOnEscape
          onClosed: if (card.pane) card.pane.focusSearch()
          background: Rectangle {
            radius: Style.space(10)
            color: Util.alpha(card.pane.bg, 0.95)
            border.width: Style.spacing.hairline
            border.color: card.pane.hairlineStrong
          }
          contentItem: Column {
            spacing: Style.space(2)
            Repeater {
              model: card.telemetry ? card.telemetry.players : []
              Rectangle {
                id: playerRow
                required property var modelData
                readonly property bool current: modelData === card.player
                width: switcher.availableWidth
                height: Style.space(28)
                radius: Style.space(6)
                color: rowArea.containsMouse ? Util.alpha(card.fg, 0.08) : "transparent"
                Accessible.role: Accessible.MenuItem
                Accessible.name: (modelData.identity || "Player") + (modelData.isPlaying ? ", playing" : "")
                Rectangle {
                  x: Style.space(9); anchors.verticalCenter: parent.verticalCenter
                  width: Style.space(6); height: width; radius: width / 2
                  color: playerRow.current ? card.accent : "transparent"
                  border.width: Style.spacing.hairline
                  border.color: playerRow.current ? card.accent : card.pane.hairlineStrong
                }
                Label {
                  textFormat: Text.PlainText
                  x: Style.space(24); anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - x - Style.space(8)
                  text: (playerRow.modelData.identity || "Player") + (playerRow.modelData.isPlaying ? "  · playing" : "")
                  color: playerRow.current ? card.accent : card.fg
                  font.pixelSize: Style.font.bodySmall
                }
                MouseArea {
                  id: rowArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { card.telemetry.selectedPlayer = playerRow.modelData.dbusName; switcher.close() }
                }
              }
            }
          }
        }
      }
    }
    Item { Layout.preferredHeight: Style.space(card.tall ? 9 : 7) }

    // Body: sleeve + vinyl (or the idle well) beside track info and transport.
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: false
      Layout.preferredHeight: card.art
      Layout.maximumHeight: card.art
      spacing: Style.space(card.tall ? 14 : 11)
      Item {
        id: artWrap
        readonly property real vinylSize: Math.round(card.art * 0.91)
        readonly property real peek: card.narrow ? card.art * 0.26 : card.art * 0.4
        Layout.preferredWidth: card.hasPlayer ? card.art + peek : card.art
        Layout.preferredHeight: card.art
        // Vinyl: grooves + accent label painted once; the item spins 6 s/turn
        // while Home is open and a player exists, and pauses with playback.
        Item {
          id: vinyl
          visible: card.hasPlayer
          x: card.art * 0.45 + (card.narrow ? -card.art * 0.14 : 0)
          y: (card.art - height) / 2
          width: artWrap.vinylSize; height: width
          Canvas {
            id: grooves
            anchors.fill: parent
            property color label: card.accent
            onLabelChanged: requestPaint()
            onWidthChanged: requestPaint()
            onPaint: {
              var ctx = getContext("2d"), c = width / 2
              ctx.reset()
              if (c <= 4) return
              ctx.fillStyle = "#141212"
              ctx.beginPath(); ctx.arc(c, c, c - 0.5, 0, Math.PI * 2); ctx.fill()
              ctx.lineWidth = 1
              for (var r = c * 0.2; r < c - 3; r += 2.6) {
                ctx.strokeStyle = r % 7.8 < 2.6 ? "#262222" : "#1d1a1a"
                ctx.beginPath(); ctx.arc(c, c, r, 0, Math.PI * 2); ctx.stroke()
              }
              ctx.strokeStyle = "#0f0d0d"; ctx.lineWidth = 3
              ctx.beginPath(); ctx.arc(c, c, c - 2, 0, Math.PI * 2); ctx.stroke()
              ctx.fillStyle = label
              ctx.beginPath(); ctx.arc(c, c, c * 0.27, 0, Math.PI * 2); ctx.fill()
              ctx.strokeStyle = "#1a1515"; ctx.lineWidth = 1.2
              ctx.beginPath(); ctx.arc(c, c, c * 0.29, 0, Math.PI * 2); ctx.stroke()
              // A notch on the label makes the rotation readable.
              ctx.fillStyle = "rgba(0,0,0,0.28)"
              ctx.beginPath(); ctx.arc(c, c - c * 0.17, c * 0.045, 0, Math.PI * 2); ctx.fill()
              ctx.fillStyle = "#0b0a0a"
              ctx.beginPath(); ctx.arc(c, c, Math.max(1.5, c * 0.04), 0, Math.PI * 2); ctx.fill()
            }
          }
          RotationAnimator on rotation {
            id: spin
            from: 0; to: 360
            duration: 6000
            loops: Animation.Infinite
            running: card.live && card.hasPlayer
            // Paused imperatively, and only once running: binding `paused`
            // alongside `running` could pause a stopped animator at startup.
            onRunningChanged: Qt.callLater(card.syncSpin)
          }
        }
        // Stationary sheen over the spinning record.
        Canvas {
          anchors.fill: vinyl
          visible: vinyl.visible
          onWidthChanged: requestPaint()
          onPaint: {
            var ctx = getContext("2d"), c = width / 2
            ctx.reset()
            if (c <= 4) return
            ctx.lineWidth = c * 0.5
            ctx.strokeStyle = "rgba(255,255,255,0.05)"
            ctx.beginPath(); ctx.arc(c, c, c * 0.62, -2.2, -1.75); ctx.stroke()
            ctx.beginPath(); ctx.arc(c, c, c * 0.62, 0.95, 1.35); ctx.stroke()
            ctx.lineWidth = 1
            ctx.strokeStyle = Qt.rgba(card.accent.r, card.accent.g, card.accent.b, 0.3)
            ctx.beginPath(); ctx.arc(c, c, c - 0.5, 0, Math.PI * 2); ctx.stroke()
          }
        }
        // Sleeve: the cover through a persistent rounded-corner mask. The
        // MultiEffect and the mask layer stay alive for the card's lifetime
        // (only `visible` toggles) and the cover decodes at a fixed size, so
        // track changes and resizes never rebuild an effect mid-frame.
        Item {
          id: sleeve
          visible: card.hasPlayer
          width: card.art; height: card.art
          Rectangle {
            id: placeholder
            anchors.fill: parent
            visible: !card.artReady
            radius: Style.space(8)
            gradient: Gradient {
              GradientStop { position: 0.0; color: Qt.tint(card.pane.bg, Util.alpha(card.accent, 0.12)) }
              GradientStop { position: 0.58; color: Qt.tint(card.pane.bg, Util.alpha(card.accent, 0.42)) }
              GradientStop { position: 0.6; color: Qt.tint(card.pane.bg, Util.alpha(card.accent, 0.08)) }
              GradientStop { position: 1.0; color: Qt.tint(card.pane.bg, Util.alpha(card.accent, 0.16)) }
            }
            Column {
              x: 0; y: parent.height * 0.62
              width: parent.width
              spacing: Style.space(4)
              Repeater {
                model: 7
                Rectangle { width: sleeve.width; height: 1; color: Util.alpha(card.accent, 0.2) }
              }
            }
            Rectangle {
              x: (parent.width - width) / 2; y: parent.height * 0.6 - height / 2
              width: parent.width * 0.22; height: width; radius: width / 2
              color: Qt.tint(card.accent, Util.alpha("#ffffff", 0.35))
            }
            Label {
              textFormat: Text.PlainText
              x: Style.space(8); y: Style.space(7)
              width: parent.width - Style.space(14)
              text: card.hasPlayer ? (card.player.trackAlbum || card.player.identity || "").toUpperCase() : ""
              color: Util.alpha(card.fg, 0.72)
              font.pixelSize: Math.max(7, card.tiny - 1)
              font.weight: Font.Bold
              font.letterSpacing: Style.space(2)
            }
          }
          Image {
            id: artImage
            anchors.fill: parent
            visible: false
            source: card.live && card.hasPlayer ? card.player.trackArtUrl || "" : ""
            sourceSize.width: Math.ceil(Style.space(112) * Screen.devicePixelRatio)
            sourceSize.height: Math.ceil(Style.space(112) * Screen.devicePixelRatio)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            smooth: true
            mipmap: true
          }
          Item {
            id: artMask
            anchors.fill: parent
            visible: false
            layer.enabled: true
            layer.smooth: true
            Rectangle { anchors.fill: parent; radius: Style.space(8); color: "white"; antialiasing: true }
          }
          MultiEffect {
            anchors.fill: parent
            source: artImage
            visible: card.artReady
            maskEnabled: true
            maskSource: artMask
            maskThresholdMin: 0.3
            maskSpreadAtMin: 0.3
          }
          Rectangle {
            anchors.fill: parent
            radius: Style.space(8)
            color: "transparent"
            border.width: Style.spacing.hairline
            border.color: card.pane.hairlineStrong
          }
          MouseArea {
            anchors.fill: parent
            enabled: card.hasPlayer && card.player.canRaise
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            Accessible.role: Accessible.Button
            Accessible.name: "Open " + (card.hasPlayer ? card.player.identity || "player" : "player")
            onClicked: card.raisePlayer()
          }
        }
        // Idle well: four hairline rings, the inner one dashed and turning.
        Rectangle {
          id: idleWell
          visible: !card.hasPlayer
          width: card.art; height: card.art
          radius: Style.space(8)
          color: card.pane.stageFill
          border.width: Style.spacing.hairline
          border.color: card.pane.hairline
          clip: true
          Repeater {
            model: [0.27, 0.48, 0.72, 0.98]
            Rectangle {
              required property real modelData
              required property int index
              visible: index > 0
              anchors.centerIn: parent
              width: idleWell.width * modelData; height: width; radius: width / 2
              color: "transparent"
              border.width: Style.spacing.hairline
              border.color: Util.alpha(card.accent, [0.55, 0.3, 0.2, 0.12][index])
            }
          }
          Canvas {
            id: idleOrbit
            anchors.centerIn: parent
            width: idleWell.width * 0.27; height: width
            property color tone: Util.alpha(card.accent, 0.6)
            onToneChanged: requestPaint()
            onWidthChanged: requestPaint()
            onPaint: {
              var ctx = getContext("2d"); ctx.reset()
              ctx.strokeStyle = tone; ctx.lineWidth = 1; ctx.setLineDash([2.5, 3])
              ctx.beginPath(); ctx.arc(width / 2, height / 2, width / 2 - 1, 0, Math.PI * 2); ctx.stroke()
            }
            RotationAnimator on rotation { from: 0; to: 360; duration: 18000; loops: Animation.Infinite; running: card.live && !card.hasPlayer }
          }
          Rectangle { anchors.centerIn: parent; width: Style.space(6); height: width; radius: width / 2; color: card.accent }
        }
      }

      ColumnLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 0
        Label {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: {
            if (!card.hasPlayer) return "IDLE · NO MPRIS PLAYER"
            var meta = card.player.metadata || {}, number = Number(meta["xesam:trackNumber"]) || 0
            var album = card.player.trackAlbum || ""
            return ((number ? "TRACK " + (number < 10 ? "0" : "") + number + (album ? " · " : "") : "") + album).toUpperCase() || "MPRIS · " + (card.player.identity || "PLAYER").toUpperCase()
          }
          color: card.pane.dim
          font.pixelSize: card.tiny
          font.letterSpacing: Style.space(0.9)
        }
        Label {
          id: titleLabel
          textFormat: Text.PlainText
          Layout.fillWidth: true
          Layout.topMargin: Style.space(3)
          text: card.hasPlayer ? card.player.trackTitle || "Untitled track" : "Nothing playing"
          font.pixelSize: card.tall ? Style.font.title + 1 : Style.font.title
          font.weight: Font.Bold
          font.letterSpacing: -Style.space(0.3)
          color: titleArea.containsMouse ? card.accent : card.fg
          MouseArea {
            id: titleArea
            anchors.fill: parent
            enabled: card.hasPlayer && card.player.canRaise
            hoverEnabled: true
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: card.raisePlayer()
          }
        }
        Label {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: card.hasPlayer ? [card.player.trackArtist, card.player.trackAlbum].filter(function(part) { return !!part }).join(" · ") || card.player.identity || ""
            : "Start a media player to connect."
          color: card.pane.muted
        }
        Item { Layout.fillHeight: true }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(card.narrow ? 3 : 5)
          TransportButton {
            ghost: true
            text: card.hasPlayer && card.player.shuffle ? "󰒝" : "󰒞"
            lit: card.hasPlayer && card.player.shuffle
            available: card.controllable && card.player.shuffleSupported
            Accessible.name: card.hasPlayer && card.player.shuffle ? "Shuffle on" : "Shuffle off"
            onClicked: card.telemetry.media("shuffle")
          }
          TransportButton { text: "󰒮"; Accessible.name: "Previous track"; available: card.hasPlayer && card.player.canGoPrevious; onClicked: card.telemetry.media("previous") }
          TransportButton {
            primary: true
            text: card.playing ? "󰏤" : "󰐊"
            Accessible.name: card.playing ? "Pause" : "Play"
            available: card.hasPlayer && card.player.canTogglePlaying
            onClicked: card.telemetry.media("playPause")
          }
          TransportButton { text: "󰒭"; Accessible.name: "Next track"; available: card.hasPlayer && card.player.canGoNext; onClicked: card.telemetry.media("next") }
          TransportButton {
            ghost: true
            text: card.loopState === MprisLoopState.Track ? "󰑘" : card.loopState === MprisLoopState.Playlist ? "󰑖" : "󰑗"
            lit: card.loopState !== MprisLoopState.None
            available: card.controllable && card.player.loopSupported
            Accessible.name: card.loopState === MprisLoopState.Track ? "Repeat track" : card.loopState === MprisLoopState.Playlist ? "Repeat playlist" : "Repeat off"
            onClicked: card.telemetry.media("loop")
          }
          // Player caption: shown whole or not at all (never "MPRIS · d…").
          Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            Label {
              id: mprisCaption
              textFormat: Text.PlainText
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              visible: !card.narrow && card.hasPlayer && implicitWidth <= parent.width
              text: card.hasPlayer ? "MPRIS · " + (card.player.desktopEntry || card.player.identity || "").toLowerCase() : ""
              color: card.pane.dim
              font.pixelSize: card.tiny
              elide: Text.ElideNone
            }
          }
        }
      }
    }
    Item { Layout.fillHeight: true; Layout.minimumHeight: Style.space(6) }

    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: false
      Layout.preferredHeight: Style.space(14)
      spacing: Style.space(8)
      readonly property bool seekable: card.hasPlayer && card.player.canSeek && card.player.positionSupported && card.player.lengthSupported
      Label {
        textFormat: Text.PlainText
        Layout.preferredWidth: Style.space(30)
        text: card.hasPlayer && card.player.positionSupported ? Model.elapsed(card.player.position) : "–"
        color: card.pane.muted; font.pixelSize: card.tiny
      }
      HairSlider {
        Layout.fillWidth: true
        from: 0; to: card.hasPlayer && card.player.lengthSupported ? Math.max(1, card.player.length) : 1
        value: card.hasPlayer && card.player.positionSupported ? card.player.position : 0
        enabled: parent.seekable
        Accessible.name: "Media position"
        onMoved: card.telemetry.seek(value)
      }
      Label {
        textFormat: Text.PlainText
        Layout.preferredWidth: Style.space(30)
        horizontalAlignment: Text.AlignRight
        text: card.hasPlayer && card.player.lengthSupported ? Model.elapsed(card.player.length) : "–"
        color: card.pane.muted; font.pixelSize: card.tiny
      }
    }
    Item { Layout.fillHeight: true; Layout.minimumHeight: Style.space(5) }
    Rectangle { Layout.fillWidth: true; Layout.preferredHeight: Style.spacing.hairline; color: card.pane.hairline }
    Item { Layout.fillHeight: true; Layout.minimumHeight: Style.space(5) }

    RowLayout {
      id: volumeRow
      Layout.fillWidth: true
      Layout.fillHeight: false
      Layout.preferredHeight: Style.space(22)
      spacing: Style.space(8)
      readonly property var audio: card.pane && card.pane.metrics ? card.pane.metrics.audio || null : null
      readonly property bool available: !!audio && audio.available
      readonly property bool muted: available && audio.muted
      Button {
        id: muteButton
        implicitWidth: Style.space(24); implicitHeight: Style.space(22)
        padding: 0
        enabled: volumeRow.available
        opacity: enabled ? 1 : 0.38
        Accessible.name: volumeRow.muted ? "Unmute output" : "Mute output"
        onClicked: card.telemetry.mute()
        background: Rectangle {
          radius: Style.space(6)
          color: volumeRow.muted ? card.pane.accentSoft : muteButton.hovered ? card.pane.cardHover : card.pane.trackFill
          border.width: Style.spacing.hairline
          border.color: muteButton.activeFocus ? card.accent : card.pane.hairline
        }
        contentItem: Text {
          textFormat: Text.PlainText
          text: volumeRow.muted ? "󰝟" : "󰕾"
          horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
          font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption
          color: volumeRow.muted ? card.accent : card.pane.muted
        }
      }
      HairSlider {
        Layout.fillWidth: true
        from: 0; to: 100; stepSize: 1
        value: volumeRow.available ? Math.min(100, volumeRow.audio.volume) : 0
        enabled: volumeRow.available
        Accessible.name: "Output volume"
        onPressedChanged: if (!pressed && enabled) card.telemetry.volume(value)
        Keys.onReleased: function(event) { if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) card.telemetry.volume(value) }
      }
      Label {
        textFormat: Text.PlainText
        Layout.preferredWidth: Style.space(34)
        horizontalAlignment: Text.AlignRight
        text: volumeRow.available ? volumeRow.audio.volume + "%" : "—"
        font.pixelSize: Style.font.caption
        font.weight: Font.DemiBold
      }
      Label {
        id: sinkLabel
        textFormat: Text.PlainText
        visible: !card.narrow && text.length > 0
        Layout.maximumWidth: Style.space(110)
        text: volumeRow.available ? volumeRow.audio.sinkName || "" : ""
        color: card.pane.dim
        font.pixelSize: card.tiny
      }
    }
  }
}
