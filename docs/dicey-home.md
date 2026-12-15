# Dicey Home

## Design

The launcher becomes a wide command palette: a small accent-colored route
heading, a user-profile portrait, a large inset search field, spacious icon-led rows, an accent cursor
rail, labeled calculator/web sections, and a quiet keyboard-hint footer.
Its normal width is 720 logical pixels (the original is 300), clamped to the
display width. The list scrolls at approximately 430 logical pixels in height.
Caller-specified dmenu widths, selection dialogs, and input prompts retain
their compact layout.

All colors come from `Color.menu` and `Color.accent`; structural values use
`Style` and `Border`. There is no private palette or theme-set hook. Changes to
the global theme, font, border specifications, and rounding apply live.

## Dicey Home

Press **Ctrl+Shift+F** while the launcher is open, or use its visible layout
control, to switch between the compact launcher and **Dicey Home**. The native
tile surface fills the entire display, covering the bar as well as the workspace.
Colors, typography, spacing, and rounding follow the global theme.

The four groups are **Notifications**, **The machine**, **In the flow**, and **Make
space**. The notification card (grouped by app and website) replaces the old daily-tool Workspace shortcuts;
applications remain available through search and **All apps**. **All apps** displays the stock
application library as tiles.

With an empty search, **COMMANDS** shows the root options of Omarchy's
menu as tiles (glyphs from the menu definitions; Apps previews four app icons
and opens **ALL APPS** instead of the stock dock). Every submenu renders in
place with a breadcrumb (`INSTALL › STYLE`); Backspace with an empty search
or Esc goes back one level, and the cursor returns to the submenu you left. Search inside a submenu is scoped to it (the
stock descendant search); web results and the calculator stay at the top level.
Menus longer than the grid scroll with the wheel, scrollbar, arrow keys, or PgUp/PgDn.
When an action run from Home asks a follow-up dmenu question within five
seconds (Remove › Theme, Setup › Plugins, Update › Timezone, …) Launcher marks
the request as hosted and 02 shows its options in three columns, with
checkmarks and Apply for multi-select and the search field as the input for
`mode: "input"`. Esc answers nothing to the script and reopens the menu the
action came from. Pickers from keybindings or scripts keep the compact card.
Delete on an app asks for uninstall confirmation inside 02 (Cancel first).
Ctrl+Shift+F switches between Home and the compact palette at the current
route. Search uses the original ranking, routes,
calculator, and browser-default web search. The web-search tile reads
`Search “<query>”` with the resolved engine and browser as a caption (for
example `Unduck · Chrome`), and when it is the first match the counter names
it (`1 match · ↵ Unduck · Google Chrome`). Enter in search opens the first
match; Down enters the tile grid, arrows navigate spatially, and Enter opens a
tile or focuses a widget's controls. Delete on an application result asks
for uninstall confirmation inside 02. Tab reaches the Hardware console's Top Processes
list: ↑↓ move the row cursor, Page Up/Down move a page, and Enter (or a
double-click on a row) opens btop when it is installed.

Application tiles display their desktop-entry icons through the shared Omarchy
icon resolver. Images
load asynchronously at the display's pixel density; missing or unreadable icons
retain the fallback glyph. The obsolete Workspace icon-discovery helper has been removed.

The home explicitly tracks the overlay surface's full width **and height** and
ignores bar exclusion zones. Dashboard tile sizes use the remaining viewport height rather than a
fixed maximum, so the presentation fills the screen vertically as well.
Closing the launcher reveals the bar again; its configuration is not changed.

Typing updates the TextField immediately. Filtering runs after a short 35 ms
typing pause; Enter, Down, and layout switching flush pending input first.
Results publish once after a completed model rebuild, not once per appended
row. A recycled GridView renders only the visible result tiles, and the hidden
compact ListView is detached while Dicey Home is active. Click and Delete
actions resolve stable item IDs against the current model to avoid stale-index
selection during asynchronous updates.

Activity is real Linux CPU/core usage, memory, temperature, network throughput,
process count, and home-filesystem space. It refreshes roughly every 2.5 seconds
while the dashboard widgets are visible, and stops while closed or displaying
search/application results. Activating the activity tile opens real `btop` in
the default terminal. Storage opens `disktree` when installed, then `ncdu`, otherwise the default
file manager. The tiles render lightweight metrics; they do not embed a PTY.

Currently Playing sits at the top of the left column above Notifications and
keeps one height (232 px on screens at least 950 px tall, 196 px otherwise)
while a player is Playing or Paused. With no player, or a Stopped one, the whole
card (including the output volume row) is hidden and Notifications fills the
left column. It uses
native MPRIS metadata/artwork, shuffle, previous, play/pause, next, repeat
(off → playlist → track), seek and player switching (a popup when more than one
player exists). Controls honor the selected player's reported capabilities;
unsupported ones stay in place at reduced opacity. Clicking the cover or title
raises the player and closes Home. The vinyl spins only while Home is open and
playback runs. Output volume/mute use Omarchy's physical-output resolver and
`pactl`, including DSP routing; the row names the output (`audio.sinkName`,
hidden on cards narrower than 300 px).

### WORKSPACES

The rest of the centre column, below the app grid, is a live map of Hyprland.
`home/WorkspaceService.qml` runs `workspaces.py --watch` only while Home is
open; it streams snapshots (monitors in reading order, Omarchy per-monitor
blocks, per-workspace layout modes, specials and window geometry) and executes
validated actions. Each monitor has a lane with its name, logical size, layout
and a **THIS SCREEN** marker on Home's own monitor. Scrolling layouts also
show a rail for navigating columns.

The stage and the filmstrip below it show windows at their Hyprland positions,
with floating windows above tiled ones. Hover over a window or select it to
see its app name. An accent border marks Hyprland focus. A double sand ring
marks Home's selection. Click a thumbnail to preview a workspace in Home.
Use `+` to reserve the next free slot.

While Home is open, Quickshell requests still frames from the Wayland windows
that match the Hyprland addresses. This can show content from other workspaces.
If a frame is unavailable, Home shows the app icon or an initial. Home keeps
the previews in memory and releases them when it closes.

![Workspace filmstrip with two tiled windows, a floating window and four workspaces](screenshots/workspace-filmstrip.png)

Tabs, Send-to keycaps, the inspector's **All** list and the helper's snapshot
use the displayed workspace number for sorting (`1, 2, 3 … 10`). Ties break
by ID and then monitor reading order. Named workspaces follow in alphabetical
order. A new slot appears between its neighbours.

Home shows the slot number for a workspace in its monitor's own block and the
raw ID for a guest. For example, a guest numbered `21` reads `21` on its tab,
its **All** header and the stage. A tab grows to fit a 16-character label.
The filmstrip scrolls sideways when the tabs cannot all fit. Tabs scrolled
out of view cannot receive drops.

One monitor fills the console. Two sit side by side or stack when each stage
can keep at least 96 px. With three or more monitors, or two on a compact
screen such as 1366×768, Home switches to focus mode. The
selected lane gets the stage and the others collapse to a slim 30 px strip
(monitor name + one-line tab chips, still clickable and still drop targets),
so the stage keeps at least 96 px. Lanes hug the height of their fitted
previews on tall displays, giving any leftover height to the inspector and
specials band below.

Below the desk, the inspector lists the selected workspace's windows (or all of
them) with status chips (`col 2/4`, `tiled`, `float`, `full`, `max`,
`group 2/3`, `offscreen`, `clipped`) and per-row jump (and close Home), float,
scratchpad and close (click twice) actions, plus a strip that toggles Float /
Pin / Full / Group on the selected (or focused) window. The toggles are always
shown; on narrow or short bands only the secondary text (class, pid) drops
out. Group lights for any group Hyprland reports, including a one-member one.
The specials panel always shows `special:scratchpad`, every other special
workspace (`special:minimized` as **Minimized (dock)**, restoring to its
origin tag or else the selected lane; leaving the dock by any route — restore,
drag or send — drops Omarchy's `omarchy-minimized-from-*` tag), Send-to
keycaps (existing slots scroll sideways; the next free slot and Scratch stay
pinned) and workspace actions (layout, move to the next monitor, rename).

#### Viewing vs live

Selecting never switches a monitor. Each lane keeps a Home-only preview (the
workspace its stage shows, initialised to the monitor's live workspace when
Home opens); selecting a workspace or a window only changes that preview and
the inspector. The monitor's **live** workspace has an accent underline and dot
on its tab and a **● LIVE** chip in the lane header; a workspace you are only
**viewing** has a sand border and a **VIEWING · SWITCH ↗** chip. Hyprland only
changes on the explicit actions:

| Gesture | Inside Home only | Changes Hyprland |
| --- | --- | --- |
| Tab | click, scroll over the filmstrip, **←→**, **1–0**, **Alt+1–0** preview it | double-click, **Enter** (no window selected), lane **Switch ↗** or footer **Switch ↗**: switch the monitor and close Home; **Space**: switch and stay |
| Window (tile, inspector row, special chip) | click selects it | double-click, **Enter**, row **↗**: focus it and close Home; **Space**: focus and stay; a docked (minimized) window restores instead |
| Scrolling strip rail segment | click selects the column's window | — |

**Alt+Shift+1–0** (anywhere) and **Shift+1–0** (in the console) send the
selected window to that slot silently; the monitor keeps what it shows.
Changing a previewed workspace's layout (**L**) briefly makes it active (the
toggle script acts on the active workspace) and then puts the live workspace
back, and focus returns to the window (or monitor) that had it — also when the
layout change is on another monitor, and also when the toggle fails. The
restoration only runs while the monitor still shows the workspace it switched
to, so navigating in the meantime is never undone. Named workspaces switch like
numbered ones when their name is plain (letters, digits, `.`, `_`, `-`); a
named workspace with any other name is preview-only, consistently for
double-click, **Enter**, **Space** and **Switch ↗**.

#### New (draft) workspaces

**+** (or **N**) reserves the lowest free slot of the lane — real and draft
workspaces both count, so all ten slots in use reports an error — as a
Home-only **draft**: an empty tab in its numeric place, previewed on the stage
(`Empty workspace · drag a window here or press Shift+<slot>`), listed in the
Send-to keycaps, and a drop target like any workspace. Hyprland is not touched,
so selecting another workspace to pick up a window never destroys it. Moving a
window onto the draft (drag onto its tab, stage or keycap, or **Shift+slot**)
creates the real workspace on that monitor with the window in it, and the draft
gives way to it on the next snapshot. A draft's label (**R**) stays with the
draft until it becomes real (then it is saved); a draft tab's **×** discards it
with its label, and unused drafts are dropped when Home closes. If any
workspace of a monitor's own block disappears from Hyprland while Home is open —
emptied by closing or moving its last window, or dropped while another tab is
viewed — it stays as an empty draft tab (workspaces moved to another monitor
from Home excepted).
**1–0** on a free slot also opens a draft there.

#### Drag and drop

Drag any window (stage tile, inspector row, special chip) onto a tab, stage,
keycap or special well of another workspace to move it there silently; drag a
tab onto another lane to move the workspace. Within the same workspace:

- a **tiled** (dwindle or scrolling) window dropped on another tiled window's
  tile or inspector row swaps places with it (the target washes sand and reads
  **⇄ SWAP**) via `swapWindows`;
- a **floating** window dropped anywhere on its own stage moves there (keeping
  the point it was grabbed at; from a row it centres on the drop point),
  clamped to the monitor's work area, via `repositionWindow`;
- a tiled window over its own empty stage is not a drop target.

Both work on a workspace that is only being previewed: Hyprland 0.56's
`hl.dsp.window.swap({ target, window })` names both windows, and the floating
move is relative to the live position read in the same `hyprctl eval`. Each runs
in one atomic eval that afterwards restores the monitor's shown workspace, then
the cursor, then the focused window (or monitor) if a dispatcher moved them —
focus last, because warping the cursor under `follow_mouse` can refocus
whatever is under the pointer.

Mouse otherwise: wheel over a scrolling stage pans the preview, and wheel (or
touchpad scroll) over a lane's filmstrip steps through that monitor's
workspaces. Keyboard:
**Tab** (or **Down** from the app grid) enters the console, **Shift+Tab** /
**Up** leaves; **←→** and **1–0** preview, **↑↓** windows, **Enter** switch /
jump and close, **Space** switch / jump and stay, **Shift+1–0** send silently,
**T** float, **F** fullscreen, **P** pin, **G** group, **S** scratchpad, **L** /
**Shift+L** layout, **N** new draft, **R** / **F2** rename, **W** scope,
**Delete** twice closes, **[ ]** pan, Esc unwinds (a drag first — Esc during a
drag always cancels it until the button is released, even with a close armed
or a pan set, so the release never drops; then rename, armed close, pan; the
click after a drag never fires).
**Alt+1–0** (preview) / **Alt+Shift+1–0** (send) work anywhere in Home,
whatever has focus, except while a tab label is being renamed (then they are
ignored). Other printable keys jump to search.

Actions that act on "the active" window or workspace (group toggle, layout
switch, moving a workspace to another monitor) first confirm, inside Hyprland,
that focus really landed on the requested target, and fail as `stale`
otherwise. A moved workspace's new id is read from the destination monitor
itself before its Dicey label migrates. The watcher's IPC reads are cancellable
and it owns its action subprocesses, so closing Home stops it in well under a
second even if Hyprland stalls.

`DICEY_WORKSPACES_FIXTURE=/path/to/fixture.json` (see `tests/fixtures/hypr/`)
makes the console read a fixture instead of Hyprland; actions then run as dry
runs.

Layout and hidden tiles are saved immediately and survive opens, shell restarts,
and plugin reinstalls. The existing fullscreen preference migrates to Dicey
Home. Root, Apps, submenus, and follow-up pickers launched from Home open inside
Dicey Home when selected; standalone pickers and dmenu dialogs opened from
keybindings or external scripts retain the compact card without changing that
preference. Escape clears search, backs out of submenus or All apps, or closes
the launcher. Ctrl+Shift+F switches between Home and the compact palette at the
current route and updates the saved layout.

The preference is stored outside the plugin at
`~/.local/state/omarchy/dicey.home/layout.json` (or under `$XDG_STATE_HOME`
when set), together with the Glass/Solid choice, the Dicey workspace labels
(`workspaceLabels`, keyed by workspace id) and the Hardware console's
temperature unit (`°C`/`°F`) and poll rate (1.2s/2.5s). Keys from the retired
Focus timer are ignored and dropped on the next save.
For automation:

```bash
omarchy-shell shell call dicey.home toggleHome ''
omarchy-shell shell call dicey.home toggleTile 'network'
omarchy-shell shell call dicey.home paneAction 'ws:label:12:research'
omarchy-shell shell call dicey.home paneAction 'ws:{"op":"setLayout","id":12,"mode":"scrolling"}'
omarchy-shell shell call dicey.home paneAction 'media:shuffle'
omarchy-shell shell call dicey.home toggleGlass ''
omarchy-shell shell call dicey.home setTempUnit 'F'
omarchy-shell shell call dicey.home setPollInterval '2.5'
```

`toggleFullscreen` remains a compatibility alias. The implementation plan and
follow-up work are in [home-plan.md](home-plan.md).

## Activation

```bash
omarchy plugin add https://github.com/dicey-dev/dicey-home.git
omarchy plugin enable dicey.home
```

The `omarchy.clonedFrom: omarchy.menu` manifest metadata makes Omarchy route
existing menu calls to this plugin and replaces the menu widget in its current
bar position. Standard shortcuts remain:

- `Super+Space`: command palette/root menu.
- `Super+Alt+Space`: applications.
- Existing theme/background/menu shortcuts retain their routes.
- Arrow keys, Page Up/Down, Enter/Right, Escape, Backspace/Left, mouse selection,
  paste, app uninstall via Delete, and dmenu selection/input retain stock behavior.
- Right-clicking the bar menu icon opens the default terminal.

Return to the packaged menu with:

```bash
omarchy plugin enable omarchy.menu
```

## Search

Apps and menu actions retain their original ranking. Root and Apps searches
also show:

- **Calculator:** `24 * 7`, `(12 + 8) / 5`, `2^10`, `sqrt(144)`, `18 % 5`.
  An answer is shown first; selecting it copies the answer to the clipboard.
  `=42` explicitly evaluates a plain number. Supported functions: `sqrt`, `abs`,
  `round`, `floor`, `ceil`, `pow`, `min`, `max`, `sin`, `cos`, `tan`, `ln`, and
  `log`/`log10`. Trigonometry uses radians; `pi`/`π` and `e` are constants.
  `%` means modulo. Invalid, incomplete, or non-finite expressions do not
  produce an answer. Expressions are parsed locally without `eval`.
- **Web:** a search action using the **default search engine of the default
  browser**, plus up to four best-effort preview titles and domains from that
  engine. Prefixing a query with `?` makes a web-only search (for example
  `? hyprland documentation`). The row shows the detected engine and browser.
  Requests start after 450 ms without typing, for queries of at least three
  characters. Only the configured engine receives preview queries; arithmetic
  and other submenus do not make requests. Results are cached in memory for
  five minutes, with at most thirty queries, keyed by browser/profile/engine.
  Nothing is written to a search-history file.

Search actions re-read the browser and engine settings at activation, build the
engine's configured URL, and use `omarchy launch browser`. Result links also open
in the current global default browser. Network previews do not launch a browser.
Late results cannot change the currently selected app/action.

Browser detection follows Omarchy: `omarchy-cmd-default-browser` first (the
same helper `omarchy launch browser` uses; found on `PATH` or under
`$OMARCHY_PATH`/`/usr/share/omarchy`), then `xdg-settings get
default-web-browser` with `BROWSER` unset, then the HTTPS `xdg-mime`
association. Omarchy's link router `omarchy-browser.desktop` is never taken as
the browser (on Omarchy `xdg-settings` names it, which used to report "Search
setting unavailable"). Chrome (including `com.google.Chrome.desktop`), Chromium,
Brave, Brave Origin, Vivaldi, and Edge use their last-used profile's saved search preferences, with a
read-only Web Data database lookup when needed. No history, cookies, or browser
settings are modified. The selected engine is refreshed each time the launcher
opens; changing the browser or engine invalidates the corresponding cache key.
Custom URL engines such as Unduck and their bang syntax are preserved.

Firefox, LibreWolf, Floorp, and Zen (`zen.desktop`, `app.zen_browser.zen.desktop`) delegate searches to their native `--search`
command, so the browser itself selects its configured engine. These browsers
do not fetch launcher previews. Chromium-family engines use best-effort HTML
previews; Bing RSS is used only when Bing is the configured engine. Engines
that require JavaScript, block automated requests, or do not return recognizable
results show **Preview unavailable**, while Enter still searches in the browser.
There is no substitute provider. Unsupported browsers, POST-only search engines,
and profiles whose settings cannot be resolved report that limitation instead
of silently using a different engine. Custom wrapper/profile-directory flags
are not resolved; profile selection follows Omarchy's normal browser invocation.

## User profile

The top-right corner displays your username and a circular profile photo. With
no photo configured, it shows a theme-colored initials badge. The portrait is
center-cropped, so rectangular images also fit cleanly; unreadable images use
the initials fallback.

The launcher checks these locations in order each time it opens:

1. `~/.config/omarchy/launcher-avatar` — a launcher-specific image.
2. `~/.face` — your standard user-profile image.
3. `~/.face.icon` — an alternate standard user-profile image.
4. `/var/lib/AccountsService/icons/$USER` — the system account image, if available.

To set a launcher-specific photo, copy a PNG, JPEG, or WebP image to the first
location (the file does not need an extension):

```bash
cp "/path/to/your-photo.png" ~/.config/omarchy/launcher-avatar
```

Reopen the launcher to load it. Replacing the same image file also refreshes on
the next open. Profile images stay outside this repository. The profile border,
initials, username, and session label follow the global theme; compact selection
and input dialogs omit the profile area.

## Implementation and updates

`Launcher.qml` reads the installed `Menu.qml` and mounts a decorated instance
inside the existing shell. `Makeover.js` applies a small set of exact, unique
source adaptations for the visual layout and extra result rows. The installed
`MenuModel.js` and stock application library remain the source of truth;
application icons, hidden-entry rules, launch feedback, user JSONC extensions,
menu providers, guards, navigation, uninstall flow, and selection-file protocol
continue to use Omarchy's implementation. On builds where the injected menu
facade lacks `appLibrary` or is revoked following a shell-configuration change,
a local instance of the installed `AppLibrary.qml` provides the same operations.
This keeps launcher shortcuts working after changing bar/widget settings.
Calculator copying uses the installed `wl-copy`
so the answer remains available after the palette closes.

This approach avoids maintaining a frozen copy of the full menu engine. Each
new instance reads the installed source, so upstream features are inherited.
If an upstream update changes an adaptation anchor or fails QML compilation,
the plugin opens the original menu and records the reason in `inspect()` and
the Quickshell log. The plugin does not edit packaged Omarchy files.

The menu is mounted lazily and reads the installed source when mounted. Plugin
changes request a shell rescan. If the running Quickshell retains its component
cache, run `omarchy restart shell` after installing an update. Activation itself
does not require Hyprland edits.

## Verification

```bash
tests/run.sh
tests/run.sh --compat
omarchy plugin validate .
omarchy-menu toggle apps
omarchy-shell shell call dicey.home inspect ''
omarchy-shell shell call dicey.home search '24 * 7'
omarchy-shell shell call dicey.home inspect ''
```

`inspect` reports enhancement/fallback state, dimensions, current/saved layout,
state-file path, theme colors, route, result types, selection, search engine, and network status.
`search` edits the open palette's filter through the same stock filter function
used by the keyboard.

On an idle desktop, run the live layout regression check:

```bash
python3 -B tests/verify_launcher_layout.py
```

It requires `wtype`, opens the launcher, exercises the actual keyboard shortcut,
checks query/selection preservation and compact dialogs, and restarts the shell
once to verify persistent layout restoration. It restores the original layout
preference and closes the launcher afterward.

The native dashboard regression check additionally verifies real telemetry,
spatial keyboard navigation, focus continuation, saved tiles, and MPRIS controls
using a silent test-only player:

```bash
tests/run.sh
python3 -B tests/verify_home.py
```

The live check requires `wtype`, `python-dbus`, and `python-gobject`, restarts the
shell once, and restores layout/tile choices and workspace labels. It does not
change real playback, audio settings, Wi-Fi, notification mode, session locking,
windows or workspaces.

Workspace actions are checked live with disposable GTK windows
(`tests/hypr_window_fixture.py`, class `dicey.ws.fixture`) on free slots only;
everything it touches (layout files, labels, visible workspaces, focus) is
restored afterwards:

```bash
python3 -B tests/verify_workspaces.py
```

For input latency, batched publications, virtualized delegate counts, and full
screen geometry on an idle desktop:

```bash
python3 -B tests/verify_launcher_performance.py
```
