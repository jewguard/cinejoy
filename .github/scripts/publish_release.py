import argparse
import hashlib
import json
import os
import re
import subprocess
import sys

REQUIRED = [
    "cinejoy-firestick.apk",
    "cinejoy-android.apk",
    "cinejoy-ios.ipa",
    "cinejoy-macos-arm64.zip",
    "cinejoy-macos-arm64.dmg",
    "cinejoy-windows.exe",
    "SHA256SUMS.txt",
    "SHA256SUMS.txt.sig",
    "altstore.json",
]
SHOT = re.compile(r"^cinejoy-ios-screenshot-\d+\.png$")
TAG = re.compile(r"^v\d+\.\d+\.\d+$")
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
        with open(path, "rb") as handle:
            out[name] = hashlib.sha256(handle.read()).hexdigest()
    return out


def releases_for(gh, repo, tag):
    found = []
    for page in range(1, 11):
        batch = json.loads(gh(["api", f"repos/{repo}/releases?per_page=100&page={page}"]).stdout)
        found.extend(r for r in batch if r["tag_name"] == tag)
        if len(batch) < 100:
            return found
    return found


def tag_commit(gh, repo, tag):
    refs = json.loads(gh(["api", f"repos/{repo}/git/matching-refs/tags/{tag}"]).stdout)
    for ref in refs:
        if ref["ref"] == f"refs/tags/{tag}":
            target = ref["object"]
            while target["type"] == "tag":
                target = json.loads(gh(["api", f"repos/{repo}/git/tags/{target['sha']}"]).stdout)["object"]
            return target["sha"]
    return None


def publish(gh, repo, tag, sha, folder, title, notes, log=print):
    if not TAG.match(tag) or not SHA.match(sha):
        raise Stop("a version tag and a full commit are needed")
    files = files_to_publish(folder)
    earlier = releases_for(gh, repo, tag)
    if any(not r["draft"] for r in earlier):
        raise Stop(f"{tag} is already published and is never replaced. Push a new commit to make a new version")
    at = tag_commit(gh, repo, tag)
    if at and at != sha:
        raise Stop(f"tag {tag} already points at {at[:7]}, not {sha[:7]}")
    for old in earlier:
        log(f"removing the unfinished draft of {tag}")
        gh(["api", "-X", "DELETE", f"repos/{repo}/releases/{old['id']}"])
    gh(["release", "create", tag, *[os.path.join(folder, name) for name in files], "--repo", repo, "--draft", "--title", title, "--notes-file", notes, "--target", sha])
    drafts = [r for r in releases_for(gh, repo, tag) if r["draft"]]
    if len(drafts) != 1:
        raise Stop(f"expected one draft of {tag}, found {len(drafts)}")
    there = {a["name"]: a.get("digest") for a in drafts[0]["assets"]}
    for name, digest in files.items():
        if there.get(name) != f"sha256:{digest}":
            raise Stop(f"{name} on GitHub does not match the file that was signed, {tag} stays a draft")
    if set(there) != set(files):
        raise Stop(f"unexpected files on the draft of {tag}")
    gh(["api", "-X", "PATCH", f"repos/{repo}/releases/{drafts[0]['id']}", "-F", "draft=false", "-f", "make_latest=true"])
    log(f"published {tag} with {len(files)} files")


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--sha", required=True)
    parser.add_argument("--dir", required=True)
    parser.add_argument("--title", required=True)
    parser.add_argument("--notes", required=True)
    args = parser.parse_args(argv)
    try:
        publish(run_gh, args.repo, args.tag, args.sha, args.dir, args.title, args.notes)
    except Stop as err:
        print(f"::error::{err}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
