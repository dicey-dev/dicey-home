pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "NotificationModel.js" as Model

// Home's notification card: recent notifications grouped by app and website.
// It only shows and tidies them. Removing hides an entry in Home; Omarchy's
// own history and toasts are never touched. DND is the one host command.
FocusScope {
  id: center
  property real feedHeight: Style.space(400)
  property bool confirmingClear: false
  readonly property var store: NotificationStore
  readonly property var rows: center.store.rows
  // Groups start collapsed; expanding lasts while Home's card exists.
  property var expanded: ({})
  property string pinnedGroup: ""
  property real pinnedOffset: 0
  property string selectedKey: ""
  property string notice: ""
  readonly property var items: Model.items(center.store.arranged, center.expanded)
  readonly property int groupCount: center.store.arranged.order.length
  readonly property bool dnd: center.store.dnd === true
  readonly property color muted: Qt.tint(Commons.Color.menu.background, Util.alpha(Commons.Color.menu.text, 0.72))
  // Surface tokens a host (Home) can match to its own cards and pills.
  property color pillFill: Util.alpha(Commons.Color.menu.text, 0.06)
  property color frameFill: Util.alpha(Commons.Color.menu.text, 0.035)
  property color hairline: Util.alpha(Commons.Color.menu.text, 0.14)
  // Opaque base under a pinned group header, so scrolled entries never show through.
  property color pinFill: Qt.tint(Commons.Color.menu.background, Util.alpha(Commons.Color.menu.text, 0.05))
  readonly property color plateFill: Util.alpha(Commons.Color.menu.text, 0.055)
  readonly property color plateLine: Util.alpha(Commons.Color.accent, 0.32)
  readonly property real iconSize: Style.space(16)
  readonly property real indent: Style.space(44)
  readonly property real plateRadius: Style.space(7)
  readonly property int tiny: Math.max(8, Math.round(Style.font.caption * 0.9))
  // Height of everything except the feed, so a host can size the feed to fit
  // a fixed card without the notification controls ever overflowing it.
  readonly property real chromeHeight: header.height + topControls.height
    + (warning.visible ? warning.height + body.spacing : 0) + body.spacing * 2
  signal revealRequested(var control)
  // Home runs a detached command and closes, or just closes.
  signal launchRequested(var command)
  signal closeRequested()
  implicitHeight: body.implicitHeight
  onItemsChanged: syncFeed()
  onRowsChanged: {
    var kept = Model.expandedIn(expanded, center.store.arranged.groups)
    if (Object.keys(kept).length !== Object.keys(expanded).length) expanded = kept
    if (confirmingClear && !rows.length) confirmingClear = false
  }
  Component.onCompleted: syncFeed()

  // Refreshes keep what you are reading in place: the item at the top of the
  // view stays at the same offset, and the selection follows its key.
  function syncFeed() {
    if (!feed || !feedModel) return
    var atTop = feed.atYBeginning || feedModel.count === 0
    var anchor = atTop ? null : topAnchor()
    Model.sync(feedModel, items)
    var current = indexOfKey(selectedKey)
    if (current >= 0 && current !== feed.currentIndex) feed.currentIndex = current
    if (atTop) feed.positionViewAtBeginning()
    else if (anchor) restoreAnchor(anchor)
    Qt.callLater(updatePinned)
  }
  function topAnchor() {
    var index = topIndex(), item = index >= 0 ? feed.itemAtIndex(index) : null
    return item ? {key: feedModel.get(index).key, offset: feed.contentY - item.y} : null
  }
  function restoreAnchor(anchor) {
    var index = indexOfKey(anchor.key)
    if (index < 0) return
    feed.positionViewAtIndex(index, ListView.Beginning)
    var item = feed.itemAtIndex(index)
    if (item) feed.contentY = Math.max(feed.originY, Math.min(item.y + anchor.offset, feed.originY + Math.max(0, feed.contentHeight - feed.height)))
  }
  function indexOfKey(key) {
    if (!key) return -1
    for (var i = 0; i < feedModel.count; i++) if (feedModel.get(i).key === key) return i
    return -1
  }
  // The first item at the top of the view, looking past the gap between groups.
  function topIndex() {
    var index = -1
    for (var y = 1; y <= Style.space(8) + 2 && y < feed.height && index < 0; y++) index = feed.indexAt(1, feed.contentY + y)
    return index
  }
  function select(index) {
    if (index < 0 || index >= feedModel.count) return
    feed.currentIndex = index
    selectedKey = feedModel.get(index).key
    Qt.callLater(revealCurrent)
  }
  // Keep the selection in view and out from under the pinned header. Only
  // runs for a user's selection, never for a refresh shifting the index.
  function revealCurrent() {
    var index = feed.currentIndex
    if (index < 0 || index >= feedModel.count) return
    feed.positionViewAtIndex(index, ListView.Contain)
    var item = feed.itemAtIndex(index)
    if (!item || feedModel.get(index).header) return
    var top = feed.contentY + pinnedHeader.height
    if (item.y < top) feed.contentY = Math.max(feed.originY, item.y - pinnedHeader.height)
  }
  function updatePinned() {
    var index = topIndex()
    var entry = index >= 0 ? feedModel.get(index) : null
    pinnedGroup = entry && !entry.header ? entry.group : ""
    var offset = 0
    for (var next = index + 1; pinnedGroup && next < feedModel.count; next++) {
      if (!feedModel.get(next).header) continue
      var item = feed.itemAtIndex(next)
      if (item) offset = Math.min(0, item.y + item.gap - feed.contentY - pinnedHeader.height)
      break
    }
    pinnedOffset = offset
  }
  // Opening shows what opened; closing selects the group's header, since the
  // selected entry may just have disappeared.
  function setExpanded(id, open) {
    if (!Object.prototype.hasOwnProperty.call(center.store.groups, id)) return "unavailable"
    var next = Object.assign({}, expanded)
    if (open) next[id] = true
    else delete next[id]
    expanded = next
    var index = indexOfKey("group:" + id)
    if (index < 0) return "ok"
    if (!open) select(index)
    else if (index + 1 < feedModel.count) feed.positionViewAtIndex(index + 1, ListView.Contain)
    return "ok"
  }
  function currentKey() { return feed.currentIndex >= 0 && feed.currentIndex < feedModel.count ? feedModel.get(feed.currentIndex).key : "" }
  function inspectFeed() {
    var index = -1
    for (var y = 1; y < feed.height && index < 0; y++) index = feed.indexAt(1, feed.contentY + y)
    var item = index >= 0 ? feed.itemAtIndex(index) : null
    return {count: feedModel.count, topKey: index >= 0 ? feedModel.get(index).key : "",
      offset: item ? feed.contentY - item.y : 0, contentY: feed.contentY, currentKey: currentKey(), expanded: Object.keys(expanded).sort(),
      items: Model.items(center.store.arranged, expanded).map(function(entry) { return entry.key }), pinned: pinnedGroup, pinnedOffset: pinnedOffset,
      confirmingClear: confirmingClear, notice: notice, opening: opener.running}
  }
  ListModel { id: feedModel }
  function focusFeed() { if (feedModel.count) feed.forceActiveFocus(); else dndButton.forceActiveFocus() }
  function reset() { confirmingClear = false; notice = "" }
  // Removing moves the selection to the neighbouring item.
  function removed(result, index) {
    if (result === "ok") Qt.callLater(function() {
      if (feedModel.count) select(Math.min(Math.max(index, 0), feedModel.count - 1))
      else selectedKey = ""
    })
    return result
  }
  function action(name) {
    if (name === "view") { focusFeed(); return "ok" }
    if (name === "clearAll") { confirmingClear = false; return center.store.removeAll() }
    if (name === "requestClear") {
      if (!center.store.ready || !rows.length) return "unavailable"
      confirmingClear = true
      clearButton.forceActiveFocus()
      return "confirm"
    }
    if (name === "cancelClear") { confirmingClear = false; return "ok" }
    if (name === "confirmClear") {
      if (!confirmingClear) return "unavailable"
      var cleared = action("clearAll")
      if (cleared === "ok") focusFeed()
      return cleared
    }
    if (name.indexOf("remove:") === 0) return removed(center.store.removeOne(name.slice(7)), feed.currentIndex)
    if (name.indexOf("clearGroup:") === 0) {
      var id = name.slice(11), at = indexOfKey("group:" + id)
      var cleared = center.store.removeGroup(id)
      if (cleared === "ok" && expanded[id]) { var next = Object.assign({}, expanded); delete next[id]; expanded = next }
      return removed(cleared, at >= 0 ? at : feed.currentIndex)
    }
    if (name.indexOf("expand:") === 0) return setExpanded(name.slice(7), true)
    if (name.indexOf("collapse:") === 0) return setExpanded(name.slice(9), false)
    if (name.indexOf("open:") === 0) return open(name.slice(5))
    return ["dndOn", "dndOff"].indexOf(name) >= 0 ? center.store.run(name) : "unavailable"
  }
  // Enter on an entry: focus where it came from and close Home. Home never
  // runs a notification's own commands or buttons; the host has no per-entry API.
  function open(key) {
    var index = indexOfKey(key)
    var item = index >= 0 ? feedModel.get(index) : null
    if (!item || item.header) return "unavailable"
    var target = Model.openTarget(item)
    if (!target) { notice = "Nothing to open for this notification."; return "unavailable" }
    if (opener.running) return "busy"
    notice = ""
    if (!target.focus) { center.launchRequested(target.launch); return "ok" }
    opener.target = target
    opener.command = ["omarchy-hyprland-focus-app", target.focus]
    opener.running = true
    return "ok"
  }
  Process {
    id: opener
    property var target: null
    onExited: function(code) {
      openTimeout.stop()
      var target = opener.target
      if (!target) return
      if (code === 0) { center.closeRequested(); return }
      var desktop = target.entry ? DesktopEntries.heuristicLookup(target.entry) : null
      if (desktop) { desktop.execute(); center.closeRequested(); return }
      if (target.launch) { center.launchRequested(target.launch); return }
      center.notice = "No open window or app found for " + target.label + "."
    }
    onRunningChanged: if (running) openTimeout.restart()
  }
  Timer { id: openTimeout; interval: 4000; onTriggered: opener.signal(15) }

  component CenterButton: HomePill {
    fill: center.pillFill
    hairline: center.hairline
    pillHeight: Style.space(24)
    leftPadding: Style.space(8)
    rightPadding: Style.space(8)
    fontSize: Style.font.caption
    onActiveFocusChanged: if (activeFocus) center.revealRequested(this)
    Keys.onReturnPressed: clicked()
    Keys.onEnterPressed: clicked()
  }
  // Compact × that removes an entry or a whole group from this list.
  component RemoveButton: HomePill {
    property string label
    text: "󰅖"  // nf-md-close: the plain × glyph is too small to hit or read.
    fill: center.pillFill
    hairline: center.hairline
    pillHeight: Style.space(21)
    pillRadius: Style.space(5)
    leftPadding: 0
    rightPadding: 0
    implicitWidth: Style.space(26)
    fontSize: Style.font.body
    bold: false
    focusPolicy: Qt.NoFocus
    Accessible.name: label
  }
  // Compact status chip (LIVE / URGENT).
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
  // The source's icon, resolved like the host's toasts: a web app's own icon
  // file, then icon-theme names, then a desktop entry; else its first letter.
  component SourceIcon: Item {
    id: icon
    property string groupId
    readonly property var info: center.store.groups[groupId]
    readonly property var sources: {
      var revision = DesktopEntries.applications.values.length
      var want = Model.iconCandidates(groupId, info), found = [want.path ? Util.fileUrl(want.path) : ""]
      for (var i = 0; i < want.themed.length; i++) {
        var themed = Quickshell.iconPath(want.themed[i], true)
        if (themed) { found.push(themed); break }
      }
      for (var j = 0; j < want.entries.length; j++) {
        var desktop = DesktopEntries.heuristicLookup(want.entries[j]), value = desktop ? String(desktop.icon || "") : ""
        var url = value.charAt(0) === "/" ? Util.fileUrl(value) : value ? Quickshell.iconPath(value, true) : ""
        if (url) { found.push(url); break }
      }
      return found.filter(function(url, k) { return url && found.indexOf(url) === k })
    }
    readonly property string sourcesKey: sources.join("\n")
    property int failed: 0
    onSourcesKeyChanged: failed = 0
    width: center.iconSize
    height: center.iconSize
    Image {
      id: picture
      anchors.fill: parent
      source: icon.sources[icon.failed] || ""
      sourceSize: Qt.size(icon.width * 2, icon.height * 2)
      fillMode: Image.PreserveAspectFit
      asynchronous: true
      smooth: true
      onStatusChanged: if (status === Image.Error) icon.failed++
    }
    Rectangle {
      anchors.fill: parent
      visible: picture.status !== Image.Ready
      radius: Style.space(3)
      color: Util.alpha(Commons.Color.menu.text, 0.1)
      Text { anchors.centerIn: parent; text: String(icon.info ? icon.info.label : "?").charAt(0).toUpperCase(); textFormat: Text.PlainText; color: Commons.Color.menu.text; font.family: Style.font.menuFamily; font.pixelSize: center.tiny; font.weight: Font.Bold }
    }
  }
  // A group's header: chevron, icon, name, count and the newest time. Closed,
  // it previews the newest notification. × removes the whole group.
  component GroupHead: Item {
    id: head
    property string groupId
    property bool open
    property bool showRemove
    property bool live
    property int urgency: 1
    property string summary
    property string bodyText
    readonly property var info: center.store.groups[groupId]
    readonly property string caption: Model.caption(info ? Object.assign({id: groupId}, info) : null)
    implicitHeight: headColumn.implicitHeight + Style.space(17)
    Text { textFormat: Text.PlainText; x: Style.space(8); y: Style.space(10); text: head.open ? "▾" : "▸"; color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: center.tiny }
    SourceIcon { x: Style.space(20); y: Style.space(8); groupId: head.groupId }
    Column {
      id: headColumn
      x: center.indent
      y: Style.space(8)
      width: parent.width - x - Style.space(10)
      spacing: Style.space(3)
      Item {
        width: parent.width
        height: Math.max(name.implicitHeight, Style.space(16))
        Row {
          anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(5)
          Text {
            id: name
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(implicitWidth, Math.max(0, headColumn.width - count.width - tags.width - (remove.visible ? remove.width : stamp.implicitWidth) - Style.space(22)))
            text: head.info ? head.info.label : ""
            textFormat: Text.PlainText; elide: Text.ElideRight
            color: Commons.Color.menu.text
            font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption; font.weight: Font.DemiBold
          }
          Rectangle {
            id: count
            anchors.verticalCenter: parent.verticalCenter
            width: countText.implicitWidth + Style.space(8); height: countText.implicitHeight + Style.space(1)
            radius: Style.space(3)
            color: Util.alpha(Commons.Color.menu.text, 0.08)
            Text { id: countText; anchors.centerIn: parent; text: head.info ? String(head.info.count) : ""; textFormat: Text.PlainText; color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: center.tiny }
          }
          Row {
            id: tags
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(3)
            Tag { visible: !head.open && head.urgency === 2; text: "URGENT"; tone: Commons.Color.urgent }
            Tag { visible: !head.open && head.live; text: "LIVE"; tone: Commons.Color.accent }
          }
        }
        Text {
          id: stamp
          visible: !remove.visible
          anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
          text: head.info ? Qt.formatDateTime(new Date(head.info.newest), "d MMM · HH:mm") : ""
          textFormat: Text.PlainText; color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: center.tiny
        }
        RemoveButton {
          id: remove
          visible: head.showRemove
          anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
          label: "Remove all notifications from " + (head.info ? head.info.label : "this source")
          onClicked: { feed.forceActiveFocus(); center.action("clearGroup:" + head.groupId) }
        }
      }
      Caption { width: parent.width; visible: text.length > 0; text: head.caption; font.pixelSize: center.tiny }
      Text { width: parent.width; visible: !head.open; topPadding: Style.space(1); text: head.summary; textFormat: Text.PlainText; elide: Text.ElideRight; color: Commons.Color.menu.text; font.family: Style.font.menuFamily; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold }
      Caption { width: parent.width; visible: !head.open && text.length > 0; text: head.bodyText.replace(/\s*\n\s*/g, " ") }
    }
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
        Caption { text: center.dnd ? "󰂛" : "󰂚"; font.pixelSize: Style.font.body; anchors.verticalCenter: parent.verticalCenter }
        Caption { text: "Notifications"; color: Commons.Color.menu.text; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold; anchors.verticalCenter: parent.verticalCenter }
      }
      Rectangle {
        id: statusPill
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        readonly property bool down: !center.store.ready && (!center.store.hostAvailable || center.store.snapshot.error)
        readonly property bool hot: center.store.ready && (center.rows.length > 0 || center.dnd)
        readonly property color tone: down ? Commons.Color.urgent : Commons.Color.accent
        width: Math.min(statusText.implicitWidth + Style.space(14), parent.width - headTitle.width - Style.space(8))
        height: Style.space(20)
        radius: height / 2
        color: hot || down ? Util.alpha(tone, 0.16) : center.pillFill
        border.width: Style.spacing.hairline
        border.color: hot || down ? Util.alpha(tone, 0.5) : center.hairline
        Accessible.role: Accessible.StaticText
        Accessible.name: statusText.text
        Caption {
          id: statusText
          anchors.centerIn: parent
          width: Math.min(implicitWidth, parent.width - Style.space(10))
          text: (statusPill.down ? "OFFLINE" : !center.store.ready ? "CONNECTING…"
            : (center.dnd ? "DND ON · " : "") + (center.rows.length ? center.rows.length + " · " + center.groupCount + (center.groupCount === 1 ? " APP" : " APPS") : "ALL CLEAR"))
          color: statusPill.hot || statusPill.down ? statusPill.tone : center.muted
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
      CenterButton {
        id: dndButton
        text: center.dnd ? "DND: on" : center.store.dnd === false ? "DND: off" : "Set DND"
        lit: center.dnd
        enabled: center.store.ready && !center.store.commandPending
        Accessible.name: "Toggle do not disturb"
        onClicked: center.action(center.dnd ? "dndOff" : "dndOn")
      }
      CenterButton {
        id: clearButton
        text: center.confirmingClear ? "Clear " + center.rows.length + " from Home?" : "Clear all"
        accented: center.confirmingClear
        enabled: center.store.ready && center.rows.length > 0
        Accessible.name: center.confirmingClear ? "Confirm: remove all notifications from this list" : "Remove all notifications from this list"
        onClicked: center.action(center.confirmingClear ? "confirmClear" : "requestClear")
        onActiveFocusChanged: if (!activeFocus) center.confirmingClear = false
      }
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
        keyNavigationEnabled: false
        highlightFollowsCurrentItem: false
        Accessible.role: Accessible.Tree
        Accessible.name: "Notifications, grouped by app and website"
        onActiveFocusChanged: if (activeFocus) {
          center.revealRequested(this)
          if (currentIndex < 0 && feedModel.count) center.select(0)
        }
        onContentYChanged: center.updatePinned()
        onHeightChanged: center.updatePinned()
        Keys.onPressed: function(event) {
          var index = currentIndex
          var item = index >= 0 && index < feedModel.count ? feedModel.get(index) : null
          if (event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) {
            feedWheel.scrollBy((event.key === Qt.Key_PageDown ? 1 : -1) * height * 0.8)
          } else if (!item) {
            return
          } else if (event.key === Qt.Key_Down) {
            center.select(Math.min(index + 1, feedModel.count - 1))
          } else if (event.key === Qt.Key_Up) {
            center.select(Math.max(index - 1, 0))
          } else if (event.key === Qt.Key_Home) {
            center.select(0)
          } else if (event.key === Qt.Key_End) {
            center.select(feedModel.count - 1)
          } else if (event.key === Qt.Key_Delete) {
            // A header is cleared like its ×, never by a held key sweeping
            // group after group.
            if (!item.header) center.action(event.modifiers & Qt.ShiftModifier ? "clearGroup:" + item.group : "remove:" + item.key)
            else if (!event.isAutoRepeat) center.action("clearGroup:" + item.group)
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            if (item.header) center.action((item.expanded ? "collapse:" : "expand:") + item.group)
            else if (event.key !== Qt.Key_Space && !event.isAutoRepeat) center.action("open:" + item.key)
          } else if (event.key === Qt.Key_Right) {
            // Tree keys stay in the feed: Right opens, then enters a group.
            if (item.header && !item.expanded) center.action("expand:" + item.group)
            else if (item.header && index + 1 < feedModel.count) center.select(index + 1)
          } else if (event.key === Qt.Key_Left) {
            if (!item.header || item.expanded) center.action("collapse:" + item.group)
          } else {
            return
          }
          event.accepted = true
        }
        spacing: 0
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: HomeScrollBar { onPressedChanged: if (pressed) feedWheel.stop() }
        HomeWheelScroll { id: feedWheel; flickable: feed; step: Style.space(96) }
        delegate: Item {
          id: entry
          required property var model
          required property int index
          readonly property bool header: entry.model.header
          readonly property bool selected: feed.activeFocus && entry.ListView.isCurrentItem
          // Groups are separate boxes; an open group's entries continue its box.
          readonly property real gap: entry.header && entry.index > 0 ? Style.space(6) : 0
          readonly property bool showRemove: hover.hovered || entry.selected
          readonly property var group: center.store.groups[entry.model.group]
          width: feed.width - Style.space(8)
          height: gap + (entry.header ? groupHead.implicitHeight : details.implicitHeight + Style.space(16))
          HoverHandler { id: hover }
          Item {
            id: plateClip
            y: entry.gap
            width: parent.width
            height: parent.height - entry.gap
            clip: true
            Rectangle {
              y: entry.header ? 0 : -center.plateRadius * 2
              width: parent.width
              height: parent.height - y + (entry.model.last ? 0 : center.plateRadius * 2)
              radius: center.plateRadius
              color: Qt.tint(center.plateFill, Util.alpha(Commons.Color.menu.text, hover.hovered ? 0.03 : 0))
              border.width: Style.spacing.hairline
              border.color: center.plateLine
            }
            Rectangle {
              visible: !entry.header
              x: Style.space(10); width: parent.width - Style.space(20); height: Style.spacing.hairline
              color: Util.alpha(Commons.Color.menu.text, 0.07)
            }
            Rectangle {
              anchors.fill: parent
              anchors.margins: Style.spacing.hairline
              visible: entry.selected
              radius: center.plateRadius - Style.spacing.hairline
              color: Util.alpha(Commons.Color.accent, 0.12)
              border.width: Style.spacing.hairline
              border.color: Util.alpha(Commons.Color.accent, 0.55)
            }
          }
          MouseArea {
            y: entry.gap
            width: parent.width
            height: parent.height - entry.gap
            acceptedButtons: Qt.LeftButton
            cursorShape: entry.header ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
              center.select(entry.index)
              feed.forceActiveFocus()
              if (entry.header) center.action((entry.model.expanded ? "collapse:" : "expand:") + entry.model.group)
            }
            onDoubleClicked: if (!entry.header) center.action("open:" + entry.model.key)
          }
          GroupHead {
            id: groupHead
            visible: entry.header
            y: entry.gap
            width: parent.width
            groupId: entry.header ? entry.model.group : ""
            open: entry.model.expanded
            showRemove: entry.header && entry.showRemove
            live: entry.model.live
            urgency: entry.model.urgency
            summary: entry.header ? entry.model.summary : ""
            bodyText: entry.header ? entry.model.body : ""
          }
          Rectangle {
            visible: !entry.header
            x: center.indent - Style.space(11); y: Style.space(10)
            width: Style.space(2); height: parent.height - Style.space(20); radius: width / 2
            color: entry.model.urgency === 2 ? Commons.Color.urgent : Commons.Color.accent
            opacity: entry.model.urgency === 2 ? 1 : 0.35
          }
          Column {
            id: details
            visible: !entry.header
            x: center.indent
            y: Style.space(8)
            width: parent.width - x - Style.space(36)
            spacing: Style.space(3)
            Text { width: parent.width; text: entry.model.summary; textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 3; elide: Text.ElideRight; color: Commons.Color.menu.text; font.family: Style.font.menuFamily; font.pixelSize: Style.font.bodySmall; font.weight: Font.DemiBold }
            Text { width: parent.width; visible: text.length > 0; text: entry.model.body; textFormat: Text.PlainText; wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight; color: center.muted; font.family: Style.font.menuFamily; font.pixelSize: Style.font.caption }
            Row {
              spacing: Style.space(5)
              topPadding: Style.space(1)
              Caption {
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatDateTime(new Date(entry.model.timestamp), "d MMM · HH:mm") + (entry.group && entry.group.browsers.length > 1 ? " · " + entry.model.browser.toUpperCase() : "")
                font.pixelSize: center.tiny
              }
              Tag { visible: entry.model.urgency === 2; text: "URGENT"; tone: Commons.Color.urgent; anchors.verticalCenter: parent.verticalCenter }
              Tag { visible: entry.model.live === true; text: "LIVE"; tone: Commons.Color.accent; anchors.verticalCenter: parent.verticalCenter }
              Caption { visible: entry.selected; text: "↵ open"; color: Commons.Color.accent; font.pixelSize: center.tiny; anchors.verticalCenter: parent.verticalCenter }
            }
          }
          RemoveButton {
            visible: !entry.header && entry.showRemove
            anchors.right: parent.right
            anchors.rightMargin: Style.space(9)
            y: Style.space(7)
            label: "Remove notification: " + entry.model.summary
            onClicked: { center.select(entry.index); feed.forceActiveFocus(); center.action("remove:" + entry.model.key) }
          }
          Accessible.role: Accessible.TreeItem
          Accessible.name: entry.header ? entry.model.groupLabel + ", " + entry.model.total + (entry.model.total === 1 ? " notification, " : " notifications, ") + (entry.model.expanded ? "expanded" : "collapsed")
                                        : entry.model.groupLabel + ": " + entry.model.summary + ". " + entry.model.body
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
              textFormat: Text.PlainText
              anchors.centerIn: parent
              text: center.dnd ? "󰂛" : "󰂚"
              color: center.dnd ? Commons.Color.accent : center.muted
              font.family: Style.font.menuFamily
              font.pixelSize: Style.font.body
            }
          }
          Text {
            width: parent.width
            text: !center.store.ready ? (center.store.snapshot.error || (!center.store.hostAvailable ? "Notification service unavailable.\nWaiting for Omarchy…" : "Connecting to notifications…"))
              : "All clear.\nNew notifications collect here, grouped by app and website." + (center.dnd ? "\n\nDND is on: pop-ups are paused, but notifications still land here." : "")
            textFormat: Text.PlainText
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: center.muted
            font.family: Style.font.menuFamily
            font.pixelSize: Style.font.bodySmall
          }
        }
      }
      // An open group's header stays pinned while reading its entries
      // (outside the ListView, whose children would scroll with it). The
      // next group's header pushes it up and out, like a section label.
      Item {
        x: feed.x
        y: feed.y
        z: 2
        width: feed.width - Style.space(8)
        height: pinnedHeader.height
        clip: true
        visible: center.pinnedGroup !== "" && Object.prototype.hasOwnProperty.call(center.expanded, center.pinnedGroup)
        // Opaque base first: a Rectangle's translucent border has no fill under it.
        Rectangle {
          y: center.pinnedOffset
          width: parent.width
          height: pinnedHeader.height + center.plateRadius
          radius: center.plateRadius
          color: Qt.tint(center.pinFill, center.plateFill)
          Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: "transparent"
            border.width: Style.spacing.hairline
            border.color: center.plateLine
          }
        }
        GroupHead {
          id: pinnedHeader
          y: center.pinnedOffset
          width: parent.width
          height: implicitHeight
          groupId: center.pinnedGroup
          open: true
          showRemove: false
        }
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: { feed.forceActiveFocus(); center.action("collapse:" + center.pinnedGroup) }
        }
      }
    }
    Text {
      id: warning
      width: parent.width
      visible: text.length > 0 && (!center.store.ready || center.store.snapshot.warning || center.store.commandError.length > 0 || center.notice.length > 0)
      text: center.notice || center.store.snapshot.error || center.store.commandError || (!center.store.ready ? "Waiting for the notification reader and host service." : "Some entries were skipped or the list was limited to the newest 256.")
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: center.notice ? center.muted : Commons.Color.urgent
      font.family: Style.font.menuFamily
      font.pixelSize: Style.font.caption
    }
  }
}
