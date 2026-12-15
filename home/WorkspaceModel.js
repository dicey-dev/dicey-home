// Pure helpers for the 04 / WORKSPACES console. Everything here is a function of
// a workspaces.py v1 snapshot plus plain numbers, so it runs unchanged in QML
// (`import "WorkspaceModel.js" as WorkspaceModel`) and in node for tests.
//
// Geometry: snapshot windows carry global logical (x, y, w, h); monitors carry
// logical origin and size. A "stage" is the rectangle a monitor is drawn into.

var SLOTS = 10
var MODES = ["dwindle", "floating", "scrolling"]
var GLYPHS = {dwindle: "󱓻", scrolling: "󰝥", floating: "󰔶"}
var MODE_NAMES = {dwindle: "Tiling", scrolling: "Scrolling", floating: "Floating"}

// Lane geometry (px). A lane is header + stage + filmstrip; a compact lane in
// focus mode is one slim chip strip (name + tab chips), `compact` px tall, so
// the selected lane's stage keeps at least `minStage` px even at 1366×768.
var LANE = {header: 26, tabs: 74, shortTabs: 56, gap: 10, minStage: 96, minLaneWidth: 360, compact: 30, compactGap: 6}
// Tab geometry: one caption below each aspect-fit miniature.
// A tab grows to its measured content (slot + up to 16 full-width chars) up to `fit` px.
var TAB = {min: 92, max: 120, gap: 6, plus: 32, fit: 320}
var LABEL_MAX = 16
var LABELS_MAX = 40
var EDGE_TOLERANCE = 2

// Qt key codes and modifiers, duplicated so node tests need no Qt.
var Key = {Escape: 0x01000000, Tab: 0x01000001, Backtab: 0x01000002, Backspace: 0x01000003, Return: 0x01000004,
  Enter: 0x01000005, Delete: 0x01000007, Left: 0x01000012, Up: 0x01000013, Right: 0x01000014, Down: 0x01000015,
  F2: 0x01000031, Space: 0x20, BracketLeft: 0x5b, BracketRight: 0x5d,
  F: 0x46, G: 0x47, L: 0x4c, N: 0x4e, P: 0x50, R: 0x52, S: 0x53, T: 0x54, W: 0x57}
var Mod = {Shift: 0x02000000, Control: 0x04000000, Alt: 0x08000000, Meta: 0x10000000}

function num(value, fallback) {
  var number = Number(value)
  return isFinite(number) ? number : (fallback === undefined ? 0 : fallback)
}

// Logical size of a monitor mode: scaled, and swapped for 90°/270° transforms.
function logicalSize(width, height, scale, transform) {
  var s = num(scale, 1) || 1
  var w = Math.round(num(width) / s), h = Math.round(num(height) / s)
  return num(transform) % 2 ? {width: h, height: w} : {width: w, height: h}
}

function modeGlyph(mode) { return GLYPHS[mode] || GLYPHS.dwindle }
function modeName(mode) { return MODE_NAMES[mode] || MODE_NAMES.dwindle }

function monitorByName(snapshot, name) {
  var list = snapshot && snapshot.monitors || []
  for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i]
  return null
}
function workspaceById(snapshot, id) {
  var list = snapshot && snapshot.workspaces || []
  for (var i = 0; i < list.length; i++) if (list[i].id === id) return list[i]
  return null
}

// One lane per monitor in snapshot order (reading order). `here` marks the
// monitor Home itself is shown on. `drafts` are Home-only empty workspaces
// (see normalizeDrafts); `previews` maps a monitor to the workspace Home shows
// on its stage, which never has to be the one live on the monitor.
function lanes(snapshot, homeMonitor, labels, drafts, previews) {
  var monitors = snapshot && snapshot.ok !== false && snapshot.monitors || []
  var result = []
  var own = normalizeDrafts(snapshot, drafts)
  for (var i = 0; i < monitors.length; i++) {
    var m = monitors[i], active = workspaceById(snapshot, m.activeWorkspace)
    result.push({index: i, name: m.name, description: m.description || "", monitor: m,
      here: m.name === homeMonitor, focused: !!m.focused, block: m.block,
      resolution: m.width + "×" + m.height, activeWorkspace: m.activeWorkspace,
      preview: previewFor(snapshot, previews, own, m.name),
      mode: active ? active.mode : "dwindle", chip: modeName(active ? active.mode : "dwindle"),
      special: m.special || "", tabs: tabs(snapshot, m.name, labels, own), nextSlot: nextFreeSlot(snapshot, m.name, own)})
  }
  return result
}

// ---------------------------------------------------------------- ordering
// The one display-number projection (workspaces.py `display_number` is the
// same rule): an own-block workspace shows its slot (1..10), a guest or an
// out-of-block workspace its raw id, a named workspace no number (null).
// Tabs, "All" headers, kickers, the stage band and Send-to keycaps all read
// it, so the same workspace never shows two different numbers.
function displayNumber(workspace, monitorBlock) {
  if (!workspace || !(num(workspace.id) >= 1)) return null
  var id = num(workspace.id)
  var own = workspace.slot !== null && workspace.slot !== undefined && !workspace.guest
    && (monitorBlock === undefined || monitorBlock === null || Math.floor((id - 1) / SLOTS) === monitorBlock)
  return own ? num(workspace.slot) : id
}
// Bare name of a named workspace ("name:notes" or "notes" -> "notes").
function namedLabel(workspace) { return String(workspace && workspace.name || "").replace(/^name:/, "") }
// What a workspace is called on screen: its display number, else (named) its name.
function displayText(workspace, monitorBlock) {
  var n = displayNumber(workspace, monitorBlock)
  return n === null ? namedLabel(workspace) : String(n)
}
// Workspaces always read by their displayed number (1, 2, … 10, never
// "1, 10, 2" or insertion order); ties break on the numeric id, then lane
// (monitor reading order, `lane`); named workspaces go last, alphabetically.
function compareWorkspaces(a, b) {
  var an = a.order === undefined ? displayNumber(a) : a.order, bn = b.order === undefined ? displayNumber(b) : b.order
  if ((an === null) !== (bn === null)) return an === null ? 1 : -1
  if (an !== null && an !== bn) return an - bn
  if (an !== null && num(a.id) !== num(b.id)) return num(a.id) - num(b.id)
  if (an !== null) return num(a.lane) - num(b.lane)
  var x = namedLabel(a), y = namedLabel(b)
  return x < y ? -1 : x > y ? 1 : num(a.lane) - num(b.lane) || num(a.id) - num(b.id)
}

// ---------------------------------------------------------------- drafts
// A draft is an empty workspace that only exists in Home: `+` / N reserves the
// lowest free slot of a monitor without touching Hyprland (which would switch
// the monitor and destroy the empty workspace as soon as it is left). A draft
// is a normal preview and drop target; moving a window onto it creates the
// real workspace, and the draft drops out once a snapshot shows that id.
function draftValid(snapshot, draft) {
  if (!draft || typeof draft !== "object") return false
  var monitor = monitorByName(snapshot, draft.monitor), id = Math.floor(num(draft.id, 0))
  if (!monitor || id < 1 || id !== num(draft.id, 0) || Math.floor((id - 1) / SLOTS) !== monitor.block) return false
  return !workspaceById(snapshot, id)
}
function normalizeDrafts(snapshot, drafts) {
  var result = [], seen = {}
  var list = Array.isArray(drafts) ? drafts : []
  for (var i = 0; i < list.length; i++) {
    var d = list[i]
    if (!draftValid(snapshot, d) || seen[d.id]) continue
    seen[d.id] = true
    var item = {id: d.id, monitor: d.monitor, slot: (d.id - 1) % SLOTS + 1}
    // A draft's label lives on the draft only (never persisted while it is a
    // draft): set means "use this", even "" (cleared); unset means "use the
    // persisted label of that id", e.g. a real workspace Home retained.
    if (typeof d.label === "string") item.label = normalizeLabel(d.label)
    result.push(item)
  }
  result.sort(function(a, b) { return a.id - b.id })
  return result
}
function draftById(drafts, id) {
  var list = Array.isArray(drafts) ? drafts : []
  for (var i = 0; i < list.length; i++) if (list[i] && list[i].id === id) return list[i]
  return null
}
// Reserve the lowest free slot of `monitorName` (real and draft workspaces both
// count). Returns {drafts, id, slot} or {drafts, error: "full"|"stale"}.
function addDraft(snapshot, drafts, monitorName, slot) {
  var own = normalizeDrafts(snapshot, drafts), monitor = monitorByName(snapshot, monitorName)
  if (!monitor) return {drafts: own, error: "stale"}
  var s = slot === undefined || slot === null ? nextFreeSlot(snapshot, monitorName, own) : Math.floor(num(slot))
  if (!s || s < 1 || s > SLOTS) return {drafts: own, error: "full"}
  var id = monitor.block * SLOTS + s
  if (workspaceById(snapshot, id)) return {drafts: own, error: "exists", id: id, slot: s}
  if (!draftById(own, id)) own = normalizeDrafts(snapshot, own.concat([{id: id, monitor: monitorName}]))
  return {drafts: own, id: id, slot: s}
}
function removeDraft(snapshot, drafts, id) {
  return normalizeDrafts(snapshot, (Array.isArray(drafts) ? drafts : []).filter(function(d) { return d && d.id !== id }))
}
// Own-block workspaces Hyprland dropped while Home is open: every workspace of
// `previous` (id -> {id, monitor, guest, slot}, the last snapshot's) that is
// gone now, had a slot in its monitor's block, sits on a monitor that is still
// there and has no window left. Home keeps them as drafts (empty tabs), so a
// tab never vanishes under the user, whatever lane tab they are viewing, and
// whether the workspace was empty already or just lost its last window.
// `excluded` (id -> true) are workspaces Home itself moved to another monitor.
function retainVanished(previous, snapshot, excluded) {
  var result = [], ids = previous && typeof previous === "object" ? Object.keys(previous) : []
  var windows = snapshot && snapshot.windows || [], occupied = {}
  for (var w = 0; w < windows.length; w++) if (!windows[w].special) occupied[windows[w].workspace] = true
  for (var i = 0; i < ids.length; i++) {
    var gone = previous[ids[i]]
    if (!gone || !(num(gone.id) >= 1) || gone.guest || !gone.slot || occupied[gone.id]) continue
    if (excluded && excluded[gone.id]) continue
    var draft = {id: gone.id, monitor: gone.monitor}
    if (draftValid(snapshot, draft)) result.push(draft)
  }
  result.sort(function(a, b) { return a.id - b.id })
  return result
}
// Rename a draft locally. Returns the new list (unchanged when `id` is no draft).
function setDraftLabel(drafts, id, value) {
  return (Array.isArray(drafts) ? drafts : []).map(function(d) {
    if (!d || d.id !== id) return d
    var copy = {}
    for (var key in d) copy[key] = d[key]
    copy.label = normalizeLabel(value)
    return copy
  })
}
// Drafts that just became real workspaces on their own monitor and carry a
// local label: [{id, label}] to persist now (the draft itself then drops out).
function promotedLabels(snapshot, drafts) {
  var result = [], list = Array.isArray(drafts) ? drafts : []
  for (var i = 0; i < list.length; i++) {
    var d = list[i], ws = d ? workspaceById(snapshot, d.id) : null
    if (ws && ws.monitor === d.monitor && typeof d.label === "string") result.push({id: d.id, label: normalizeLabel(d.label)})
  }
  return result
}
// Label a draft shows: its local one when set, else the persisted one.
function draftLabel(draft, labels) {
  if (!draft) return ""
  if (typeof draft.label === "string") return draft.label
  var names = normalizeLabels(labels)
  return names[String(draft.id)] || ""
}

// ---------------------------------------------------------------- preview
// The workspace Home shows on a monitor's stage: the user's local preview when
// it is still a real workspace on that monitor or one of its drafts, else the
// workspace live on the monitor. Previewing never switches Hyprland.
function previewFor(snapshot, previews, drafts, monitorName) {
  var monitor = monitorByName(snapshot, monitorName)
  if (!monitor) return 0
  var id = previews && typeof previews === "object" ? previews[monitorName] : undefined
  if (id !== undefined && id !== null) {
    var ws = workspaceById(snapshot, id)
    if (ws && ws.monitor === monitorName) return id
    var d = draftById(drafts, id)
    if (d && d.monitor === monitorName && !ws) return id
  }
  return monitor.activeWorkspace
}
function setPreview(previews, monitorName, id) {
  var result = {}
  if (previews && typeof previews === "object") for (var key in previews) result[key] = previews[key]
  if (monitorName) result[monitorName] = id
  return result
}

// Fit a w×h aspect inside a box, centred.
function fit(boxWidth, boxHeight, width, height) {
  if (boxWidth <= 0 || boxHeight <= 0 || width <= 0 || height <= 0) return {x: 0, y: 0, width: 0, height: 0}
  var scale = Math.min(boxWidth / width, boxHeight / height)
  var w = Math.floor(width * scale), h = Math.floor(height * scale)
  return {x: Math.floor((boxWidth - w) / 2), y: Math.floor((boxHeight - h) / 2), width: w, height: h}
}

function laneBox(index, x, y, width, height, monitor, compact, hug) {
  // QML insets the stage by 2px below the header; mirror it so tests measure
  // the stage the view really draws.
  // Shrink the filmstrip on short multi-monitor desks to leave room for
  // both the minimum stage and the inspector controls below it.
  var available = height - LANE.header - 2
  var tabHeight = Math.max(LANE.shortTabs, Math.min(LANE.tabs, available - LANE.minStage))
  var stageHeight = compact ? 0 : Math.max(0, available - tabHeight)
  var mw = monitor ? monitor.width : 16, mh = monitor ? monitor.height : 9
  var stage = compact ? {x: 0, y: 0, width: 0, height: 0}
    : fit(width - 16, stageHeight, mw, mh)
  var boxHeight = height
  if (!compact && hug && stage.height > 0 && stage.height < stageHeight) {
    // Keep up to 1 extra px when width-limited height floored down, so QML's
    // re-fit inside stageArea keeps the full width instead of shrinking 1–2 px.
    var tightStage = Math.min(stageHeight, Math.max(stage.height, Math.ceil(stage.width * mh / Math.max(1, mw))))
    boxHeight = LANE.header + 2 + tightStage + tabHeight
    stage = {x: stage.x, y: Math.floor((tightStage - stage.height) / 2), width: stage.width, height: stage.height}
  }
  if (!compact) { stage.x += 8; stage.y += LANE.header + 2 }
  var tabs = compact ? {y: 0, height: boxHeight, width: width} : {y: boxHeight - tabHeight, height: tabHeight, width: width}
  return {index: index, x: x, y: y, width: width, height: boxHeight, compact: compact, stage: stage, tabs: tabs}
}

// Smallest stage area of an arrangement, or -1 when a stage is too short.
function stageScore(boxes, widthNeeded) {
  var worst = Infinity
  for (var i = 0; i < boxes.length; i++) {
    var s = boxes[i].stage
    if (s.height < LANE.minStage || boxes[i].width < widthNeeded) return -1
    worst = Math.min(worst, s.width * s.height)
  }
  return worst
}

// Arrange lanes in the console box (width × height). One monitor fills it;
// two sit side by side or stacked, whichever gives the smaller stage more
// area; three or more (or two that do not fit) use focus mode: the selected
// lane gets the stage and the others collapse to compact header + tab rows in
// a strip along the bottom. Lanes hug their fitted stage height instead of
// leaving vertical padding above and below the preview; `height` is the used
// height (<= the box height). Nothing ever overflows the box.
function laneLayout(monitors, width, height, selected) {
  var list = monitors || [], count = list.length
  var W = Math.max(0, Math.floor(num(width))), H = Math.max(0, Math.floor(num(height)))
  if (!count) return {mode: "empty", lanes: [], width: W, height: H}
  var pick = Math.max(0, Math.min(count - 1, Math.floor(num(selected))))
  if (count === 1) {
    var only = laneBox(0, 0, 0, W, H, list[0], false, true)
    return {mode: "single", lanes: [only], width: W, height: only.height, selected: 0}
  }
  if (count === 2) {
    var half = Math.floor((W - LANE.gap) / 2), tall = Math.floor((H - LANE.gap) / 2)
    var row = [laneBox(0, 0, 0, half, H, list[0], false, true), laneBox(1, half + LANE.gap, 0, W - half - LANE.gap, H, list[1], false, true)]
    var stack = [laneBox(0, 0, 0, W, tall, list[0], false, true), laneBox(1, 0, tall + LANE.gap, W, H - tall - LANE.gap, list[1], false, true)]
    var rowScore = stageScore(row, LANE.minLaneWidth), stackScore = stageScore(stack, 0)
    if (rowScore > 0 || stackScore > 0) {
      if (rowScore >= stackScore) {
        // When lanes have meaningful vertical mismatch (e.g. mixed aspect ratios
        // on a tall screen), share width proportionally within minLaneWidth so
        // both stages reach matching heights without vertical dead space.
        if (Math.abs(row[0].height - row[1].height) > 20) {
          var usableW = W - LANE.gap
          var r0 = (list[0].width || 16) / Math.max(1, list[0].height || 9)
          var r1 = (list[1].width || 16) / Math.max(1, list[1].height || 9)
          var w0 = Math.max(LANE.minLaneWidth, Math.min(usableW - LANE.minLaneWidth, Math.round((usableW - 32) * r0 / (r0 + r1)) + 16))
          var balanced = [laneBox(0, 0, 0, w0, H, list[0], false, true), laneBox(1, w0 + LANE.gap, 0, usableW - w0, H, list[1], false, true)]
          var balancedScore = stageScore(balanced, LANE.minLaneWidth)
          if (balancedScore > 0 && ((row[0].height < H && row[1].height < H) || balancedScore >= rowScore)) row = balanced
        }
        var rowH = Math.max(row[0].height, row[1].height)
        if (row[0].height !== rowH) row[0] = laneBox(0, row[0].x, 0, row[0].width, rowH, list[0], false, false)
        if (row[1].height !== rowH) row[1] = laneBox(1, row[1].x, 0, row[1].width, rowH, list[1], false, false)
        return {mode: "row", lanes: row, width: W, height: rowH, selected: pick}
      }
      stack[1].y = stack[0].height + LANE.gap
      return {mode: "stack", lanes: stack, width: W, height: stack[0].height + LANE.gap + stack[1].height, selected: pick}
    }
  }
  var compactHeight = LANE.compact
  var others = count - 1, mainHeight = Math.max(0, H - compactHeight - LANE.compactGap)
  var main = laneBox(pick, 0, 0, W, mainHeight, list[pick], false, true)
  var cell = Math.floor((W - LANE.compactGap * (others - 1)) / others)
  var boxes = [], k = 0
  for (var i = 0; i < count; i++) {
    if (i === pick) { boxes.push(main); continue }
    var x = k * (cell + LANE.compactGap)
    boxes.push(laneBox(i, x, main.height + LANE.compactGap, k === others - 1 ? W - x : cell, compactHeight, list[i], true, false))
    k++
  }
  return {mode: "focus", lanes: boxes, width: W, height: main.height + LANE.compactGap + compactHeight, selected: pick}
}

// Desk height the console must keep for `count` monitors: one full lane with a
// minimum stage, plus the compact strip when there are others.
function deskMinimum(count) {
  var stage = LANE.header + LANE.minStage + 2
  return stage + (count > 1 ? LANE.shortTabs + LANE.compact + LANE.compactGap : LANE.tabs)
}

// Project a window onto a stage of `stage.width × stage.height` drawn for
// `monitor`. Scrolling layouts put columns past the monitor edges: those are
// clipped to the stage (`clipped`) or reported `offscreen` with the side.
function project(window, monitor, stage) {
  var mw = Math.max(1, num(monitor && monitor.width, 1)), mh = Math.max(1, num(monitor && monitor.height, 1))
  var sx = num(stage && stage.width) / mw, sy = num(stage && stage.height) / mh
  var x = num(window.x) - num(monitor && monitor.x), y = num(window.y) - num(monitor && monitor.y)
  var w = Math.max(0, num(window.w)), h = Math.max(0, num(window.h))
  if (window.fullscreen >= 2) { x = 0; y = 0; w = mw; h = mh }
  else if (window.fullscreen === 1 && monitor && monitor.reserved) {
    var r = monitor.reserved
    x = num(r[0]); y = num(r[1]); w = mw - num(r[0]) - num(r[2]); h = mh - num(r[1]) - num(r[3])
  }
  var left = Math.max(0, x), top = Math.max(0, y), right = Math.min(mw, x + w), bottom = Math.min(mh, y + h)
  var offscreen = right - left <= EDGE_TOLERANCE || bottom - top <= EDGE_TOLERANCE
  var clipped = !offscreen && (x < -EDGE_TOLERANCE || y < -EDGE_TOLERANCE || x + w > mw + EDGE_TOLERANCE || y + h > mh + EDGE_TOLERANCE)
  var side = ""
  if (offscreen) side = x + w <= EDGE_TOLERANCE ? "left" : x >= mw - EDGE_TOLERANCE ? "right" : y + h <= EDGE_TOLERANCE ? "top" : "bottom"
  else if (clipped) side = x < -EDGE_TOLERANCE ? "left" : x + w > mw + EDGE_TOLERANCE ? "right" : ""
  var visible = w * h > 0 ? Math.max(0, right - left) * Math.max(0, bottom - top) / (w * h) : 0
  return {x: offscreen ? 0 : left * sx, y: offscreen ? 0 : top * sy,
    width: offscreen ? 0 : (right - left) * sx, height: offscreen ? 0 : (bottom - top) * sy,
    // The hit target is clipped, but a capture must keep the original scale.
    frame: clipped ? {x: (x - left) * sx, y: (y - top) * sy, width: w * sx, height: h * sy} : null,
    clipped: clipped, offscreen: offscreen, side: side, visible: Math.round(visible * 1000) / 1000,
    clipLeft: !offscreen && x < -EDGE_TOLERANCE, clipRight: !offscreen && x + w > mw + EDGE_TOLERANCE,
    fullscreen: window.fullscreen >= 2, maximized: window.fullscreen === 1}
}

function windowsOn(snapshot, workspaceId) {
  var list = snapshot && snapshot.windows || [], result = []
  for (var i = 0; i < list.length; i++) if (!list[i].special && list[i].workspace === workspaceId) result.push(list[i])
  return result
}

// Scrolling columns of a workspace on `monitor`: tiled, visible windows grouped
// by x. Returns columns (with visibility), hidden-column counts per edge for the
// `◂ n` / `n ▸` badges, and the strip rail (segments and viewport in 0..1).
function columns(windows, monitor) {
  var mx = num(monitor && monitor.x), mw = Math.max(1, num(monitor && monitor.width, 1))
  var tiled = (windows || []).filter(function(w) { return !w.floating && !w.hidden && !w.special && !(w.fullscreen >= 2) })
  tiled.sort(function(a, b) { return a.x - b.x || a.y - b.y || (a.address < b.address ? -1 : 1) })
  var cols = []
  for (var i = 0; i < tiled.length; i++) {
    var w = tiled[i], col = cols.length ? cols[cols.length - 1] : null
    if (col && Math.abs(col.x - w.x) <= EDGE_TOLERANCE) {
      col.windows.push(w.address); col.width = Math.max(col.width, w.w)
    } else cols.push({x: w.x, width: w.w, windows: [w.address]})
  }
  var left = 0, right = 0
  var start = mx, end = mx + mw
  for (var c = 0; c < cols.length; c++) {
    var item = cols[c], a = item.x - mx, b = item.x + item.width - mx
    item.index = c + 1
    item.visibility = b <= EDGE_TOLERANCE || a >= mw - EDGE_TOLERANCE ? "offscreen"
      : a < -EDGE_TOLERANCE || b > mw + EDGE_TOLERANCE ? "clipped" : "full"
    if (item.visibility === "offscreen") { if (b <= EDGE_TOLERANCE) left++; else right++ }
    start = Math.min(start, item.x); end = Math.max(end, item.x + item.width)
  }
  var span = Math.max(1, end - start)
  var segments = cols.map(function(item) {
    return {index: item.index, start: (item.x - start) / span, end: (item.x + item.width - start) / span, visibility: item.visibility}
  })
  return {columns: cols, count: cols.length, left: left, right: right,
    strip: {segments: segments, viewport: {start: (mx - start) / span, end: (mx + mw - start) / span}, scrolls: span > mw + EDGE_TOLERANCE}}
}

// Status chips for one window. `ctx` = {mode, column: {index, count, row, rows}, visibility}.
function statusChip(window, ctx) {
  ctx = ctx || {}
  var chips = []
  if (window.fullscreen >= 2) chips.push("full")
  else if (window.fullscreen === 1) chips.push("max")
  else if (window.floating) chips.push("float")
  else if (ctx.mode === "scrolling" && ctx.column) {
    chips.push(ctx.column.rows > 1 ? "col " + ctx.column.index + " · " + ctx.column.row + "/" + ctx.column.rows
                                   : "col " + ctx.column.index + "/" + ctx.column.count)
  } else chips.push("tiled")
  var group = window.group || []
  if (group.length > 1) chips.push("group " + (group.indexOf(window.address) + 1) + "/" + group.length)
  if (ctx.visibility === "offscreen") chips.push("offscreen")
  else if (ctx.visibility === "clipped") chips.push("clipped")
  return chips
}

// Every workspace strictly by displayed number (the "All" inspector order,
// matching workspaces.py's snapshot order): 1, 1, 2, 3, … 21, then named.
function orderedWorkspaces(snapshot) {
  var monitors = snapshot && snapshot.monitors || [], order = {}, blocks = {}
  for (var i = 0; i < monitors.length; i++) { order[monitors[i].name] = i; blocks[monitors[i].name] = monitors[i].block }
  var list = (snapshot && snapshot.workspaces || []).map(function(w) {
    return {ws: w, id: w.id, name: w.name, lane: order[w.monitor] === undefined ? monitors.length : order[w.monitor], order: displayNumber(w, blocks[w.monitor])}
  })
  list.sort(compareWorkspaces)
  return list.map(function(item) { return item.ws })
}

// Inspector rows. scope "workspace" lists `workspaceId`; "all" lists every
// regular-workspace window, lanes in order. Each row carries its chips.
function windowRows(snapshot, scope, workspaceId) {
  if (!snapshot || snapshot.ok === false) return []
  var ids = scope === "all" ? orderedWorkspaces(snapshot).map(function(w) { return w.id }) : [workspaceId]
  var rows = []
  for (var i = 0; i < ids.length; i++) {
    var ws = workspaceById(snapshot, ids[i])
    if (!ws) continue
    var monitor = monitorByName(snapshot, ws.monitor)
    var list = windowsOn(snapshot, ws.id), layout = columns(list, monitor)
    var number = displayText(ws, monitor ? monitor.block : undefined)
    var where = {}
    for (var c = 0; c < layout.columns.length; c++) {
      var col = layout.columns[c]
      for (var r = 0; r < col.windows.length; r++)
        where[col.windows[r]] = {index: col.index, count: layout.count, row: r + 1, rows: col.windows.length, visibility: col.visibility}
    }
    for (var j = 0; j < list.length; j++) {
      var w = list[j], spot = where[w.address] || null
      var visibility = spot ? spot.visibility : ""
      if (!spot && monitor) {  // floating / fullscreen windows: judge by their own rectangle
        var p = project(w, monitor, {width: monitor.width, height: monitor.height})
        visibility = p.offscreen ? "offscreen" : p.clipped ? "clipped" : ""
      }
      rows.push({address: w.address, workspace: ws.id, slot: ws.slot, number: number, monitor: ws.monitor, mode: ws.mode,
        cls: w["class"], title: w.title, floating: w.floating, pinned: w.pinned, fullscreen: w.fullscreen,
        group: w.group || [], hidden: w.hidden, focused: snapshot.focus && snapshot.focus.window === w.address,
        column: spot ? spot.index : 0, chips: statusChip(w, {mode: ws.mode, column: spot, visibility: visibility})})
    }
  }
  return rows
}

// Dicey label: printable, single-spaced, at most 16 characters ("" = none).
function normalizeLabel(value) {
  if (typeof value !== "string") return ""
  // Whitespace (tabs, newlines) becomes a space before other control characters are dropped.
  var text = value.replace(/\s+/g, " ").replace(/[\u0000-\u001f\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g, "").replace(/ +/g, " ").trim()
  var chars = Array.from ? Array.from(text) : text.split("")
  return chars.length > LABEL_MAX ? chars.slice(0, LABEL_MAX).join("").trim() : text
}

// Persisted labels keyed by workspace id: valid ids only, non-empty labels,
// at most 40 entries (lowest ids kept).
function normalizeLabels(map) {
  var result = {}
  if (!map || typeof map !== "object" || Array.isArray(map)) return result
  var ids = Object.keys(map).filter(function(key) { return /^[1-9][0-9]{0,3}$/.test(key) && normalizeLabel(map[key]) })
  ids.sort(function(a, b) { return Number(a) - Number(b) })
  for (var i = 0; i < ids.length && i < LABELS_MAX; i++) result[ids[i]] = normalizeLabel(map[ids[i]])
  return result
}

function setLabel(map, id, value) {
  var result = normalizeLabels(map), key = String(id), label = normalizeLabel(value)
  if (!/^[1-9][0-9]{0,3}$/.test(key)) return result
  if (label) result[key] = label
  else delete result[key]
  return normalizeLabels(result)
}

// A workspace renumbered by a move keeps its label under the new id; a stale
// label already on the new id is dropped.
function migrateLabel(map, fromId, toId) {
  var result = normalizeLabels(map), from = String(fromId), to = String(toId)
  if (from === to || !/^[1-9][0-9]{0,3}$/.test(to)) return result
  var label = result[from]
  delete result[from]
  if (label) result[to] = label
  else delete result[to]
  return result
}

// Tabs of one monitor, real and draft, strictly by displayed number (own slot,
// or the id for a guest), ties by id; named workspaces last, alphabetically.
function tabs(snapshot, monitorName, labels, drafts) {
  var list = snapshot && snapshot.workspaces || [], result = []
  var names = normalizeLabels(labels), monitor = monitorByName(snapshot, monitorName)
  for (var i = 0; i < list.length; i++) {
    var w = list[i]
    if (w.monitor !== monitorName) continue
    var label = names[String(w.id)] || (w.id < 1 ? String(w.name).replace(/^name:/, "") : "")
    var number = displayNumber(w, monitor ? monitor.block : undefined)
    result.push({id: w.id, slot: w.slot, number: number === null ? "" : String(number), order: number, name: String(w.name || ""),
      label: label, mode: w.mode, glyph: modeGlyph(w.mode), count: w.windows,
      meta: modeGlyph(w.mode) + " " + w.windows, active: !!w.active, focused: !!w.focused,
      guest: !!w.guest, named: w.id < 1, hasFullscreen: !!w.hasFullscreen, draft: false})
  }
  var own = normalizeDrafts(snapshot, drafts)
  for (var j = 0; j < own.length; j++) {
    var d = own[j]
    if (d.monitor !== monitorName) continue
    result.push({id: d.id, slot: d.slot, number: String(d.slot), order: d.slot, name: String(d.id),
      label: draftLabel(d, names), mode: "", glyph: "", count: 0, meta: "new · empty",
      active: false, focused: false, guest: false, named: false, hasFullscreen: false, draft: true})
  }
  result.sort(compareWorkspaces)
  return result
}

// Whether Home can switch a monitor to `id` in Hyprland: any real numbered
// workspace or draft, and a named workspace whose name workspaces.py accepts
// (the same strict pattern). Enter, Space, double-click and Switch ↗ all ask
// this, so a tab is either switchable everywhere or nowhere.
var NAMED = /^[A-Za-z0-9._-]{1,64}$/
function switchable(snapshot, id, drafts) {
  var ws = workspaceById(snapshot, id)
  if (!ws) return num(id) >= 1 && !!draftById(drafts, id)
  if (num(ws.id) >= 1) return true
  return NAMED.test(namedLabel(ws))
}

// Width of each tab in a row `available` px wide holding `count` tabs plus the
// `+` button. Tabs share the row up to TAB.max; below TAB.min the row scrolls
// instead of truncating.
function tabWidth(count, available, hasPlus) {
  var n = Math.max(0, Math.floor(num(count))), room = Math.max(0, num(available) - (hasPlus === false ? 0 : TAB.plus + TAB.gap))
  if (!n) return {width: 0, overflow: false, total: hasPlus === false ? 0 : TAB.plus}
  var width = Math.floor((room - TAB.gap * (n - 1)) / n)
  var clamped = Math.max(TAB.min, Math.min(TAB.max, width))
  var total = clamped * n + TAB.gap * (n - 1) + (hasPlus === false ? 0 : TAB.gap + TAB.plus)
  return {width: clamped, overflow: width < TAB.min, total: total}
}

// Grow the shared width for long captions. The thumbnail fits above the caption.
function tabSize(shared, content) {
  var base = Math.max(TAB.min, num(shared)), need = Math.ceil(num(content))
  var width = Math.max(base, Math.min(need, TAB.fit))
  return {width: width, fits: need <= width}
}

// Lowest slot of a monitor with neither a real nor a draft workspace (0 = full).
function nextFreeSlot(snapshot, monitorName, drafts) {
  var monitor = monitorByName(snapshot, monitorName)
  if (!monitor) return 0
  for (var slot = 1; slot <= SLOTS; slot++) {
    var id = monitor.block * SLOTS + slot
    if (!workspaceById(snapshot, id) && !draftById(drafts, id)) return slot
  }
  return 0
}

// Where slot N of a monitor lives: its id, whether it exists, and where it is
// shown now (a slot can be a guest on another monitor).
function slotTarget(snapshot, monitorName, slot, drafts) {
  var monitor = monitorByName(snapshot, monitorName)
  var s = Math.floor(num(slot))
  if (!monitor || s < 1 || s > SLOTS) return null
  var id = monitor.block * SLOTS + s, ws = workspaceById(snapshot, id)
  var target = {id: id, slot: s, monitor: monitorName, exists: !!ws, shownOn: ws ? ws.monitor : monitorName,
    elsewhere: !!ws && ws.monitor !== monitorName}
  if (drafts !== undefined) target.draft = !ws && !!draftById(drafts, id)
  return target
}

// Step a selection through `keys` by `delta`, clamped at the ends. An unknown
// current key starts from the first (down) or last (up) entry.
function stepSelection(keys, current, delta) {
  var list = keys || []
  if (!list.length) return null
  var index = list.indexOf(current)
  if (index < 0) return delta < 0 ? list[list.length - 1] : list[0]
  return list[Math.max(0, Math.min(list.length - 1, index + Math.round(num(delta))))]
}

// Toggle steps from `current` to `target` on dwindle -> floating -> scrolling (Omarchy 4.6):
// 0 none, 1 = `toggle`, -1 = `toggle back`; null for unknown modes.
function layoutStep(current, target) {
  var a = MODES.indexOf(current), b = MODES.indexOf(target)
  if (a < 0 || b < 0) return null
  var step = (b - a + MODES.length) % MODES.length
  return step === 0 ? 0 : step === 1 ? 1 : -1
}
function nextMode(mode, back) {
  var index = MODES.indexOf(mode)
  if (index < 0) index = 0
  return MODES[(index + (back ? MODES.length - 1 : 1)) % MODES.length]
}

// X11/evdev keycodes 10..19 are the digit row 1..0 on every layout.
function scanSlot(code) {
  var c = Math.floor(num(code, -1))
  return c >= 10 && c <= 19 ? c - 9 : 0
}

function mods(event) {
  var m = num(event && event.modifiers)
  return {shift: !!(m & Mod.Shift), ctrl: !!(m & Mod.Control), alt: !!(m & Mod.Alt), meta: !!(m & Mod.Meta)}
}

// Home-wide shortcuts: Alt+1..0 previews a slot of the selected lane inside
// Home (never switching the monitor), Alt+Shift+1..0 sends the selected window
// there silently. The action keeps its historical name "switch".
function globalKey(event) {
  var m = mods(event), slot = scanSlot(event && event.nativeScanCode)
  if (!slot || !m.alt || m.ctrl || m.meta) return null
  return m.shift ? {action: "send", slot: slot} : {action: "switch", slot: slot}
}

// Home-level dispatch of the global shortcuts, independent of console focus.
// `state` = {renaming}: while a label is being edited the digits belong to the
// editor, so nothing fires and the key stays unaccepted.
function homeKey(event, state) {
  if (state && state.renaming) return null
  return globalKey(event)
}

// Keys inside the workspaces console. `state` = {inConsole, renaming,
// armedClose, panned, dragging, atTop}. Returns {action, ...} or null when the
// key is not the console's. `escape` means: not consumed, continue Home's chain.
function consoleKey(event, state) {
  state = state || {}
  var key = num(event && event.key), m = mods(event), text = event && typeof event.text === "string" ? event.text : ""
  // Escape unwinds the most transient state first: an active drag always
  // cancels (so its release can never commit), then rename, armed close, pan.
  if (key === Key.Escape) {
    if (state.dragging) return {action: "cancelDrag"}
    if (state.renaming) return {action: "cancelRename"}
    if (state.armedClose) return {action: "disarm"}
    if (state.panned) return {action: "resetPan"}
    return {action: "escape"}
  }
  if (state.renaming) return key === Key.Return || key === Key.Enter ? {action: "commitRename"} : null
  if (!state.inConsole) return (key === Key.Tab && !m.shift) || (key === Key.Down && !m.shift && !m.ctrl && !m.alt) ? {action: "enter"} : null
  if (m.ctrl || m.meta) return null
  if (key === Key.Backtab || (key === Key.Tab && m.shift)) return {action: "leave"}
  if (m.alt) return globalKey(event)
  var slot = scanSlot(event && event.nativeScanCode)
  if (slot) return m.shift ? {action: "send", slot: slot} : {action: "slot", slot: slot}
  switch (key) {
  case Key.Left: return {action: "prevTab"}
  case Key.Right: return {action: "nextTab"}
  case Key.Up: return state.atTop ? {action: "leave"} : {action: "prevWindow"}
  case Key.Down: return {action: "nextWindow"}
  case Key.Return: case Key.Enter: return {action: "go"}
  case Key.Space: return {action: "act"}
  case Key.Delete: return state.armedClose ? {action: "close"} : {action: "armClose"}
  case Key.F2: return {action: "rename"}
  case Key.BracketLeft: return {action: "panLeft"}
  case Key.BracketRight: return {action: "panRight"}
  }
  if (!m.shift) {
    switch (key) {
    case Key.T: return {action: "toggleFloating"}
    case Key.F: return {action: "toggleFullscreen"}
    case Key.P: return {action: "togglePin"}
    case Key.G: return {action: "toggleGroup"}
    case Key.S: return {action: "sendScratch"}
    case Key.L: return {action: "layout", back: false}
    case Key.N: return {action: "newWorkspace"}
    case Key.R: return {action: "rename"}
    case Key.W: return {action: "scope"}
    }
  } else if (key === Key.L) return {action: "layout", back: true}
  if (text.length === 1 && text.charCodeAt(0) > 32 && text.charCodeAt(0) !== 127) return {action: "search", text: text}
  return null
}

// WCAG contrast ratio of two colors ({r, g, b} in 0..1 or "#rrggbb").
function rgb(color) {
  if (typeof color === "string") {
    var match = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})/i.exec(color.length === 9 ? "#" + color.slice(3) : color)
    if (!match) return {r: 0, g: 0, b: 0}
    return {r: parseInt(match[1], 16) / 255, g: parseInt(match[2], 16) / 255, b: parseInt(match[3], 16) / 255}
  }
  return {r: num(color && color.r), g: num(color && color.g), b: num(color && color.b)}
}
function luminance(color) {
  var c = rgb(color)
  function linear(value) { return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4) }
  return linear(c.r) * 0.2126 + linear(c.g) * 0.7152 + linear(c.b) * 0.0722
}
function contrast(a, b) {
  var x = luminance(a), y = luminance(b)
  return Math.round((Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05) * 100) / 100
}

if (typeof module !== "undefined") module.exports = {SLOTS: SLOTS, MODES: MODES, LANE: LANE, TAB: TAB, Key: Key, Mod: Mod,
  logicalSize: logicalSize, lanes: lanes, laneLayout: laneLayout, project: project, columns: columns,
  windowRows: windowRows, tabs: tabs, tabWidth: tabWidth, tabSize: tabSize, deskMinimum: deskMinimum, nextFreeSlot: nextFreeSlot, slotTarget: slotTarget,
  stepSelection: stepSelection, layoutStep: layoutStep, nextMode: nextMode, normalizeLabel: normalizeLabel,
  normalizeLabels: normalizeLabels, setLabel: setLabel, migrateLabel: migrateLabel, globalKey: globalKey, homeKey: homeKey,
  consoleKey: consoleKey, modeGlyph: modeGlyph, modeName: modeName, statusChip: statusChip, contrast: contrast,
  windowsOn: windowsOn, fit: fit, displayNumber: displayNumber, compareWorkspaces: compareWorkspaces,
  orderedWorkspaces: orderedWorkspaces, normalizeDrafts: normalizeDrafts, draftById: draftById, addDraft: addDraft,
  removeDraft: removeDraft, previewFor: previewFor, setPreview: setPreview, workspaceById: workspaceById,
  displayText: displayText, namedLabel: namedLabel, setDraftLabel: setDraftLabel, promotedLabels: promotedLabels,
  draftLabel: draftLabel, switchable: switchable, retainVanished: retainVanished}
