import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons

// Compact pill used by the redesigned Home. Neutral, "on" (soft accent) and
// accented (solid accent) looks keep their contrast on glass and solid modes.
Button {
  id: pill
  property bool accented: false
  property bool lit: false
  property color fill: Util.alpha(Commons.Color.menu.text, 0.06)
  property color hairline: Util.alpha(Commons.Color.menu.text, 0.14)
  property color foreground: Commons.Color.menu.text
  property real pillHeight: Style.space(26)
  property real pillRadius: Style.space(6)
  property int fontSize: Style.font.caption
  property bool bold: true
  readonly property color accentInk: luminance(Commons.Color.accent) > 0.18 ? "#080b06" : "#fafaf2"
  function luminance(color) {
    function linear(value) { return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4) }
    return linear(color.r) * 0.2126 + linear(color.g) * 0.7152 + linear(color.b) * 0.0722
  }
  implicitHeight: pillHeight
  implicitWidth: Math.max(pillHeight, label.implicitWidth + leftPadding + rightPadding)
  leftPadding: Style.space(9)
  rightPadding: Style.space(9)
  topPadding: 0
  bottomPadding: 0
  focusPolicy: Qt.StrongFocus
  opacity: enabled ? 1 : 0.4
  Accessible.name: text
  background: Rectangle {
    radius: pill.pillRadius
    color: pill.accented ? Commons.Color.accent
      : pill.lit ? Util.alpha(Commons.Color.accent, pill.hovered ? 0.28 : 0.18)
      : pill.hovered || pill.down ? Qt.tint(pill.fill, Util.alpha(Commons.Color.menu.text, 0.06)) : pill.fill
    border.width: Style.spacing.hairline
    border.color: pill.activeFocus ? Commons.Color.accent
      : pill.accented ? Commons.Color.accent
      : pill.lit ? Util.alpha(Commons.Color.accent, 0.5)
      : pill.hovered ? Util.alpha(Commons.Color.menu.text, 0.26) : pill.hairline
  }
  contentItem: Text {
    id: label
    text: pill.text
    textFormat: Text.PlainText
    elide: Text.ElideRight
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    font.family: Style.font.menuFamily
    font.pixelSize: pill.fontSize
    font.weight: pill.bold ? Font.DemiBold : Font.Normal
    color: pill.accented ? pill.accentInk : pill.lit ? Commons.Color.accent : pill.foreground
  }
}
