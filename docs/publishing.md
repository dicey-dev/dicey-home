# Releases and marketplace checklist

## Versioning

Dicey Home is alpha software and uses `0.x.y` versions. The current release is
**v0.2.0** (following the initial `v0.1.0` baseline). `manifest.json` records
the last released version; while Unreleased changes accumulate between releases,
it does not mean uncommitted or untagged commits were released.
The permanent plugin ID is `dicey.home`; it does not change for new releases.

```bash
python3 scripts/version.py check
python3 scripts/version.py patch "Describe the compatible fix."
# Choose minor for a new compatible feature, or major for a breaking change.
tests/run.sh
tests/run.sh --compat
```

The bump command updates the manifest and dated changelog together; it does not
commit/tag/publish or touch production. Review and merge the release PR, then
tag its exact tested main commit `vX.Y.Z` and publish matching GitHub release
notes. Never move/reuse an existing release tag.

## Install/update semantics

The README's standard Omarchy install needs no build, custom installer or dev
tooling. `omarchy plugin update dicey.home` fetches `origin HEAD` (the remote
default branch), shows changes and fast-forwards to `FETCH_HEAD`, regardless of
the local tracking branch. **It is not a SemVer resolver.**

For a rollback snapshot, review and switch the installed checkout to a release:

```bash
PLUGIN_DIR="$HOME/.config/omarchy/plugins/dicey.home"
git -C "$PLUGIN_DIR" fetch --tags origin
git -C "$PLUGIN_DIR" switch --detach v0.2.0
omarchy-shell shell rescanPlugins
```

Detaching is **not an update-resistant pin**: both
`omarchy plugin update dicey.home` and the all-plugin `omarchy plugin update`
can advance this checkout to the remote default HEAD. There is no pin/exclusion
option in this Omarchy version; avoid both updater forms to hold the snapshot.
Switching back to `main` is optional for updates, not a protection mechanism.
Never discard local edits to force an update. Service changes may require an explicit
`omarchy restart shell`; normal QML edits use the shell's native reload.

For an existing manually copied install: stop development, enable `omarchy.menu`,
back up the existing directory outside the scan root, use Omarchy removal, then
perform a fresh standard install. Removing a non-Git copy backs it up. Preferences
under XDG state are preserved. These are deliberate production actions, not
something a source edit or test runner performs automatically.

## Guide compliance and release evidence

References: [development guide](https://plugins.omarchy.org/develop.html),
[runtime contract](https://github.com/omacom/omarchy/blob/quattro/shell/README.md),
[publishing guide](https://plugins.omarchy.org/publish.html).

- Public single-plugin repository; root manifest, README and both license notices.
- Permanent namespaced ID, safe existing relative entry points, real files and
  no symlinks. `menu` and `bar-widget` are intentionally separate shell entry
  points, not an incorrectly declared nested details panel.
- `Launcher.qml` exposes the menu's opened/open/close lifecycle. The bar widget
  uses the plugin's own ID. `clonedFrom` is deliberately retained to route stock
  menu shortcuts to Home and restore the built-in on disable/removal, as the
  shell's clone contract documents. It is not a temporary author/ID placeholder.
- All runtime helpers, dependencies, browser/network reads, state writes,
  privilege boundaries and user-triggered actions are disclosed. No privileged
  setup, background installer, remote build or bundled executable is required.
- Manifest validation, system `qmllint`, unit tests (including `Text.PlainText`,
  `Commons.Color.*`, and symlink-safe `StateFile.qml` regression suites) and
  actual installed-menu transformation checks run before release. Qt 6.12 theme
  bindings are qualified explicitly through `Commons.Color`, rather than the
  ambiguous global name.
- `python3 -B tests/verify_install.py` uses the official add/update/remove tools
  with temporary HOME/local Git and **stubbed desktop IPC**. This is filesystem
  packaging proof, not a claim of isolated native UI coverage.
- Native `.dev` checks exercise menu/dashboard loading, arithmetic, state
  separation, invalid updates, edited-source deployment and activation restore.
  Live layout tests cover Escape/open/close and restart persistence. Supported
  host: Omarchy 4.5.0 / Quattro (`omarchy 4.5.0-3`), Qt 6.12, Quickshell 0.3.2,
  Hyprland 0.56. Other versions are not promised.

Version-history correction (2026-11-07): the premature 2.x tags/releases were
withdrawn and version-bearing history was rewritten with owner authorization.
Only the pre-notification v0.1.0 alpha release remains. Existing clones may
diverge; do not force-reset installed local edits. Preserve them and deliberately
re-clone/migrate if needed. This is a one-time correction, not a release policy.

## Preview and screenshots

`preview.png` (1600x900, 16:9) is the marketplace card/detail image; the
marketplace accepts a root `preview.png|jpg|jpeg|webp|avif` up to 40 MP and
50 MB, cover-crops cards (about 720 px) and fits detail views within 1600 px.
`docs/screenshots/*.png` (1920x1080) illustrate
the README. They show the resting dashboard (02 / COMMANDS) in solid and glass
mode, the Install
submenu, a hosted follow-up picker, search, All apps with the uninstall
confirmation, all captured back to
back so the clock and data agree.

They are rendered offscreen from this repository's QML in a separate
Quickshell process, never from the live desktop: the user name is a placeholder
with no portrait, notifications are synthetic snapshot files, media is a
generated sample track on a private D-Bus session, and the app grid uses a
fixed set of stock desktop entries. Activity readings are real but anonymous.
The 2026-11-29 capture runs on a private D-Bus session with no media player,
replaces the top-process list with placeholders and draws 04 / WORKSPACES from
`tests/fixtures/hypr/dual-stacked.json`. Its notification card reads a
substituted in-memory store of synthetic rows (no host files or IPC). The glass shot blurs the stock
`themes/last-horizon/backgrounds/4-new-horizons.jpg`, never the session wallpaper.
For the 2026-11-25 capture, `Color.*` theme references were qualified as
`Commons.Color.*` in the temporary render copy only (now fixed in source across
all runtime QML files). Before replacing an image, check it contains no notification text,
window titles, user names, e-mail addresses, URLs or paths from a real session,
and strip metadata (`magick in.png -strip out.png`).
Marketplace validation and a static baseline are not a security certification.
Browser configuration remains read-only, but typed search queries can reach the
configured provider; users should read the privacy disclosure before enabling.

## Form values (owner submits)

- Repository: `https://github.com/dicey-dev/dicey-home`
- Category: `Productivity`
- Tags: `launcher`, `quickshell`, `system`
- Notes: Full-screen command center and themed command palette for Omarchy
  (v0.2.0): in-Home Omarchy commands, grouped notifications, hardware monitor,
  Hyprland workspaces console, media/volume, browser-default search, and
  calculator. Standard Omarchy install, no build or privilege elevation.
  `omarchy.clonedFrom: "omarchy.menu"` is intentionally retained so stock menu
  shortcuts route to Home and restore `omarchy.menu` cleanly on disable/removal.
  Tested on Omarchy 4.5.0 / Quattro (`omarchy 4.5.0-3`), Qt 6.12, Quickshell
  0.3.2, and Hyprland 0.56; unsupported menu anchors fall back to the stock
  menu. See README.md for full external dependency and privacy disclosures.

Use the [submission form](https://github.com/omacom/omarchy-plugin-marketplace/issues/new?template=submit-plugin.yml).
The owner confirms ownership/permission and the checklist; this project does
not submit on their behalf. Maintainers still review/approve the listing and any
declared capabilities. Do not claim publication merely because local checks pass.
