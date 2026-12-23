import argparse
import hashlib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

VERSION = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
SHA = re.compile(r"^[0-9a-f]{40}$")
DIGEST = re.compile(r"^sha256:([0-9a-f]{64})$")
SUMS_LINE = re.compile(r"^([0-9a-fA-F]{64})\s+\*?(\S+)$")
USER_AGENT = "cinejoy-mirror-releases"
EMPTY_SYNCS = 2
HINT = "The sync time moves even when a sync fails, so read the notices in Gitea site administration"


def version_key(tag):
    match = VERSION.match(tag or "")
    if not match:
        return None
    return tuple(int(part) for part in match.groups())


class HttpError(Exception):
    def __init__(self, status, body):
        super().__init__(f"HTTP {status}: {body[:300]}")
        self.status = status
        self.body = body


class WaitError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Http:
    def __init__(self, token=None, scheme="token"):
        self.token = token
        self.scheme = scheme
        self.authed = urllib.request.build_opener(NoRedirect())
        self.plain = urllib.request.build_opener()

    def call(self, method, url, data=None, headers=None, auth=True):
        merged = {"User-Agent": USER_AGENT}
        merged.update(headers or {})
        use_auth = auth and self.token
        if use_auth:
            merged["Authorization"] = f"{self.scheme} {self.token}"
        req = urllib.request.Request(url, data=data, method=method, headers=merged)
        opener = self.authed if use_auth else self.plain
        try:
            with opener.open(req, timeout=300) as resp:
                return resp.status, resp.read()
        except urllib.error.HTTPError as err:
            return err.code, err.read() or b""

    def json(self, method, url, payload=None, ok=(200, 201)):
        data = None
        headers = {"Accept": "application/json"}
        if payload is not None:
            data = json.dumps(payload).encode("utf-8")
            headers["Content-Type"] = "application/json"
        status, body = self.call(method, url, data, headers)
        if status not in ok:
            raise HttpError(status, body.decode("utf-8", "replace"))
        return json.loads(body.decode("utf-8")) if body else None


class GitHub:
    def __init__(self, repo, token=None, api="https://api.github.com"):
        self.repo = repo
        self.api = api.rstrip("/")
        self.http = Http(token, "Bearer")

    def releases(self):
        out = []
        for page in range(1, 11):
            batch = self.http.json("GET", f"{self.api}/repos/{self.repo}/releases?per_page=100&page={page}")
            out.extend(batch)
            if len(batch) < 100:
                break
        return out

    def tag_commit(self, tag):
        ref = self.http.json("GET", f"{self.api}/repos/{self.repo}/git/ref/tags/{urllib.parse.quote(tag)}")
        obj = ref["object"]
        while obj["type"] == "tag":
            obj = self.http.json("GET", f"{self.api}/repos/{self.repo}/git/tags/{obj['sha']}")["object"]
        return obj["sha"]

    def download(self, url):
        status, body = self.http.call("GET", url, headers={"Accept": "application/octet-stream"}, auth=False)
        if status != 200:
            raise HttpError(status, body.decode("utf-8", "replace"))
        return body


class Gitea:
    def __init__(self, base, repo, token=None):
        self.base = f"{base.rstrip('/')}/api/v1/repos/{repo}"
        self.http = Http(token, "token")

    def releases(self):
        out = []
        for page in range(1, 41):
            batch = self.http.json("GET", f"{self.base}/releases?limit=50&page={page}")
            out.extend(batch)
            if len(batch) < 50:
                break
        return out

    def tag_commit(self, tag):
        try:
            data = self.http.json("GET", f"{self.base}/tags/{urllib.parse.quote(tag)}")
        except HttpError as err:
            if err.status == 404:
                return None
            raise
        return (data.get("commit") or {}).get("sha")

    def has_commit(self, sha):
        status, _ = self.http.call("GET", f"{self.base}/git/commits/{sha}")
        return status == 200

    def request_sync(self):
        status, _ = self.http.call("POST", f"{self.base}/mirror-sync")
        return status

    def state(self):
        repo = self.http.json("GET", self.base)
        branch = self.http.json("GET", f"{self.base}/branches/main")
        head = ((branch.get("commit") or {}).get("id") or "unknown")[:7]
        kind = "a pull mirror" if repo.get("mirror") else "not a pull mirror"
        return f"mirror main is {head}, {kind}, last tried {repo.get('mirror_updated') or 'unknown'}"

    def last_tried(self):
        return self.http.json("GET", self.base).get("mirror_updated")

    def create_release(self, payload):
        return self.http.json("POST", f"{self.base}/releases", payload)

    def release(self, release_id):
        return self.http.json("GET", f"{self.base}/releases/{release_id}")

    def publish_release(self, release_id):
        return self.http.json("PATCH", f"{self.base}/releases/{release_id}", {"draft": False})

    def upload_asset(self, release_id, name, data):
        boundary = uuid.uuid4().hex
        head = (
            f"--{boundary}\r\n"
            f'Content-Disposition: form-data; name="attachment"; filename="{name}"\r\n'
            "Content-Type: application/octet-stream\r\n\r\n"
        ).encode("utf-8")
        body = head + data + f"\r\n--{boundary}--\r\n".encode("utf-8")
        url = f"{self.base}/releases/{release_id}/assets?name={urllib.parse.quote(name)}"
        status, raw = self.http.call("POST", url, body, {"Content-Type": f"multipart/form-data; boundary={boundary}", "Accept": "application/json"})
        if status != 201:
            raise HttpError(status, raw.decode("utf-8", "replace"))
        return json.loads(raw.decode("utf-8"))

    def delete_release(self, release_id):
        self.http.json("DELETE", f"{self.base}/releases/{release_id}", ok=(204,))

    def latest_tag(self):
        try:
            return self.http.json("GET", f"{self.base}/releases/latest").get("tag_name")
        except (HttpError, OSError):
            return None


def describe(gitea):
    try:
        return gitea.state()
    except (HttpError, OSError, ValueError, AttributeError) as err:
        return f"mirror state unknown, {err}"


def again(work, sleep=time.sleep, tries=3):
    for turn in range(tries):
        try:
            return work()
        except (HttpError, OSError) as err:
            temporary = not isinstance(err, HttpError) or err.status == 429 or err.status >= 500
            if not temporary or turn == tries - 1:
                raise
            sleep(5 * (turn + 1))


def wait_for_commit(gitea, want, log, limit=600, ask_every=60, look_every=10, clock=time.monotonic, sleep=time.sleep):
    start = clock()
    asked = None
    trouble = "none"
    tried = set()
    while True:
        try:
            if gitea.has_commit(want):
                log(f"mirror has {want[:7]} after {int(clock() - start)} s")
                return
            if asked is None or clock() - asked >= ask_every:
                asked = clock()
                status = gitea.request_sync()
                log(f"asked the mirror to sync, HTTP {status}")
                if status in (400, 401, 403, 404):
                    raise WaitError(f"the mirror refused to sync, HTTP {status}, {describe(gitea)}")
            tried.add(gitea.last_tried())
            if len(tried - {None}) > EMPTY_SYNCS and not gitea.has_commit(want):
                raise WaitError(f"the mirror finished {EMPTY_SYNCS} syncs and still does not have {want[:7]}, so its own fetch from GitHub fails, {describe(gitea)}. {HINT}")
        except HttpError as err:
            trouble = str(err)
            log(f"mirror answered badly, {err}")
        except OSError as err:
            trouble = str(err)
            log(f"mirror not reachable, {err}")
        if clock() - start >= limit:
            raise WaitError(f"mirror does not have {want[:7]} after {int(clock() - start)} s, {describe(gitea)}, last network error {trouble}. {HINT}")
        sleep(look_every)


def stable(releases):
    return [r for r in releases if not r.get("draft") and not r.get("prerelease") and version_key(r.get("tag_name"))]


def newest(releases, keep):
    return sorted(stable(releases), key=lambda r: version_key(r["tag_name"]), reverse=True)[:keep]


def prune_list(gitea_releases, kept_tags):
    keys = [version_key(t) for t in kept_tags]
    if not keys:
        return []
    floor = min(keys)
    out = []
    for rel in gitea_releases:
        key = version_key(rel.get("tag_name"))
        if key is None or rel.get("draft") or rel.get("tag_name") in kept_tags:
            continue
        if key < floor:
            out.append(rel)
    return sorted(out, key=lambda r: version_key(r["tag_name"]))


def parse_sums(text):
    sums = {}
    for line in text.splitlines():
        match = SUMS_LINE.match(line.strip())
        if match:
            sums[match.group(2)] = match.group(1).lower()
    return sums


def fetch_verified(github, release):
    files = {}
    for asset in release.get("assets", []):
        data = github.download(asset["browser_download_url"])
        if len(data) != asset.get("size", len(data)):
            raise ValueError(f"{asset['name']} size {len(data)} does not match {asset['size']}")
        digest = hashlib.sha256(data).hexdigest()
        match = DIGEST.match(asset.get("digest") or "")
        if match and match.group(1) != digest:
            raise ValueError(f"{asset['name']} sha256 does not match GitHub")
        files[asset["name"]] = (data, digest)
    if "SHA256SUMS.txt" in files:
        sums = parse_sums(files["SHA256SUMS.txt"][0].decode("utf-8", "replace"))
        for name, expected in sums.items():
            if name in files and files[name][1] != expected:
                raise ValueError(f"{name} does not match SHA256SUMS.txt")
    return files


def add_asset(gitea, release_id, name, data, sleep):
    def attempt():
        present = {a["name"]: a for a in gitea.release(release_id).get("assets") or []}
        if name in present:
            return present[name]
        return gitea.upload_asset(release_id, name, data)

    uploaded = again(attempt, sleep)
    if uploaded.get("size") not in (None, len(data)):
        raise ValueError(f"{name} uploaded size differs")


def check_complete(gitea, release_id, assets):
    present = {a["name"]: a.get("size") for a in gitea.release(release_id).get("assets") or []}
    for asset in assets:
        if present.get(asset["name"]) != asset.get("size"):
            raise ValueError(f"{asset['name']} is not complete on the mirror, the release stays a draft")


def sync(github, gitea, keep, apply, prune, log, sleep=time.sleep):
    errors = []
    kept = newest(github.releases(), keep)
    kept_tags = [r["tag_name"] for r in kept]
    log(f"GitHub latest {len(kept)}: {', '.join(kept_tags)}")
    existing = {r["tag_name"]: r for r in gitea.releases()}
    for release in sorted(kept, key=lambda r: version_key(r["tag_name"])):
        tag = release["tag_name"]
        want = release.get("target_commitish") or ""
        if not SHA.match(want):
            want = github.tag_commit(tag)
        have = gitea.tag_commit(tag)
        if have and have != want:
            errors.append(f"{tag}: mirror tag is on {have[:7]}, GitHub is {want[:7]}")
            log(f"skip {tag}: mirror tag is on another commit")
            continue
        if not have and not gitea.has_commit(want):
            errors.append(f"{tag}: mirror does not have {want[:7]}")
            log(f"skip {tag}: mirror does not have the commit")
            continue
        current = existing.get(tag)
        present = {a["name"]: a for a in (current or {}).get("assets", [])}
        missing = [a for a in release.get("assets", []) if a["name"] not in present]
        for asset in release.get("assets", []):
            other = present.get(asset["name"])
            if other and other.get("size") != asset.get("size"):
                errors.append(f"{tag}: mirror {asset['name']} size differs")
        if current and not missing and not current.get("draft"):
            log(f"ok {tag}")
            continue
        log(f"{'create' if not current else 'fill'} {tag}: {len(missing)} assets")
        if not apply:
            continue
        try:
            files = again(lambda: fetch_verified(github, release), sleep)
            if not current:
                current = gitea.create_release({
                    "tag_name": tag,
                    "target_commitish": want,
                    "name": release.get("name") or f"CineJoy {tag}",
                    "body": release.get("body") or "",
                    "draft": True,
                    "prerelease": False,
                })
            for asset in missing:
                add_asset(gitea, current["id"], asset["name"], files[asset["name"]][0], sleep)
            if current.get("draft"):
                check_complete(gitea, current["id"], release.get("assets", []))
                again(lambda: gitea.publish_release(current["id"]), sleep)
            log(f"done {tag}")
        except (HttpError, OSError, ValueError, KeyError) as err:
            errors.append(f"{tag}: {err}")
            log(f"fail {tag}: {err}")
    stale = prune_list(list(existing.values()), set(kept_tags))
    for rel in stale:
        if apply and prune:
            try:
                gitea.delete_release(rel["id"])
                log(f"pruned {rel['tag_name']} (tag kept)")
            except (HttpError, OSError) as err:
                errors.append(f"{rel['tag_name']}: {err}")
        else:
            log(f"would prune {rel['tag_name']} (tag kept)")
    if apply and kept_tags:
        latest = gitea.latest_tag()
        if latest != kept_tags[0]:
            errors.append(f"mirror latest is {latest}, expected {kept_tags[0]}")
    for line in errors:
        log(f"error {line}")
    return errors


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--github-repo", default="jewguard/cinejoy")
    parser.add_argument("--gitea-url", default="https://git.jewguard.dev")
    parser.add_argument("--gitea-repo", default="admin/cinejoy")
    parser.add_argument("--keep", type=int, default=10)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--prune", action="store_true")
    parser.add_argument("--wait-for")
    args = parser.parse_args(argv)
    if args.keep < 1:
        parser.error("--keep must be at least 1")
    if args.wait_for and not SHA.match(args.wait_for):
        parser.error("--wait-for needs a full commit")
    token = os.environ.get("GITEA_TOKEN") or None
    if args.apply and not token:
        parser.error("GITEA_TOKEN is required with --apply")
    github = GitHub(args.github_repo, os.environ.get("GH_TOKEN") or None)
    gitea = Gitea(args.gitea_url, args.gitea_repo, token)
    if args.wait_for:
        try:
            wait_for_commit(gitea, args.wait_for, lambda line: print(line, flush=True))
        except WaitError as err:
            print(f"::error::{err}")
            return 1
    try:
        errors = sync(github, gitea, args.keep, args.apply, args.prune, print)
    except (HttpError, OSError, ValueError) as err:
        print(f"::error::copying to the mirror stopped, {err}")
        return 1
    if not args.apply:
        print("dry run, nothing changed")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
