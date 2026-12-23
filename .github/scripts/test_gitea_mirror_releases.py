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
        self.published = []
        self.breaks = {}

    def releases(self):
        return [dict(r) for r in self.rels]

    def release(self, release_id):
        return next(r for r in self.rels if r["id"] == release_id)

    def publish_release(self, release_id):
        rel = self.release(release_id)
        rel["draft"] = False
        self.published.append((rel["tag_name"], len(rel["assets"])))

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
        trouble = self.breaks.get(name)
        if trouble:
            err, kept, times = trouble
            self.breaks[name] = (err, kept, times - 1) if times > 1 else None
            if kept:
                rel["assets"].append({"name": name, "size": len(data)})
            raise err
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
        errors = gm.sync(github, gitea, keep, apply, prune, lines.append, sleep=lambda _: None)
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

    def test_a_new_release_shows_only_once_every_file_is_there(self):
        gh = FakeGitHub([gh_release(1)])
        gt = mirror([1])
        seen = []
        plain = gt.upload_asset
        gt.upload_asset = lambda rid, name, data: seen.append(gt.release(rid)["draft"]) or plain(rid, name, data)
        errors, _ = self.run_sync(gh, gt, keep=1)
        self.assertEqual(errors, [])
        self.assertEqual(seen, [True, True, True])
        self.assertEqual(gt.published, [("v1.0.1", 3)])

    def test_a_dropped_connection_is_retried_without_doubling_a_file(self):
        for kept in (False, True):
            gh = FakeGitHub([gh_release(1)])
            gt = mirror([1])
            gt.breaks["cinejoy-windows.exe"] = (OSError("reset"), kept, 1)
            errors, _ = self.run_sync(gh, gt, keep=1)
            self.assertEqual(errors, [])
            self.assertEqual(sorted(a["name"] for a in gt.rels[0]["assets"]), ["SHA256SUMS.txt", "cinejoy-android.apk", "cinejoy-windows.exe"])

    def test_a_copy_that_keeps_failing_stays_hidden_and_the_next_run_finishes_it(self):
        gh = FakeGitHub([gh_release(1), gh_release(2)])
        gt = mirror([1, 2])
        gt.breaks["cinejoy-windows.exe"] = (OSError("down"), False, 3)
        errors, _ = self.run_sync(gh, gt, keep=2)
        self.assertTrue(any("v1.0.1: down" in e for e in errors))
        self.assertTrue(gt.rels[0]["draft"])
        self.assertEqual([t for t, _ in gt.published], ["v1.0.2"])
        errors, _ = self.run_sync(gh, gt, keep=2)
        self.assertEqual(errors, [])
        self.assertEqual(gt.published[-1], ("v1.0.1", 3))
        self.assertEqual(gt.created, ["v1.0.1", "v1.0.2"])

    def test_a_refusal_is_not_retried(self):
        gh = FakeGitHub([gh_release(1)])
        gt = mirror([1])
        gt.breaks["cinejoy-android.apk"] = (gm.HttpError(403, "no"), False, 1)
        errors, _ = self.run_sync(gh, gt, keep=1)
        self.assertTrue(any("HTTP 403" in e for e in errors))
        self.assertTrue(gt.rels[0]["draft"])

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


class SlowMirror:
    def __init__(self, ready_at=None, statuses=(200,), breaks=(), sync_takes=None):
        self.sync_takes = sync_takes
        self.now = 0
        self.ready_at = ready_at
        self.statuses = list(statuses)
        self.breaks = set(breaks)
        self.asked = []

    def clock(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds

    def has_commit(self, _):
        if self.now in self.breaks:
            raise OSError("timed out")
        return self.ready_at is not None and self.now >= self.ready_at

    def request_sync(self):
        self.asked.append(self.now)
        return self.statuses.pop(0) if len(self.statuses) > 1 else self.statuses[0]

    def last_tried(self):
        if self.sync_takes is None:
            return "earlier"
        return f"sync {sum(1 for at in self.asked if at + self.sync_takes <= self.now)}"

    def state(self):
        return "mirror main is abc1234"


class WaitTests(unittest.TestCase):
    def wait(self, mirror):
        lines = []
        gm.wait_for_commit(mirror, sha(5), lines.append, clock=mirror.clock, sleep=mirror.sleep)
        return lines

    def test_ready_mirror_is_not_asked(self):
        mirror_now = SlowMirror(ready_at=0)
        self.wait(mirror_now)
        self.assertEqual(mirror_now.asked, [])

    def test_asks_again_every_minute(self):
        late = SlowMirror(ready_at=150)
        self.wait(late)
        self.assertEqual(late.asked, [0, 60, 120])

    def test_network_trouble_and_server_errors_are_retried(self):
        shaky = SlowMirror(ready_at=80, statuses=(500, 200), breaks=(0, 10))
        self.wait(shaky)
        self.assertEqual(shaky.asked, [20])

    def test_refused_sync_stops_at_once_and_says_why(self):
        for status in (400, 401, 403, 404):
            no = SlowMirror(statuses=(status,))
            with self.assertRaises(gm.WaitError) as caught:
                self.wait(no)
            self.assertIn(f"HTTP {status}", str(caught.exception))
            self.assertIn("abc1234", str(caught.exception))
            self.assertEqual(no.now, 0)

    def test_gives_up_after_ten_minutes_with_the_mirror_state(self):
        never = SlowMirror()
        with self.assertRaises(gm.WaitError) as caught:
            self.wait(never)
        self.assertEqual(never.now, 600)
        self.assertIn(gm.HINT, str(caught.exception))
        self.assertIn("mirror main is abc1234", str(caught.exception))

    def test_two_finished_syncs_without_the_commit_stop_the_wait_early(self):
        broken = SlowMirror(sync_takes=5)
        with self.assertRaises(gm.WaitError) as caught:
            self.wait(broken)
        self.assertEqual(broken.now, 70)
        self.assertIn("its own fetch from GitHub fails", str(caught.exception))
        self.assertIn(gm.HINT, str(caught.exception))
        late = SlowMirror(ready_at=60, sync_takes=5)
        self.wait(late)
        self.assertEqual(late.now, 60)

    def test_state_problem_does_not_hide_the_error(self):
        never = SlowMirror()

        def broken():
            raise gm.HttpError(500, "down")

        never.state = broken
        with self.assertRaises(gm.WaitError) as caught:
            self.wait(never)
        self.assertIn("state unknown", str(caught.exception))


class MainTests(unittest.TestCase):
    def run_main(self, wait):
        calls = []
        old = (gm.wait_for_commit, gm.sync, os.environ.get("GITEA_TOKEN"))

        def fake_wait(gitea, want, log):
            calls.append(("wait", want))
            if wait:
                raise wait

        gm.wait_for_commit = fake_wait
        gm.sync = lambda *args: calls.append(("sync",)) or []
        os.environ["GITEA_TOKEN"] = "fake"
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                code = gm.main(["--wait-for", sha(5), "--apply", "--prune"])
        finally:
            gm.wait_for_commit, gm.sync = old[:2]
            if old[2] is None:
                del os.environ["GITEA_TOKEN"]
            else:
                os.environ["GITEA_TOKEN"] = old[2]
        return code, calls, out.getvalue()

    def test_waits_before_it_copies(self):
        code, calls, _ = self.run_main(None)
        self.assertEqual((code, calls), (0, [("wait", sha(5)), ("sync",)]))

    def test_a_mirror_that_is_down_ends_with_one_clear_line(self):
        def down(*args):
            raise OSError("no route")

        old = gm.sync
        gm.sync = down
        before = os.environ.get("GITEA_TOKEN")
        os.environ["GITEA_TOKEN"] = "fake"
        try:
            with contextlib.redirect_stdout(io.StringIO()) as out:
                self.assertEqual(gm.main(["--apply"]), 1)
        finally:
            gm.sync = old
            if before is None:
                del os.environ["GITEA_TOKEN"]
            else:
                os.environ["GITEA_TOKEN"] = before
        self.assertIn("::error::copying to the mirror stopped, no route", out.getvalue())

    def test_copies_nothing_when_the_wait_fails(self):
        code, calls, text = self.run_main(gm.WaitError("late"))
        self.assertEqual((code, calls), (1, [("wait", sha(5))]))
        self.assertIn("::error::late", text)


class WorkflowTests(unittest.TestCase):
    def test_release_job_uses_backfill_script(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        publish = text[text.index("\n  publish-release:"):text.index("\n  mirror-release:")]
        job = text[text.index("\n  mirror-release:"):]
        self.assertIn('gitea_mirror_releases.py --wait-for "${GITHUB_SHA}" --keep 10 --apply --prune', job)
        self.assertIn("needs: publish-release", job)
        self.assertNotIn("gh release", job)
        self.assertNotIn("GITEA", publish)
        self.assertNotIn("contents: write", job)

    def test_release_branches_build_but_never_publish(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn('      - "release/**"\n', text[:text.index("pull_request:")])
        publish = text[text.index("\n  publish-release:"):text.index("\n  mirror-release:")]
        self.assertIn("github.ref == 'refs/heads/main'", publish)


class HttpTests(unittest.TestCase):
    def test_authed_requests_never_follow_redirects(self):
        http = gm.Http("t")
        handlers = [type(h) for h in http.authed.handlers]
        self.assertIn(gm.NoRedirect, handlers)


if __name__ == "__main__":
    unittest.main()
