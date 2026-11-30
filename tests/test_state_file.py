"""Symlink-safe state writes: StateFile.qml's embedded writer and its callers."""
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
QML = (ROOT / "StateFile.qml").read_text(encoding="utf-8")
SCRIPT = re.search(r"readonly property string script: `(.*?)`", QML, re.S).group(1).replace("\\\\", "\\")


def run(mode, directory, name, data=b"", limit=1048576):
    return subprocess.run(["python3", "-I", "-S", "-B", "-c", SCRIPT, mode, str(directory), name, str(limit)],
                          input=data, capture_output=True, timeout=10)


class StateFileTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.state = self.root / "state"
        self.state.mkdir()
        self.victim = self.root / "victim.txt"
        self.victim.write_text("ORIGINAL\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_script_is_a_safe_template_literal(self):
        self.assertNotIn("${", SCRIPT)
        self.assertIn("O_NOFOLLOW", SCRIPT)
        self.assertIn('"\\0" in name', SCRIPT)

    def test_round_trip_creates_private_directory_and_file(self):
        target = self.root / "new" / "dicey.home"
        self.assertEqual(run("load", target, "layout.json").returncode, 3)
        self.assertEqual(run("save", target, "layout.json", b'{"fullscreen":true}\n').returncode, 0)
        self.assertEqual(oct((target).stat().st_mode & 0o777), "0o700")
        self.assertEqual(oct((target / "layout.json").stat().st_mode & 0o777), "0o600")
        loaded = run("load", target, "layout.json")
        self.assertEqual((loaded.returncode, loaded.stdout), (0, b'{"fullscreen":true}\n'))
        self.assertEqual(sorted(os.listdir(target)), ["layout.json"])

    def test_save_replaces_planted_symlink_without_touching_target(self):
        (self.state / "layout.json").symlink_to(self.victim)
        self.assertEqual(run("load", self.state, "layout.json").returncode, 4)
        self.assertEqual(run("save", self.state, "layout.json", b"{}\n").returncode, 0)
        self.assertEqual(self.victim.read_text(), "ORIGINAL\n")
        self.assertFalse((self.state / "layout.json").is_symlink())
        self.assertEqual((self.state / "layout.json").read_bytes(), b"{}\n")

    def test_save_does_not_create_dangling_symlink_target(self):
        missing = self.root / "created-by-attacker-link"
        (self.state / "notifications-removed.json").symlink_to(missing)
        self.assertEqual(run("save", self.state, "notifications-removed.json", b"{}\n").returncode, 0)
        self.assertFalse(missing.exists())
        self.assertFalse((self.state / "notifications-removed.json").is_symlink())

    def test_symlinked_state_directory_is_refused(self):
        elsewhere = self.root / "elsewhere"
        elsewhere.mkdir()
        (self.root / "linked").symlink_to(elsewhere, target_is_directory=True)
        self.assertEqual(run("save", self.root / "linked", "layout.json", b"{}\n").returncode, 4)
        self.assertEqual(run("load", self.root / "linked", "layout.json").returncode, 4)
        self.assertEqual(os.listdir(elsewhere), [])

    def test_non_regular_files_bad_names_and_oversize_payloads_are_refused(self):
        os.mkfifo(self.state / "fifo.json")
        self.assertEqual(run("load", self.state, "fifo.json").returncode, 4)
        for name in ("", ".", "..", "../escape.json", "a/b.json"):
            self.assertEqual(run("save", self.state, name, b"{}").returncode, 2, name)
        self.assertEqual(run("save", self.state, "big.json", b"x" * 65, limit=64).returncode, 5)
        self.assertFalse((self.state / "big.json").exists())
        (self.state / "big.json").write_bytes(b"x" * 65)
        self.assertEqual(run("load", self.state, "big.json", limit=64).returncode, 5)
        self.assertEqual(sorted(os.listdir(self.state)), ["big.json", "fifo.json"])

    def test_runtime_state_writes_go_through_state_file(self):
        for path in [ROOT / "Launcher.qml", *sorted((ROOT / "home").glob("*.qml"))]:
            source = path.read_text(encoding="utf-8")
            self.assertNotRegex(source, r"atomicWrites|\.setText\(", path.name)
        self.assertRegex((ROOT / "Launcher.qml").read_text(), r'StateFile \{\s*id: layoutStateFile')
        self.assertRegex((ROOT / "home/NotificationStore.qml").read_text(), r'Plugin\.StateFile \{\s*id: removedFile')


if __name__ == "__main__":
    unittest.main()
