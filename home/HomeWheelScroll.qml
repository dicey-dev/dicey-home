import QtQuick
import qs.Commons

// Smooth mouse-wheel easing + 1:1 touchpad scrolling for Flickable views.
WheelHandler {
  id: wheel
  required property Flickable flickable
  property real step: Style.space(96)
  property int duration: 150
  property real targetY: 0
  readonly property bool active: anim.running || touchpadIdle.running

  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
  target: null

  function clamp(y) {
    if (!flickable) return 0
    var bottom = flickable.originY + Math.max(0, flickable.contentHeight - flickable.height)
    return Math.max(flickable.originY, Math.min(bottom, y))
  }
  function stop() {
    anim.stop()
    touchpadIdle.stop()
    if (flickable) targetY = flickable.contentY
  }
  function scrollTo(y) {
    if (!flickable) return false
    var nextY = clamp(y)
    if (Math.abs(nextY - flickable.contentY) < 0.5 && !anim.running) return false
    touchpadIdle.stop()
    targetY = nextY
    anim.from = flickable.contentY
    anim.to = nextY
    anim.restart()
    return true
  }
  function scrollBy(delta) {
    if (!flickable) return false
    var base = anim.running ? targetY : flickable.contentY
    return scrollTo(base + delta)
  }

  readonly property NumberAnimation anim: NumberAnimation {
    target: wheel.flickable
    property: "contentY"
    duration: wheel.duration
    easing.type: Easing.OutCubic
  }
  readonly property Timer touchpadIdle: Timer {
    interval: 180
    repeat: false
  }
  readonly property Connections dragWatcher: Connections {
    target: wheel.flickable
    function onDraggingChanged() { if (wheel.flickable && wheel.flickable.dragging) wheel.stop() }
  }

  onWheel: function(event) {
    if (!flickable || flickable.contentHeight <= flickable.height + 1) {
      event.accepted = false
      return
    }
    var factor = Style.touchpadScrollFactor || 3.0
    if (event.pixelDelta.y !== 0) {
      anim.stop()
      touchpadIdle.restart()
      var nextPixelY = clamp(flickable.contentY - event.pixelDelta.y * factor)
      targetY = nextPixelY
      flickable.contentY = nextPixelY
      event.accepted = true
      return
    }
    if (event.angleDelta.y === 0) {
      event.accepted = false
      return
    }
    scrollBy(-(event.angleDelta.y / 120) * step)
    event.accepted = true
  }
}
