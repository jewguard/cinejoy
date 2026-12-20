import contextlib
import hashlib
import io
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import gitea_mirror_releases as gm

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))


def sha(n):
    return f"{n:040x}"


def blob(tag, name):
    return f"{tag}-{name}".encode("utf-8")


def gh_release(n, draft=False, prerelease=False, bad=False):
    tag = f"v1.0.{n}"
    names = ["cinejoy-android.apk", "cinejoy-windows.exe"]
    assets = []
    lines = []
    for name in names:
        data = blob(tag, name)
        digest = hashlib.sha256(data).hexdigest()
        lines.append(f"{digest}  {name}")
        assets.append({"name": name, "size": len(data), "digest": f"sha256:{digest}", "browser_download_url": f"https://dl/{tag}/{name}"})
    sums = ("\n".join(lines) + "\n").encode("utf-8")
    if bad:
        sums = sums.replace(lines[0][:8].encode(), b"00000000")
    assets.append({"name": "SHA256SUMS.txt", "size": len(sums), "browser_download_url": f"https://dl/{tag}/SHA256SUMS.txt", "data": sums})
    return {"tag_name": tag, "name": f"CineJoy {tag}", "body": f"notes {n}", "draft": draft, "prerelease": prerelease, "target_commitish": sha(n), "assets": assets}


class FakeGitHub:
    def __init__(self, releases):
        self.list = releases
        self.files = {}
        for rel in releases:
            for asset in rel["assets"]:
                self.files[asset["browser_download_url"]] = asset.get("data") or blob(rel["tag_name"], asset["name"])

    def releases(self):
        return self.list

    def tag_commit(self, tag):
        return sha(int(tag.split(".")[-1]))

    def download(self, url):
        return self.files[url]


class FakeGitea:
    def __init__(self, tags, commits, releases=()):
        self.tags = dict(tags)
        self.commits = set(commits)
        self.rels = [dict(r) for r in releases]
        self.next_id = 100
        self.deleted = []
        self.created = []

    def releases(self):
        return [dict(r) for r in self.rels]

    def tag_commit(self, tag):
        return self.tags.get(tag)

    def has_commit(self, s):
        return s in self.commits

    def create_release(self, payload):
        self.next_id += 1
        rel = dict(payload, id=self.next_id, assets=[])
        self.rels.append(rel)
        self.created.append(payload["tag_name"])
        self.tags.setdefault(payload["tag_name"], payload["target_commitish"])
        return rel

    def upload_asset(self, release_id, name, data):
        rel = next(r for r in self.rels if r["id"] == release_id)
        rel["assets"].append({"name": name, "size": len(data)})
        return {"name": name, "size": len(data)}

    def delete_release(self, release_id):
        self.deleted.append(next(r["tag_name"] for r in self.rels if r["id"] == release_id))
        self.rels = [r for r in self.rels if r["id"] != release_id]

    def latest_tag(self):
        return self.rels[-1]["tag_name"] if self.rels else None


def mirror(numbers, releases=()):
    return FakeGitea({f"v1.0.{n}": sha(n) for n in numbers}, [sha(n) for n in numbers], releases)


class PlanTests(unittest.TestCase):
    def test_newest_skips_drafts_prereleases_and_odd_tags(self):
        rels = [gh_release(n) for n in range(1, 15)] + [gh_release(20, draft=True), gh_release(21, prerelease=True), {"tag_name": "nightly"}]
        self.assertEqual([r["tag_name"] for r in gm.newest(rels, 10)], [f"v1.0.{n}" for n in range(14, 4, -1)])

    def test_version_sort_is_numeric(self):
        self.assertGreater(gm.version_key("v1.0.10"), gm.version_key("v1.0.9"))

    def test_prune_only_older_than_kept(self):
        gitea = [{"id": 1, "tag_name": "v1.0.3"}, {"id": 2, "tag_name": "v1.0.12"}, {"id": 3, "tag_name": "v1.0.20"}, {"id": 4, "tag_name": "nightly"}, {"id": 5, "tag_name": "v1.0.2", "draft": True}]
        out = gm.prune_list(gitea, {f"v1.0.{n}" for n in range(10, 20)})
        self.assertEqual([r["tag_name"] for r in out], ["v1.0.3"])


class SyncTests(unittest.TestCase):
    def run_sync(self, github, gitea, apply=True, prune=False, keep=10):
        lines = []
        errors = gm.sync(github, gitea, keep, apply, prune, lines.append)
        return errors, lines

    def test_dry_run_changes_nothing(self):
        gh = FakeGitHub([gh_release(n) for n in range(1, 13)])
        gt = mirror(range(1, 13), [{"id": 1, "tag_name": "v1.0.1", "assets": []}])
        errors, lines = self.run_sync(gh, gt, apply=False)
        self.assertEqual(errors, [])
        self.assertEqual(gt.created, [])
        self.assertEqual(gt.deleted, [])
        self.assertIn("would prune v1.0.1 (tag kept)", lines)

    def test_backfill_latest_ten_oldest_first_with_assets(self):
        gh = FakeGitHub([gh_release(n) for n in range(1, 13)])
        gt = mirror(range(1, 13), [{"id": 1, "tag_name": "v1.0.5", "assets": [{"name": "cinejoy-android.apk", "size": len(blob("v1.0.5", "cinejoy-android.apk"))}]}])
        errors, _ = self.run_sync(gh, gt)
        self.assertEqual(errors, [])
        self.assertEqual(gt.created, [f"v1.0.{n}" for n in range(3, 13) if n != 5])
        for rel in gt.rels:
            self.assertEqual(sorted(a["name"] for a in rel["assets"]), ["SHA256SUMS.txt", "cinejoy-android.apk", "cinejoy-windows.exe"])
        self.assertEqual(gt.latest_tag(), "v1.0.12")
        self.assertEqual(gt.deleted, [])

    def test_prune_needs_flag_and_keeps_tags(self):
        gh = FakeGitHub([gh_release(n) for n in range(1, 13)])
        gt = mirror(range(1, 13), [{"id": 1, "tag_name": "v1.0.1", "assets": []}, {"id": 2, "tag_name": "v1.0.2", "assets": []}])
        self.run_sync(gh, gt)
        self.assertEqual(gt.deleted, [])
        errors, _ = self.run_sync(gh, gt, prune=True)
        self.assertEqual(errors, [])
        self.assertEqual(gt.deleted, ["v1.0.1", "v1.0.2"])
        self.assertIn("v1.0.1", gt.tags)

    def test_second_run_is_a_no_op(self):
        gh = FakeGitHub([gh_release(n) for n in range(1, 13)])
        gt = mirror(range(1, 13))
        self.run_sync(gh, gt)
        before = list(gt.created)
        errors, lines = self.run_sync(gh, gt)
        self.assertEqual(errors, [])
        self.assertEqual(gt.created, before)
        self.assertEqual(sum(1 for line in lines if line.startswith("ok ")), 10)

    def test_checksum_mismatch_uploads_nothing(self):
        gh = FakeGitHub([gh_release(1, bad=True)])
        gt = mirror([1])
        errors, _ = self.run_sync(gh, gt, keep=1)
        self.assertTrue(any("SHA256SUMS" in e for e in errors))
        self.assertEqual(gt.created, [])

    def test_wrong_tag_commit_is_skipped(self):
        gh = FakeGitHub([gh_release(1)])
        gt = mirror([1])
        gt.tags["v1.0.1"] = sha(99)
        errors, _ = self.run_sync(gh, gt, keep=1)
        self.assertTrue(any("another commit" in e or "mirror tag is on" in e for e in errors))
        self.assertEqual(gt.created, [])

    def test_missing_commit_is_skipped(self):
        gh = FakeGitHub([gh_release(1)])
        gt = FakeGitea({}, [])
        errors, _ = self.run_sync(gh, gt, keep=1)
        self.assertTrue(any("does not have" in e for e in errors))
        self.assertEqual(gt.created, [])

    def test_apply_needs_token(self):
        old = os.environ.pop("GITEA_TOKEN", None)
        try:
            with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
                gm.main(["--apply"])
        finally:
            if old is not None:
                os.environ["GITEA_TOKEN"] = old


class WorkflowTests(unittest.TestCase):
    def test_release_job_uses_backfill_script(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        step = text[text.index("      - name: Sync Gitea Mirror Release"):]
        self.assertIn("python3 .github/scripts/gitea_mirror_releases.py --keep 10 --apply --prune", step)
        self.assertLess(step.index("/git/commits/"), step.index("gitea_mirror_releases.py"))
        self.assertNotIn("-X DELETE", step)


class HttpTests(unittest.TestCase):
    def test_authed_requests_never_follow_redirects(self):
        http = gm.Http("t")
        handlers = [type(h) for h in http.authed.handlers]
        self.assertIn(gm.NoRedirect, handlers)


if __name__ == "__main__":
    unittest.main()
