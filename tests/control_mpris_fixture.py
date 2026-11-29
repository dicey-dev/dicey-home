"""Silent, test-only MPRIS player. It produces no audio and controls no real app.

Shuffle and LoopStatus are writable so Home's shuffle / repeat controls can be
round-tripped. DICEY_MPRIS_ART (a file:// URL) adds cover art for screenshots;
DICEY_MPRIS_PLAYING=1 starts in the Playing state.
"""
import os

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

PLAYER = "org.mpris.MediaPlayer2.Player"
ROOT = "org.mpris.MediaPlayer2"
PROPS = "org.freedesktop.DBus.Properties"
TEST = "org.dicey.Home.Test"
DBusGMainLoop(set_as_default=True)


class Fixture(dbus.service.Object):
    def __init__(self, bus):
        self.name = dbus.service.BusName("org.mpris.MediaPlayer2.dicey_control_test", bus, do_not_queue=True)
        super().__init__(bus, "/org/mpris/MediaPlayer2")
        self.playing = os.environ.get("DICEY_MPRIS_PLAYING") == "1"
        self.track = 1
        self.position = 0
        self.shuffle = False
        self.loop = "None"
        self.calls = {"playPause": 0, "next": 0, "previous": 0, "seek": 0, "shuffle": 0, "loop": 0, "raise": 0}

    def properties(self, interface):
        if interface == ROOT:
            return {"Identity": "Dicey Home test player", "DesktopEntry": "dicey_control_test", "CanRaise": True,
                    "CanQuit": False, "HasTrackList": False, "SupportedUriSchemes": dbus.Array([], signature="s"),
                    "SupportedMimeTypes": dbus.Array([], signature="s")}
        metadata = {"mpris:trackid": dbus.ObjectPath("/track/one"), "mpris:length": dbus.Int64(180000000),
                    "xesam:title": f"Dicey Home test track {self.track}", "xesam:album": "Silent Sessions",
                    "xesam:trackNumber": dbus.Int32(self.track),
                    "xesam:artist": dbus.Array(["Silent fixture"], signature="s")}
        if os.environ.get("DICEY_MPRIS_ART", "").startswith("file://"):
            metadata["mpris:artUrl"] = os.environ["DICEY_MPRIS_ART"]
        return {"PlaybackStatus": "Playing" if self.playing else "Paused", "LoopStatus": self.loop, "Rate": 1.0,
                "Shuffle": self.shuffle, "Volume": 1.0, "Position": dbus.Int64(self.position), "MinimumRate": 1.0,
                "MaximumRate": 1.0, "CanGoNext": True, "CanGoPrevious": True, "CanPlay": True, "CanPause": True,
                "CanSeek": True, "CanControl": True,
                "Metadata": dbus.Dictionary(metadata, signature="sv")}

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface):
        return self.properties(interface)

    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, interface, name):
        return self.properties(interface)[name]

    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, interface, name, value):
        if interface != PLAYER:
            return
        if name == "Shuffle":
            self.calls["shuffle"] += 1
            self.shuffle = bool(value)
            self.PropertiesChanged(PLAYER, {"Shuffle": dbus.Boolean(self.shuffle)}, [])
        elif name == "LoopStatus" and str(value) in ("None", "Track", "Playlist"):
            self.calls["loop"] += 1
            self.loop = str(value)
            self.PropertiesChanged(PLAYER, {"LoopStatus": self.loop}, [])

    @dbus.service.method(ROOT)
    def Raise(self):
        self.calls["raise"] += 1

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, interface, changes, invalidated):
        pass

    @dbus.service.signal(PLAYER, signature="x")
    def Seeked(self, position):
        pass

    @dbus.service.method(PLAYER)
    def PlayPause(self):
        self.calls["playPause"] += 1
        self.playing = not self.playing
        self.PropertiesChanged(PLAYER, {"PlaybackStatus": "Playing" if self.playing else "Paused"}, [])

    @dbus.service.method(PLAYER)
    def Play(self):
        self.playing = True
        self.PropertiesChanged(PLAYER, {"PlaybackStatus": "Playing"}, [])

    @dbus.service.method(PLAYER)
    def Pause(self):
        self.playing = False
        self.PropertiesChanged(PLAYER, {"PlaybackStatus": "Paused"}, [])

    @dbus.service.method(PLAYER)
    def Next(self):
        self.calls["next"] += 1
        self.track += 1
        self.PropertiesChanged(PLAYER, {"Metadata": self.properties(PLAYER)["Metadata"]}, [])

    @dbus.service.method(PLAYER)
    def Previous(self):
        self.calls["previous"] += 1
        self.track = max(1, self.track - 1)
        self.PropertiesChanged(PLAYER, {"Metadata": self.properties(PLAYER)["Metadata"]}, [])

    @dbus.service.method(PLAYER, in_signature="ox")
    def SetPosition(self, track, position):
        self.calls["seek"] += 1
        self.position = int(position)
        self.Seeked(self.position)

    @dbus.service.method(TEST, out_signature="a{sv}")
    def Counts(self):
        return self.calls


fixture = Fixture(dbus.SessionBus())
print("ready", flush=True)
GLib.MainLoop().run()
