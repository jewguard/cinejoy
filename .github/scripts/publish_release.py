import argparse
import json
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from signed_list import APPS, KEY_FILE, SIGNATURE, SUMS, ListError, check as check_list, digest_file, read_key

REQUIRED = [*APPS, SUMS, SIGNATURE, "altstore.json"]
SHOT = re.compile(r"^cinejoy-ios-screenshot-\d+\.png$")
TAG = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
SHA = re.compile(r"^[0-9a-f]{40}$")


class Stop(Exception):
    pass


def run_gh(args, check=True):
    done = subprocess.run(["gh", *args], capture_output=True, text=True)
    if check and done.returncode != 0:
        raise Stop(f"gh {args[0]} {args[1]} failed, {done.stderr.strip()[:300]}")
    return done


def files_to_publish(folder):
    names = sorted(os.listdir(folder))
    out = {}
    for name in REQUIRED + [n for n in names if SHOT.match(n)]:
        path = os.path.join(folder, name)
        if not os.path.isfile(path) or os.path.getsize(path) == 0:
            raise Stop(f"{name} is missing or empty")
        out[name] = digest_file(path)
    return out


def check_signed(folder, files, key):
    with open(os.path.join(folder, SUMS), "rb") as handle:
        raw = handle.read()
    with open(os.path.join(folder, SIGNATURE), "rb") as handle:
        signature = handle.read()
    try:
        check_list(files, raw, signature, key)
    except ListError as err:
        raise Stop(f"{err}, nothing was published") from None


def every_release(gh, repo):
    found = []
    for page in range(1, 11):
        batch = json.loads(gh(["api", f"repos/{repo}/releases?per_page=100&page={page}"]).stdout)
        found.extend(batch)
        if len(batch) < 100:
            break
    return found


def releases_for(gh, repo, tag):
    return [r for r in every_release(gh, repo) if r["tag_name"] == tag]


def version_of(tag):
    match = TAG.match(tag or "")
    return tuple(int(part) for part in match.groups()) if match else None


def digests_of(release):
    return {a["name"]: a.get("digest") for a in release["assets"]}


def same_apps(release, files):
    there = digests_of(release)
    return set(there) >= set(REQUIRED) and all(there[name] == f"sha256:{files[name]}" for name in APPS)


def latest_tag(gh, repo):
    done = gh(["api", f"repos/{repo}/releases/latest"], check=False)
    return json.loads(done.stdout).get("tag_name") if done.returncode == 0 else None


def confirm(gh, repo, tag, sha, sleep, tries=5):
    problem = ""
    for turn in range(tries):
        try:
            if not any(not r["draft"] for r in releases_for(gh, repo, tag)):
                problem = f"{tag} is still a draft"
            elif tag_commit(gh, repo, tag) != sha:
                problem = f"tag {tag} is not on {sha[:7]}"
            elif latest_tag(gh, repo) != tag:
                problem = f"{tag} is public but GitHub does not call it the latest"
            else:
                return
        except Stop as err:
            problem = str(err)
        if turn < tries - 1:
            sleep(3 * (turn + 1))
    raise Stop(problem)


def tag_commit(gh, repo, tag):
    refs = json.loads(gh(["api", f"repos/{repo}/git/matching-refs/tags/{tag}"]).stdout)
    for ref in refs:
        if ref["ref"] == f"refs/tags/{tag}":
            target = ref["object"]
            while target["type"] == "tag":
                target = json.loads(gh(["api", f"repos/{repo}/git/tags/{target['sha']}"]).stdout)["object"]
            return target["sha"]
    return None


def publish(gh, repo, tag, sha, folder, title, notes, log=print, key=None, practice=False, sleep=time.sleep):
    if not TAG.match(tag) or not SHA.match(sha):
        raise Stop("a version tag and a full commit are needed")
    files = files_to_publish(folder)
    check_signed(folder, files, key or read_key())
    known = every_release(gh, repo)
    earlier = [r for r in known if r["tag_name"] == tag]
    at = tag_commit(gh, repo, tag)
    out = [r for r in earlier if not r["draft"]]
    if out and at == sha and same_apps(out[0], files):
        log(f"{tag} is already published with these apps, nothing was changed")
        return
    if out:
        raise Stop(f"{tag} is already published and is never replaced. Push a new commit to make a new version")
    newer = [r["tag_name"] for r in known if not r["draft"] and (version_of(r["tag_name"]) or ()) > version_of(tag)]
    if newer:
        raise Stop(f"{max(newer, key=version_of)} is already out, so {tag} is not published. Push a new commit to make a new version")
    if at and at != sha:
        raise Stop(f"tag {tag} already points at {at[:7]}, not {sha[:7]}")
    if practice:
        log(f"practice: {tag} with {len(files)} files would be published, nothing was sent")
        return
    for old in earlier:
        log(f"removing the unfinished draft of {tag}")
        gh(["api", "-X", "DELETE", f"repos/{repo}/releases/{old['id']}"])
    gh(["release", "create", tag, *[os.path.join(folder, name) for name in files], "--repo", repo, "--draft", "--title", title, "--notes-file", notes, "--target", sha])
    drafts = [r for r in releases_for(gh, repo, tag) if r["draft"]]
    if len(drafts) != 1:
        raise Stop(f"expected one draft of {tag}, found {len(drafts)}")
    there = digests_of(drafts[0])
    for name, digest in files.items():
        if there.get(name) != f"sha256:{digest}":
            raise Stop(f"{name} on GitHub does not match the file that was signed, {tag} stays a draft")
    if set(there) != set(files):
        raise Stop(f"unexpected files on the draft of {tag}")
    try:
        gh(["api", "-X", "PATCH", f"repos/{repo}/releases/{drafts[0]['id']}", "-F", "draft=false", "-f", "make_latest=true"])
    except Stop as err:
        log(f"no clear answer to the last step, looking at the release itself, {err}")
    confirm(gh, repo, tag, sha, sleep)
    log(f"published {tag} with {len(files)} files")


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--sha", required=True)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--title", required=True)
    parser.add_argument("--notes", required=True)
    parser.add_argument("--key", default=KEY_FILE)
    parser.add_argument("--practice", action="store_true")
    args = parser.parse_args(argv)
    try:
        publish(run_gh, args.repo, args.tag, args.sha, args.dir, args.title, args.notes, key=read_key(args.key), practice=args.practice)
    except Stop as err:
        print(f"::error::{err}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
