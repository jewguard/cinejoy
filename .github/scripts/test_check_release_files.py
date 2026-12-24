import os
import plistlib
import struct
import sys
import tempfile
import unittest
import unittest.mock
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import check_release_files as cf
from signed_list import parse

def exe(version):
    parts = [int(p) for p in version.split(".")] + [0]
    return b"MZ" + b"\0" * 60 + cf.FIXED_INFO + struct.pack("<I", 0x10000) + struct.pack("<II", parts[0] << 16 | parts[1], parts[2] << 16 | parts[3]) + b"\0" * 40


class FileTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        self.dir = self.work.name
        self.fill("1.0.90")
        self.signer = cf.SIGNER
        self.debuggable = ""
        old = cf.run, cf.tool
        self.addCleanup(lambda: (setattr(cf, "run", old[0]), setattr(cf, "tool", old[1])))
        cf.tool = lambda name: name
        cf.run = self.answer
        ipa = cf.altstore_source.read_ipa
        self.addCleanup(lambda: setattr(cf.altstore_source, "read_ipa", ipa))
        cf.altstore_source.read_ipa = lambda path: open(path, "rb").read().decode()
        check = cf.altstore_source.check_ipa
        self.addCleanup(lambda: setattr(cf.altstore_source, "check_ipa", check))

        def check_ipa(got, version, build):
            if got != f"{version} {build}":
                raise cf.altstore_source.SourceError(f"it says {got}")

        cf.altstore_source.check_ipa = check_ipa

    def put(self, name, data):
        with open(os.path.join(self.dir, name), "wb") as handle:
            handle.write(data)

    def fill(self, version, only=None):
        build = version.rsplit(".", 1)[1]
        files = {
            "cinejoy-firestick.apk": f"pk.cinejoy.tv {build} {version}".encode(),
            "cinejoy-android.apk": f"pk.cinejoy.mobile {build} {version}".encode(),
            "cinejoy-ios.ipa": f"{version} {build}".encode(),
            "cinejoy-macos-arm64.dmg": b"d" * 600 + b"koly" + b"\0" * 508,
            "cinejoy-windows.exe": exe(version),
        }
        for name, data in files.items():
            if only in (None, name):
                self.put(name, data)
        if only in (None, "cinejoy-macos-arm64.zip"):
            with zipfile.ZipFile(os.path.join(self.dir, "cinejoy-macos-arm64.zip"), "w") as pack:
                pack.writestr("CineJoy.app/Contents/Info.plist", plistlib.dumps({"CFBundleIdentifier": cf.MAC_ID, "CFBundleShortVersionString": version, "CFBundleVersion": build}))
                pack.writestr("CineJoy.app/Contents/MacOS/CineJoy", b"app")

    def answer(self, args):
        if args[0] == "apksigner":
            return f"Signer #1 certificate SHA-256 digest: {self.signer}\n"
        with open(args[-1], encoding="utf-8") as handle:
            package, build, version = handle.read().split()
        return f"package: name='{package}' versionCode='{build}' versionName='{version}' platformBuildVersionName='15'\n{self.debuggable}"

    def refused(self, words):
        with self.assertRaisesRegex(cf.FileProblem, words):
            cf.check(self.dir, "1.0.90", "90")

    def test_six_good_apps_pass_and_the_list_names_them(self):
        cf.check(self.dir, "1.0.90", "90")
        self.assertEqual(sorted(parse(cf.write_sums(self.dir).encode())), sorted(cf.APPS))

    def test_one_app_of_an_older_version_stops_the_release(self):
        for name in ("cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-windows.exe"):
            self.fill("1.0.87", only=name)
            self.refused(name)
            self.fill("1.0.90", only=name)
        cf.check(self.dir, "1.0.90", "90")

    def test_swapped_phone_and_tv_apps_are_refused(self):
        self.put("cinejoy-android.apk", b"pk.cinejoy.tv 90 1.0.90")
        self.refused("cinejoy-android.apk is not pk.cinejoy.mobile 1.0.90")

    def test_another_signer_or_a_debug_build_is_refused(self):
        self.debuggable = "application-debuggable\n"
        self.refused("debug build")
        self.signer = "0" * 64
        self.refused("not signed by the release key")

    def test_missing_extra_and_cut_files_are_refused(self):
        self.put("notes.txt", b"a")
        self.refused("unexpected notes.txt")
        os.remove(os.path.join(self.dir, "notes.txt"))
        self.put("cinejoy-macos-arm64.dmg", b"d" * 2000)
        self.refused("not a whole disk image")
        self.put("cinejoy-macos-arm64.dmg", b"")
        self.refused("is empty")
        os.remove(os.path.join(self.dir, "cinejoy-macos-arm64.dmg"))
        self.refused("missing cinejoy-macos-arm64.dmg")

    def test_broken_computer_apps_are_refused(self):
        path = os.path.join(self.dir, "cinejoy-macos-arm64.zip")
        with open(path, "rb") as handle:
            good = handle.read()
        self.put("cinejoy-macos-arm64.zip", good.replace(b"MacOS/CineJoyapp", b"MacOS/CineJoyapq"))
        self.refused("cinejoy-macos-arm64.zip is damaged")
        self.put("cinejoy-macos-arm64.zip", good[:200])
        self.refused("cinejoy-macos-arm64.zip has no whole app inside")
        self.put("cinejoy-macos-arm64.zip", good)
        self.put("cinejoy-macos-arm64.dmg", b"koly" + b"\0" * 500)
        self.refused("cinejoy-macos-arm64.dmg is not a disk image")
        self.fill("1.0.90", only="cinejoy-macos-arm64.dmg")
        for data in (b"MZ" + b"\0" * 200, b"PK" + exe("1.0.90")[2:], exe("1.0.90")[:70]):
            self.put("cinejoy-windows.exe", data)
            self.refused("cinejoy-windows.exe is not a Windows app with a version")
        self.fill("1.0.90", only="cinejoy-windows.exe")
        cf.check(self.dir, "1.0.90", "90")

    def test_version_and_build_must_belong_together(self):
        with self.assertRaisesRegex(cf.FileProblem, "do not belong"):
            cf.check(self.dir, "1.0.90", "89")


class ToolTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.home = work.name
        patch = unittest.mock.patch.dict(os.environ, {"ANDROID_HOME": self.home, "PATH": self.home})
        patch.start()
        self.addCleanup(patch.stop)

    def put(self, version, code):
        folder = os.path.join(self.home, "build-tools", version)
        os.makedirs(folder)
        path = os.path.join(folder, "apksigner")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(f"#!/bin/sh\necho {version}\nexit {code}\n")
        os.chmod(path, 0o755)

    def test_an_app_the_android_tools_refuse_stops_the_release(self):
        self.put("9.0.0", 0)
        self.put("35.0.0", 0)
        self.assertEqual(cf.run([cf.tool("apksigner"), "verify", "a.apk"]), "35.0.0\n")
        self.put("36.0.0", 1)
        with self.assertRaisesRegex(cf.FileProblem, "apksigner refused a.apk"):
            cf.run([cf.tool("apksigner"), "verify", "/somewhere/a.apk"])

    def test_missing_android_tools_stop_the_release(self):
        with self.assertRaisesRegex(cf.FileProblem, "aapt2 is not installed"):
            cf.tool("aapt2")


if __name__ == "__main__":
    unittest.main()
