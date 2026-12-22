#!/usr/bin/env python3
"""Tests for the media installer's package extraction and the setup app's config
and Uninstall choices. No Wine, GTK or Revit needed. Run: python3 tests/python-test.py"""
import importlib.util
import os
import sys
import tempfile
import types
import unittest
import zipfile

REPO = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def load_app(home):
    """The setup app with stand-ins for gi, its paths under HOME."""
    class Anything(type):
        def __getattr__(cls, name):
            return Anything(name, (), {})

    repository = types.ModuleType("gi.repository")
    for name in ("Adw", "Gdk", "Gio", "GLib", "Gtk"):
        setattr(repository, name, Anything(name, (), {}))
    gi = types.ModuleType("gi")
    gi.require_version = lambda *a: None
    gi.repository = repository
    sys.modules["gi"], sys.modules["gi.repository"] = gi, repository
    env = {k: os.environ.get(k) for k in ("HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME", "FLATPAK_ID")}
    os.environ.update(HOME=home, XDG_DATA_HOME=os.path.join(home, ".local/share"),
                      XDG_CACHE_HOME=os.path.join(home, ".cache"), XDG_CONFIG_HOME=os.path.join(home, ".config"))
    os.environ.pop("FLATPAK_ID", None)
    try:
        return load("revit_on_linux", os.path.join(REPO, "tools/revit-on-linux.py"))
    finally:
        for k, v in env.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


class Extraction(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = self.tmp.name
        self.media = load("install_revit_media", os.path.join(REPO, "tools/install-revit-media.py"))
        self.drive_c = os.path.join(self.dir, "pfx", "drive_c")
        os.makedirs(self.drive_c)
        self.inst = types.SimpleNamespace(drive_c=self.drive_c)
        self.hives = os.path.join(self.dir, "hives")
        os.makedirs(self.hives)

    def tearDown(self):
        self.tmp.cleanup()

    def extract(self, entries):
        pkg = os.path.join(self.dir, "t.adix")
        with zipfile.ZipFile(pkg, "w") as z:
            for name, data in entries.items():
                z.writestr(name, data)
        self.media.Installer.extract_adix(self.inst, pkg, self.hives)

    def files(self):
        return sorted(os.path.relpath(os.path.join(r, f), self.dir)
                      for r, _, fs in os.walk(self.dir) for f in fs if f != "t.adix")

    def test_files_land_under_their_root(self):
        self.extract({"VFS/ProgramFilesX64/Autodesk/a%20b.txt": "x"})
        self.assertEqual(self.files(), ["pfx/drive_c/Program Files/Autodesk/a b.txt"])

    def test_unsafe_names_are_refused(self):
        for name in ["VFS/ProgramFilesX64/..%2F..%2F..%2Fevil", "VFS/ProgramFilesX64/a/%2Fhome%2Fx%2F.bashrc",
                     "VFS/ProgramFilesX64/a/..%5C..%5Cevil", "VFS/ProgramFilesX64/a/%2E%2E/b",
                     "VFS/ProgramFilesX64/a//b", "VFS/ProgramFilesX64/a/%00b"]:
            with self.subTest(name=name), self.assertRaises(SystemExit):
                self.extract({name: "x"})
        self.assertEqual(self.files(), [])

    def test_changed_file_of_the_same_size_is_replaced(self):
        self.extract({"VFS/ProgramFilesX64/Autodesk/x.dll": "old!"})
        self.extract({"VFS/ProgramFilesX64/Autodesk/x.dll": "new!"})
        with open(os.path.join(self.drive_c, "Program Files/Autodesk/x.dll")) as f:
            self.assertEqual(f.read(), "new!")

    def test_disabled_addin_stays_disabled(self):
        path = os.path.join(self.drive_c, "Program Files/Autodesk/Revit 2027/AddIns/F/F.addin")
        os.makedirs(os.path.dirname(path))
        open(path + ".disabled", "w").close()
        self.extract({"VFS/ProgramFilesX64/Autodesk/Revit%202027/AddIns/F/F.addin": "x"})
        self.assertFalse(os.path.exists(path))

    def test_hives_keep_package_order(self):
        for i in range(12):
            self.extract({"Registry.dat": str(i)})
        names = sorted(os.listdir(self.hives))
        contents = []
        for n in names:
            with open(os.path.join(self.hives, n)) as f:
                contents.append(f.read())
        self.assertEqual(contents, [str(i) for i in range(12)])


class App(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.realpath(self.tmp.name)
        self.app = load_app(self.home)

    def tearDown(self):
        self.tmp.cleanup()

    def test_config_round_trip(self):
        odd = '/tmp/a "b" $HOME `id` \\y'
        self.app.write_config("REVIT_PREFIX", odd)
        self.assertEqual(self.app.read_config()["REVIT_PREFIX"], odd)
        with open(self.app.CONFIG_FILE, "a") as f:
            f.write('REVIT_WINE="/plain/wine"\n')
        self.assertEqual(self.app.read_config()["REVIT_WINE"], "/plain/wine")

    def targets(self, pfx):
        self.app.write_config("REVIT_PREFIX", pfx)
        os.makedirs(os.path.join(pfx, "drive_c"), exist_ok=True)
        self_ = types.SimpleNamespace(safe_targets=self.app.Window.safe_targets)
        return self.app.Window.uninstall_targets(self_)

    def test_uninstall_removes_a_prefix_it_made(self):
        pfx = os.path.join(self.home, "made")
        os.makedirs(pfx)
        open(os.path.join(pfx, ".revit-linux-created"), "w").close()
        targets, kept = self.targets(pfx)
        self.assertIn(pfx, targets)
        self.assertNotIn(pfx, kept)

    def test_uninstall_keeps_a_prefix_it_did_not_make(self):
        pfx = os.path.join(self.home, ".wine")
        targets, kept = self.targets(pfx)
        self.assertNotIn(pfx, targets)
        self.assertIn(pfx, kept)

    def test_uninstall_keeps_a_shared_prefix(self):
        pfx = os.path.join(self.home, "shared")
        os.makedirs(pfx)
        open(os.path.join(pfx, ".revit-linux-created"), "w").close()
        self.app.write_config("REVIT_PREFIX_SHARED", "1")
        targets, _ = self.targets(pfx)
        self.assertNotIn(pfx, targets)

    def test_uninstall_never_removes_home_or_paths_outside_it(self):
        with tempfile.TemporaryDirectory() as outside:
            pfx = os.path.join(outside, "pfx")
            os.makedirs(pfx)
            open(os.path.join(pfx, ".revit-linux-created"), "w").close()
            targets, kept = self.targets(pfx)
            self.assertNotIn(pfx, targets)
            self.assertIn(pfx, kept)
        self.assertEqual(self.app.Window.safe_targets([self.home, "/etc"]), [])

    def latest(self, releases):
        import io
        import json
        from unittest import mock
        with mock.patch.object(self.app.urllib.request, "urlopen",
                               return_value=io.BytesIO(json.dumps(releases).encode())):
            return self.app.latest_release()

    def test_latest_release_counts_betas_and_skips_runtimes(self):
        def item(tag, *names, **more):
            return {"tag_name": tag, "assets": [{"name": n, "browser_download_url": f"{tag}/{n}"} for n in names], **more}
        bundle = "RevitOnLinux.flatpak"
        self.assertEqual(self.latest([item("v0.3.0-runtime", "wine-revit.tar.xz"),
                                      item("v0.4.0", bundle, draft=True),
                                      item("v0.1.10", bundle, prerelease=True),
                                      item("v0.1.9", bundle)]), ("0.1.10", f"v0.1.10/{bundle}"))
        self.assertIsNone(self.latest([item("v0.1.0-runtime", "wine-revit.tar.xz")]))
        self.assertIsNone(self.latest([]))

    def test_revit_running_follows_the_launcher_lock(self):
        import fcntl
        pfx = os.path.join(self.home, "pfx")
        os.makedirs(pfx)
        self.assertFalse(self.app.revit_running(pfx))
        with open(os.path.join(pfx, ".revit-launcher.lock"), "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            self.assertTrue(self.app.revit_running(pfx))
        self.assertFalse(self.app.revit_running(pfx))


if __name__ == "__main__":
    unittest.main(verbosity=1)
