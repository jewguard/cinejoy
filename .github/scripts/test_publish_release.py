import hashlib
import json
import os
import re
import sys
import tempfile
import types
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import publish_release as pr

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHA = "a" * 40


class FakeGh:
    def __init__(self, releases=(), tags=None, spoil=None):
        self.releases = [dict(r) for r in releases]
        self.tags = dict(tags or {})
        self.spoil = spoil
        self.deleted = []
        self.calls = []

    def answer(self, value):
        return types.SimpleNamespace(stdout=json.dumps(value), returncode=0)

    def __call__(self, args, check=True):
        self.calls.append(args)
        if args[0] == "api" and args[1] == "-X" and args[2] == "DELETE":
            number = int(args[3].rsplit("/", 1)[1])
            self.deleted.append(number)
            self.releases = [r for r in self.releases if r["id"] != number]
            return self.answer(None)
        if args[0] == "api" and args[1] == "-X" and args[2] == "PATCH":
            number = int(args[3].rsplit("/", 1)[1])
            next(r for r in self.releases if r["id"] == number)["draft"] = False
            return self.answer(None)
        if args[0] == "api" and "/releases?" in args[1]:
            return self.answer(self.releases)
        if args[0] == "api" and "/matching-refs/" in args[1]:
            return self.answer([{"ref": f"refs/tags/{t}", "object": {"type": "commit", "sha": s}} for t, s in self.tags.items()])
        if args[:2] == ["release", "create"]:
            assets = []
            for path in args[3:args.index("--repo")]:
                name = os.path.basename(path)
                if name == self.spoil:
                    continue
                with open(path, "rb") as handle:
                    assets.append({"name": name, "digest": "sha256:" + hashlib.sha256(handle.read()).hexdigest()})
            self.releases.append({"id": 77, "tag_name": args[2], "draft": "--draft" in args, "assets": assets})
            return self.answer(None)
        raise AssertionError(args)


class PublishTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        for name in pr.REQUIRED + ["cinejoy-ios-screenshot-1.png"]:
            with open(os.path.join(self.work.name, name), "wb") as handle:
                handle.write(name.encode())

    def go(self, gh, tag="v1.0.70"):
        pr.publish(gh, "jewguard/cinejoy", tag, SHA, self.work.name, "CineJoy", "notes.md", log=lambda _: None)

    def test_new_release_is_checked_as_a_draft_before_it_goes_public(self):
        gh = FakeGh([{"id": 1, "tag_name": "v1.0.69", "draft": False, "assets": []}])
        self.go(gh)
        created = next(c for c in gh.calls if c[:2] == ["release", "create"])
        self.assertIn("--draft", created)
        self.assertEqual(created[created.index("--target") + 1], SHA)
        self.assertFalse(gh.releases[-1]["draft"])
        self.assertEqual(len(gh.releases[-1]["assets"]), 10)
        self.assertEqual(gh.deleted, [])

    def test_published_release_is_never_touched(self):
        gh = FakeGh([{"id": 1, "tag_name": "v1.0.70", "draft": False, "assets": []}], {"v1.0.70": SHA})
        with self.assertRaisesRegex(pr.Stop, "already published"):
            self.go(gh)
        self.assertEqual(gh.deleted, [])
        self.assertFalse(any(c[:2] == ["release", "create"] for c in gh.calls))

    def test_unfinished_draft_is_replaced(self):
        gh = FakeGh([{"id": 5, "tag_name": "v1.0.70", "draft": True, "assets": []}])
        self.go(gh)
        self.assertEqual(gh.deleted, [5])
        self.assertEqual([r["draft"] for r in gh.releases], [False])

    def test_tag_on_another_commit_stops(self):
        gh = FakeGh([], {"v1.0.70": "b" * 40, "v1.0.700": SHA})
        with self.assertRaisesRegex(pr.Stop, "already points at"):
            self.go(gh)

    def test_file_that_did_not_arrive_keeps_the_draft_hidden(self):
        gh = FakeGh(spoil="SHA256SUMS.txt.sig")
        with self.assertRaisesRegex(pr.Stop, "stays a draft"):
            self.go(gh)
        self.assertTrue(gh.releases[-1]["draft"])

    def test_missing_signature_stops_before_anything_is_created(self):
        os.remove(os.path.join(self.work.name, "SHA256SUMS.txt.sig"))
        gh = FakeGh()
        with self.assertRaisesRegex(pr.Stop, "SHA256SUMS.txt.sig is missing"):
            self.go(gh)
        self.assertEqual(gh.calls, [])

    def test_odd_tag_or_short_commit_is_refused(self):
        with self.assertRaises(pr.Stop):
            self.go(FakeGh(), tag="latest")

    def test_workflow_publishes_only_through_this_script(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        self.assertEqual(len(re.findall(r"publish_release\.py", text)), 1)
        self.assertNotIn("gh release create", text)
        self.assertNotIn("gh release delete", text)


if __name__ == "__main__":
    unittest.main()
