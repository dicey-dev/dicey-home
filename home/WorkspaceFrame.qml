pragma ComponentBehavior: Bound
import QtQuick
import Quickshell.Hyprland
import Quickshell.Wayland

// One-shot capture of a single window, matched strictly by Hyprland address.
// An empty address disables capture. Fallback visuals belong to the parent.
Item {
  id: root

  // Snapshot address, "0x..." or bare hex. Empty disables capture.
  property string address: ""
  readonly property bool hasContent: view.count > 0 && captured

  property bool captured: false

  function normalized(value) {
    const text = String(value || "").toLowerCase()
    return text.indexOf("0x") === 0 ? text.slice(2) : text
  }

  readonly property string key: normalized(address)

  // Null unless exactly this window is mapped, so a frame can never come
  // from a different window.
  readonly property var source: {
    if (key === "") return null
    const list = Hyprland.toplevels.values
    for (let i = 0; i < list.length; ++i) {
      if (normalized(list[i].address) === key) return list[i].wayland
    }
    return null
  }

  // Rebuilt only when the source changes, so the old frame is dropped
  // instead of shown under the new window.
  readonly property var sources: source ? [source] : []
  onSourcesChanged: captured = false

  Repeater {
    id: view
    model: root.sources

    ScreencopyView {
      required property var modelData
      anchors.fill: parent
      captureSource: modelData
      live: false
      onHasContentChanged: root.captured = hasContent
      Component.onDestruction: root.captured = false
    }
  }
}
