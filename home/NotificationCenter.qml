pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import "NotificationModel.js" as Model

FocusScope {
  id: center
  property real feedHeight: Style.space(400)
  property bool unreadOnly: false
  property bool confirmingClear: false
  readonly property var store: NotificationStore
  readonly property var rows: unreadOnly ? center.store.rows.filter(function(row) { return center.store.isUnread(row) }) : center.store.rows
  readonly property color muted: Qt.tint(Commons.Color.menu.background, Util.alpha(Commons.Color.menu.text, 0.72))
  // Surface tokens a host (Home) can match to its own cards and pills.
  property color pillFill: Util.alpha(Commons.Color.menu.text, 0.06)
  property color frameFill: Util.alpha(Commons.Color.menu.text, 0.035)
  property color hairline: Util.alpha(Commons.Color.menu.text, 0.14)
  readonly property bool dnd: center.store.snapshot.dnd === true
  // Height of everything except the feed, so a host can size the feed to fit
  // a fixed card without the notification controls ever overflowing it.
  readonly property real chromeHeight: header.height + topControls.height + caption.height + bottomControls.height
    + (warning.visible ? warning.height + body.spacing : 0) + (confirm.visible ? confirm.height + body.spacing : 0) + body.spacing * 4
  signal revealRequested(var control)
  implicitHeight: body.implicitHeight
  onRowsChanged: syncFeed()
  Component.onCompleted: syncFeed()
  function syncFeed() {
    if (!feed || !feedModel) return
    var atTop = feed.atYBeginning
    Model.sync(feedModel, rows)
    if (atTop) feed.positionViewAtBeginning()
  }
  function inspectFeed() {
    var index = -1
    for (var y = 1; y < feed.height && index < 0; y++) index = feed.indexAt(1, feed.contentY + y)
    var item = index >= 0 ? feed.itemAtIndex(index) : null
    return {count: feedModel.count, topKey: index >= 0 ? feedModel.get(index).key : "",
      offset: item ? feed.contentY - item.y : 0,
      currentKey: feed.currentIndex >= 0 && feed.currentIndex < feedModel.count ? feedModel.get(feed.currentIndex).key : ""}
  }
  ListModel { id: feedModel }
  function focusFeed() { allButton.forceActiveFocus() }
  function reset() { confirmingClear = false }
  function action(name) {
    if (name === "view") { focusFeed(); return "ok" }
    if (name === "read") return center.store.markRead()
    if (name === "requestClear") { confirmingClear = true; Qt.callLater(function() { cancelClear.forceActiveFocus() }); return "confirm" }
    if (name === "cancelClear") { confirmingClear = false; focusFeed(); return "ok" }
    if (name === "confirmClear") {
      if (!confirmingClear) return "unavailable"
      confirmingClear = false
      focusFeed()
      return center.store.run("clearHistory")
    }
    return ["dndOn", "dndOff", "replay", "dismissLatest", "openLatest"].indexOf(name) >= 0 ? center.store.run(name) : "unavailable"
  }
  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_Escape && confirmingClear) { confirmingClear = false; allButton.forceActiveFocus(); event.accepted = true }
  }
  component CenterButton: HomePill {
    fill: center.pillFill
    hairline: center.hairline
    pillHeight: Style.space(24)
    leftPadding: Style.space(8)
    rightPadding: Style.space(8)
    fontSize: Style.font.caption
    onActiveFocusChanged: if (activeFocus) center.revealRequested(this)
  }
  readonly property int tiny: Math.max(8, Math.round(Style.font.caption * 0.9))
  // Compact status chip for the metadata row (LIVE / URGENT).
  component Tag: Rectangle {
    id: tag
    property alias text: tagText.text
    property color tone: Commons.Color.accent
    width: tagText.implicitWidth + Style.space(8)
    height: tagText.implicitHeight + Style.space(2)
    radius: Style.space(3)
    color: Util.alpha(tone, 0.14)
    border.width: Style.spacing.hairline
    border.color: Util.alpha(tone, 0.45)
    Text {
      id: tagText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      color: tag.tone
      font.family: Style.font.menuFamily
      font.pixelSize: Math.max(7, center.tiny - 1)
      font.weight: Font.Bold
      font.letterSpacing: Style.space(0.5)
    }
  }
  component Caption: Text {
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: center.muted
    font.family: Style.font.menuFamily
    font.pixelSize: Style.font.caption
  }
  Column {
    id: body
    width: parent.width
    spacing: Style.space(9)
    // Compact header in the same rhythm as the Home card heads.
    Item {
      id: header
      width: parent.width
      height: Math.max(headTitle.implicitHeight, statusPill.height)
      Row {
        id: headTitle
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)
        Caption { text: "󰂚"; font.pixelSize: Style.font.body; anchors.verticalCenter: parent.verticalCenter }
        Caption { text: "Notifications"; color: Commons.Color.menu.text; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
      }
      Rectangle {
        id: statusPill
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        readonly property bool hot: center.store.ready && center.store.unreadCount > 0
        width: Math.min(statusText.implicitWidth + Style.space(14), parent.width - headTitle.width - Style.space(8))
        height: Style.space(20)
        radius: height / 2
        color: hot || center.dnd ? Util.alpha(Commons.Color.accent, 0.18) : center.pillFill
        border.width: Style.spacing.hairline
        border.color: hot || center.dnd ? Util.alpha(Commons.Color.accent, 0.5) : center.hairline
        Accessible.role: Accessible.StaticText
        Accessible.name: statusText.text
        Caption {
          id: statusText
          anchors.centerIn: parent
          width: Math.min(implicitWidth, parent.width - Style.space(10))
          text: "01 / " + (center.store.ready ? center.store.unreadCount + " UNREAD" : "CONNECTING…") + (center.dnd ? " · DND" : "")
          color: statusPill.hot || center.dnd ? Commons.Color.accent : center.muted
          font.pixelSize: center.tiny
          font.weight: Font.DemiBold
          font.letterSpacing: Style.space(0.6)
        }
      }
    }
    Flow {
      id: topControls
      width: parent.width
      spacing: Style.space(5)
      CenterButton { id: allButton; text: center.unreadOnly ? "Show all" : "Unread only"; lit: center.unreadOnly; onClicked: center.unreadOnly = !center.unreadOnly }
      CenterButton { text: "Mark all read"; enabled: center.store.ready && center.store.unreadCount > 0; onClicked: center.action("read") }
      CenterButton { text: center.dnd ? "DND: on" : center.store.snapshot.dnd === false ? "DND: off" : "Set DND"; lit: center.dnd; enabled: center.store.ready && !center.store.commandPending; Accessible.name: "Toggle do not disturb"; onClicked: center.action(center.dnd ? "dndOff" : "dndOn") }
    }
    Rectangle {
      width: parent.width
      height: center.feedHeight
      radius: Style.space(8)
      color: center.frameFill
      border.width: Style.spacing.hairline
      border.color: feed.activeFocus ? Commons.Color.accent : center.hairline
      ListView {
        id: feed
        anchors.fill: parent
        anchors.leftMargin: Style.space(7)
        anchors.topMargin: Style.space(7)
        anchors.bottomMargin: Style.space(7)
        anchors.rightMargin: Style.space(1)
        clip: true
        model: feedModel
        activeFocusOnTab: true
        keyNavigationEnabled: true
        Accessible.name: "Notification feed"
        onActiveFocusChanged: if (activeFocus) center.revealRequested(this)
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
            contentY = Math.max(originY, Math.min(originY + Math.max(0, contentHeight - height), contentY + (event.key === Qt.Key_PageDown ? 1 : -1) * height * 0.8))
            event.accepted = true
          }
        }
        spacing: Style.space(6)
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: HomeScrollBar {}
        // Recessed notification card: tinted plate, inset accent/urgent rail,
        // and one compact metadata row (app · tags · time) above the text.
        delegate: Rectangle {
          id: entry
          required property var model
          width: feed.width - Style.space(8)
          height: details.implicitHeight + Style.space(18)
          readonly property bool unread: center.store.isUnread(model)
          readonly property bool urgent: model.urgency === 2
          radius: Style.space(7)
          color: Util.alpha(Commons.Color.menu.text, (unread ? 0.055 : 0.025) + (entryHover.containsMouse ? 0.03 : 0))
          border.width: Style.spacing.hairline
          border.color: unread ? Util.alpha(urgent ? Commons.Color.urgent : Commons.Color.accent, 0.32) : center.hairline
          MouseArea { id: entryHover; anchors.fill: parent; acceptedButtons: Qt.NoButton; hoverEnabled: true }
          Rectangle {
            x: Style.space(6); y: Style.space(9)
            width: Style.space(2); height: parent.height - Style.space(18); radius: width / 2
            color: entry.urgent ? Commons.Color.urgent : Commons.Color.accent
            opacity: entry.unread ? 1 : 0.2
          }
          Column {
            id: details
            x: Style.space(15); y: Style.space(9)
            width: parent.width - x - Style.space(10)
            spacing: Style.space(4)
            Item {
              width: parent.width
              height: Math.max(appName.implicitHeight, stamp.implicitHeight)
              Text {
                id: appName
                anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, Math.min(implicitWidth, parent.width - tags.width - stamp.implicitWidth - Style.space(12)))
                text: entry.model.app; textFormat: Text.PlainText; elide: Text.ElideRight
                color: entry.urgent ? Commons.Color.urgent : entry.unread ? Commons.Color.menu.text : center.muted
                font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption; font.weight: entry.unread ? Font.DemiBold : Font.Normal
              }
              Row {
                id: tags
                anchors.left: appName.right; anchors.leftMargin: Style.space(5); anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(3)
                Tag { visible: entry.urgent; text: "URGENT"; tone: Commons.Color.urgent }
                Tag { visible: entry.model.live === true; text: "LIVE"; tone: Commons.Color.accent }
              }
              Text {
                id: stamp
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatDateTime(new Date(entry.model.timestamp), "d MMM · HH:mm"); textFormat: Text.PlainText
                color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: center.tiny
              }
            }
            Text { width: parent.width; text: entry.model.summary; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: Commons.Color.menu.text; font.family: Style.font.menuFamily; font.pixelSize: Style.font.bodySmall; font.weight: entry.unread ? Font.DemiBold : Font.Normal }
            Text { width: parent.width; visible: text.length > 0; text: entry.model.body; textFormat: Text.PlainText; wrapMode: Text.Wrap; color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption }
          }
          Accessible.role: Accessible.StaticText
          Accessible.name: model.app + ": " + model.summary + ". " + model.body
        }
        // Empty state: a quiet framed bell badge gives the tall column presence.
        Column {
          anchors.centerIn: parent
          width: parent.width - Style.space(20)
          visible: !center.rows.length
          spacing: Style.space(10)
          Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Style.space(36); height: width; radius: width / 2
            color: center.frameFill
            border.width: Style.spacing.hairline
            border.color: center.dnd ? Util.alpha(Commons.Color.accent, 0.45) : center.hairline
            Text {
              anchors.centerIn: parent
              text: center.dnd ? "󰂛" : "󰂚"
              color: center.dnd ? Commons.Color.accent : center.muted
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.body
            }
          }
          Text {
            width: parent.width
            text: !center.store.ready ? (center.store.snapshot.error || (!center.store.hostAvailable ? "Notification service unavailable.\nWaiting for Omarchy…" : "Connecting to notifications…")) : center.unreadOnly ? "You’re caught up.\nNo unread notifications." : "A little quiet.\nNew notifications will appear here."
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: center.muted
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.bodySmall
          }
        }
      }
    }
    Text {
      id: warning
      width: parent.width
      visible: !center.store.ready || center.store.snapshot.warning || center.store.commandError.length > 0
      text: center.store.snapshot.error || center.store.commandError || (!center.store.ready ? "Waiting for the notification reader and host service." : "Some snapshots were skipped or the feed was limited to the newest 256.")
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: Commons.Color.urgent
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.caption
    }
    Caption {
      id: caption
      width: parent.width
      text: "LATEST TOAST · acts on the newest visible toast, not a selected entry"
      wrapMode: Text.Wrap
      maximumLineCount: 2
      font.pixelSize: center.tiny
      font.letterSpacing: Style.space(0.3)
    }
    Flow {
      id: bottomControls
      width: parent.width
      spacing: Style.space(5)
      CenterButton { text: center.width < Style.space(330) ? "Open ↗" : "Open latest ↗"; Accessible.name: "Open latest toast"; enabled: center.store.ready && !center.store.commandPending; onClicked: center.action("openLatest") }
      CenterButton { text: "Dismiss"; Accessible.name: "Dismiss latest toast"; enabled: center.store.ready && !center.store.commandPending; onClicked: center.action("dismissLatest") }
      CenterButton { text: "Replay"; Accessible.name: "Replay recent notifications"; enabled: center.store.ready && !center.store.commandPending; onClicked: center.action("replay") }
      CenterButton { text: "Clear…"; Accessible.name: "Clear history"; enabled: center.store.ready && center.store.rows.length > 0 && !center.store.commandPending; onClicked: center.action("requestClear") }
    }
    Column {
      id: confirm
      width: parent.width
      visible: center.confirmingClear
      spacing: Style.space(6)
      Text { width: parent.width; text: "Permanently clear Omarchy’s shared recent history? Live toasts stay. This cannot be undone."; wrapMode: Text.Wrap; color: Commons.Color.menu.text; font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption }
      Row {
        spacing: Style.space(8)
        CenterButton { id: cancelClear; text: "Cancel"; onClicked: center.action("cancelClear") }
        CenterButton { text: "Clear shared history"; accented: true; enabled: !center.store.commandPending; onClicked: center.action("confirmClear") }
      }
    }
  }
}
