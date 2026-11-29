import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons

// Minimal 4px instrument scrollbar: no track, a translucent rounded thumb
// that brightens while hovered or dragged. Hidden when nothing scrolls.
ScrollBar {
  id: bar
  property color tone: Commons.Color.menu.text
  policy: ScrollBar.AsNeeded
  padding: Style.space(1)
  minimumSize: 0.12
  implicitWidth: Style.space(4) + leftPadding + rightPadding
  background: Item {}
  contentItem: Rectangle {
    implicitWidth: Style.space(4)
    implicitHeight: Style.space(24)
    radius: width / 2
    color: Util.alpha(bar.tone, bar.pressed ? 0.5 : bar.hovered ? 0.36 : 0.2)
    opacity: bar.size < 1 ? 1 : 0
    Behavior on color { ColorAnimation { duration: 120 } }
  }
}
