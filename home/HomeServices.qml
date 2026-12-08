import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

Item {
  id: services
  property bool active: false
  // Paused keeps the last snapshot and history on screen but stops sampling.
  property bool paused: false
  // Seconds between activity.py samples; the console offers 1.2s and 2.5s.
  property real pollInterval: 1.2
  readonly property bool sampling: sampler.running
  readonly property int historyLength: 60
  property var metrics: ({})
  property double sampledAt: 0
  property var cpuHistory: []
  property string selectedPlayer: ""
  // Global Omarchy theme state. wallpaperRevision cache-busts the blurred
  // wallpaper when the target behind current/background changes (in or outside Home).
  property var themes: []
  property string currentTheme: ""
  property string pendingTheme: ""
  property int wallpaperRevision: 0
  property string wallpaperPath: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/current/background"
  property string wallpaperStamp: ""
  property bool wallpaperProbed: false
  property bool wallpaperProbePending: false
  Component.onCompleted: probeWallpaper()
  onActiveChanged: if (active) refreshThemes()
  onPollIntervalChanged: restartSampler()
  // Toggling a flag (rather than assigning sampler.running) keeps the
  // running binding intact while the helper restarts with the new interval.
  property bool restarting: false
  function restartSampler() {
    if (!sampler.running) return
    restarting = true
    Qt.callLater(function() { services.restarting = false })
  }
  function probeWallpaper() {
    if (!wallpaperPath) return
    if (wallpaperProbe.running) { wallpaperProbePending = true; return }
    wallpaperProbe.running = true
  }
  function refreshThemes() {
    if (!themeList.running) themeList.running = true
    if (!themeCurrent.running) themeCurrent.running = true
    probeWallpaper()
  }
  function setGlobalTheme(name) {
    var theme = String(name || "").trim()
    if (!theme || themes.length && themes.indexOf(theme) < 0 || themeSetter.running) return false
    pendingTheme = theme
    currentTheme = theme
    themeSetter.command = ["omarchy-theme-set", theme]
    themeSetter.running = true
    return true
  }
  function cycleTheme(step) {
    if (!themes.length) return false
    var index = themes.indexOf(currentTheme)
    return setGlobalTheme(themes[(index + (step || 1) + themes.length) % themes.length])
  }
  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("../activity.py")).slice(7))
  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property var player: {
    var fallback = null
    var rank = -1
    for (var i = 0; i < players.length; i++) {
      var current = players[i]
      if (!current) continue
      // Playing beats Paused beats Stopped, so a stopped player never hides an active one.
      var score = current.isPlaying ? 2 : (current.playbackState !== MprisPlaybackState.Stopped ? 1 : 0)
      if (score > 0 && selectedPlayer && current.dbusName === selectedPlayer) return current
      if (score > rank) { fallback = current; rank = score }
    }
    return fallback
  }
  function cyclePlayer() {
    if (!players.length) return false
    var index = players.indexOf(player)
    selectedPlayer = players[(index + 1) % players.length].dbusName
    return true
  }
  // Repeat cycles off -> playlist -> track -> off, like most players' buttons.
  readonly property var loopNames: ({none: MprisLoopState.None, track: MprisLoopState.Track, playlist: MprisLoopState.Playlist})
  function loopName(state) { return state === MprisLoopState.Track ? "track" : state === MprisLoopState.Playlist ? "playlist" : "none" }
  function media(action) {
    if (!player) return false
    if (action === "playPause" && player.canTogglePlaying) player.togglePlaying()
    else if (action === "next" && player.canGoNext) player.next()
    else if (action === "previous" && player.canGoPrevious) player.previous()
    else if (action === "shuffle" && player.canControl && player.shuffleSupported) player.shuffle = !player.shuffle
    else if (action === "loop" && player.canControl && player.loopSupported)
      player.loopState = player.loopState === MprisLoopState.None ? MprisLoopState.Playlist
        : player.loopState === MprisLoopState.Playlist ? MprisLoopState.Track : MprisLoopState.None
    else if (action.indexOf("loop:") === 0 && player.canControl && player.loopSupported && Object.prototype.hasOwnProperty.call(loopNames, action.slice(5)))
      player.loopState = loopNames[action.slice(5)]
    else return false
    return true
  }
  function seek(value) {
    if (!player || !player.canSeek || !player.positionSupported) return false
    player.position = Math.max(0, Math.min(value, player.length))
    return true
  }
  function volume(value) { Quickshell.execDetached(["python3", "-B", helper, "--volume", String(Math.round(Math.max(0, Math.min(100, value))))]) }
  function mute() { Quickshell.execDetached(["python3", "-B", helper, "--mute"]) }
  Process {
    id: sampler
    command: ["python3", "-B", services.helper, "--watch", "--interval", String(services.pollInterval)]
    running: services.active && !services.paused && !services.restarting
    stdout: SplitParser {
      onRead: function(line) {
        var snapshot
        try { snapshot = JSON.parse(line) } catch (error) { return }
        services.metrics = snapshot
        services.sampledAt = Date.now()
        if (snapshot.cpu !== null) {
          var history = services.cpuHistory.slice(-(services.historyLength - 1))
          history.push(snapshot.cpu)
          services.cpuHistory = history
        }
      }
    }
  }
  Process {
    id: themeList
    command: ["omarchy-theme-list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var names = text.split("\n").map(function(line) { return line.trim() }).filter(function(line) { return line.length > 0 })
        if (names.length) services.themes = names
      }
    }
  }
  Process {
    id: themeCurrent
    command: ["omarchy-theme-current"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var name = text.trim()
        if (name && name !== "Unknown" && !themeSetter.running) services.currentTheme = name
      }
    }
  }
  Process {
    id: wallpaperProbe
    command: ["stat", "-L", "-c", "%d:%i:%y", services.wallpaperPath]
    stdout: StdioCollector { id: wallpaperOut; waitForEnd: true }
    onExited: function(code) {
      var stamp = code === 0 ? wallpaperOut.text.trim() : ""
      if (services.wallpaperProbed && services.wallpaperStamp !== stamp) services.wallpaperRevision++
      services.wallpaperStamp = stamp
      services.wallpaperProbed = true
      if (services.wallpaperProbePending) {
        services.wallpaperProbePending = false
        Qt.callLater(services.probeWallpaper)
      }
    }
  }
  Process {
    id: themeSetter
    onExited: function(code) {
      if (code !== 0) console.warn("Dicey Home: omarchy-theme-set failed for", services.pendingTheme)
      services.pendingTheme = ""
      services.refreshThemes()
    }
  }
  Timer {
    interval: 1000
    repeat: true
    running: services.active && services.player && services.player.isPlaying
    onTriggered: if (services.player) services.player.positionChanged()
  }
}
