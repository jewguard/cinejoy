import hashlib
import json
import os
import re
import sys
import tempfile
import types
import unittest
import unittest.mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import offer_release as of
import publish_release as pr
from signed_fixture import signed_files, signer

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
SHA = "a" * 40


def sha256(data):
    return "sha256:" + hashlib.sha256(data).hexdigest()


def release(number, tag, draft=False, prerelease=False, files=None):
    files = signed_files(tag) if files is None else files
    return {"id": number, "tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": [{"id": number * 100 + i, "name": n, "digest": sha256(d), "data": d.decode()} for i, (n, d) in enumerate(files.items())]}


class FakeGh:
    def __init__(self, releases=(), tags=None, spoil=None, lose_answer=False, fail_publish=False, extra=None, drafts=1, stuck=False):
        self.releases = [dict(r) for r in releases]
        self.tags = dict(tags or {})
        self.spoil = spoil
        self.lose_answer = lose_answer
        self.fail_publish = fail_publish
        self.extra = extra
        self.drafts = drafts
        self.stuck = stuck
        self.deleted = []
        self.changed = []
        self.calls = []
        self.latest = None
        public = [r for r in self.releases if not r["draft"] and not r.get("prerelease")]
        if public:
            self.latest = max(public, key=lambda r: pr.version_of(r["tag_name"]))["tag_name"]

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
            if self.fail_publish:
                raise pr.Stop("HTTP 502")
            target = next(r for r in self.releases if r["id"] == int(args[3].rsplit("/", 1)[1]))
            for word in args[5::2]:
                name, value = word.split("=")
                if name == "make_latest":
                    if value == "true" and not self.stuck:
                        self.latest = target["tag_name"]
                else:
                    target[name] = value == "true"
            self.changed.append(target["tag_name"])
            if "draft=false" in args:
                self.tags.setdefault(target["tag_name"], SHA)
            if self.lose_answer:
                raise pr.Stop("HTTP 502")
            return self.answer(None)
        if args[0] == "api" and args[1] == "-H":
            number = int(args[3].rsplit("/", 1)[1])
            return types.SimpleNamespace(stdout=next(a["data"] for r in self.releases for a in r["assets"] if a["id"] == number), returncode=0)
        if args[0] == "api" and args[1].endswith("/releases/latest"):
            return self.answer({"tag_name": self.latest})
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
                    assets.append({"name": name, "digest": sha256(handle.read())})
            if self.extra:
                assets.append({"name": self.extra, "digest": sha256(b"extra")})
            for number in range(self.drafts):
                self.releases.append({"id": 77 + number, "tag_name": args[2], "draft": "--draft" in args, "prerelease": False, "assets": assets})
            return self.answer(None)
        raise AssertionError(args)


class PublishTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        for name, data in {**signed_files("v1.0.70"), "cinejoy-ios-screenshot-1.png": b"picture"}.items():
            self.write(name, data)
        self.lines = []

    def write(self, name, data):
        with open(os.path.join(self.work.name, name), "wb") as handle:
            handle.write(data)

    def go(self, gh, tag="v1.0.70", key=None, **more):
        pr.publish(gh, "jewguard/cinejoy", tag, SHA, self.work.name, "CineJoy", "notes.md", log=self.lines.append, key=key or signer().public, sleep=lambda _: None, **more)

    def refused(self, gh, words, **more):
        with self.assertRaisesRegex(pr.Stop, words):
            self.go(gh, **more)
        self.assertFalse(any(c[:2] == ["release", "create"] for c in gh.calls))
        self.assertEqual((gh.deleted, gh.changed), ([], []))

    def test_new_release_is_checked_as_a_draft_before_it_goes_public(self):
        gh = FakeGh([release(1, "v1.0.69")])
        self.go(gh)
        created = next(c for c in gh.calls if c[:2] == ["release", "create"])
        self.assertIn("--draft", created)
        self.assertEqual(created[created.index("--target") + 1], SHA)
        self.assertFalse(gh.releases[-1]["draft"])
        self.assertEqual(len(gh.releases[-1]["assets"]), 10)
        self.assertEqual(gh.latest, "v1.0.70")
        self.assertEqual(gh.deleted, [])

    def test_published_release_is_never_touched(self):
        gh = FakeGh([release(1, "v1.0.70", files={})], {"v1.0.70": SHA})
        self.refused(gh, "already published")

    def test_running_again_after_it_went_out_changes_nothing_and_passes(self):
        gh = FakeGh([release(1, "v1.0.70")], {"v1.0.70": SHA})
        self.go(gh)
        self.assertEqual((gh.deleted, gh.changed), ([], []))
        self.assertIn("already published with these apps", self.lines[-1])
        self.refused(FakeGh([release(1, "v1.0.70")], {"v1.0.70": "b" * 40}), "already published")

    def test_unfinished_draft_is_replaced(self):
        gh = FakeGh([release(5, "v1.0.70", draft=True, files={})])
        self.go(gh)
        self.assertEqual(gh.deleted, [5])
        self.assertEqual([r["draft"] for r in gh.releases], [False])

    def test_tag_on_another_commit_stops(self):
        self.refused(FakeGh([], {"v1.0.70": "b" * 40, "v1.0.700": SHA}), "already points at")

    def test_an_old_run_can_not_publish_below_a_newer_version(self):
        self.refused(FakeGh([release(1, "v1.0.71")]), "v1.0.71 is already out")
        self.refused(FakeGh([release(1, "v1.0.69"), release(2, "v1.0.71", prerelease=True)]), "v1.0.71 is already out")

    def test_file_that_did_not_arrive_keeps_the_draft_hidden(self):
        gh = FakeGh(spoil="SHA256SUMS.txt.sig")
        with self.assertRaisesRegex(pr.Stop, "stays a draft"):
            self.go(gh)
        self.assertTrue(gh.releases[-1]["draft"])

    def test_a_lost_last_answer_is_settled_by_looking(self):
        gh = FakeGh(lose_answer=True)
        self.go(gh)
        self.assertFalse(gh.releases[-1]["draft"])
        self.assertIn("published v1.0.70 with 10 files", self.lines)

    def test_a_last_step_that_really_failed_stays_an_error(self):
        gh = FakeGh(fail_publish=True)
        with self.assertRaisesRegex(pr.Stop, "still a draft"):
            self.go(gh)

    def test_missing_signature_stops_before_anything_is_created(self):
        os.remove(os.path.join(self.work.name, "SHA256SUMS.txt.sig"))
        gh = FakeGh()
        with self.assertRaisesRegex(pr.Stop, "SHA256SUMS.txt.sig is missing"):
            self.go(gh)
        self.assertEqual(gh.calls, [])

    def test_an_app_changed_after_signing_is_refused(self):
        self.write("cinejoy-windows.exe", b"changed")
        self.refused(FakeGh(), "cinejoy-windows.exe is not the file that was signed")

    def test_a_made_up_signature_is_refused(self):
        for bad in (b"bm90IGEgc2lnbmF0dXJl\n", b"not base64 at all!\n", signer().sign(b"something else")):
            self.write("SHA256SUMS.txt.sig", bad)
            self.refused(FakeGh(), "nothing was published")

    def test_the_real_pinned_key_refuses_files_signed_with_another_key(self):
        self.refused(FakeGh(), "key pinned in the apps", key=pr.read_key())

    def test_a_list_that_names_other_files_is_refused(self):
        good = signed_files("v1.0.70")["SHA256SUMS.txt"]
        for raw in (good + b"0" * 64 + b"  extra.exe\n", good.split(b"\n", 1)[1], good + good.split(b"\n", 1)[0] + b"\n", b""):
            self.write("SHA256SUMS.txt", raw or b"\n")
            self.write("SHA256SUMS.txt.sig", signer().sign(raw or b"\n"))
            self.refused(FakeGh(), "nothing was published")

    def test_practice_sends_nothing(self):
        gh = FakeGh([release(1, "v1.0.69"), release(5, "v1.0.70", draft=True, files={})])
        self.go(gh, practice=True)
        self.assertEqual((gh.deleted, gh.changed, len(gh.releases)), ([], [], 2))
        self.assertTrue(all(c[1] != "-X" and c[:2] != ["release", "create"] for c in gh.calls))

    def test_a_draft_that_is_not_what_was_sent_stays_a_draft(self):
        for gh, words in ((FakeGh(extra="surprise.exe"), "unexpected files"), (FakeGh(drafts=2), "expected one draft"), (FakeGh(drafts=0), "expected one draft")):
            with self.assertRaisesRegex(pr.Stop, words):
                self.go(gh)
            self.assertEqual(gh.changed, [])
            self.assertTrue(all(r["draft"] for r in gh.releases))

    def test_a_github_command_that_fails_stops_the_release(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "gh")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write("#!/bin/sh\necho no luck >&2\nexit 1\n")
            os.chmod(path, 0o755)
            with unittest.mock.patch.dict(os.environ, {"PATH": folder + os.pathsep + os.environ["PATH"]}):
                with self.assertRaisesRegex(pr.Stop, "gh api repos failed, no luck"):
                    pr.run_gh(["api", "repos"])
                self.assertEqual(pr.run_gh(["api", "repos"], check=False).returncode, 1)

    def test_odd_tag_or_short_commit_is_refused(self):
        with self.assertRaises(pr.Stop):
            self.go(FakeGh(), tag="latest")

    def test_workflow_publishes_only_through_this_script(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        self.assertEqual(len(re.findall(r"publish_release\.py", text)), 1)
        self.assertNotIn("gh release create", text)
        self.assertNotIn("gh release delete", text)


class OfferTests(unittest.TestCase):
    def setUp(self):
        self.lines = []

    def go(self, gh, tag, apply=True, key=None):
        of.offer(gh, "jewguard/cinejoy", tag, apply, key or signer().public, self.lines.append, lambda _: None)

    def test_a_bad_release_is_taken_back_and_can_return(self):
        gh = FakeGh([release(1, "v1.0.68"), release(2, "v1.0.84"), release(3, "v1.0.87")])
        self.go(gh, "v1.0.84", apply=False)
        self.assertEqual(gh.changed, [])
        self.go(gh, "v1.0.84")
        self.assertEqual(gh.latest, "v1.0.84")
        self.assertEqual([r["prerelease"] for r in gh.releases], [False, False, True])
        self.go(gh, "v1.0.87")
        self.assertEqual(gh.latest, "v1.0.87")
        self.assertEqual([r["prerelease"] for r in gh.releases], [False, False, False])
        self.assertEqual(gh.deleted, [])

    def test_going_back_two_versions_takes_both_back(self):
        gh = FakeGh([release(1, "v1.0.68"), release(2, "v1.0.84"), release(3, "v1.0.87")])
        self.go(gh, "v1.0.68")
        self.assertEqual([r["prerelease"] for r in gh.releases], [False, True, True])

    def test_it_says_so_when_github_keeps_offering_the_old_one(self):
        gh = FakeGh([release(1, "v1.0.84"), release(2, "v1.0.87")], stuck=True)
        with self.assertRaisesRegex(pr.Stop, "GitHub still offers v1.0.87"):
            self.go(gh, "v1.0.84")
        self.assertFalse(any("done" in line for line in self.lines))

    def test_nothing_to_do_changes_nothing(self):
        gh = FakeGh([release(1, "v1.0.84"), release(2, "v1.0.87")])
        self.go(gh, "v1.0.87")
        self.assertEqual(gh.changed, [])

    def test_an_unsafe_or_missing_version_is_refused(self):
        spoiled = signed_files("v1.0.84")
        spoiled["cinejoy-android.apk"] = b"changed"
        cases = [
            (release(1, "v1.0.84", files=spoiled), "v1.0.84", "not safe to offer"),
            (release(1, "v1.0.58"), "v1.0.58", "before releases were signed"),
            (release(1, "v1.0.84", draft=True), "v1.0.84", "not a published release"),
            (release(1, "v1.0.84", files={k: v for k, v in signed_files("v1.0.84").items() if k != "altstore.json"}), "v1.0.84", "no altstore.json"),
            (release(1, "v1.0.84", files={k: v for k, v in signed_files("v1.0.84").items() if not k.endswith(".sig")}), "v1.0.84", "has no SHA256SUMS.txt.sig"),
            (release(1, "v1.0.84"), "newest", "give a version"),
        ]
        for old, tag, words in cases:
            gh = FakeGh([old, release(3, "v1.0.87")])
            with self.assertRaisesRegex(pr.Stop, words):
                self.go(gh, tag)
            self.assertEqual((gh.changed, gh.latest), ([], "v1.0.87"))
        gh = FakeGh([release(1, "v1.0.84"), release(3, "v1.0.87")])
        with self.assertRaisesRegex(pr.Stop, "key pinned in the apps"):
            self.go(gh, "v1.0.84", key=pr.read_key())

    def test_the_workflow_runs_from_main_and_only_changes_when_told(self):
        with open(os.path.join(ROOT, ".github", "workflows", "offer-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn("if: github.ref == 'refs/heads/main'", text)
        self.assertIn("        default: false\n", text)
        self.assertNotIn("push:", text)
        self.assertEqual(text.count("--apply\n"), 1)
        self.assertNotIn("${{ inputs.tag }}\"", text)


if __name__ == "__main__":
    unittest.main()
