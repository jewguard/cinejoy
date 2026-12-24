import argparse
import glob
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import altstore_source
from signed_list import APPS, SUMS, digest_file

SIGNER = "64cb6f1e170601cc53e1a4b336e2b124fcb4d51a14ced46b1a328b13e9f82c90"
PACKAGES = {"cinejoy-firestick.apk": "pk.cinejoy.tv", "cinejoy-android.apk": "pk.cinejoy.mobile"}
MAC_ID = "pk.cinejoy.macos"
VERSION = re.compile(r"^\d+\.\d+\.\d+$")
FIXED_INFO = struct.pack("<I", 0xFEEF04BD)


class FileProblem(Exception):
    pass


def tool(name):
    root = os.environ.get("ANDROID_HOME") or "/usr/local/lib/android/sdk"
    found = sorted(glob.glob(os.path.join(root, "build-tools", "*", name)), key=lambda path: [int(n) for n in re.findall(r"\d+", os.path.basename(os.path.dirname(path)))])
    path = found[-1] if found else shutil.which(name)
    if not path:
        raise FileProblem(f"{name} is not installed, so the Android apps cannot be checked")
    return path


def run(args):
    done = subprocess.run(args, capture_output=True, text=True)
    if done.returncode != 0:
        raise FileProblem(f"{os.path.basename(args[0])} refused {os.path.basename(args[-1])}")
    return done.stdout


def check_apk(path, version, build, signer):
    name = os.path.basename(path)
    certs = re.findall(r"certificate SHA-256 digest: ([0-9a-f]{64})", run([tool("apksigner"), "verify", "--print-certs", path]))
    if set(certs) != {signer}:
        raise FileProblem(f"{name} is not signed by the release key")
    badging = run([tool("aapt2"), "dump", "badging", path])
    want = f"package: name='{PACKAGES[name]}' versionCode='{build}' versionName='{version}'"
    if not badging.startswith(want + " ") and not badging.startswith(want + "\n"):
        raise FileProblem(f"{name} is not {PACKAGES[name]} {version}")
    if "application-debuggable" in badging:
        raise FileProblem(f"{name} is a debug build")


def check_ipa(path, version, build):
    try:
        altstore_source.check_ipa(altstore_source.read_ipa(path), version, build)
    except (altstore_source.SourceError, zipfile.BadZipFile, ValueError, KeyError) as err:
        raise FileProblem(f"{os.path.basename(path)} is not {version}, {err}") from None


def check_mac_zip(path, version, build):
    name = os.path.basename(path)
    try:
        with zipfile.ZipFile(path) as pack:
            if pack.testzip():
                raise FileProblem(f"{name} is damaged")
            info = plistlib.loads(pack.read("CineJoy.app/Contents/Info.plist"))
            size = pack.getinfo("CineJoy.app/Contents/MacOS/CineJoy").file_size
    except (zipfile.BadZipFile, KeyError, ValueError, plistlib.InvalidFileException):
        raise FileProblem(f"{name} has no whole app inside") from None
    got = (info.get("CFBundleIdentifier"), info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
    if got != (MAC_ID, version, build) or not size:
        raise FileProblem(f"{name} holds {got[1]} build {got[2]}, not {version}")


def check_dmg(path):
    with open(path, "rb") as handle:
        handle.seek(0, os.SEEK_END)
        if handle.tell() < 512:
            raise FileProblem(f"{os.path.basename(path)} is not a disk image")
        handle.seek(-512, os.SEEK_END)
        if handle.read(4) != b"koly":
            raise FileProblem(f"{os.path.basename(path)} is not a whole disk image")


def check_exe(path, version):
    name = os.path.basename(path)
    with open(path, "rb") as handle:
        data = handle.read()
    at = data.find(FIXED_INFO)
    if data[:2] != b"MZ" or at < 0 or len(data) < at + 16:
        raise FileProblem(f"{name} is not a Windows app with a version")
    high, low = struct.unpack("<II", data[at + 8:at + 16])
    found = f"{high >> 16}.{high & 0xFFFF}.{low >> 16}.{low & 0xFFFF}"
    if found != f"{version}.0":
        raise FileProblem(f"{name} is {found}, not {version}")


def check(folder, version, build, signer=SIGNER):
    if not VERSION.match(version) or not build.isdigit() or version.rsplit(".", 1)[1] != build:
        raise FileProblem("the version and build number do not belong together")
    names = sorted(os.listdir(folder))
    if names != sorted(APPS):
        missing, extra = sorted(set(APPS) - set(names)), sorted(set(names) - set(APPS))
        raise FileProblem(f"missing {', '.join(missing) or 'nothing'}, unexpected {', '.join(extra) or 'nothing'}")
    for name in APPS:
        path = os.path.join(folder, name)
        if os.path.islink(path) or not os.path.isfile(path) or not os.path.getsize(path):
            raise FileProblem(f"{name} is empty or not a file")
        if name.endswith(".apk"):
            check_apk(path, version, build, signer)
        elif name.endswith(".ipa"):
            check_ipa(path, version, build)
        elif name.endswith(".zip"):
            check_mac_zip(path, version, build)
        elif name.endswith(".dmg"):
            check_dmg(path)
        else:
            check_exe(path, version)


def write_sums(folder):
    text = "".join(f"{digest_file(os.path.join(folder, name))}  {name}\n" for name in APPS)
    with open(os.path.join(folder, SUMS), "w", encoding="ascii") as handle:
        handle.write(text)
    return text


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check the six stable apps and write their checksum list")
    parser.add_argument("--dir", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    args = parser.parse_args(argv)
    try:
        check(args.dir, args.version, args.build)
    except FileProblem as err:
        print(f"::error::{err}. Nothing was signed")
        return 1
    print(write_sums(args.dir), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main())
