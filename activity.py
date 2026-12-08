"""Read-only Linux activity snapshots and explicit audio actions for Dicey Home."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import signal
import subprocess
import threading
import time


def read(path):
    try:
        return Path(path).read_text()
    except OSError:
        return ""


def cpu_ticks(text):
    result = {}
    for line in text.splitlines():
        parts = line.split()
        if parts and re.fullmatch(r"cpu\d*", parts[0]) and len(parts) >= 5:
            numbers = [int(value) for value in parts[1:9]]
            result[parts[0]] = (sum(numbers), numbers[3] + (numbers[4] if len(numbers) > 4 else 0))
    return result


def cpu_usage(previous, current):
    values = {}
    for name, (total, idle) in current.items():
        before = previous.get(name)
        elapsed = total - before[0] if before else 0
        values[name] = round(max(0, min(100, (1 - (idle - before[1]) / elapsed) * 100)), 1) if elapsed > 0 else None
    return values


def memory(text):
    values = {key: int(value) * 1024 for key, value in re.findall(r"^(\w+):\s+(\d+)\s+kB", text, re.MULTILINE)}
    total = values.get("MemTotal", 0)
    available = values.get("MemAvailable", sum(values.get(key, 0) for key in ("MemFree", "Buffers", "Cached")))
    return {"total": total, "used": max(0, total - available)}


def memory_details(text):
    """The legacy memory pair plus availability, reclaimable cache and swap."""
    values = {key: int(value) * 1024 for key, value in re.findall(r"^(\w+):\s+(\d+)\s+kB", text, re.MULTILINE)}
    result = memory(text)
    available = values.get("MemAvailable", sum(values.get(key, 0) for key in ("MemFree", "Buffers", "Cached")))
    swap_total = values.get("SwapTotal", 0)
    result.update({"available": available, "cache": values.get("Cached", 0) + values.get("SReclaimable", 0),
                   "swapTotal": swap_total, "swapUsed": max(0, swap_total - values.get("SwapFree", swap_total))})
    return result


def cpu_model(text):
    """A readable CPU model without trademark noise, clock suffix or core-count boilerplate."""
    match = re.search(r"^(?:model name|Model Name|Hardware|Processor|cpu model)\s*:\s*(.+)$", text, re.MULTILINE)
    if not match:
        return ""
    value = re.sub(r"\((?:R|TM|r|tm)\)|\bCPU\b|@\s*[\d.]+\s*[GM]Hz|\b\d+-Core Processor\b", " ", match[1])
    return re.sub(r"\s+", " ", value).strip()


def cpu_cores(text):
    """Physical cores are unique (package, core) pairs; logical CPUs are processor entries."""
    logical, physical, package, core = 0, set(), "0", None
    for line in text.splitlines() + [""]:
        key, _, value = line.partition(":")
        key, value = key.strip(), value.strip()
        if key == "processor":
            logical += 1
        elif key == "physical id":
            package = value
        elif key == "core id":
            core = value
        elif not key:
            if core is not None:
                physical.add((package, core))
            package, core = "0", None
    return {"physical": len(physical) or logical, "logical": logical}


def cpu_clock(root=Path("/sys/devices/system/cpu"), cpuinfo=None):
    """Average current CPU frequency in GHz from cpufreq, falling back to /proc/cpuinfo MHz."""
    values = []
    for path in root.glob("cpu[0-9]*/cpufreq/scaling_cur_freq"):
        try:
            values.append(int(read(path).strip()) / 1e6)
        except ValueError:
            continue
    if not values:
        # /proc/cpuinfo can be slow to read on some kernels; only touch it as a fallback.
        text = read("/proc/cpuinfo") if cpuinfo is None else cpuinfo
        values = [float(value) / 1000 for value in re.findall(r"^cpu MHz\s*:\s*([\d.]+)", text, re.MULTILINE)]
    values = [value for value in values if value > 0]
    return round(sum(values) / len(values), 2) if values else None


def load_average(text):
    try:
        return [float(value) for value in text.split()[:3]] if len(text.split()) >= 3 else None
    except ValueError:
        return None


def pci_name(vendor, device, sources=(Path("/usr/share/hwdata/pci.ids"), Path("/usr/share/misc/pci.ids"))):
    """Marketing name for a PCI device, e.g. 'Raptor Lake-P [Iris Xe Graphics]' -> 'Iris Xe'."""
    vendor, device = vendor.lower().removeprefix("0x"), device.lower().removeprefix("0x")
    for source in sources:
        try:
            with open(source, encoding="utf-8", errors="replace") as lines:
                inside = False
                for line in lines:
                    if not inside:
                        inside = line.startswith(vendor + "  ")
                    elif line[:1] not in ("\t", "#", "\n"):
                        break
                    elif line.startswith("\t" + device + "  "):
                        name = line.split("  ", 1)[1].strip()
                        bracket = re.search(r"\[([^\]]+)\]", name)
                        return re.sub(r"\s+Graphics$", "", bracket[1] if bracket else name).strip()
        except OSError:
            continue
    return ""


class GpuProbe:
    """Cheap, non-waking GPU load probe. Static identity is resolved once."""
    def __init__(self, drm=Path("/sys/class/drm"), ids=None):
        self.card, self.driver, self.name = None, "", ""
        cards = sorted(path for path in drm.glob("card*") if re.fullmatch(r"card\d+", path.name))
        # Prefer the boot display (normally the iGPU) so a sleeping dGPU is never woken.
        cards.sort(key=lambda path: 0 if read(path / "device/boot_vga").strip() == "1" or (path / "boot_display").exists() else 1)
        for card in cards:
            driver = os.path.basename(os.path.realpath(card / "device/driver")) if (card / "device/driver").exists() else ""
            driver = driver or (re.search(r"^DRIVER=(\S+)", read(card / "device/uevent"), re.MULTILINE) or [None, ""])[1]
            if driver:
                self.card, self.driver = card, driver
                lookup = ids or pci_name
                self.name = lookup(read(card / "device/vendor").strip(), read(card / "device/device").strip()) or driver
                break
        self.nvidia = self.driver == "nvidia" and bool(shutil.which("nvidia-smi"))

    def frequency_load(self):
        card = self.card
        for active, maximum in ((card / "gt_act_freq_mhz", card / "gt_max_freq_mhz"),
                                (card / "gt_cur_freq_mhz", card / "gt_max_freq_mhz"),
                                (card / "device/tile0/gt0/freq0/act_freq", card / "device/tile0/gt0/freq0/max_freq"),
                                (card / "device/tile0/gt0/freq0/cur_freq", card / "device/tile0/gt0/freq0/max_freq")):
            try:
                current, limit = float(read(active).strip()), float(read(maximum).strip())
            except ValueError:
                continue
            if limit > 0:
                return round(max(0, min(100, current * 100 / limit)))
        return None

    def sample(self):
        if not self.card:
            return {"load": None, "name": "", "driver": ""}
        load = None
        if read(self.card / "device/power/runtime_status").strip() == "suspended":
            load = 0
        elif self.nvidia:
            output = command(["nvidia-smi", "--query-gpu=utilization.gpu", "--format=csv,noheader,nounits"])
            load = int(output.splitlines()[0]) if output[:1].isdigit() else None
        else:
            busy = read(self.card / "device/gpu_busy_percent").strip()
            load = int(busy) if busy.isdigit() else self.frequency_load()
        return {"load": load, "name": self.name, "driver": self.driver}


LAUNCHERS = {"env", "uwsm-app", "uwsm", "app2unit", "omarchy-launch-tui", "omarchy-launch-or-focus-tui", "gtk-launch",
             "flatpak", "run", "systemd-run", "sh", "bash", "--", "exec", "nice", "ionice", "gamemoderun", "prime-run"}
WEB_LAUNCHERS = ("omarchy-launch-webapp", "omarchy-launch-or-focus-webapp", "omarchy-webapp-handler", "xdg-open")
INTERPRETERS = re.compile(r"(?:python[\d.]*|node|nodejs|bun|deno|perl|ruby|java|sh|bash|zsh|fish|electron\d*)$")
ALIASES = {"chrome": "google-chrome", "chromium-browser": "chromium", "code-oss": "code", "zen": "zen-browser",
           "firefox-bin": "firefox", "soffice.bin": "libreoffice", "nautilus": "org.gnome.nautilus"}


def process_key(name):
    """A lowercase, suffix-free process identity used for grouping and desktop matching."""
    name = os.path.basename(name.strip()).lower()
    return re.sub(r"(?:\.bin|\.appimage|-bin|-wrapped|\.exe|\.real)$", "", name) or name


def compact(name):
    return re.sub(r"[^a-z0-9]", "", name.lower())


def exec_program(value):
    """The program a desktop Exec line starts, skipping env wrappers and launchers."""
    try:
        words = shlex.split(value)
    except ValueError:
        words = value.split()
    for word in words:
        if word.startswith("%") or "=" in word and not word.startswith("/"):
            continue
        base = os.path.basename(word)
        if any(base.startswith(launcher) for launcher in WEB_LAUNCHERS):
            return ""
        if base in LAUNCHERS or base.startswith("-"):
            continue
        return process_key(word)
    return ""


class DesktopIndex:
    """Maps process identities to installed desktop entries' names and icons."""
    def __init__(self, directories=None):
        if directories is None:
            data_home = os.environ.get("XDG_DATA_HOME") or str(Path.home() / ".local/share")
            data_dirs = (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
            directories = [Path(data_home) / "applications"] + [Path(path) / "applications" for path in data_dirs if path] + \
                [Path.home() / ".local/share/flatpak/exports/share/applications", Path("/var/lib/flatpak/exports/share/applications")]
        self.directories = list(dict.fromkeys(Path(path) for path in directories))
        self.strong, self.weak, self.stamp, self.checked = {}, {}, None, 0.0

    def entries(self):
        for directory in self.directories:
            try:
                files = sorted(directory.rglob("*.desktop"))
            except OSError:
                continue
            for path in files:
                values, section = {}, ""
                for line in read(path).splitlines():
                    if line.startswith("["):
                        section = line.strip()
                        if values:
                            break
                    elif section == "[Desktop Entry]" and "=" in line:
                        key, value = line.split("=", 1)
                        values.setdefault(key.strip(), value.strip())
                if values.get("Type", "Application") == "Application" and values.get("Name"):
                    yield path, values

    def rebuild(self):
        self.strong, self.weak = {}, {}
        for path, values in self.entries():
            exec_line = values.get("Exec", "")
            if any(launcher in exec_line for launcher in WEB_LAUNCHERS):
                continue
            hidden = values.get("NoDisplay", "").lower() == "true" or values.get("Hidden", "").lower() == "true"
            entry = (values["Name"], values.get("Icon", "") or path.stem)
            stem = path.stem.lower()
            keys = [exec_program(exec_line), values.get("StartupWMClass", "").lower(), stem, stem.rsplit(".", 1)[-1],
                    values.get("Icon", "").lower() if "/" not in values.get("Icon", "") else ""]
            for key in filter(None, keys):
                for variant in (key, compact(key)):
                    if variant and (variant not in self.strong or not hidden and self.strong[variant][2]):
                        self.strong[variant] = entry + (hidden,)
            for token in re.split(r"[^a-z0-9]+", stem):
                if len(token) >= 4 and token not in {"desktop", "org", "com", "gnome", "kde", "launcher", "settings"}:
                    self.weak.setdefault(token, entry + (hidden,))

    def refresh(self, now=None):
        now = time.monotonic() if now is None else now
        if self.stamp is not None and now - self.checked < 30:
            return
        self.checked = now
        stamp = []
        for directory in self.directories:
            try:
                stamp.append(directory.stat().st_mtime_ns)
            except OSError:
                stamp.append(0)
        if stamp != self.stamp:
            self.stamp = stamp
            self.rebuild()

    def lookup(self, key, comm=""):
        """Return (display name or "", icon hint) for a process identity.

        Visible launcher entries win. A NoDisplay helper (URL handler, service)
        only lends its icon, so the process keeps its own name.
        """
        self.refresh()
        candidates = [key, ALIASES.get(key, ""), process_key(comm), ALIASES.get(process_key(comm), "")]
        fallback = None
        for table in (self.strong, self.weak):
            for candidate in filter(None, candidates):
                for variant in (candidate, compact(candidate)):
                    if variant in table:
                        name, icon, hidden = table[variant]
                        if not hidden:
                            return name, icon
                        fallback = fallback or ("", icon)
        return fallback or ("", key)


def parse_stat(text):
    """(comm, ticks, start, rss pages) from /proc/<pid>/stat, robust to spaces in comm."""
    left, right = text.find("("), text.rfind(")")
    fields = text[right + 2:].split()
    return text[left + 1:right], int(fields[11]) + int(fields[12]), int(fields[19]), int(fields[21])


def command_key(arguments, comm):
    """Group key from argv: the executable, or the script an interpreter runs."""
    if not arguments or not arguments[0]:
        return process_key(comm)
    if len(arguments) == 1 and " " in arguments[0] and not os.path.exists(arguments[0]):
        # setproctitle-style rewrites ("postgres: writer", Firefox content processes) join argv with spaces.
        arguments = arguments[0].split()
    key = process_key(arguments[0].rstrip(":"))
    if INTERPRETERS.fullmatch(key):
        for index, argument in enumerate(arguments[1:], 1):
            if argument == "-c":
                break
            if argument == "-m" and index + 1 < len(arguments):
                return process_key(arguments[index + 1])
            if argument and not argument.startswith("-") and "=" not in argument:
                return process_key(re.sub(r"\.(?:py|js|mjs|cjs|ts|rb|pl|jar|sh)$", "", argument))
    return key


class ProcessSampler:
    """Per-process RSS and CPU share between consecutive snapshots, read from /proc."""
    LIMIT = 60

    def __init__(self, proc=Path("/proc"), desktop=None):
        self.proc = proc
        self.desktop = desktop or DesktopIndex()
        self.ticks, self.keys, self.at = {}, {}, None
        self.page = os.sysconf("SC_PAGE_SIZE") if hasattr(os, "sysconf") else 4096
        self.hertz = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else 100
        self.cpus = os.cpu_count() or 1

    def processes(self):
        try:
            entries = [entry.name for entry in os.scandir(self.proc) if entry.name.isdigit()]
        except OSError:
            return []
        rows = []
        for pid in entries:
            try:
                with open(f"{self.proc}/{pid}/stat", "rb") as handle:
                    comm, ticks, start, pages = parse_stat(handle.read().decode("utf-8", "replace"))
            except (OSError, ValueError, IndexError):
                continue
            if pages <= 0:
                continue
            identity = (pid, start)
            key = self.keys.get(identity)
            if key is None:
                try:
                    with open(f"{self.proc}/{pid}/cmdline", "rb") as handle:
                        arguments = handle.read().decode("utf-8", "replace").split("\0")
                except OSError:
                    arguments = []
                key = command_key([value for value in arguments if value] or [""], comm)
            rows.append({"pid": int(pid), "identity": identity, "comm": comm, "key": key, "ticks": ticks, "rss": pages * self.page})
        return rows

    def sample(self, now=None):
        now = time.monotonic() if now is None else now
        rows = self.processes()
        elapsed = now - self.at if self.at is not None else 0
        scale = 100 / (elapsed * self.hertz * self.cpus) if elapsed > 0 else 0
        ticks, keys, groups, single = {}, {}, {}, []
        for row in rows:
            identity = row["identity"]
            before = self.ticks.get(identity)
            cpu = max(0.0, (row["ticks"] - before) * scale) if before is not None and scale else 0.0
            ticks[identity], keys[identity] = row["ticks"], row["key"]
            name, icon = self.desktop.lookup(row["key"], row["comm"])
            name = name or (row["comm"] if row["comm"].lower() == row["key"] else row["key"])
            item = {"name": name, "comm": row["comm"], "pid": row["pid"], "count": 1,
                    "rss": row["rss"], "cpu": cpu, "icon": icon}
            single.append(item)
            group = groups.get(item["name"])
            if group is None:
                groups[item["name"]] = dict(item)
            else:
                if item["rss"] > group["rss"] / group["count"] and item["rss"] > 0:
                    group["pid"] = item["pid"]
                group["count"] += 1
                group["rss"] += item["rss"]
                group["cpu"] += item["cpu"]
        self.ticks, self.keys, self.at = ticks, keys, now

        def top(values, field):
            ordered = sorted(values, key=lambda item: (item[field], item["rss"]), reverse=True)[:self.LIMIT]
            return [dict(item, cpu=round(item["cpu"], 1)) for item in ordered]
        grouped = list(groups.values())
        return {"grouped": top(grouped, "rss"), "ungrouped": top(single, "rss"),
                "groupedByCpu": top(grouped, "cpu"), "ungroupedByCpu": top(single, "cpu"), "total": len(single)}


def net_counters(text):
    counters = {}
    for line in text.splitlines():
        if ":" not in line:
            continue
        name, data = line.split(":", 1)
        fields = data.split()
        if len(fields) >= 16 and name.strip() != "lo":
            counters[name.strip()] = (int(fields[0]), int(fields[8]))
    return counters


def command(arguments):
    try:
        return subprocess.run(arguments, capture_output=True, text=True, timeout=0.8, check=True).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def audio_sink():
    return command(["omarchy-audio-output-sink"]) or "@DEFAULT_SINK@"


SINK_NAME_LIMIT = 24


def shorten(text, limit=SINK_NAME_LIMIT):
    text = re.sub(r"\s+", " ", text or "").strip()
    return text if len(text) <= limit else text[:limit - 1].rstrip() + "…"


def sink_name(sink, sinks_json, wpctl_text=""):
    """A short label for the output: the active port of an ALSA card ("Speakers",
    "Headphones"), else the sink description, else WirePlumber's node.description."""
    try:
        sinks = json.loads(sinks_json) if sinks_json else []
    except ValueError:
        sinks = []
    sinks = [entry for entry in sinks if isinstance(entry, dict)] if isinstance(sinks, list) else []
    entry = next((entry for entry in sinks if entry.get("name") == sink), None)
    if entry is None and sink == "@DEFAULT_SINK@" and len(sinks) == 1:
        entry = sinks[0]
    if entry is not None:
        name = str(entry.get("name") or "")
        if name.startswith("alsa_output."):
            active = entry.get("active_port")
            for port in entry.get("ports") or []:
                if isinstance(port, dict) and port.get("name") == active and isinstance(port.get("description"), str) \
                        and port["description"].strip():
                    return shorten(port["description"])
        if isinstance(entry.get("description"), str) and entry["description"].strip():
            return shorten(entry["description"])
    match = re.search(r'node\.description\s*=\s*"([^"]*)"', wpctl_text or "")
    return shorten(match[1]) if match else ""


def audio_state():
    sink = audio_sink()
    volume = command(["pactl", "get-sink-volume", sink])
    percentages = [int(value) for value in re.findall(r"/\s*(\d+)%", volume)]
    mute = command(["pactl", "get-sink-mute", sink])
    name = sink_name(sink, command(["pactl", "-f", "json", "list", "sinks"]))
    if not name:
        name = sink_name(sink, "", command(["wpctl", "inspect", "@DEFAULT_AUDIO_SINK@"]))
    return {"available": bool(percentages), "volume": round(sum(percentages) / len(percentages)) if percentages else 0,
            "muted": mute.endswith("yes"), "sink": sink, "sinkName": name}


def temperature():
    preferred, fallback = [], []
    for zone in Path("/sys/class/thermal").glob("thermal_zone*"):
        try:
            value = float(read(zone / "temp").strip()) / 1000
        except ValueError:
            continue
        if not 0 < value < 150:
            continue
        kind = read(zone / "type").lower()
        (preferred if any(name in kind for name in ("cpu", "x86_pkg", "package", "k10")) else fallback).append(value)
    values = preferred or fallback
    return round(max(values)) if values else None


class Sampler:
    def __init__(self):
        self.cpu = {}
        self.net = {}
        self.at = None
        self.tools = {name: bool(shutil.which(name)) for name in ("btop", "ncdu", "disktree")}
        cpuinfo = read("/proc/cpuinfo")
        self.cpu_model, self.cpu_cores = cpu_model(cpuinfo), cpu_cores(cpuinfo)
        self.gpu = GpuProbe()
        self.processes = ProcessSampler()
        self.pool = ThreadPoolExecutor(max_workers=1)

    def snapshot(self):
        # Shell helpers are the slowest part of a tick; run them concurrently.
        audio = self.pool.submit(audio_state)
        at = time.monotonic()
        ticks = cpu_ticks(read("/proc/stat"))
        usage = cpu_usage(self.cpu, ticks)
        counters = net_counters(read("/proc/net/dev"))
        routes = [line.split() for line in read("/proc/net/route").splitlines()[1:]]
        interface = next((row[0] for row in routes if len(row) > 3 and row[1] == "00000000" and row[0] in counters), "")
        if not interface:
            interface = next((name for name in counters if read(Path("/sys/class/net") / name / "operstate").strip() == "up"), "")
        rates = [None, None]
        if interface and interface in self.net and self.at is not None and at > self.at:
            rates = [max(0, counters[interface][index] - self.net[interface][index]) / (at - self.at) for index in (0, 1)]
        self.cpu, self.net, self.at = ticks, counters, at
        try:
            disk = os.statvfs(Path.home())
            storage = {"total": disk.f_blocks * disk.f_frsize, "free": disk.f_bavail * disk.f_frsize}
        except OSError:
            storage = {"total": 0, "free": 0}
        running = re.search(r"^procs_running\s+(\d+)", read("/proc/stat"), re.MULTILINE)
        result = {"cpu": usage.get("cpu"), "cores": [usage[name] for name in sorted(usage) if name != "cpu"],
                  "memory": memory_details(read("/proc/meminfo")), "storage": storage, "temperature": temperature(),
                  "network": {"interface": interface, "rx": rates[0], "tx": rates[1]},
                  "processes": sum(entry.name.isdigit() for entry in Path("/proc").iterdir()),
                  "running": int(running[1]) if running else 0, "tools": self.tools,
                  "cpuModel": self.cpu_model, "cpuCores": self.cpu_cores,
                  "cpuClockGHz": cpu_clock(), "loadAvg": load_average(read("/proc/loadavg")),
                  "gpu": self.gpu.sample(), "topProcesses": self.processes.sample(at)}
        result["audio"] = audio.result()
        return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--watch", action="store_true")
    parser.add_argument("--once", action="store_true", help="print one snapshot and exit (the default without --watch)")
    parser.add_argument("--volume", type=int)
    parser.add_argument("--mute", action="store_true")
    parser.add_argument("--interval", type=float, default=1.2, help="--watch sampling period in seconds (0.5-10)")
    args = parser.parse_args()
    interval = max(0.5, min(10.0, args.interval)) if args.interval == args.interval else 1.2
    if args.volume is not None:
        if not 0 <= args.volume <= 100:
            parser.error("Volume must be between 0 and 100")
        subprocess.run(["pactl", "set-sink-volume", audio_sink(), f"{args.volume}%"], check=True)
        return
    if args.mute:
        subprocess.run(["pactl", "set-sink-mute", audio_sink(), "toggle"], check=True)
        return
    stop = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    sampler = Sampler()
    while not stop.is_set():
        snapshot = sampler.snapshot()
        if stop.is_set():
            break
        try:
            print(json.dumps(snapshot), flush=True)
        except BrokenPipeError:
            break
        if not args.watch or stop.wait(interval):
            break
    sampler.pool.shutdown(wait=False)


if __name__ == "__main__":
    main()
