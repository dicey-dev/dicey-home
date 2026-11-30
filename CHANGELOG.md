# Changelog

Versions follow [Semantic Versioning](https://semver.org/), with **0.x alpha**
versions while the project is under development. `manifest.json` records the
last released baseline; changes under Unreleased are not a new release.

## [0.2.0] - 2026-11-30

- **Marketplace & Qt 6.12 hardening.** Qualified remaining `Commons.Color.menu.*`
  bindings in `home/HomeTile.qml`, enforced `textFormat: Text.PlainText` across
  all runtime QML `Text`/`Label` elements with `tests/test_plain_text.py`
  regression coverage, replaced `FileView`/`QSaveFile` preference writes in
  `Launcher.qml` and `home/NotificationStore.qml` with symlink-safe `StateFile.qml`
  (`O_NOFOLLOW`, `O_EXCL|O_NOFOLLOW`, mode `0600`, atomic `os.replace`, covered
  by `tests/test_state_file.py`), made `web-results.py` read its User-Agent
  version dynamically from `manifest.json`, and reconciled manifest metadata,
  Omarchy 4.5.0 compatibility targets, and external dependency disclosures for
  Omarchy Plugin Marketplace submission.
- **Commands in Home.** With an empty search, 02 shows Omarchy's root menu
  options (Apps, Learn, Appearance, Trigger, Setup, Install, Remove, Update,
  About, System) instead of apps. Submenus open inside Home with a breadcrumb,
  Backspace/Esc go back a level and restore the cursor, and long menus and All
  apps page with PgUp/PgDn. Follow-up questions from actions run in Home
  (Remove › Theme, Setup › Plugins, …) and the uninstall confirmation also
  stay in Home; pickers from keybindings keep the compact card. Ctrl+Shift+F
  keeps the current route, and the Appearance pane action opens Appearance
  (it pointed at a route that no longer exists). README screenshots are
  refreshed for the current Home.

- **Documentation.** README screenshots, a marketplace `preview.png`, and
  reconciled Omarchy 4.5.0 compatibility and dependency disclosures.
- **Layout.** Single-screen, zero-scroll Home with a slim clock/theme/glass
  top bar. Unified search filters the app grid in place and shows an inline
  calculator badge. The grid adapts to the screen (6×2 on laptops, 7×2 on
  short ultrawides, 6×3 on tall desktops) and uses two-line labels. Icons,
  cells, the focus ring and the session toggles get roomier on tall screens,
  and the scrollbars are slim custom ones.
- **Glass and themes.** A persisted Glass/Solid toggle. Glass blurs the
  wallpaper behind the pane, overscanned and clipped so it covers every size
  with no edge halo or stale cutoff after a resize, and the stock scrim no
  longer double-darkens it. The wallpaper now decodes once at a fixed cached
  size and probes changes with subsecond `stat` stamps while showing an opaque
  fallback until the first decode finishes, eliminating the transparency-then-blur
  flash on open and monitor switch. Light themes get a milkier veil, a white specular
  edge, deeper dim captions and a darker green live dot. Solid stages sit in
  recessed wells that read as sunken on both dark and light themes. Omarchy
  themes can be switched from Home.
- **04 / WORKSPACES.** The centre column's lower half is a live Hyprland
  console fed by the new `workspaces.py` helper (socket2 events, 40 ms
  debounce, validated actions; runs only while Home is open). One lane per
  monitor draws every window at its real geometry (scrolling strips get edge
  fades, `◂ n` / `n ▸` hidden-column badges and a strip rail with the visible
  viewport), above per-monitor slot tabs with Dicey labels, `glyph + count`
  meta, miniature previews and a `+` for the next free slot. Below: a window
  inspector (Workspace / All, status chips, jump / float / scratch / close)
  with a Float/Pin/Full/Group strip, and a specials panel (scratchpad,
  minimized restore-to-origin, Send-to keycaps, workspace layout / move /
  rename). Drag windows onto tabs, stages, keycaps or specials, and tabs onto
  another monitor. Full keyboard model (Tab or Down enters, `Alt+1..0`
  anywhere). Labels persist in `layout.json` (`workspaceLabels`, max 40).
  Hardened after review: Esc cancels a drag until the button is released,
  clipped tabs and wells never catch drops, focus-dependent actions (group,
  layout, move to monitor) verify their target inside Hyprland, the watcher
  exits fast even when IPC stalls, two monitors on a 1366×768 screen collapse
  the other lane to a slim strip so the stage keeps 96 px with its window
  toggles, tabs fit 16-character labels, Send-to keeps the next-free and
  Scratch keycaps pinned, `MAX` and one-member groups display, and leaving the
  minimized dock by any route drops its origin tag.
  **Interaction model (live-testing round).** Selecting a workspace or window
  never switches a monitor any more: each lane keeps a Home-only preview, and
  only double-click, Enter, Space and the new **Switch ↗** (lane header and
  workspace footer) / row **↗** change Hyprland. Live workspaces show an accent
  underline, dot and **● LIVE**; previewed ones a sand border and **VIEWING**.
  `Alt+1..0` previews instead of switching. **+ / N** create Home-only draft
  workspaces that survive selecting another workspace, accept drops (the real
  workspace is created on that monitor) and can be dismissed with ×. Dragging
  within a workspace now swaps tiled windows (`swapWindows`, Hyprland 0.56
  `hl.dsp.window.swap({ target, window })`) and moves floating ones to the drop
  point (`repositionWindow`, clamped to the work area), also on previewed
  workspaces, restoring the view afterwards. Tabs, keycaps, the All list and
  snapshots sort by displayed number (1, 2, … 10). Cycling a previewed
  workspace's layout puts the live workspace back.
  **Live audit fixes (Round 2A).** Esc during a drag always cancels it first,
  so its release can never drop, even with a close armed or a pan set. A layout
  change restores the monitor's workspace and the focused window/monitor
  afterwards — also when the toggle fails and when the change was on another
  monitor — unless the user navigated meanwhile. Swaps and floating moves
  restore the cursor before focus, so `follow_mouse` cannot steal it. Any
  own-block workspace that vanishes while Home is open (emptied, or dropped
  while another tab is viewed) stays as an empty draft tab. Draft labels stay
  local until the draft becomes real, so a discarded draft leaves no label
  behind. One display-number rule everywhere: the All list and snapshots sort
  strictly by it across monitors, and a guest `21` reads `21` on its All
  header, never `1`. Named workspaces with plain names switch by name
  (double-click, Enter, Space and Switch ↗ agree). The web-search tile reads
  `Search “query”` with an `Unduck · Chrome` caption and the counter names the
  engine Enter uses. Draft tabs reserve room for their ×, lane headers drop
  trailing monitor details whole, and the footer says `Alt+1–0 preview`.
- **Web search fixed on Omarchy.** `browser_search.py` resolved the browser
  with `xdg-settings`, which on Omarchy names the link router
  `omarchy-browser.desktop`, so the engine read "Search setting unavailable"
  and Enter did nothing. It now asks `omarchy-cmd-default-browser` first (as
  `omarchy launch browser` does), never accepts the router entry, and also
  recognises `com.google.Chrome.desktop`, Brave Origin and Zen's `zen-bin`.
  `web-results.py` drops a leading `?` from the query.
- **Currently Playing, relocated.** Now the top of the left column, above
  Notifications, at one fixed height (232 px tall / 196 px compact) whether a
  player is connected or not. A record sleeve (crash-safe masked cover, or a
  placeholder) with a vinyl that spins only while playing and Home is open; an
  idle well of hairline rings otherwise. Shuffle, previous, play/pause, next
  and repeat are capability-gated (unsupported keys stay in place, dimmed),
  plus seek, volume with the output's name (`audio.sinkName`), a player
  switcher when several players exist, and click-to-raise on the cover/title.
  New pane actions: `media:shuffle`, `media:loop`, `media:loop:none|track|playlist`.
- **Focus & Session removed.** The focus timer, presets, Quiet / Wi-Fi /
  Theme / Lock tiles and their `focus*` / `quiet` / `wifi` / `lock` actions
  (now `unavailable`) are gone; `activity.py` no longer reports `quiet` or
  `wifi`. Saved focus keys in `layout.json` are ignored and dropped on the
  next save. Quiet/DND lives in the Notifications hub; the theme picker stays
  in the top bar.
- **Notifications.** The left column's notification card replaces Workspace
  shortcuts. It reads Omarchy 4.5's `live.json`/`history.json` store (the old
  per-file snapshot reader showed an empty feed on Omarchy 4.5) and groups
  notifications by app, each group with its app's icon. Browser notifications
  are grouped by website and labelled with the browser; a website installed as
  an Omarchy web app shows that web app's name. Groups are collapsed boxes that
  preview the newest entry; click, Enter or → opens one, and an open group's
  header stays pinned while you scroll it. Enter or double-click on an entry
  focuses the app, web app or website it came from and closes Home. × or
  Delete removes an entry, × on a group (or Delete on its header, Shift+Delete
  from an entry) removes the group, and Clear all asks once. Removal hides
  entries in Home only and persists across restarts; Omarchy's history and
  toasts are untouched. New notifications no longer scroll the list back to an
  off-screen selection. There is no read/unread state, unread filter or count
  badge; the bar icon shows only DND and reader status, and the latest-toast,
  replay and clear-history controls are gone. DND is the one host command. An
  empty list shows a framed bell (or DND) badge, and `Overwhelmed?` shows its
  shortcut as a keycap.
- **Release notes.** Every version has `docs/releases/vX.Y.Z.md`, written by
  `scripts/version.py` and enforced by its `check`.
- **Hardware console.** `03 / HARDWARE` adds a CPU oscilloscope that
  auto-scales and labels its real span (`71s` at 1.2s polling), plus GPU, load
  average, a memory composition with a uniform `7.6 / 31.0 GiB` readout, and
  I/O with storage in GiB. Top Processes publishes 25 rows with app icons and
  takes keyboard focus (↑↓, PgUp/PgDn, ↵ or double-click opens btop).
  Temperature unit and poll rate persist, and `activity.py` gains extended
  read-only telemetry and `--interval`. The network, storage, CPU and
  app-grid targets have hover states.
- **Profile.** The avatar portrait decodes at a fixed size behind a separate
  circular mask, the same crash hardening the album art got.
- **Development script.** `scripts/dev.py start` no longer fails with
  "omarchy-shell is not responding". The shell stalls for about two seconds
  while it reloads a plugin, which is exactly `omarchy-shell`'s default IPC
  window, and the script was asking for a rescan every 100 ms. Its shell calls
  now allow 10 seconds (an explicit `OMARCHY_SHELL_IPC_TIMEOUT` still wins), a
  rescan that goes unanswered is asked again, and discovery re-asks at most
  once a second.

## [0.1.0] - 2026-11-04

- Separate opt-in development copies from installed production files.
- Group dashboard internals under `home/`; retain portable test entry points.
- Fix the bar widget's own plugin identity and Qt theme-color qualification.
- Add upstream notices, release tooling and marketplace preparation docs.

## Pre-release development

- Native Home dashboard and browser-default search in the themed command palette.
