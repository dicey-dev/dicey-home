# Notification card

Shipped in **v0.2.0** (alpha `0.x` software). Compatibility with upstream
Omarchy notification storage may change between releases.

## Flow and design

The notification card sits in Home's left column, under Currently Playing, and
fills the rest of the column. It shows recent notifications grouped by where
they came from. It only *shows and tidies* notifications. Pop-ups remain
Omarchy's (or, separately, a bar plugin's) job; Home never shows, dismisses or
replays toasts.

- Click the Home bar icon to open the dashboard at Notifications with keyboard
  focus in the list. The bar icon shows the DND pause marker (`Ⅱ`) and `!` when
  the reader or host service is not ready. There is no count badge.
- **Header.** "Notifications" and a status pill: `9 · 5 APPS`, `DND ON · …`,
  `ALL CLEAR`, `CONNECTING…` or `OFFLINE`. Below it, two buttons: **DND** and
  **Clear all**.
- **Grouping.** Each application is one group. A browser notification
  (Chromium, Chrome, Brave, Edge, Vivaldi, Opera, Helium, Firefox, Zen,
  LibreWolf) is grouped by **website**, with the browser named under the group
  title. If an Omarchy web app (`omarchy-launch-webapp <url>` desktop entry)
  exists for that exact hostname, the group takes the web app's name, e.g.
  "WhatsApp · web.whatsapp.com · Chromium"; `www.` and the bare hostname are
  one site. When one website's group has entries from several browsers, each
  entry names its browser. The browser cannot tell Home whether
  a notification came from the web app window or an ordinary tab, so both land
  in the same group. A browser notification without a recognizable origin stays
  in the browser's own group.
- **Icons.** Each group shows its source's icon, found like the host's toasts
  find theirs: a web app's own `Icon=` file, then icon-theme names (the
  notification's app icon name, the app's name, a website's names), then a
  desktop entry; a website falls back to its browser's icon. Without one, the
  group shows its first letter. Icons are local files only; nothing is fetched.
- **Collapsed by default.** Groups are boxes ordered by their newest entry. A
  collapsed group shows its icon, name, count, time, LIVE/URGENT tags and the
  newest entry's title and body. Click it, or press Enter/Space/Right, to open
  it (Right again enters it); Left (also from one of its entries) closes it.
  Entries are newest first inside the same box, and an open group's header
  stays pinned while scrolling it. Expansion lasts while the card exists; new
  groups arrive collapsed.
- **Opening.** Enter or a double-click on an entry focuses where it came from
  and closes Home: an app's window (via `omarchy-hyprland-focus-app`, else its
  desktop entry), a web app's window (else its own desktop entry, so its exact URL), or a
  website in the browser. Omarchy 4.5 has no per-entry API, so Home cannot press a
  notification's own buttons, and it never runs the commands Omarchy stores with
  an entry. If nothing matches, the card says so.
- **Removing.** × removes an entry, or on a group header (open or collapsed)
  the whole group. Delete removes the selected entry, Delete on a header (not
  repeated while held) or Shift+Delete on an entry removes the group. **Clear
  all** asks once ("Clear 9 from Home?"); Enter or a second click confirms,
  Esc cancels. Removal only hides entries in Home and persists across
  restarts. A removal is kept while the host still holds the entry (e.g. a
  critical toast left on screen) and otherwise forgotten after 48 hours,
  pruned hourly while the shell runs; at most 1024 removals are remembered.
  Selection moves to the neighbouring item. There is no read/unread state.
- App name, summary, body text, local time, urgency and "on screen" (still a
  live toast, `LIVE`) are plain text. The host's small markup subset is reduced
  to text; sender images, icons and links are not fetched.
- **DND** changes the host's global setting via public IPC. Omarchy decides
  which alerts bypass it; silenced notifications still land in this list.

Tab/Shift+Tab reach the buttons and the list with visible focus rings; arrows
select, Home/End jump, PgUp/PgDn scroll. While the list has focus, Home's footer
lists its keys. New arrivals and live-to-history updates keep the item at the
top of the view at the same offset, and never scroll back to an off-screen
selection.

## Host boundary and limitations

Supported host: Omarchy 4.5.0 / Quattro (`omarchy 4.5.0-3`,
`omarchy.notifications` 2.0.0), Qt 6.12, Quickshell 0.3.2, Hyprland 0.56. Its third-party
shell facade does not provide a notification model or per-entry action API.
Home does not traverse private service objects, start another notification
server, D-Bus owner, Quickshell process or daemon.

One shared QML singleton owns one shell-lifetime `python3 notifications.py
--watch` subprocess. It reads the host's `live.json` and `history.json` under
`~/.local/state/omarchy/notifications/` once a second and rescans web app
desktop entries every 30 seconds. This HOME-based path and file format match the
tested host; they are a compatibility dependency, not a promised upstream API.
Public `omarchy-shell notifications isDnd`, polled every five seconds, both
detects the service and reports DND. Commands have bounded timeouts; reader
failure is visible and retried.

The host keeps history for 24 hours (at most 100 entries) plus current toasts,
and never persists notifications sent with the `transient` hint. It prunes
`history.json` only when it writes it, so Home applies the same 24-hour and
100-entry rule by each entry's `closed_ts` rather than extending retention.
Entries are identified by the host's row key; a replayed duplicate shows its
newest copy. An unreadable applications directory only disables web app names.

Reads reject symlinks, non-regular and oversized files, and malformed rows;
control/bidi-override characters are removed. At most 256 entries are shown,
with a warning if anything is skipped or truncated. Files can change during
reads; the next refresh converges without writing or locking the host's files.
This is not a sandbox.

Only `notifications-removed.json` (host keys and removal times, no content) is
written under `$XDG_STATE_HOME/omarchy/dicey.home/`. Development scopes it to
`dicey.home.dev`. The singleton stops its subprocess when unloaded.

## Verification

- `tests/run.sh`: reader parsing/grouping/web app mapping and icon hints, model
  grouping, collapsing, icon candidates and removal, release notes.
- `tests/verify_notification_fixtures.py` (no dev session active): isolated
  fixture data in the real shell; collapsed-by-default groups, keyboard
  expand/collapse, pinned headers, scroll preservation, Delete on entries and
  headers, Shift+Delete, per-entry/group/all removal, DND, empty state.
- `DICEY_PLUGIN_ID=dicey.home.dev tests/verify_notifications.py` (dev session
  active): uniquely prefixed synthetic notifications through the real host,
  app and Chromium-site grouping, groups collapsed by default, removal
  persisting across a shell restart,
  real history entries unchanged. Synthetic entries stay in host history until
  its 24-hour retention drops them. If `notify-send` fails with a symbol lookup
  error, unset an inherited `LD_LIBRARY_PATH` (e.g. from an AppImage terminal).
