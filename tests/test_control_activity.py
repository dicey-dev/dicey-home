import importlib.util
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

source = Path(__file__).resolve().parents[1] / "activity.py"
spec = importlib.util.spec_from_file_location("control_activity", source)
activity = importlib.util.module_from_spec(spec)
spec.loader.exec_module(activity)


class ActivityTests(unittest.TestCase):
    def test_cpu_delta_ignores_guest_double_count_and_counts_iowait_as_idle(self):
        previous = activity.cpu_ticks("cpu 10 0 10 70 10 0 0 0 5 0\ncpu0 10 0 10 70 10 0 0 0 5 0")
        current = activity.cpu_ticks("cpu 20 0 20 140 20 0 0 0 15 0\ncpu0 20 0 20 140 20 0 0 0 15 0")
        self.assertEqual(activity.cpu_usage(previous, current), {"cpu": 20.0, "cpu0": 20.0})

    def test_first_sample_and_reset_are_unavailable(self):
        self.assertIsNone(activity.cpu_usage({}, {"cpu": (100, 80)})["cpu"])
        self.assertIsNone(activity.cpu_usage({"cpu": (100, 80)}, {"cpu": (90, 70)})["cpu"])

    def test_memory_uses_available_instead_of_only_free(self):
        values = activity.memory("MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 400 kB\nCached: 200 kB")
        self.assertEqual(values, {"total": 1024000, "used": 614400})

    def test_network_counters_ignore_loopback(self):
        counters = activity.net_counters("lo: 12 0 0 0 0 0 0 0 24 0 0 0 0 0 0 0\nwlan0: 1024 0 0 0 0 0 0 0 2048 0 0 0 0 0 0 0")
        self.assertEqual(counters, {"wlan0": (1024, 2048)})

    SINKS = json.dumps([
        {"name": "alsa_output.pci-0000_00_1f.3.analog-stereo", "description": "Built-in Audio Analog Stereo",
         "active_port": "analog-output-headphones", "ports": [{"name": "analog-output-speaker", "description": "Speakers"},
                                                               {"name": "analog-output-headphones", "description": "Headphones"}]},
        {"name": "bluez_output.AA_BB.1", "description": "WH-1000XM5 Wireless Noise Cancelling Headphones",
         "active_port": "headphone-output", "ports": [{"name": "headphone-output", "description": "Headphone"}]},
        {"name": "alsa_output.usb-dac", "description": "USB DAC", "active_port": None, "ports": []}])

    def test_output_snapshot_reads_the_resolved_physical_sink(self):
        outputs = ["physical-sink", "Volume: left: 40000 / 61% / 0 dB, right: 40000 / 61% / 0 dB", "Mute: yes",
                   json.dumps([{"name": "physical-sink", "description": "Studio Monitors"}])]
        with patch.object(activity, "command", side_effect=outputs) as command:
            snapshot = activity.audio_state()
        self.assertEqual(snapshot, {"available": True, "volume": 61, "muted": True, "sink": "physical-sink", "sinkName": "Studio Monitors"})
        self.assertEqual(command.call_args_list[1].args[0], ["pactl", "get-sink-volume", "physical-sink"])
        self.assertEqual(command.call_args_list[3].args[0], ["pactl", "-f", "json", "list", "sinks"])
        self.assertEqual(command.call_count, 4)

    def test_sink_name_prefers_the_active_alsa_port_then_description(self):
        self.assertEqual(activity.sink_name("alsa_output.pci-0000_00_1f.3.analog-stereo", self.SINKS), "Headphones")
        # Non-ALSA sinks use their description, shortened to 24 characters.
        name = activity.sink_name("bluez_output.AA_BB.1", self.SINKS)
        self.assertEqual(name, "WH-1000XM5 Wireless Noi…")
        self.assertEqual(len(name), 24)
        # An ALSA sink without an active port falls back to its description.
        self.assertEqual(activity.sink_name("alsa_output.usb-dac", self.SINKS), "USB DAC")
        self.assertEqual(activity.sink_name("missing", self.SINKS), "")
        self.assertEqual(activity.sink_name("x", "not json"), "")
        self.assertEqual(activity.sink_name("x", '{"name": "x"}'), "")

    def test_sink_name_falls_back_to_wireplumber(self):
        wpctl = 'id 52, type PipeWire:Interface:Node\n    device.profile.description = "Analog Stereo"\n  * node.description = "Built-in   Audio"\n'
        self.assertEqual(activity.sink_name("x", "", wpctl), "Built-in Audio")
        outputs = ["sink", "Volume: / 40% /", "Mute: no", "", wpctl]
        with patch.object(activity, "command", side_effect=outputs) as command:
            self.assertEqual(activity.audio_state()["sinkName"], "Built-in Audio")
        self.assertEqual(command.call_args_list[4].args[0], ["wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"])
        with patch.object(activity, "command", return_value=""):
            self.assertEqual(activity.audio_state()["sinkName"], "")

    def test_live_sink_name_when_pactl_is_available(self):
        if not activity.shutil.which("pactl") or not activity.command(["pactl", "info"]):
            self.skipTest("no PulseAudio/PipeWire server")
        state = activity.audio_state()
        self.assertIn("sinkName", state)
        self.assertLessEqual(len(state["sinkName"]), 24)

    def test_audio_action_resolves_the_sink_at_activation(self):
        with patch.object(activity, "audio_sink", return_value="new-output"), patch.object(activity.subprocess, "run") as run, \
                patch("sys.argv", ["activity.py", "--volume", "42"]):
            activity.main()
        self.assertEqual(run.call_args.args[0], ["pactl", "set-sink-volume", "new-output", "42%"])

    def test_memory_details_extend_the_legacy_pair(self):
        text = ("MemTotal: 1000 kB\nMemFree: 100 kB\nMemAvailable: 400 kB\nCached: 200 kB\nSReclaimable: 50 kB\n"
                "SwapTotal: 300 kB\nSwapFree: 100 kB\n")
        values = activity.memory_details(text)
        self.assertEqual(values, {"total": 1024000, "used": 614400, "available": 409600, "cache": 256000,
                                  "swapTotal": 307200, "swapUsed": 204800})
        self.assertEqual(activity.memory_details("MemTotal: 1000 kB\nMemAvailable: 1000 kB")["swapUsed"], 0)

    def test_cpu_model_strips_trademark_and_clock_noise(self):
        self.assertEqual(activity.cpu_model("processor\t: 0\nmodel name\t: 13th Gen Intel(R) Core(TM) i7-1355U\n"),
                         "13th Gen Intel Core i7-1355U")
        self.assertEqual(activity.cpu_model("model name : Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz"), "Intel Core i5-8250U")
        self.assertEqual(activity.cpu_model("model name : AMD Ryzen 7 5800X 8-Core Processor"), "AMD Ryzen 7 5800X")
        self.assertEqual(activity.cpu_model(""), "")

    def test_cpu_cores_counts_unique_physical_cores_and_logical_threads(self):
        blocks = []
        for processor, core in enumerate([0, 0, 4, 4, 8, 9]):
            blocks.append(f"processor\t: {processor}\nphysical id\t: 0\ncore id\t\t: {core}\n")
        self.assertEqual(activity.cpu_cores("\n".join(blocks)), {"physical": 4, "logical": 6})
        self.assertEqual(activity.cpu_cores("processor : 0\n\nprocessor : 1\n"), {"physical": 2, "logical": 2})

    def test_cpu_clock_averages_cpufreq_then_falls_back_to_cpuinfo(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, khz in (("cpu0", 1200000), ("cpu1", 2400000)):
                (root / name / "cpufreq").mkdir(parents=True)
                (root / name / "cpufreq/scaling_cur_freq").write_text(f"{khz}\n")
            self.assertEqual(activity.cpu_clock(root, ""), 1.8)
            self.assertEqual(activity.cpu_clock(root / "missing", "cpu MHz\t\t: 800.0\ncpu MHz\t\t: 1200.0\n"), 1.0)
            self.assertIsNone(activity.cpu_clock(root / "missing", ""))

    def test_load_average_parses_three_windows(self):
        self.assertEqual(activity.load_average("0.80 1.10 0.62 2/1234 5678\n"), [0.8, 1.1, 0.62])
        self.assertIsNone(activity.load_average(""))
        self.assertIsNone(activity.load_average("a b c"))

    def test_gpu_probe_reads_amdgpu_busy_and_intel_frequency_without_waking_devices(self):
        with tempfile.TemporaryDirectory() as directory:
            drm = Path(directory)
            amd = drm / "card0/device"
            amd.mkdir(parents=True)
            (amd / "uevent").write_text("DRIVER=amdgpu\n")
            (amd / "gpu_busy_percent").write_text("37\n")
            probe = activity.GpuProbe(drm, ids=lambda vendor, device: "Radeon 780M")
            self.assertEqual(probe.sample(), {"load": 37, "name": "Radeon 780M", "driver": "amdgpu"})
            (amd / "power").mkdir()
            (amd / "power/runtime_status").write_text("suspended\n")
            self.assertEqual(probe.sample()["load"], 0)
        with tempfile.TemporaryDirectory() as directory:
            drm = Path(directory)
            (drm / "card1/device").mkdir(parents=True)
            (drm / "card1-eDP-1").mkdir()
            (drm / "card1/device/uevent").write_text("DRIVER=i915\n")
            (drm / "card1/gt_act_freq_mhz").write_text("650\n")
            (drm / "card1/gt_max_freq_mhz").write_text("1300\n")
            self.assertEqual(activity.GpuProbe(drm, ids=lambda *_: "").sample(), {"load": 50, "name": "i915", "driver": "i915"})
        with tempfile.TemporaryDirectory() as directory:
            self.assertEqual(activity.GpuProbe(Path(directory)).sample(), {"load": None, "name": "", "driver": ""})

    def test_pci_name_prefers_marketing_brackets(self):
        with tempfile.TemporaryDirectory() as directory:
            ids = Path(directory) / "pci.ids"
            ids.write_text("10de  NVIDIA\n\t1234  Other\n8086  Intel Corporation\n\ta7a0  Foo\n\ta7a1  Raptor Lake-P [Iris Xe Graphics]\n"
                           "\ta7a2  Plain Name\n8087  Intel Next\n\ta7a3  Wrong vendor\n")
            self.assertEqual(activity.pci_name("0x8086", "0xa7a1", (ids,)), "Iris Xe")
            self.assertEqual(activity.pci_name("0x8086", "0xa7a2", (ids,)), "Plain Name")
            self.assertEqual(activity.pci_name("0x8086", "0xa7a3", (ids,)), "")
            self.assertEqual(activity.pci_name("0x8086", "0xa7a1", (Path(directory) / "missing",)), "")

    def test_command_keys_group_helpers_and_interpreted_scripts(self):
        self.assertEqual(activity.command_key(["/opt/google/chrome/chrome", "--type=renderer"], "chrome"), "chrome")
        self.assertEqual(activity.command_key(["/opt/zen-browser-bin/zen-bin -contentproc 13 tab"], "Isolated Web Co"), "zen")
        self.assertEqual(activity.command_key(["/usr/bin/python3", "-B", "/x/activity.py", "--watch"], "python3"), "activity")
        self.assertEqual(activity.command_key(["python3", "-m", "http.server"], "python3"), "http.server")
        self.assertEqual(activity.command_key(["bash", "-c", "sleep 1"], "bash"), "bash")
        self.assertEqual(activity.command_key([""], "Hyprland"), "hyprland")
        self.assertEqual(activity.command_key(["/tmp/.mount_T3/T3-Code.AppImage"], "t3code"), "t3-code")

    def test_parse_stat_handles_spaces_and_parentheses_in_comm(self):
        fields = ["S"] + ["0"] * 10 + ["120", "30"] + ["0"] * 6 + ["4242"] + ["0"] + ["15"] + ["0"] * 20
        self.assertEqual(activity.parse_stat("77 (Web (Content) 1) " + " ".join(fields)), ("Web (Content) 1", 150, 4242, 15))

    def desktop_index(self, directory):
        apps = Path(directory) / "applications"
        apps.mkdir()
        (apps / "google-chrome.desktop").write_text("[Desktop Entry]\nType=Application\nName=Google Chrome\nExec=/usr/bin/google-chrome-stable %U\nIcon=google-chrome\n"
                                                    "[Desktop Action new-window]\nName=New Window\nExec=/usr/bin/google-chrome-stable\n")
        (apps / "com.t3tools.T3Code.desktop").write_text("[Desktop Entry]\nName=T3 Code\nExec=env FOO=1 /home/u/T3-Code.AppImage %U\nIcon=com.t3tools.T3Code\n")
        (apps / "GitHub.desktop").write_text("[Desktop Entry]\nName=GitHub\nExec=omarchy-launch-webapp https://github.com\nIcon=/x/GitHub.png\n")
        (apps / "claude-url.desktop").write_text("[Desktop Entry]\nName=Claude URL Handler\nExec=claude --handle %u\nIcon=claude\nNoDisplay=true\n")
        (apps / "btop.desktop").write_text("[Desktop Entry]\nName=btop++\nExec=omarchy-launch-tui btop\nIcon=btop\n")
        return activity.DesktopIndex([apps])

    def test_desktop_index_resolves_names_and_icons(self):
        with tempfile.TemporaryDirectory() as directory:
            index = self.desktop_index(directory)
            self.assertEqual(index.lookup("chrome", "chrome"), ("Google Chrome", "google-chrome"))
            self.assertEqual(index.lookup("t3code", "t3code"), ("T3 Code", "com.t3tools.T3Code"))
            self.assertEqual(index.lookup("t3-code", "t3code"), ("T3 Code", "com.t3tools.T3Code"))
            self.assertEqual(index.lookup("btop", "btop"), ("btop++", "btop"))
            self.assertEqual(index.lookup("claude", "claude"), ("", "claude"))
            self.assertEqual(index.lookup("mystery", "mystery"), ("", "mystery"))
            self.assertNotIn("github", index.strong)

    def test_process_sampler_groups_by_application_and_measures_cpu_deltas(self):
        with tempfile.TemporaryDirectory() as directory:
            proc = Path(directory) / "proc"
            def process(pid, comm, argv, ticks, pages, start=100):
                (proc / str(pid)).mkdir(parents=True, exist_ok=True)
                fields = ["S"] + ["0"] * 10 + [str(ticks), "0"] + ["0"] * 6 + [str(start), "0", str(pages)] + ["0"] * 20
                (proc / str(pid) / "stat").write_text(f"{pid} ({comm}) " + " ".join(fields))
                (proc / str(pid) / "cmdline").write_bytes("\0".join(argv).encode() + b"\0")
            process(10, "chrome", ["/opt/google/chrome/chrome"], 100, 1000)
            process(11, "chrome", ["/opt/google/chrome/chrome", "--type=renderer"], 50, 3000)
            process(12, "t3code", ["/tmp/m/t3code"], 10, 500)
            process(13, "kthreadd", [], 0, 0)
            (proc / "self").mkdir()
            sampler = activity.ProcessSampler(proc, self.desktop_index(directory))
            sampler.page, sampler.hertz, sampler.cpus = 1, 100, 1
            first = sampler.sample(now=10.0)
            self.assertEqual([row["cpu"] for row in first["ungrouped"]], [0.0, 0.0, 0.0])
            process(10, "chrome", ["/opt/google/chrome/chrome"], 150, 1000)
            process(11, "chrome", ["/opt/google/chrome/chrome", "--type=renderer"], 75, 3000)
            process(12, "t3code", ["/tmp/m/t3code"], 110, 500)
            result = sampler.sample(now=11.0)
            chrome, t3 = result["grouped"]
            self.assertEqual(chrome, {"name": "Google Chrome", "comm": "chrome", "pid": 11, "count": 2, "rss": 4000, "cpu": 75.0, "icon": "google-chrome"})
            self.assertEqual(t3, {"name": "T3 Code", "comm": "t3code", "pid": 12, "count": 1, "rss": 500, "cpu": 100.0, "icon": "com.t3tools.T3Code"})
            self.assertEqual([row["pid"] for row in result["ungrouped"]], [11, 10, 12])
            self.assertEqual([row["name"] for row in result["groupedByCpu"]], ["T3 Code", "Google Chrome"])
            self.assertEqual(result["total"], 3)
            # A recycled PID (new start time) is a new process, not a CPU spike.
            process(12, "t3code", ["/tmp/m/t3code"], 9000, 500, start=999)
            self.assertEqual(sampler.sample(now=12.0)["groupedByCpu"][0]["cpu"], 0.0)

    def test_process_sampler_survives_vanishing_processes(self):
        with tempfile.TemporaryDirectory() as directory:
            proc = Path(directory) / "proc"
            (proc / "40").mkdir(parents=True)
            (proc / "41").mkdir()
            (proc / "41/stat").write_text("garbage")
            sampler = activity.ProcessSampler(proc, activity.DesktopIndex([]))
            self.assertEqual(sampler.sample(now=1.0), {"grouped": [], "ungrouped": [], "groupedByCpu": [], "ungroupedByCpu": [], "total": 0})
            self.assertEqual(activity.ProcessSampler(Path(directory) / "missing", activity.DesktopIndex([])).sample()["total"], 0)

    def test_watch_interval_is_clamped(self):
        waits = []
        class Stop:
            def __init__(self): pass
            def is_set(self): return False
            def set(self): pass
            def wait(self, value): waits.append(value); return True
        for argument, expected in (("0.1", 0.5), ("2.5", 2.5), ("99", 10.0)):
            with patch.object(activity.threading, "Event", Stop), patch.object(activity, "Sampler") as sampler, \
                    patch("sys.argv", ["activity.py", "--watch", "--interval", argument]), patch("builtins.print"):
                sampler.return_value.snapshot.return_value = {}
                activity.main()
            self.assertEqual(waits.pop(), expected)
        with patch.object(activity.threading, "Event", Stop), patch.object(activity, "Sampler") as sampler, \
                patch("sys.argv", ["activity.py", "--watch"]), patch("builtins.print"):
            sampler.return_value.snapshot.return_value = {}
            activity.main()
        self.assertEqual(waits.pop(), 1.2)

    def test_process_sampler_publishes_sixty_rows_so_tall_screens_still_scroll(self):
        self.assertEqual(activity.ProcessSampler.LIMIT, 60)

    def test_sampler_detects_disktree_for_the_storage_tile(self):
        with patch.object(activity.shutil, "which", side_effect=lambda name: "/usr/bin/" + name if name == "disktree" else None):
            self.assertEqual(activity.Sampler().tools, {"btop": False, "ncdu": False, "disktree": True})

    def test_snapshot_publishes_extended_telemetry_with_legacy_keys(self):
        with patch.object(activity, "command", return_value=""), patch.object(activity, "audio_state", return_value={"available": False}):
            sampler = activity.Sampler()
            snapshot = sampler.snapshot()
            sampler.pool.shutdown()
        for key in ("cpu", "cores", "memory", "storage", "temperature", "network", "processes", "running", "audio", "tools",
                    "cpuModel", "cpuCores", "cpuClockGHz", "loadAvg", "gpu", "topProcesses"):
            self.assertIn(key, snapshot)
        for key in ("quiet", "wifi"):
            self.assertNotIn(key, snapshot)
        for name in ("QUIET_FILES", "stored_dnd", "quiet_state"):
            self.assertFalse(hasattr(activity, name), name)
        self.assertLessEqual({"total", "used", "available", "cache", "swapTotal", "swapUsed"}, set(snapshot["memory"]))
        self.assertEqual(set(snapshot["gpu"]), {"load", "name", "driver"})
        self.assertLessEqual({"grouped", "ungrouped"}, set(snapshot["topProcesses"]))
        if os.path.isdir("/proc/self"):
            self.assertTrue(snapshot["topProcesses"]["ungrouped"])
            self.assertEqual(set(snapshot["topProcesses"]["ungrouped"][0]), {"name", "comm", "pid", "count", "rss", "cpu", "icon"})


if __name__ == "__main__":
    unittest.main()
