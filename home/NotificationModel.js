// Notification content/history remains owned by Omarchy. Home only remembers
// which entries were removed from its own list (host key -> removal time).
var REMEMBER_MS = 48 * 3600 * 1000  // Host history keeps 24 hours.
var MAX_REMOVED = 1024
// present: keys the host still holds, refreshed so they never reappear; null
// skips age expiry (before the first snapshot).
function removed(value, now, present) {
  var times = {}
  if (!value || typeof value !== "object" || Array.isArray(value)) return times
  Object.keys(value).forEach(function(key) {
    var at = value[key]
    if (!/^[A-Za-z0-9_-]{1,120}$/.test(key) || typeof at !== "number" || !isFinite(at) || at > now + 60000) return
    if (present && present.indexOf(key) >= 0) times[key] = now
    else if (!present || at > now - REMEMBER_MS) times[key] = at
  })
  var out = {}
  Object.keys(times).sort(function(a, b) { return times[b] - times[a] }).slice(0, MAX_REMOVED)
    .forEach(function(key) { out[key] = times[key] })
  return out
}
function remove(previous, keys, now) {
  var out = Object.assign({}, previous)
  keys.forEach(function(key) { if (typeof key === "string") out[key] = now })
  return removed(out, now, null)
}
function visible(rows, removedKeys) {
  return rows.filter(function(row) { return !Object.prototype.hasOwnProperty.call(removedKeys, row.key) })
}
// Groups ordered by their newest entry, entries newest first.
function arrange(rows) {
  var groups = {}, order = []
  rows.forEach(function(row) {
    var group = groups[row.group]
    if (!group) {
      group = groups[row.group] = {id: row.group, label: row.groupLabel, kind: row.groupKind, browsers: [], newest: row.timestamp, rows: []}
      order.push(group)
    }
    if (row.browser && group.browsers.indexOf(row.browser) < 0) group.browsers.push(row.browser)
    group.newest = Math.max(group.newest, row.timestamp)
    group.rows.push(row)
  })
  order.sort(function(a, b) { return b.newest - a.newest || (a.id < b.id ? -1 : 1) })
  var flat = [], info = {}
  order.forEach(function(group) {
    group.rows.sort(function(a, b) { return b.timestamp - a.timestamp || (a.key < b.key ? 1 : -1) })
    var newest = group.rows[0], hinted = group.rows.filter(function(row) { return row.icon })[0]
    info[group.id] = {label: group.label, kind: group.kind, browsers: group.browsers.sort(), count: group.rows.length,
      keys: group.rows.map(function(row) { return row.key }), newest: newest.timestamp, latest: newest.summary || "",
      latestBody: newest.body || "", latestUrgency: typeof newest.urgency === "number" ? newest.urgency : 1, latestLive: newest.live === true,
      app: newest.app || "", icon: hinted ? hinted.icon : ""}
    flat = flat.concat(group.rows)
  })
  return {rows: flat, groups: info, order: order.map(function(group) { return group.id })}
}
function caption(group) {
  if (!group) return ""
  var browsers = (group.browsers || []).join(", ")
  if (group.kind === "webapp") return group.id.slice(7) + " · " + browsers
  if (group.kind === "site") return browsers
  return ""
}
// The feed: one header per group, followed by its entries only when expanded.
// Every item carries the same roles so one ListModel holds both kinds. A
// header previews its newest entry; `last` closes the group's box.
function items(arranged, expanded) {
  var out = []
  arranged.order.forEach(function(id) {
    var group = arranged.groups[id], open = Object.prototype.hasOwnProperty.call(expanded || {}, id)
    out.push({key: "group:" + id, header: true, group: id, groupLabel: group.label, groupKind: group.kind, app: group.app,
      summary: group.latest, body: group.latestBody, timestamp: group.newest, urgency: group.latestUrgency, live: group.latestLive,
      browser: "", total: group.count, expanded: open, last: !open})
    if (!open) return
    var entries = arranged.rows.filter(function(row) { return row.group === id })
    entries.forEach(function(row, i) {
      out.push({key: row.key, header: false, group: id, groupLabel: row.groupLabel, groupKind: row.groupKind, app: row.app,
        summary: row.summary, body: row.body, timestamp: row.timestamp, urgency: row.urgency, live: row.live,
        browser: row.browser, total: 0, expanded: true, last: i === entries.length - 1})
    })
  })
  return out
}
// Where Enter on an entry goes, like the host's own click on a toast without
// a sender action: a web app's window (else its own desktop entry, which
// keeps its exact URL), a website in the browser, an app's window (else its
// desktop entry). Nothing runs the
// notification's stored commands. `focus` is a pattern for
// omarchy-hyprland-focus-app, which matches it as a regex.
function escapeRegex(text) { return String(text).replace(/[.*+?^${}()|[\]\\]/g, "\\$&") }
function openTarget(item) {
  if (!item) return null
  var kind = String(item.groupKind || ""), id = String(item.group || "")
  if (kind === "site" || kind === "webapp") {
    var site = id.slice(id.indexOf(":") + 1)
    if (!/^[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?$/.test(site)) return null
    var url = "https://" + site + "/"
    var name = String(item.groupLabel || site)
    if (kind === "webapp") return {label: name, focus: escapeRegex(site), launch: ["omarchy-launch-webapp", url], entry: name}
    return {label: site, focus: "", launch: ["uwsm-app", "--", "xdg-open", url], entry: ""}
  }
  var app = String(item.app || "").trim()
  if (!app || app === "Unknown app") return null
  return {label: app, focus: escapeRegex(app), launch: null, entry: app}
}
// Expanded groups that still exist; everything else (and every new group) is collapsed.
function expandedIn(expanded, groups) {
  var out = {}
  Object.keys(expanded || {}).forEach(function(id) { if (Object.prototype.hasOwnProperty.call(groups, id)) out[id] = true })
  return out
}
// Names an icon may go by, best first, as the host's toasts look them up:
// themed names via the icon theme, entries via desktop entries. A site's
// names are only exact theme names; its browser's icon comes last.
var SITE_PREFIXES = ["www", "app", "web", "my", "m"]
function slug(text) {
  return String(text || "").slice(0, 256).toLowerCase().replace(/[^a-z0-9._-]+/g, "-").replace(/^[-.]+|[-.]+$/g, "").slice(0, 100)
}
function iconCandidates(id, group) {
  if (!group) return {path: "", themed: [], entries: []}
  var icon = String(group.icon || ""), app = String(group.app || "")
  // An explicit icon (the sender's hint, or a web app's Icon=) beats guesses.
  var path = icon.charAt(0) === "/" ? icon : "", names = !path && icon ? [icon] : []
  if (group.kind === "site" || group.kind === "webapp") {
    var host = id.slice(id.indexOf(":") + 1), labels = host.split(".").filter(function(label) { return SITE_PREFIXES.indexOf(label) < 0 })
    names.push(host)
    if (labels.length >= 2) names.push(labels[labels.length - 2])
    if (labels.length) names.push(labels[0])
  }
  if (group.kind === "app") names.push(group.label, slug(group.label))
  names.push(app, slug(app))
  var unique = function(list) { return list.filter(function(name, i) { return name && list.indexOf(name) === i }) }
  return {path: path, themed: unique(names.filter(function(name) { return /^[A-Za-z0-9_][A-Za-z0-9_.-]{0,255}$/.test(name) })),
    entries: unique(group.kind === "app" ? [icon && !path ? icon : "", group.label] : [app])}
}
function sync(model, rows) {
  // Keep the ListModel and surviving rows alive: replacing an array model
  // resets ListView's scroll/current item on every notification refresh.
  // Remove departed rows in place first, so selection moves to a neighbour.
  var wanted = {}
  rows.forEach(function(row) { wanted[row.key] = true })
  for (var r = model.count - 1; r >= 0; r--)
    if (!Object.prototype.hasOwnProperty.call(wanted, model.get(r).key)) model.remove(r, 1)
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i]
    if (i >= model.count || model.get(i).key !== row.key) {
      var found = -1
      for (var j = i + 1; j < model.count; j++) {
        if (model.get(j).key === row.key) { found = j; break }
      }
      if (found >= 0) model.move(found, i, 1)
      else model.insert(i, row)
    }
    var previous = model.get(i)
    if (Object.keys(row).some(function(key) { return previous[key] !== row[key] })) model.set(i, row)
  }
  if (model.count > rows.length) model.remove(rows.length, model.count - rows.length)
}
function command(action) {
  var commands = {dndOn: ["setDnd", "on"], dndOff: ["setDnd", "off"]}
  return Object.prototype.hasOwnProperty.call(commands, action) ? commands[action] : null
}
if (typeof module !== "undefined") module.exports = {removed: removed, remove: remove, visible: visible, arrange: arrange, caption: caption, items: items,
  expandedIn: expandedIn, iconCandidates: iconCandidates, sync: sync, command: command, escapeRegex: escapeRegex, openTarget: openTarget}
