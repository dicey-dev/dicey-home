import QtQuick
import Quickshell
import Quickshell.Io

// Owns the `workspaces.py --watch` helper while Home is open: newline-delimited
// v1 snapshots arrive on stdout, JSON action requests go out on stdin and their
// results are matched back to the caller by `rid`. The helper runs only while
// `active`, so closing Home stops it (SIGTERM) and nothing polls in the
// background. DICEY_WORKSPACES_FIXTURE swaps the live Hyprland IPC for a fixture
// file, in which case actions are dry runs.
Item {
  id: service
  property bool active: false
  readonly property string fixture: Quickshell.env("DICEY_WORKSPACES_FIXTURE") || ""
  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("../workspaces.py")).slice(7))
  property var snapshot: ({})
  // A usable snapshot has arrived since the helper started.
  property bool ready: false
  // "" while healthy; the helper's error code otherwise (e.g. ipc-unavailable).
  property string error: ""
  property int pending: 0
  property var lastResult: null
  property int snapshots: 0
  property int nextRid: 0
  property var callbacks: ({})
  readonly property bool running: watcher.running

  signal result(var value)

  function request(op, args, onDone) {
    if (!watcher.running) {
      var offline = {type: "result", id: null, ok: false, error: "offline", newWorkspace: null}
      lastResult = offline
      if (onDone) onDone(offline)
      return -1
    }
    nextRid++
    var message = {rid: nextRid, op: op}
    for (var key in args || {}) if (key !== "rid" && key !== "op") message[key] = args[key]
    if (onDone) callbacks[nextRid] = onDone
    pending++
    watcher.write(JSON.stringify(message) + "\n")
    return nextRid
  }
  function settle(value) {
    var done = value.id !== null && value.id !== undefined ? callbacks[value.id] : null
    if (value.id !== null && value.id !== undefined) delete callbacks[value.id]
    pending = Math.max(0, pending - 1)
    lastResult = value
    result(value)
    if (done) done(value)
  }
  function failAll(code) {
    var waiting = callbacks
    callbacks = ({})
    pending = 0
    for (var id in waiting) {
      var value = {type: "result", id: Number(id), ok: false, error: code, newWorkspace: null}
      lastResult = value
      if (waiting[id]) waiting[id](value)
    }
  }

  Process {
    id: watcher
    command: service.fixture ? ["python3", "-B", service.helper, "--watch", "--fixture", service.fixture]
      : ["python3", "-B", service.helper, "--watch"]
    running: service.active
    stdinEnabled: true
    onRunningChanged: if (!running) { service.ready = false; service.failAll("offline") }
    stdout: SplitParser {
      onRead: function(line) {
        var value
        try { value = JSON.parse(line) } catch (error) { return }
        if (!value || typeof value !== "object") return
        if (value.type === "result") { service.settle(value); return }
        if (value.type !== "snapshot") return
        if (value.ok === false) {
          service.error = String(value.error || "ipc-unavailable")
          return
        }
        service.error = ""
        service.ready = true
        service.snapshots++
        service.snapshot = value
      }
    }
  }
}
