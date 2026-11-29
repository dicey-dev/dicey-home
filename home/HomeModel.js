// Pure data helpers shared by the native tiles and regression checks.
var tileIds = ["activity", "network", "storage", "media", "volume", "clock", "appearance"]
function normalizeHidden(values) {
  if (!Array.isArray(values)) return []
  return values.filter(function(id, index) { return tileIds.indexOf(id) >= 0 && values.indexOf(id) === index })
}
function bytes(value, suffix) {
  if (value === null || value === undefined || !isFinite(value)) return "—"
  var units = ["B", "KiB", "MiB", "GiB", "TiB"]
  var number = Math.max(0, Number(value)), index = 0
  while (number >= 1024 && index < units.length - 1) { number /= 1024; index++ }
  return (number >= 100 ? number.toFixed(0) : number.toFixed(1)) + " " + units[index] + (suffix || "")
}
function elapsed(value) {
  var seconds = Math.max(0, Math.floor(Number(value) || 0))
  return Math.floor(seconds / 60) + ":" + (seconds % 60 < 10 ? "0" : "") + seconds % 60
}
// "71s", "2m 28s", "2m": compact span labels for the oscilloscope axis.
// Spans of two minutes or more switch to minutes; `minutes` lets the axis
// keep that unit for shorter marks (≥ 60s) on the same scale.
function spanLabel(seconds, minutes) {
  var value = Math.max(0, Math.round(Number(seconds) || 0))
  if (value < (minutes ? 60 : 120)) return value + "s"
  return Math.floor(value / 60) + "m" + (value % 60 ? " " + value % 60 + "s" : "")
}
// Oscilloscope time axis from the real sample span: `count` samples taken
// every `interval` seconds cover (count - 1) * interval seconds.
function scopeAxis(count, interval) {
  var samples = Math.max(1, Math.floor(Number(count) || 0)), step = Math.max(0, Number(interval) || 0)
  var span = Math.round((samples - 1) * step)
  var minutes = span >= 120
  return {title: spanLabel(span), full: "-" + spanLabel(span), mid: "-" + spanLabel(Math.round(span / 2), minutes)}
}
function temperature(celsius, unit) {
  if (celsius === null || celsius === undefined || !isFinite(celsius)) return "—"
  return unit === "F" ? Math.round(celsius * 9 / 5 + 32) + "°F" : Math.round(celsius) + "°C"
}
// Lit cells (0..4) on the four-tick thermal gauge: 30°C empty, 90°C full.
function thermalCells(celsius) {
  if (celsius === null || celsius === undefined || !isFinite(celsius)) return 0
  return Math.max(0, Math.min(4, Math.round((celsius - 30) / 15)))
}
// Lit cells for a percentage on an N-cell segmented rail; 0.5 = half-lit cell.
function segments(percent, count) {
  if (percent === null || percent === undefined || !isFinite(percent)) return 0
  return Math.round(Math.max(0, Math.min(100, percent)) * count / 50) / 2
}
// Load-average underline as a share of logical CPUs.
function loadShare(load, logical) {
  if (load === null || load === undefined || !isFinite(load)) return 0
  return Math.max(0, Math.min(1, load / Math.max(1, logical || 1)))
}
function peak(values) {
  var best = 0
  for (var i = 0; i < (values || []).length; i++) if (isFinite(values[i]) && values[i] > best) best = values[i]
  return best
}
// Oscilloscope Y ceiling: at least 22% so idle traces still breathe, else the
// peak rounded up to the next 5% plus 4% headroom so the line never clips.
function scopeMax(values) {
  return Math.max(22, Math.ceil(peak(values) / 5) * 5 + 4)
}
// "7.6 / 31.0 GiB": both figures share the unit chosen for the total.
function bytesPair(used, total) {
  if (total === null || total === undefined || !isFinite(total) || total <= 0) return "—"
  var units = ["B", "KiB", "MiB", "GiB", "TiB"], scale = 1, index = 0, top = Number(total)
  while (top >= 1024 && index < units.length - 1) { top /= 1024; scale *= 1024; index++ }
  var digits = top >= 100 ? 0 : 1
  var left = used === null || used === undefined || !isFinite(used) ? "—" : (Math.max(0, Number(used)) / scale).toFixed(digits)
  return left + " / " + top.toFixed(digits) + " " + units[index]
}
// Persisted hardware preferences; anything unexpected falls back to defaults.
var pollIntervals = [1.2, 2.5]
function tempUnit(value) { return value === "F" ? "F" : "C" }
function pollInterval(value) {
  var number = Number(value)
  for (var i = 0; i < pollIntervals.length; i++) if (typeof value === "number" && Math.abs(number - pollIntervals[i]) < 0.001) return pollIntervals[i]
  return pollIntervals[0]
}
// Responsive app grid: compact laptops 6×2, short ultrawides 7×2, tall 6×3.
function gridShape(width, height, wideMin, tallMin) {
  if (height >= tallMin) return {columns: 6, rows: 3}
  if (width >= wideMin) return {columns: 7, rows: 2}
  return {columns: 6, rows: 2}
}
// The process rows a sort/group choice shows. Python publishes RSS- and
// CPU-ordered lists so a CPU-heavy small process is never hidden by RAM order.
function processList(top, sort, grouped) {
  if (!top) return []
  var rows = (sort === "cpu" ? top[grouped ? "groupedByCpu" : "ungroupedByCpu"] : null) || top[grouped ? "grouped" : "ungrouped"] || []
  if (sort !== "cpu" || top[grouped ? "groupedByCpu" : "ungroupedByCpu"]) return rows
  return rows.slice().sort(function(a, b) { return (b.cpu || 0) - (a.cpu || 0) || (b.rss || 0) - (a.rss || 0) })
}
// Search rows the app grid shows: calculator answers live in the search
// field badge instead, so they never take a grid slot or shift the layout.
function gridResults(rows, cap) {
  var items = (rows || []).filter(function(row) { return row && row.kind !== "calculator" })
  return {items: items.slice(0, cap), total: items.length}
}
// One page of 02: the grid never scrolls, so longer menus, All Apps and
// hosted questions page with PgUp/PgDn (or by moving past the last row).
function gridPage(rows, cap, page) {
  var items = (rows || []).filter(function(row) { return row && row.kind !== "calculator" })
  var size = Math.max(1, cap), pages = Math.max(1, Math.ceil(items.length / size))
  var current = Math.max(0, Math.min(pages - 1, page || 0)), offset = current * size
  return {items: items.slice(offset, offset + size), total: items.length, page: current, pages: pages, offset: offset}
}
// "10 commands", or "13–24 of 47 · PgUp/PgDn" when 02 is paged.
function pageLabel(state, noun) {
  if (!state) return ""
  if (state.pages <= 1) return state.total + " " + noun
  return (state.offset + 1) + "–" + (state.offset + state.items.length) + " of " + state.total + " · PgUp/PgDn"
}
// What Enter does on a focused (or first) row outside a search.
function commandHint(row) {
  if (!row) return ""
  if (row.itemId === "apps" && row.kind !== "app") return "↵ opens all apps"
  if (row.kind === "menu" || row.kind === "link") return "↵ opens " + row.label
  if (row.kind === "app") return "↵ launches " + row.label
  return "↵ runs " + row.label
}
// Web-search tiles keep the query readable in one short line ("Search “q”"
// rather than "Search the web for “q”", which elides to "Search the web for
// “t…" in a grid cell) and show the resolved engine as a muted caption.
function tileTitle(row) {
  var label = String(row && row.label || "")
  if (row && row.kind === "web-search") {
    var match = /^Search the web for “([\s\S]*)”$/.exec(label)
    if (match) return "Search “" + match[1] + "”"
  }
  return label
}
// "Unduck · Google Chrome · Preview unavailable" -> engine "Unduck", browser
// "Google Chrome" (short: "Chrome"); a status line ("Detecting…") has no engine.
function searchEngine(detail) {
  var parts = String(detail || "").split(" · ").map(function(part) { return part.trim() }).filter(function(part) { return !!part })
  if (parts.length < 2 || /^Search setting unavailable/.test(parts[0])) return null
  return {engine: parts[0], browser: parts[1], shortBrowser: parts[1].replace(/^(Google|Mozilla|Microsoft|Brave Software)\s+/, "")}
}
// Caption under a web-search tile: "Unduck · Chrome", else the status text.
// Menu rows show their parent path (stock search detail, "Appearance › Branding").
function tileCaption(row) {
  if (row && (row.kind === "menu" || row.kind === "action" || row.kind === "link")) return String(row.detail || "")
  if (!row || row.kind !== "web-search") return ""
  var found = searchEngine(row.detail)
  return found ? found.engine + " · " + found.shortBrowser : String(row.detail || "")
}
// What Enter does in the 02 / MATCHES counter when `row` is the default target.
function enterHint(row) {
  if (!row) return ""
  if (row.kind === "web-search") {
    var found = searchEngine(row.detail)
    return found ? "↵ " + found.engine + " · " + found.browser : "↵ searches the web"
  }
  return "↵ opens first"
}
function luminance(color) {
  function linear(value) { return value <= 0.04045 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4) }
  return linear(color.r) * 0.2126 + linear(color.g) * 0.7152 + linear(color.b) * 0.0722
}
function ink(color) { return luminance(color) > 0.18 ? "#080b06" : "#fafaf2" }
function nearest(origin, candidates, dx, dy) {
  var best = null, score = Infinity
  for (var i = 0; i < candidates.length; i++) {
    var item = candidates[i], x = item.x - origin.x, y = item.y - origin.y
    var along = x * dx + y * dy, across = Math.abs(x * dy + y * dx)
    if (along > 8 && along + across * 2.5 < score) { best = item; score = along + across * 2.5 }
  }
  return best
}
if (typeof module !== "undefined") module.exports = {tileIds: tileIds, normalizeHidden: normalizeHidden, bytes: bytes, elapsed: elapsed,
  spanLabel: spanLabel, scopeAxis: scopeAxis, ink: ink, nearest: nearest, tileTitle: tileTitle, tileCaption: tileCaption,
  searchEngine: searchEngine, enterHint: enterHint,
  temperature: temperature, thermalCells: thermalCells, segments: segments, loadShare: loadShare, peak: peak,
  processList: processList, gridResults: gridResults, gridPage: gridPage, pageLabel: pageLabel, commandHint: commandHint, scopeMax: scopeMax, bytesPair: bytesPair,
  tempUnit: tempUnit, pollInterval: pollInterval, gridShape: gridShape}
