"""Disposable test window for live workspace checks.

Opens one plain GTK 4 window whose Wayland app id (Hyprland class) is
`dicey.ws.fixture`, so tests/verify_workspaces.py can find, move, float, group
and close it without ever touching a real application. It draws a label, does
nothing else, and exits on SIGTERM, on window close, or after --lifetime
seconds (a safety net if the harness dies). Prints "ready <pid>" once mapped.

  python3 -B tests/hypr_window_fixture.py --title "fixture A" [--lifetime 300]
"""
import argparse
import os
import signal
import sys

import gi

gi.require_version("Gtk", "4.0")
from gi.repository import Gio, GLib, Gtk  # noqa: E402

APP_ID = "dicey.ws.fixture"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--title", default="Dicey workspace fixture")
    parser.add_argument("--lifetime", type=float, default=300.0)
    args = parser.parse_args(argv)

    # NON_UNIQUE: several fixture windows may run at once under one app id.
    app = Gtk.Application(application_id=APP_ID, flags=Gio.ApplicationFlags.NON_UNIQUE)

    def activate(application):
        window = Gtk.ApplicationWindow(application=application, title=args.title)
        window.set_default_size(640, 400)
        label = Gtk.Label(label=f"{args.title}\n{APP_ID} · pid {os.getpid()}\nDisposable Dicey Home test window")
        label.set_justify(Gtk.Justification.CENTER)
        window.set_child(label)
        window.connect("map", lambda *_: print(f"ready {os.getpid()}", flush=True))
        window.present()

    app.connect("activate", activate)
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, lambda: (app.quit(), False)[1])
    GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, lambda: (app.quit(), False)[1])
    GLib.timeout_add(int(max(1.0, args.lifetime) * 1000), lambda: (app.quit(), False)[1])
    return app.run([sys.argv[0]])


if __name__ == "__main__":
    sys.exit(main())
