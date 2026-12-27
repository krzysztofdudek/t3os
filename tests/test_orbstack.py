"""Tests for t3os in OrbStack on a Mac. Run: python3 -m unittest discover tests"""

import importlib.machinery
import importlib.util
import io
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
ORB = ROOT / "orbstack"


def load(name, path):
    loader = importlib.machinery.SourceFileLoader(name, str(path))
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(name, loader))
    loader.exec_module(module)
    return module


place = load("t3os_place", ORB / "place.py")
doctor = load("t3os_doctor_orb", ROOT / "bin/t3os-doctor")
t3os = load("t3os_command_orb", ROOT / "stick/root/usr/local/bin/t3os")


class FileListTests(unittest.TestCase):
    known = place.rules(ROOT)
    files = [f.relative_to(ROOT / "stick/root").as_posix() for f in (ROOT / "stick/root").rglob("*")
             if f.is_file() and f.name != ".DS_Store" and "__pycache__" not in f.parts]

    def test_every_file_of_a_pc_is_in_the_list(self):
        self.assertEqual([f for f in self.files if not place.verb(f, self.known)], [],
                         "say in orbstack/files.txt if a machine in OrbStack gets these files")

    def test_the_list_has_no_old_paths(self):
        self.assertEqual([p for _, p in self.known if not any(place.verb(f, [("x", p)]) for f in self.files)], [])

    def test_a_file_with_an_own_version_has_one(self):
        self.assertEqual([p for v, p in self.known if v == "own" and not (ORB / "root" / p).is_file()], [])

    def test_kernel_settings_never_get_in(self):
        # All OrbStack machines share one kernel.
        self.assertEqual([p for p in place.tree(ROOT) if "sysctl" in p or "modprobe" in p], [])
        self.assertNotRegex((ORB / "install.sh").read_text(), r"\bsysctl\b")


class NotesTests(unittest.TestCase):
    """The notes for agents are a changed copy. A new line for PCs must not be forgotten here."""
    changed = ("# This box runs t3os", "- Ubuntu 26.04.", "- At the login page", "- Use `~/Code`", "- Check space", "- Before a large build",
               "- A port that you open", "- The box starts again", "- If the PC itself", "- If t3os caused", "- `t3os info`")

    def test_only_known_lines_differ_from_the_notes_of_a_pc(self):
        pc = (ROOT / "stick/root/etc/t3os/AGENTS.md").read_text().splitlines()
        here = (ORB / "root/etc/t3os/AGENTS.md").read_text().splitlines()
        self.assertEqual([line for line in pc if line not in here and not line.startswith(self.changed)], [])
        self.assertEqual([start for start in self.changed if not any(line.startswith(start) for line in pc)], [])


class PlaceTests(unittest.TestCase):
    def run_place(self, new, old, here):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, text in here.items():
                (root / name).write_bytes(text)
            done = place.place(new, old, root)
            return done, {f.name: f.read_bytes() for f in root.iterdir()}

    def test_a_first_install_replaces_what_is_there(self):
        done, files = self.run_place({"a": b"new", "b": b"b"}, {}, {"a": b"ubuntu"})
        self.assertEqual(files, {"a": b"new", "b": b"b"})
        self.assertEqual(done["installed"], ["a", "b"])

    def test_an_update_keeps_local_changes(self):
        new = {"same": b"1", "newer": b"2", "edited": b"2", "gone": b"2", "added": b"1"}
        old = {"same": b"1", "newer": b"1", "edited": b"1", "gone": b"1", "dropped": b"1", "dropped-edited": b"1"}
        done, files = self.run_place(new, old, {"same": b"1", "newer": b"1", "edited": b"mine", "dropped": b"1",
                                                "dropped-edited": b"mine"})
        self.assertEqual(files, {"same": b"1", "newer": b"2", "edited": b"mine", "added": b"1", "dropped-edited": b"mine"})
        self.assertEqual(done, {"installed": ["newer", "added"], "deleted": ["dropped"], "kept": ["edited", "gone", "dropped-edited"]})

    def test_programs_can_run_and_settings_cannot(self):
        with tempfile.TemporaryDirectory() as tmp:
            place.place(place.tree(ROOT), {}, Path(tmp))
            for name, runs in (("usr/local/bin/t3os-space", True), ("usr/local/bin/t3os-doctor", True), ("usr/local/lib/t3os/panel", True),
                               ("etc/t3os/firewall.nft", False), ("etc/t3os/AGENTS.md", False)):
                self.assertEqual(os.access(Path(tmp, name), os.X_OK), runs, name)


class ToolDownloadTests(unittest.TestCase):
    def downloads(self, machine):
        """The addresses that install-linux-user.sh asks for on this processor."""
        with tempfile.TemporaryDirectory() as tmp:
            stubs = {"uname": f'[ "$1" = -s ] && echo Linux || echo {machine}', "npx": "exit 1",
                     "curl": f"""for a; do case "$a" in https:*) echo "$a" >>{tmp}/urls ;; esac; done
                         case "$*" in *redirect_url*) echo https://github.com/x/releases/tag/v1.2.3 ;; *go.dev/VERSION*) echo go1.2.3 ;; esac"""}
            for name, text in stubs.items():
                Path(tmp, name).write_text(f"#!/bin/sh\n{text}\n")
                Path(tmp, name).chmod(0o755)
            for name in ("bash", "cat", "chmod", "cp", "install", "mkdir", "mktemp", "rm", "sh", "head", "mv", "ln", "tar", "ls"):
                Path(tmp, name).symlink_to(shutil.which(name))
            subprocess.run(["bash", str(ROOT / "stick/install-linux-user.sh")], capture_output=True, env={"HOME": tmp, "PATH": tmp})
            return Path(tmp, "urls").read_text().splitlines()

    def test_each_processor_gets_its_own_files(self):
        intel, arm = self.downloads("x86_64"), self.downloads("aarch64")
        self.assertEqual(len(intel), len(arm))
        self.assertFalse([u for u in arm if re.search(r"x86_64|amd64|linux64", u)])
        self.assertFalse([u for u in intel if re.search(r"aarch64|arm64", u)])
        self.assertGreater(sum(bool(re.search(r"aarch64|arm64", u)) for u in arm), 9)


class CommandTests(unittest.TestCase):
    def setUp(self):
        patch = mock.patch.object(t3os.os, "uname", return_value=SimpleNamespace(release="7.3.7-orbstack", machine="aarch64"))
        patch.start()
        self.addCleanup(patch.stop)

    def test_the_machine_has_a_name(self):
        self.assertEqual(t3os.hardware(), "OrbStack machine (aarch64)")

    def test_the_t3os_team_gets_no_reports(self):
        for argv in (["feedback", "bug", "--area", "screens", "--expected", "a", "--actual", "b"], ["feedback", "send", "abc"]):
            with self.assertRaisesRegex(t3os.Stop, "does not support OrbStack"):
                args = t3os.parse(argv)
                args.run(args)

    def test_an_agent_cannot_start_an_update(self):
        with mock.patch.object(t3os, "history", return_value=([{"version": "0.0.8", "commit": "a" * 40}], 0)):
            for action in ("start", "done", "stopped"):
                with self.assertRaisesRegex(t3os.Stop, "On OrbStack the Mac updates"):
                    args = t3os.parse(["update", action])
                    args.run(args)

    def test_a_new_release_points_to_the_mac(self):
        newest = t3os.Release("0.0.9", "alpha", "b" * 40)
        out = io.StringIO()
        with mock.patch.object(t3os, "history", return_value=([{"version": "0.0.8", "commit": "a" * 40}], 0)), \
                mock.patch.object(t3os, "newest_release", return_value=newest), redirect_stdout(out):
            args = t3os.parse(["update"])
            args.run(args)
        self.assertIn("orbstack/create.sh", out.getvalue())
        self.assertNotIn("git diff", out.getvalue())


class DoctorTests(unittest.TestCase):
    def test_no_hardware_watchdog_is_normal(self):
        with mock.patch.object(doctor.platform, "release", return_value="7.3.7-orbstack"):
            self.assertEqual(doctor.boot_watchdog(None)[0], doctor.SKIP)


class ScriptTests(unittest.TestCase):
    def test_wrong_settings_stop_before_a_machine_is_made(self):
        with tempfile.TemporaryDirectory() as tmp:
            orb = Path(tmp, "orb")
            orb.write_text(f'#!/bin/sh\necho "$@" >>{tmp}/calls\n[ "$1" != info ]\n')
            orb.chmod(0o755)
            for name, env in (("Bad_Name", {}), ("ok", {"T3CODE_CHANNEL": "x"}), ("ok", {"TS_AUTHKEY_FILE": "/none"}),
                              ("ok", {"T3OS_NETWORK": "x"}), ("ok", {"T3OS_USER": "A b"})):
                with self.subTest(name=name, env=env):
                    result = subprocess.run(["bash", str(ORB / "create.sh"), name], text=True, capture_output=True,
                                            env={"HOME": tmp, "PATH": f"{tmp}:{os.environ['PATH']}", **env})
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertIn("create.sh: ", result.stderr)
            self.assertNotIn("create", Path(tmp, "calls").read_text())


if __name__ == "__main__":
    unittest.main()
