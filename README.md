# Dicey Home

**A full-screen command center and themed command palette for Omarchy:** run
any Omarchy menu command, launch apps, search the web, calculate, read
notifications, control media and volume, watch your hardware and manage
Hyprland workspaces from one keyboard-driven surface that follows your Omarchy
theme.

[![Release](https://img.shields.io/github/v/release/dicey-dev/dicey-home?include_prereleases&label=release)](https://github.com/dicey-dev/dicey-home/releases)
[![License](https://img.shields.io/badge/license-Apache--2.0%20AND%20MIT-blue)](LICENSE)
[![Omarchy plugin](https://img.shields.io/badge/omarchy-plugin-cba6f7)](https://plugins.omarchy.org/)
![Status: alpha](https://img.shields.io/badge/status-alpha%200.x-orange)

![Dicey Home: notifications and media on the left, 02 / COMMANDS with the Omarchy menu above the 04 / WORKSPACES console, and the 03 / HARDWARE monitor on the right](preview.png)

**Alpha software (0.x).** The tagged baseline is **v0.1.0**, before the
notification work. Notifications on `main` are unfinished, untagged development;
they are not a released or marketplace-ready feature. Compatibility may change.
Omarchy updates follow `main`, not tags, so an ordinary update includes that WIP.

The plugin ID is **`dicey.home`**. This is an independent repository; no other
Dicey checkout, installer, or synchronization service is required.

## Screenshots

| | |
|---|---|
| ![Dicey Home at rest: 02 / COMMANDS shows the Omarchy menu as tiles beside notifications, media, workspaces and hardware](docs/screenshots/home.png) | ![Dicey Home in glass mode: the same dashboard over a blurred stock Last Horizon wallpaper with translucent cards](docs/screenshots/home-glass.png) |
| **Home.** With an empty search, **02 / COMMANDS** shows the same options as Omarchy's menu (Apps, Learn, Appearance, Trigger, Setup, Install, Remove, Update, About, System). Notifications and media sit on the left, **04 / WORKSPACES** below the commands, **03 / HARDWARE** on the right. | **Glass.** Glass: On blurs the wallpaper behind translucent cards; Solid (left) keeps matte surfaces. The choice is saved. |
| ![02 / INSTALL: the Install submenu as tiles inside Home, with Style focused](docs/screenshots/submenu.png) | ![A follow-up question inside Home: Remove › Pick a theme to remove, as three columns of options](docs/screenshots/picker.png) |
| **Submenus.** Install, Style, Capture, System and every other submenu open inside 02. Backspace or Esc goes back one level and returns the cursor to where you were. | **Follow-up questions.** When an action run from Home asks a question (here Remove › Theme), the picker opens in 02 instead of a separate card. Esc returns to the menu it came from. |
| ![Search results for "term": terminal apps, the Install › Terminal menu and a web-search tile](docs/screenshots/search.png) | ![All apps as paged icon tiles with the uninstall confirmation open, Cancel focused](docs/screenshots/all-apps.png) |
| **Search.** Typing turns 02 into matches: apps, commands and a web search through the default browser's engine. Inside a submenu, search covers that submenu only. | **All apps.** The Apps tile shows every application as tiles, a page at a time (PgUp/PgDn). Delete asks to uninstall inside Home, with Cancel focused. |
| ![Bar icon in three states: six unread with one urgent, all read, and do not disturb](docs/screenshots/bar-widget.png) |  |
| **Bar icon.** Unread count (urgent color when an urgent notification is unread), all read, and the DND pause marker. |  |

Screenshots are rendered offscreen from this repository's QML with sample data:
the notifications, user name, app list and process list are placeholders, and
the workspace console uses a test fixture; the glass shot blurs Omarchy's stock
Last Horizon wallpaper. CPU, memory and network readings are
live from the capture machine.

## Features

- **Notification hub.** The existing Home bar icon shows an unread count (up to
  **99+**), urgency and DND status. Click it to open Home at **Notifications**.
  Read the newest live/recent entries, filter unread, explicitly mark all read,
  toggle DND, or use the host's latest-toast/replay controls. Clearing shared
  history requires confirmation; opening Home never marks or deletes
  notifications. See [notification behavior and host limitations](docs/notifications.md).
- **Command palette.** A 720-logical-pixel command palette for Omarchy's
  existing application/menu launcher, with the stock ranking, routes, menu
  actions, app uninstall and dmenu behavior intact.
- **Dicey Home.** Press **Ctrl+Shift+F** inside the launcher to toggle a native
  dashboard covering the entire display and bar, with a live hardware monitor,
  MPRIS media controls, output volume/mute, and a live Hyprland workspace
  console (every monitor, workspace and window, with drag-and-drop and keyboard
  control). Layout, glass mode, and workspace labels are remembered across opens
  and shell restarts.
- **Commands in Home.** **02 / COMMANDS** is Omarchy's own menu as tiles. Every
  submenu opens in place, with a breadcrumb such as `02 / INSTALL › STYLE`.
  Backspace/Esc go back one level, and PgUp/PgDn page through longer menus and
  All apps. Questions an action asks next (Remove › Theme, Setup › Plugins,
  Update › Timezone and the like) open in Home, as does the uninstall
  confirmation. Pickers opened from keybindings or scripts keep the compact
  card. Ctrl+Shift+F switches layouts without leaving the current menu.
- **Web search and calculator.** Web searches use the default browser's
  configured search engine, including custom URL engines such as Unduck.
  Preview results come only from that engine; providers without usable previews
  still open through the browser. Chromium-family settings are read-only;
  Firefox-family searches use native browser search. Arithmetic such as
  `24 * 7` or `sqrt(144)` is answered inline and copied on Enter.
- **Profile header.** The header includes your username and a circular portrait.
- **Live theming.** Colors, fonts, borders, spacing, and rounding follow the
  live global Omarchy theme. Existing menu IPC and shortcuts route to this clone.

Source, design, installation, and behavior are documented in
[`docs/dicey-home.md`](docs/dicey-home.md).

## Install

```bash
omarchy plugin add https://github.com/dicey-dev/dicey-home.git
omarchy plugin enable dicey.home
```

Uses the installed Omarchy menu, Quickshell/MPRIS, `wl-copy`, Python 3
(standard library only), `pactl`, `nmcli`, XDG tools, and `notify-send`. `btop`,
and `ncdu` controls honor availability.

## Configuration

- **Layout.** Ctrl+Shift+F (or the launcher's layout control) switches between
  the compact palette and Dicey Home; the choice is saved.
- **Portrait.** The header uses `~/.config/omarchy/launcher-avatar` or your
  standard user-profile image, with a theme-colored initials badge when no photo
  is available.
- **Search engine.** Change it in your default browser; the launcher re-reads it
  each time it opens.
- **Automation.** `omarchy-shell shell call dicey.home toggleHome ''` and the
  other IPC calls are listed in [`docs/dicey-home.md`](docs/dicey-home.md).

Preferences live under `$XDG_STATE_HOME/omarchy/dicey.home` (default
`~/.local/state/omarchy/dicey.home`).

## Compatibility, updates and privacy

Tested on **Omarchy 4.0.6 / Quattro, Qt 6.12 and Quickshell 0.3.2**. The installed
menu is adapted with checked anchors; an unsupported upstream menu falls back
to its stock implementation instead of applying a partial transformation.
Other Omarchy releases are not yet a tested compatibility promise.

```bash
omarchy plugin update dicey.home
```

Omarchy fetches `origin HEAD` (the remote default branch) and fast-forwards the
installed checkout, even when detached; it does not choose a tag based on SemVer.
See [Releases and marketplace checklist](docs/publishing.md) for releases, rollback limitations
and migrating a manually copied install. The clone-source metadata deliberately
keeps existing `omarchy.menu` shortcuts and stock-menu restoration working.

No build, privilege elevation, background installer, additional daemon or remote
build is required. Omarchy normally supplies the runtime tools; optional tiles
are unavailable when their applications are absent. `pactl` comes from
`libpulse`, `nmcli` from `networkmanager`, `wl-copy` from `wl-clipboard`, and
`notify-send` from `libnotify`. XDG helpers and a configured default browser are
needed for browser/file actions. See [Security boundaries](docs/security-review.md):
search queries may go to your configured engine while typing, browser search
preferences are read-only, and avatars/media artwork come from your session.
Notification text is read locally from Omarchy's existing snapshot files; it is
not sent over the network or duplicated into another history database. One
shell-owned Python helper watches those files while Home is loaded. Only a read
watermark is stored in Home's own preferences. Notification content renders as
plain text; sender images, URLs and stored commands are not loaded or executed
by the feed. Explicit toast actions are delegated to the host via public IPC.

### Known issues on newer hosts

Observed on Omarchy 4.5.0 (Qt 6.12, Quickshell 0.3.2), outside the tested range:

- Earlier Home builds referred to theme colors as bare `Color.menu.*`, which
  this Qt build resolves to Qt's own `Color` type (a light background with dark
  tiles). Home now uses `Commons.Color.*`.
- The notification reader expects Omarchy 4.0.6's per-notification snapshot
  files; newer hosts store history differently, so the feed can stay empty.
- The Quiet mode tile can show **UNKNOWN** where the host no longer offers the
  `dndState` notification call.

## Rollback and removal

Restore the stock menu with `omarchy plugin enable omarchy.menu`, then use
`omarchy plugin remove dicey.home`. Preferences live outside the checkout
under `$XDG_STATE_HOME/omarchy/dicey.home` (default `~/.local/state/omarchy/dicey.home`)
and are intentionally preserved.

## Development and hot reload

From any checkout (not the installed production folder):

```bash
tests/run.sh
tests/run.sh --compat
omarchy plugin validate .
scripts/dev.py start
# Ctrl+C stops watching and restores the previously enabled menu.
```

Tests use `python3` and `node` from `PATH`, with no npm/pip dependencies or
hardcoded interpreter paths in the test runner. Node is test-only. Installed
Python helpers remain a separate runtime dependency. Internal dashboard
components live in `home/`, following the feature-folder organization used by
[Omaplug](https://github.com/fross100/omaplug).

`tests/run.sh --compat` uses the installed Omarchy menu source. The separate
`tests/verify_*.py` checks operate the real desktop and may restart the shell;
run them only deliberately in an idle graphical session.

Development runs as `dicey.home.dev`, with separate preferences and without
modifying installed `dicey.home` files. No background watcher is installed.
See [Development](docs/development.md) for hot reload, recovery and production updates.

## Docs and license

- [Dicey Home design and behavior](docs/dicey-home.md)
- [Notification hub](docs/notifications.md)
- [Development](docs/development.md)
- [Security boundaries](docs/security-review.md)
- [Releases and marketplace checklist](docs/publishing.md)
- [Changelog](CHANGELOG.md)

Dicey code is Apache-2.0; adapted Omarchy portions remain MIT. Preserve
[`LICENSE`](LICENSE) and [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
Marketplace approval is separate from local validation and is not a security audit.
