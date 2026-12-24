import contextlib
import io
import json
import os
import plistlib
import random
import re
import struct
import sys
import tempfile
import unittest
import zipfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import altstore_source as alt

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHA = "0123456789abcdef0123456789abcdef01234567"
REPO = "jewguard/cinejoy"


def signature(entitlements):
    plist = plistlib.dumps(entitlements, fmt=plistlib.FMT_XML)
    blob = struct.pack(">II", 0xFADE7171, 8 + len(plist)) + plist
    head = struct.pack(">III", 0xFADE0CC0, 12 + 8 + len(blob), 1) + struct.pack(">II", 5, 20)
    return head + blob


def macho(entitlements):
    sig = signature(entitlements) if entitlements is not None else b""
    cmds = b""
    ncmds = 0
    header_len = 32
    if entitlements is not None:
        ncmds = 1
        cmd_len = 16
        dataoff = header_len + cmd_len
        cmds = struct.pack("<IIII", 0x1D, cmd_len, dataoff, len(sig))
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, ncmds, len(cmds), 0, 0)
    return header + cmds + sig


def fat(*slices):
    out = struct.pack(">II", 0xCAFEBABE, len(slices))
    offset = 8 + 20 * len(slices)
    offset = (offset + 15) // 16 * 16
    table = b""
    body = b""
    for s in slices:
        start = offset + len(body)
        table += struct.pack(">iiIII", 0x0100000C, 0, start, len(s), 4)
        body += s
    return (out + table).ljust(offset, b"\0") + body


def info(version="1.0.55", build="55", bundle=alt.BUNDLE_ID, extra=None):
    data = {
        "CFBundleIdentifier": bundle,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "CFBundleExecutable": "CineJoy",
        "MinimumOSVersion": "16.4",
    }
    data.update(extra or {})
    return plistlib.dumps(data, fmt=plistlib.FMT_BINARY)


def make_ipa(folder, version="1.0.55", build="55", bundle=alt.BUNDLE_ID, extra=None, binary=None, plugin=None):
    path = os.path.join(folder, "cinejoy-ios.ipa")
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("Payload/", b"")
        z.writestr("Payload/CineJoy.app/Info.plist", info(version, build, bundle, extra))
        z.writestr("Payload/CineJoy.app/CineJoy", binary if binary is not None else macho(None))
        if plugin:
            z.writestr("Payload/CineJoy.app/PlugIns/Share.appex/Info.plist", plistlib.dumps({"CFBundleExecutable": "Share", **plugin[0]}))
            z.writestr("Payload/CineJoy.app/PlugIns/Share.appex/Share", plugin[1])
    return path


def png(path, width, height, pixel):
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            raw.extend(pixel(x, y))
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
    data += chunk(b"IDAT", zlib.compress(bytes(raw))) + chunk(b"IEND", b"")
    with open(path, "wb") as fh:
        fh.write(data)


class IpaTest(unittest.TestCase):
    def test_reads_real_values_from_the_ipa(self):
        with tempfile.TemporaryDirectory() as d:
            ents = {"application-identifier": "T.pk", "com.apple.developer.team-identifier": "T", "com.apple.security.application-groups": ["g"]}
            path = make_ipa(d, extra={"NSCameraUsageDescription": "Scan codes", "NSLocalNetworkUsageDescription": "Cast"}, binary=macho(ents), plugin=({"NSPhotoLibraryAddUsageDescription": "Save"}, macho({"keychain-access-groups": ["k"]})))
            meta = alt.read_ipa(path)
            self.assertEqual(meta["bundleIdentifier"], "pk.cinejoy.ios")
            self.assertEqual((meta["version"], meta["buildVersion"], meta["minOSVersion"]), ("1.0.55", "55", "16.4"))
            self.assertEqual(meta["size"], os.path.getsize(path))
            self.assertEqual(meta["sha256"], alt.sha256_file(path))
            self.assertEqual(meta["entitlements"], ["com.apple.security.application-groups", "keychain-access-groups"])
            self.assertEqual(sorted(meta["privacy"]), ["NSCameraUsageDescription", "NSLocalNetworkUsageDescription", "NSPhotoLibraryAddUsageDescription"])

    def test_unsigned_ipa_has_no_entitlements(self):
        with tempfile.TemporaryDirectory() as d:
            meta = alt.read_ipa(make_ipa(d))
            self.assertEqual(meta["entitlements"], [])
            self.assertEqual(meta["privacy"], {})

    def test_fat_binary_entitlements(self):
        self.assertEqual(sorted(alt.macho_entitlements(fat(macho({"a": True}), macho({"b": True})))), ["a", "b"])

    def test_inspect_rejects_a_version_mismatch(self):
        with tempfile.TemporaryDirectory() as d:
            path = make_ipa(d, version="1.0.34", build="34")
            self.assertEqual(alt.main(["inspect", path, "--expect-version", "1.0.55", "--expect-build", "55"]), 1)
            self.assertEqual(alt.main(["inspect", path, "--expect-version", "1.0.34", "--expect-build", "34", "--expect-min-os", "16.4"]), 0)


class GenerateTest(unittest.TestCase):
    def generate(self, d, previous=None, tag="v1.0.55", **kw):
        meta = alt.read_ipa(make_ipa(d, **kw))
        return meta, alt.build_source(meta, REPO, tag, SHA, "2026-12-18T20:00:00Z", "- Notes", previous)

    def test_source_matches_the_ipa(self):
        with tempfile.TemporaryDirectory() as d:
            meta, source = self.generate(d)
            alt.validate_source(source, meta, REPO)
            app = source["apps"][0]
            top = app["versions"][0]
            self.assertEqual(top["downloadURL"], "https://github.com/jewguard/cinejoy/releases/download/v1.0.55/cinejoy-ios.ipa")
            self.assertEqual((top["version"], top["buildVersion"], top["size"], top["sha256"]), ("1.0.55", "55", meta["size"], meta["sha256"]))
            self.assertEqual(top["minOSVersion"], "16.4")
            self.assertEqual((app["version"], app["downloadURL"], app["size"]), (top["version"], top["downloadURL"], top["size"]))
            self.assertEqual(app["iconURL"], f"https://raw.githubusercontent.com/{REPO}/{SHA}/{alt.ICON_PATH}")
            self.assertNotIn("marketplaceID", app)
            self.assertEqual(app["appPermissions"], {"entitlements": [], "privacy": {}})

    def test_tag_must_match_the_ipa_version(self):
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(alt.SourceError):
                self.generate(d, tag="v1.0.56")

    def test_wrong_bundle_is_refused(self):
        with tempfile.TemporaryDirectory() as d:
            with self.assertRaises(alt.SourceError):
                self.generate(d, bundle="pk.cinejoy.tv")

    def test_history_keeps_older_versions_newest_first(self):
        with tempfile.TemporaryDirectory() as d:
            _, old = self.generate(d, version="1.0.54", build="54", tag="v1.0.54")
        with tempfile.TemporaryDirectory() as d:
            meta, source = self.generate(d, previous=old)
            versions = source["apps"][0]["versions"]
            self.assertEqual([v["version"] for v in versions], ["1.0.55", "1.0.54"])
            alt.validate_source(source, meta, REPO)
        with tempfile.TemporaryDirectory() as d:
            _, again = self.generate(d, previous=source)
            self.assertEqual([v["version"] for v in again["apps"][0]["versions"]], ["1.0.55", "1.0.54"])

    def test_history_is_capped(self):
        previous = None
        for n in range(40, 56):
            with tempfile.TemporaryDirectory() as d:
                _, previous = self.generate(d, previous=previous, version=f"1.0.{n}", build=str(n), tag=f"v1.0.{n}")
        versions = previous["apps"][0]["versions"]
        self.assertEqual(len(versions), alt.MAX_VERSIONS)
        self.assertEqual(versions[0]["version"], "1.0.55")

    def test_support_line_is_whole_and_old_versions_get_it(self):
        with open(os.path.join(ROOT, ".github", "RELEASE_NOTES.md"), encoding="utf-8") as fh:
            footer = fh.read()
        note = alt.plain_notes("### Fixed\n" + "- A long line about one fix in the app\n" * 20 + footer)
        self.assertLessEqual(len(note), alt.MAX_NOTE_LEN + 3)
        self.assertTrue(note.endswith("...\n" + alt.SUPPORT_NOTE))
        self.assertEqual(alt.plain_notes("- Seek fix"), "- Seek fix")
        with tempfile.TemporaryDirectory() as d:
            _, previous = self.generate(d, version="1.0.54", build="54", tag="v1.0.54")
        previous["apps"][0]["versions"][0]["localizedDescription"] = "- Notices\nSupport for this client is on Discord, not on cinejoy.pk chat. Ask there"
        with tempfile.TemporaryDirectory() as d:
            _, source = self.generate(d, previous=previous)
        self.assertEqual(source["apps"][0]["versions"][1]["localizedDescription"], "- Notices\n" + alt.SUPPORT_NOTE)
        self.assertNotIn("discord", json.dumps(source).lower())

    def test_generate_command_writes_a_valid_file(self):
        with tempfile.TemporaryDirectory() as d:
            ipa = make_ipa(d)
            notes = os.path.join(d, "notes.md")
            with open(notes, "w") as fh:
                fh.write("### Fixed\n- Seek on slow links; and more\n\nSupport is on the [Website](https://beta.jewguard.dev/tickets), not in chat.\n")
            out = os.path.join(d, "altstore.json")
            icon = os.path.join(ROOT, alt.ICON_PATH)
            self.assertEqual(alt.main(["generate", "--ipa", ipa, "--tag", "v1.0.55", "--repo", REPO, "--commit", SHA, "--notes", notes, "--icon", icon, "--out", out]), 0)
            data = json.load(open(out))
            note = data["apps"][0]["versions"][0]["localizedDescription"]
            self.assertNotIn(";", note)
            self.assertNotIn("###", note)
            self.assertTrue(note.endswith(alt.SUPPORT_NOTE))
            self.assertEqual(alt.main(["validate", out, "--ipa", ipa, "--repo", REPO]), 0)


class ValidateTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.meta = alt.read_ipa(make_ipa(self.dir.name, extra={"NSCameraUsageDescription": "x"}, binary=macho({"get-task-allow": True})))
        self.source = alt.build_source(self.meta, REPO, "v1.0.55", SHA, "2026-12-18", "", None)

    def tearDown(self):
        self.dir.cleanup()

    def broken(self, change):
        data = json.loads(json.dumps(self.source))
        change(data)
        with self.assertRaises(alt.SourceError):
            alt.validate_source(data, self.meta, REPO)

    def test_valid(self):
        self.assertTrue(alt.validate_source(self.source, self.meta, REPO))

    def test_catches_wrong_checksum(self):
        self.broken(lambda s: s["apps"][0]["versions"][0].update(sha256="0" * 64))

    def test_catches_wrong_size(self):
        self.broken(lambda s: s["apps"][0]["versions"][0].update(size=1))

    def test_catches_wrong_build(self):
        self.broken(lambda s: s["apps"][0]["versions"][0].update(buildVersion="54"))

    def test_catches_missing_permissions(self):
        self.broken(lambda s: s["apps"][0]["appPermissions"].update(entitlements=[]))
        self.broken(lambda s: s["apps"][0]["appPermissions"].update(privacy={}))

    def test_catches_marketplace_id(self):
        self.broken(lambda s: s["apps"][0].update(marketplaceID="1"))

    def test_catches_bad_fields(self):
        self.broken(lambda s: s["apps"][0]["versions"][0].update(date="Dec 18"))
        self.broken(lambda s: s["apps"][0]["versions"][0].update(size="387714"))
        self.broken(lambda s: s["apps"][0]["versions"][0].update(downloadURL="http://example.com/a.ipa"))
        self.broken(lambda s: s["apps"][0].update(category="movies"))
        self.broken(lambda s: s["apps"][0].pop("iconURL"))
        self.broken(lambda s: s["apps"][0]["versions"].append(dict(s["apps"][0]["versions"][0])))
        self.broken(lambda s: s["apps"][0].update(version="1.0.1"))


    def test_every_rule_names_what_is_wrong(self):
        app = lambda **change: lambda s: s["apps"][0].update(change)
        newest = lambda **change: lambda s: s["apps"][0]["versions"][0].update(change)
        shot = {"imageURL": "https://github.com/jewguard/cinejoy/releases/download/v1.0.55/cinejoy-ios-screenshot-1.png", "width": 1206, "height": 2622}
        cases = (
            (lambda s: s.update(name=""), "source name is required"),
            (lambda s: s.update(name=7), "source name is required"),
            (lambda s: s.update(website="http://cinejoy.pk"), "source website must be https"),
            (lambda s: s.update(tintColor="green"), "source tintColor must be"),
            (lambda s: s.update(featuredApps=["other"]), "featured app other is not in apps"),
            (lambda s: s.update(apps=[]), "source needs at least one app"),
            (app(name=""), "name is required"),
            (app(tintColor="green"), "tintColor must be"),
            (app(appPermissions=None), "appPermissions is required"),
            (app(appPermissions={"entitlements": "all", "privacy": {}}), "entitlements must be a list"),
            (app(appPermissions={"entitlements": [1], "privacy": {}}), "entitlements must be a list"),
            (app(appPermissions={"entitlements": [], "privacy": {"NSCameraUsageDescription": 1}}), "privacy must map"),
            (app(screenshots={"watch": []}), "keys must be iphone or ipad"),
            (app(screenshots={"iphone": "one"}), "screenshots must be lists"),
            (app(screenshots={"iphone": [dict(shot, width="1206")]}), "screenshot needs width and height"),
            (app(screenshots={"iphone": [dict(shot, height=None)]}), "screenshot needs width and height"),
            (app(versions=[]), "versions is required"),
            (newest(buildVersion=55), "buildVersion must be a string"),
            (newest(size=0), "size must be a positive number"),
            (newest(size=True), "size must be a positive number"),
            (newest(sha256="A" * 64), "sha256 must be 64 lowercase hex"),
            (newest(minOSVersion="new"), "minOSVersion must be a version"),
            (newest(downloadURL="https://github.com/jewguard/other/releases/download/v1.0.55/cinejoy-ios.ipa"), "must be the GitHub release asset"),
        )
        alt.validate_source(self.source, None, REPO)
        for change, words in cases:
            data = json.loads(json.dumps(self.source))
            change(data)
            with self.subTest(words), self.assertRaisesRegex(alt.SourceError, words):
                alt.validate_source(data, None, REPO)
        with self.assertRaisesRegex(alt.SourceError, "must be an object"):
            alt.validate_source([], None, REPO)

    def test_odd_input_stops_the_source(self):
        build = lambda **change: alt.build_source(**{"meta": self.meta, "repo": REPO, "tag": "v1.0.55", "commit": SHA, "date": "2026-12-18", "notes": "", **change})
        self.assertEqual(build()["apps"][0]["versions"][0]["date"], "2026-12-18")
        icon = os.path.join(self.dir.name, "icon.png")
        for change, words in ((dict(tag="1.0.55"), "must look like"), (dict(commit=SHA[:7]), "40 character"), (dict(commit=None), "40 character"), (dict(date="Dec 18"), "not ISO 8601")):
            with self.subTest(words), self.assertRaisesRegex(alt.SourceError, words):
                build(**change)
        for width, height, good in ((512, 512, True), (511, 511, False), (600, 512, False)):
            png(icon, width, height, lambda x, y: b"\0\0\0")
            if good:
                build(icon_path=icon)
            else:
                with self.assertRaisesRegex(alt.SourceError, "square and at least 512"):
                    build(icon_path=icon)

    def test_the_command_says_whether_a_source_is_good(self):
        path = os.path.join(self.dir.name, "altstore.json")
        for source, code in ((self.source, 0), (dict(self.source, apps=[]), 1)):
            alt.write_json(path, source)
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(alt.main(["validate", path, "--repo", REPO]), code)

    def test_two_apps_in_one_file_are_refused(self):
        path = os.path.join(self.dir.name, "two.ipa")
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("Payload/A.app/Info.plist", info())
            z.writestr("Payload/B.app/Info.plist", info())
        with self.assertRaisesRegex(alt.SourceError, "exactly one"):
            alt.read_ipa(path)


class ScreenshotTest(unittest.TestCase):
    def test_a_picture_of_anything_else_stops_the_source(self):
        with tempfile.TemporaryDirectory() as d:
            rng = random.Random(1)
            png(os.path.join(d, "other.png"), 10, 10, lambda x, y: bytes((0, 0, 0)))
            self.assertEqual(alt.screenshots_from_dir(d, REPO, "v1.0.55"), [])
            for name, color in (("blank", lambda x, y: bytes((5, 5, 5))), ("busy", lambda x, y: bytes(rng.randrange(256) for _ in range(3)))):
                with self.subTest(name):
                    png(os.path.join(d, "cinejoy-ios-screenshot-1.png"), 120, 260, color)
                    with self.assertRaises(alt.PictureError):
                        alt.screenshots_from_dir(d, REPO, "v1.0.55")

    def test_the_store_picture_goes_into_the_source(self):
        with tempfile.TemporaryDirectory() as d:
            meta = alt.read_ipa(make_ipa(d))
            shots = alt.screenshots_from_dir(os.path.join(ROOT, ".github", "store"), REPO, "v1.0.55")
            self.assertEqual(shots, [{"imageURL": "https://github.com/jewguard/cinejoy/releases/download/v1.0.55/cinejoy-ios-screenshot-1.png", "width": 1206, "height": 2622}])
            source = alt.build_source(meta, REPO, "v1.0.55", SHA, None, "", None, shots)
            self.assertEqual(source["apps"][0]["screenshots"], {"iphone": shots})
            alt.validate_source(source, meta, REPO)
            source["apps"][0]["screenshots"] = {"iphone": [dict(shots[0], imageURL=shots[0]["imageURL"].replace("v1.0.55", "v1.0.54"))]}
            with self.assertRaises(alt.SourceError):
                alt.validate_source(source, meta, REPO)

    def test_the_picture_of_an_older_release_never_comes_back(self):
        with tempfile.TemporaryDirectory() as d:
            meta = alt.read_ipa(make_ipa(d))
            old = {"apps": [{"bundleIdentifier": alt.BUNDLE_ID, "versions": [], "screenshots": {"iphone": [{"imageURL": "https://github.com/jewguard/cinejoy/releases/download/v1.0.54/cinejoy-ios-screenshot-1.png", "width": 1206, "height": 2622}]}}]}
            source = alt.build_source(meta, REPO, "v1.0.55", SHA, None, "", old, None)
            self.assertNotIn("screenshots", source["apps"][0])


class RepoFilesTest(unittest.TestCase):
    def setUp(self):
        with open(os.path.join(ROOT, "altstore.json"), "r", encoding="utf-8") as fh:
            self.source = json.load(fh)

    def test_committed_source_is_valid(self):
        self.assertTrue(alt.validate_source(self.source, None, REPO))
        self.assertEqual(self.source["sourceURL"], alt.SOURCE_URL)
        app = self.source["apps"][0]
        self.assertEqual(app["bundleIdentifier"], "pk.cinejoy.ios")
        self.assertTrue(re.fullmatch(r"[0-9a-f]{64}", app["versions"][0]["sha256"]))

    def test_ios_project_version_matches_the_source(self):
        with open(os.path.join(ROOT, "ios", "project.yml"), "r", encoding="utf-8") as fh:
            text = fh.read()
        marketing = re.search(r'MARKETING_VERSION: "([^"]+)"', text).group(1)
        build = re.search(r'CURRENT_PROJECT_VERSION: "([^"]+)"', text).group(1)
        target = re.search(r'deploymentTarget: "([^"]+)"', text).group(1)
        top = self.source["apps"][0]["versions"][0]
        self.assertEqual((marketing, build), (top["version"], top["buildVersion"]))
        self.assertEqual(target, top["minOSVersion"])

    def test_readme_gives_the_exact_source_url(self):
        with open(os.path.join(ROOT, "README.md"), "r", encoding="utf-8") as fh:
            readme = fh.read()
        self.assertIn(alt.SOURCE_URL, readme)
        self.assertIn("AltStore", readme)
        self.assertIn("Feather", readme)

    def test_release_workflow_publishes_the_source(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as fh:
            flow = fh.read()
        self.assertEqual(flow.count("altstore_release.sh release-assets"), 1)
        with open(os.path.join(ROOT, ".github", "scripts", "altstore_release.sh"), "r", encoding="utf-8") as fh:
            flow += fh.read()
        self.assertIn("altstore_source.py generate", flow)
        self.assertIn("altstore_source.py validate", flow)
        with open(os.path.join(ROOT, ".github", "scripts", "publish_release.py"), "r", encoding="utf-8") as fh:
            publish = fh.read()
        self.assertIn("publish_release.py", flow)
        self.assertIn('"altstore.json"', publish)
        self.assertIn("make_latest=true", publish)
        self.assertIn('--expect-version "${APP_VERSION}"', flow)
        self.assertIn('--previous "${PREVIOUS}"', flow)
        self.assertIn("gh release download", flow)
        self.assertNotIn('- "altstore.json"', flow)
        self.assertNotIn("ALTSTORE_DEPLOY_KEY", flow)
        self.assertNotIn("push_altstore_source", flow)
        self.assertFalse(os.path.exists(os.path.join(ROOT, ".github", "scripts", "push_altstore_source.sh")))

    def test_source_url_is_the_latest_release_asset(self):
        self.assertEqual(alt.SOURCE_URL, "https://github.com/jewguard/cinejoy/releases/latest/download/altstore.json")
        with open(os.path.join(ROOT, "README.md"), "r", encoding="utf-8") as fh:
            readme = fh.read()
        self.assertNotIn("raw.githubusercontent.com/jewguard/cinejoy/main/altstore.json", readme)


if __name__ == "__main__":
    unittest.main()
