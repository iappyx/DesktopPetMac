"""Tests for build-app.sh, Resources/make-icon.py and the release workflow's tag check.

Needs Pillow (Resources/requirements.txt). Run with: python3 -m unittest discover -s Tests/scripts
"""
import contextlib
import hashlib
import importlib.util
import io
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

spec = importlib.util.spec_from_file_location("make_icon", os.path.join(ROOT, "Resources", "make-icon.py"))
make_icon = importlib.util.module_from_spec(spec)
spec.loader.exec_module(make_icon)


def png(size=(6, 4), box=(1, 1, 5, 3), fmt="PNG"):
    image = Image.new("RGBA", size, (0, 0, 0, 0))
    image.paste((255, 0, 0, 255), box)
    out = io.BytesIO()
    (image if fmt == "PNG" else image.convert("RGB")).save(out, fmt)
    return out.getvalue()


class MakeIcon(unittest.TestCase):
    def setUp(self):
        self.here = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.here)
        self.iconset = {}

    def run_main(self, data, sha=None, argv=()):
        def iconutil(command, check):
            self.assertTrue(check)
            self.assertEqual(command[:3], ["iconutil", "-c", "icns"])
            self.assertEqual(command[-1], os.path.join(self.here, "DesktopPet.icns"))
            for name in os.listdir(command[3]):
                with Image.open(os.path.join(command[3], name)) as image:
                    self.iconset[name] = image.size
        with mock.patch.object(make_icon, "HERE", self.here), \
                mock.patch.object(make_icon, "UPSTREAM_SHA256", sha or hashlib.sha256(data).hexdigest()), \
                mock.patch.object(make_icon.urllib.request, "urlopen", return_value=io.BytesIO(data)) as urlopen, \
                mock.patch.object(make_icon.subprocess, "run", side_effect=iconutil), \
                mock.patch.object(make_icon.sys, "argv", ["make-icon.py", *argv]), \
                contextlib.redirect_stdout(io.StringIO()):
            make_icon.main()
        self.assertIn(make_icon.UPSTREAM_COMMIT, urlopen.call_args[0][0])

    def test_writes_every_size(self):
        self.run_main(png())
        expected = {}
        for base in (16, 32, 128, 256, 512):
            expected[f"icon_{base}x{base}.png"] = (base, base)
            expected[f"icon_{base}x{base}@2x.png"] = (2 * base, 2 * base)
        self.assertEqual(self.iconset, expected)
        self.assertEqual(os.listdir(self.here), [])

    def test_preview(self):
        self.run_main(png(), argv=["--preview"])
        with Image.open(os.path.join(self.here, "icon-preview.png")) as image:
            self.assertEqual(image.size, (1024, 1024))

    def test_wrong_hash_stops_before_decoding(self):
        with mock.patch.object(make_icon.Image, "open") as decode, self.assertRaises(SystemExit):
            self.run_main(png(), sha="0" * 64)
        decode.assert_not_called()
        self.assertEqual(self.iconset, {})

    def test_oversized_download_is_cut_off(self):
        data = png() + bytes(make_icon.MAX_BYTES + 10)
        with self.assertRaises(SystemExit):
            self.run_main(data)

    def test_only_png(self):
        with self.assertRaises(Exception):
            self.run_main(png(fmt="GIF"))
        self.assertEqual(self.iconset, {})

    def test_render_centers_the_sprite(self):
        icon = make_icon.render(Image.new("RGBA", (4, 2), (255, 0, 0, 255)), 100)
        self.assertEqual(icon.size, (100, 100))
        self.assertEqual(icon.getbbox(), (8, 29, 92, 71))

    def test_pins_are_complete(self):
        self.assertRegex(make_icon.UPSTREAM_COMMIT, r"^[0-9a-f]{40}$")
        self.assertRegex(make_icon.UPSTREAM_SHA256, r"^[0-9a-f]{64}$")


class BuildApp(unittest.TestCase):
    """Runs the real script with stand-ins for swift, strip, codesign and python3 on the PATH."""

    def setUp(self):
        self.dir = os.path.realpath(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        os.mkdir(os.path.join(self.dir, "Resources"))
        for f in ("build-app.sh", "LICENSE", "Resources/DesktopPet.entitlements", "Resources/container-migration.plist",
                  "Resources/make-icon.py"):
            shutil.copy(os.path.join(ROOT, f), os.path.join(self.dir, f))
        self.bin = os.path.join(self.dir, "bin")
        os.mkdir(self.bin)
        self.log = os.path.join(self.dir, "log")
        self.tool("swift", 'case "$*" in *--show-bin-path*) echo "$FAKE";; *) [ -z "${BAD_SWIFT:-}" ];; esac')
        self.tool("strip", "")
        self.tool("codesign", 'case "$*" in --verify*) [ -z "${BAD_VERIFY:-}" ];; *) [ -z "${BAD_SIGN:-}" ];; esac')
        self.tool("python3", '[ -z "${BAD_ICON:-}" ] && echo icon > Resources/DesktopPet.icns')
        with open(os.path.join(self.bin, "DesktopPet"), "w") as f:
            f.write("binary")

    def tool(self, name, body):
        path = os.path.join(self.bin, name)
        with open(path, "w") as f:
            f.write(f'#!/bin/bash\necho "{name} $*" >> "$LOG"\n{body}\n')
        os.chmod(path, 0o755)

    def build(self, **env):
        base = {"PATH": f"{self.bin}:/usr/bin:/bin", "LOG": self.log, "FAKE": self.bin, "TMPDIR": self.dir, "HOME": self.dir}
        return subprocess.run([os.path.join(self.dir, "build-app.sh")], env={**base, **env}, capture_output=True, text=True)

    def contents(self, *path):
        return os.path.join(self.dir, "DesktopPet.app", "Contents", *path)

    def calls(self, name):
        with open(self.log) as f:
            return [line.strip() for line in f if line.startswith(name + " ")]

    def plist(self):
        with open(self.contents("Info.plist"), "rb") as f:
            return plistlib.load(f)

    def test_builds_the_bundle(self):
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        for f in ("MacOS/DesktopPet", "Resources/LICENSE", "Resources/DesktopPet.icns", "Resources/container-migration.plist"):
            self.assertTrue(os.path.isfile(self.contents(f)), f)
        info = self.plist()
        self.assertEqual(info["CFBundleIdentifier"], "org.desktoppet.mac")
        self.assertTrue(info["LSUIElement"])
        self.assertTrue(all("--arch arm64 --arch x86_64" in c for c in self.calls("swift")))
        self.assertEqual(len(self.calls("strip")), 1)
        self.assertEqual([f for f in os.listdir(self.dir) if f.startswith("tmp.")], [], "staging folder is removed")

    def test_version(self):
        self.build()
        self.assertEqual(self.plist()["CFBundleShortVersionString"], "1.5.0")
        self.build(VERSION="2.3.4")
        self.assertEqual(self.plist()["CFBundleShortVersionString"], "2.3.4")
        self.assertEqual(self.plist()["CFBundleVersion"], "2.3.4")

    def test_signs_with_sandbox_and_hardened_runtime(self):
        self.build()
        sign, verify = self.calls("codesign")
        self.assertIn("--options runtime --entitlements Resources/DesktopPet.entitlements --sign - ", sign)
        self.assertNotIn("--timestamp", sign)
        self.assertIn("--verify --strict", verify)

    def test_signing_identity(self):
        self.build(SIGN_IDENTITY="Some Identity")
        self.assertIn("--sign Some Identity --timestamp", self.calls("codesign")[0])

    def test_failures_keep_the_previous_app(self):
        self.build(VERSION="1.0")
        for failure in ("BAD_SWIFT", "BAD_SIGN", "BAD_VERIFY"):
            self.assertNotEqual(self.build(VERSION="2.0", **{failure: "1"}).returncode, 0, failure)
            self.assertEqual(self.plist()["CFBundleVersion"], "1.0", failure)

    def test_replaces_the_previous_app(self):
        self.build()
        with open(self.contents("stale"), "w"):
            pass
        self.build()
        self.assertFalse(os.path.exists(self.contents("stale")))

    def test_icon_failure_is_not_fatal(self):
        result = self.build(BAD_ICON="1")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("warning: could not generate", result.stdout)
        self.assertFalse(os.path.exists(self.contents("Resources/DesktopPet.icns")))
        self.assertTrue(os.path.exists(self.contents("Resources/container-migration.plist")))

    def test_existing_icon_is_reused(self):
        self.build()
        self.build()
        self.assertEqual(len(self.calls("python3")), 1)

    def test_migration_moves_only_the_old_cache(self):
        with open(os.path.join(ROOT, "Resources/container-migration.plist"), "rb") as f:
            self.assertEqual(plistlib.load(f), {"Move": ["${ApplicationSupport}/DesktopPet"]})


class Workflows(unittest.TestCase):
    def read(self, name):
        with open(os.path.join(ROOT, ".github", "workflows", name)) as f:
            return f.read()

    def test_actions_are_pinned(self):
        for name in os.listdir(os.path.join(ROOT, ".github", "workflows")):
            for action in re.findall(r"uses: (\S+)", self.read(name)):
                self.assertRegex(action, r"@[0-9a-f]{40}$", name)

    def set_version(self, ref, kind="tag"):
        step = re.search(r"id: version\n\s+run: \|\n((?:          .*\n)+)", self.read("release.yml")).group(1)
        with tempfile.TemporaryDirectory() as tmp:
            out = os.path.join(tmp, "out")
            env = {"PATH": "/usr/bin:/bin", "GITHUB_REF_TYPE": kind, "GITHUB_REF_NAME": ref,
                   "GITHUB_ENV": os.path.join(tmp, "env"), "GITHUB_OUTPUT": out}
            ok = subprocess.run(["/bin/bash", "-e", "-c", step], env=env, capture_output=True).returncode == 0
            if not ok:
                return None
            with open(out) as f:
                return f.read().strip()

    def test_release_tags(self):
        self.assertEqual(self.set_version("v1.5.0"), "version=1.5.0")
        self.assertEqual(self.set_version("v1.6.0-beta.1"), "version=1.6.0-beta.1")
        self.assertEqual(self.set_version("main", kind="branch"), "version=0.0.0-test")
        for bad in ("v1.0/../x", "v1;id", "v", "1.0", "v1.0 x", "v1.0</string>", "v1.0\nx=y", "v$(id)"):
            self.assertIsNone(self.set_version(bad), bad)


if __name__ == "__main__":
    unittest.main()
