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

![Dicey Home: notifications and media on the left, COMMANDS with the Omarchy menu above the WORKSPACES console, and the HARDWARE monitor on the right](preview.png)

**Alpha software (0.x).** The current release is **v0.2.0**. Interfaces and
compatibility with upstream Omarchy releases may change between `0.x` versions.
`omarchy plugin update` follows `main`, not SemVer tags.

The plugin ID is **`dicey.home`**. This is an independent repository; no other
Dicey checkout, installer, or synchronization service is required.

## Screenshots

| | |
|---|---|
| ![Dicey Home at rest: COMMANDS shows the Omarchy menu as tiles beside notifications, media, workspaces and hardware](docs/screenshots/home.png) | ![Dicey Home in glass mode: the same dashboard over a blurred stock Last Horizon wallpaper with translucent cards](docs/screenshots/home-glass.png) |
| **Home.** With an empty search, **COMMANDS** shows the same options as Omarchy's menu (Apps, Learn, Appearance, Trigger, Setup, Install, Remove, Update, About, System). Media and notifications (grouped by app, here with Signal open) sit on the left, **WORKSPACES** below the commands, **HARDWARE** on the right. | **Glass.** Glass: On blurs the wallpaper behind translucent cards; Solid (left) keeps matte surfaces. The choice is saved. |
| ![INSTALL: the Install submenu as tiles inside Home, with Style focused](docs/screenshots/submenu.png) | ![A follow-up question inside Home: Remove › Pick a theme to remove, as three columns of options](docs/screenshots/picker.png) |
| **Submenus.** Install, Style, Capture, System and every other submenu open inside COMMANDS. Backspace or Esc goes back one level and returns the cursor to where you were. | **Follow-up questions.** When an action run from Home asks a question (here Remove › Theme), the picker opens in COMMANDS instead of a separate card. Esc returns to the menu it came from. |
| ![Search results for "term": terminal apps, the Install › Terminal menu and a web-search tile](docs/screenshots/search.png) | ![All apps as scrollable icon tiles with the uninstall confirmation open, Cancel focused](docs/screenshots/all-apps.png) |
| **Search.** Typing turns COMMANDS into matches: apps, commands and a web search through the default browser's engine. Inside a submenu, search covers that submenu only. | **All apps.** The Apps tile shows every application as a scrollable grid (mouse wheel, scrollbar, or PgUp/PgDn). Delete asks to uninstall inside Home, with Cancel focused. |

Screenshots are rendered offscreen from this repository's QML with sample data:
the notifications, user name, app list and process list are placeholders, and
the workspace console uses a test fixture; the glass shot blurs Omarchy's stock
Last Horizon wallpaper. CPU, memory and network readings are
live from the capture machine.

## Features

- **Notifications.** Click the Home bar icon to open Home at
  **Notifications**: recent notifications grouped by app with the app's icon,
  with browser notifications grouped by website (and named after the matching
  Omarchy web app, if installed). Groups start collapsed; open one to see its
  entries, and press Enter on an entry to jump to the app it came from. Remove
  an entry or a group with ×, or clear everything; this only tidies Home's list
  and never touches Omarchy's history or toasts. The bar icon shows DND status.
  See [notification behavior and host limitations](docs/notifications.md).
- **Command palette.** A 720-logical-pixel command palette for Omarchy's
  existing application/menu launcher, with the stock ranking, routes, menu
  actions, app uninstall and dmenu behavior intact.
- **Dicey Home.** Press **Ctrl+Shift+F** inside the launcher to toggle a native
  dashboard covering the entire display and bar, with a live hardware monitor,
  MPRIS media controls, output volume/mute, and a live Hyprland workspace
  console (every monitor, workspace and window, with drag-and-drop and keyboard
  control). Layout, glass mode, and workspace labels are remembered across opens
  and shell restarts.
- **Commands in Home.** **COMMANDS** is Omarchy's own menu as tiles. Every
  submenu opens in place, with a breadcrumb such as `INSTALL › STYLE`.
  Backspace/Esc go back one level, and longer menus and All apps scroll with
  the wheel, scrollbar, arrow keys, or PgUp/PgDn. Questions an action asks next (Remove › Theme, Setup › Plugins,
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

### Runtime dependencies

No build, privilege elevation, background installer, or extra daemon is
required. Omarchy supplies the core runtime tools; optional tools are checked at
runtime and degrade gracefully when absent:

- **Omarchy Shell & helpers:** `omarchy`, `omarchy-shell`,
  `omarchy-theme-list`, `omarchy-theme-current`, `omarchy-theme-set`,
  `omarchy-hyprland-focus-app`, `omarchy-hyprland-workspace-layout-toggle`,
  `omarchy-audio-output-sink`, `omarchy-cmd-default-browser`, and
  `omarchy-launch-webapp`
- **Desktop runtime:** Qt 6.12, Quickshell 0.3.2 (MPRIS), Hyprland 0.56+
  (`hyprctl`, Hyprland IPC socket, and Lua `hl.dsp`), and Python 3 (standard
  library only)
- **System CLI tools:** `pactl` (`libpulse`), `wl-copy` (`wl-clipboard`),
  `notify-send` (`libnotify`), XDG tools (`xdg-open`, `xdg-settings`,
  `xdg-mime`, `xdg-terminal-exec`), `uwsm-app` (and `gtk-launch` for desktop
  entry launching/matching), and coreutils (`bash`, `stat`, `mkdir`)
- **Optional tools:** `wpctl` (WirePlumber fallback for audio sink name),
  `nvidia-smi` (NVIDIA GPU utilization), `btop` (Hardware console process/system
  view), `disktree` and `ncdu` (Storage tile, in that order; falls back to the default
  file manager via `xdg-open`)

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

Tested on **Omarchy 4.5.0 / Quattro (`omarchy 4.5.0-3`), Qt 6.12, Quickshell
0.3.2, and Hyprland 0.56**. The installed menu is adapted with checked anchors;
an unsupported upstream menu falls back to its stock implementation instead of
applying a partial transformation. Other Omarchy releases are not yet a tested
compatibility promise.

```bash
omarchy plugin update dicey.home
```

Omarchy fetches `origin HEAD` (the remote default branch) and fast-forwards the
installed checkout, even when detached; it does not choose a tag based on SemVer.
See [Releases and marketplace checklist](docs/publishing.md) for releases, rollback limitations
and migrating a manually copied install. The clone-source metadata deliberately
keeps existing `omarchy.menu` shortcuts and stock-menu restoration working.

No build, privilege elevation, background installer, additional daemon or remote
build is required. A configured default browser and XDG helpers are needed for
browser/file actions. See [Security boundaries](docs/security-review.md):
search queries may go to your configured engine while typing, browser search
preferences are read-only, and avatars/media artwork come from your session.
Notification text is read locally from Omarchy's `live.json`/`history.json`; it is
not sent over the network or duplicated into another history database. One
shell-owned Python helper watches those files while Home is loaded. Only the
keys of removed entries (no content) are stored in Home's own state. Notification
content renders as plain text; sender images, URLs and stored commands are not
loaded or executed. The only host command is DND, through public IPC.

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
Omaplug.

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
