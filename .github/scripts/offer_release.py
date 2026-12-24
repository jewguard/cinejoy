import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from publish_release import TAG, Stop, every_release, latest_tag, run_gh, version_of
from signed_list import APPS, FIRST_SIGNED, KEY_FILE, SIGNATURE, SUMS, ListError, check as check_list, read_key


def text_of(gh, repo, release, name):
    asset = next((a for a in release["assets"] if a["name"] == name), None)
    if asset is None:
        raise Stop(f"{release['tag_name']} has no {name}, so it can not be checked")
    return gh(["api", "-H", "Accept: application/octet-stream", f"repos/{repo}/releases/assets/{asset['id']}"]).stdout.encode("utf-8")


def check_release(gh, repo, release, key):
    tag = release["tag_name"]
    if version_of(tag) < FIRST_SIGNED:
        raise Stop(f"{tag} was made before releases were signed, so the apps would refuse it")
    if "altstore.json" not in {a["name"] for a in release["assets"]}:
        raise Stop(f"{tag} has no altstore.json, so iPhones would lose the source")
    digests = {a["name"]: (a.get("digest") or "").removeprefix("sha256:") for a in release["assets"]}
    try:
        check_list(digests, text_of(gh, repo, release, SUMS), text_of(gh, repo, release, SIGNATURE), key)
    except ListError as err:
        raise Stop(f"{tag} is not safe to offer, {err}") from None


def offer(gh, repo, tag, apply, key=None, log=print, sleep=time.sleep):
    if not TAG.match(tag or ""):
        raise Stop("give a version like v1.0.87")
    public = [r for r in every_release(gh, repo) if not r["draft"] and version_of(r["tag_name"])]
    chosen = next((r for r in public if r["tag_name"] == tag), None)
    if chosen is None:
        raise Stop(f"{tag} is not a published release")
    check_release(gh, repo, chosen, key or read_key())
    log(f"{tag} has all {len(APPS)} apps and a good signature")
    newer = sorted((r for r in public if version_of(r["tag_name"]) > version_of(tag) and not r["prerelease"]), key=lambda r: version_of(r["tag_name"]))
    before = latest_tag(gh, repo)
    if before == tag and not newer and not chosen["prerelease"]:
        log(f"{tag} is already what the apps are offered, nothing to change")
        return
    names = ", ".join(r["tag_name"] for r in newer)
    log(f"the apps are offered {before} now, after this it is {tag}{', and ' + names + ' is taken back' if newer else ''}")
    log("whoever already has a newer version keeps it, only a new and higher version reaches them")
    if not apply:
        log("nothing was changed, add --apply to do it")
        return
    gh(["api", "-X", "PATCH", f"repos/{repo}/releases/{chosen['id']}", "-F", "prerelease=false", "-f", "make_latest=true"])
    for release in newer:
        gh(["api", "-X", "PATCH", f"repos/{repo}/releases/{release['id']}", "-F", "prerelease=true", "-f", "make_latest=false"])
    for turn in range(5):
        after = {r["tag_name"]: r for r in every_release(gh, repo)}
        wrong = [r["tag_name"] for r in newer if not after[r["tag_name"]]["prerelease"]]
        if latest_tag(gh, repo) == tag and not wrong:
            log(f"done, the apps are offered {tag}")
            return
        sleep(3 * (turn + 1))
    raise Stop(f"GitHub still offers {latest_tag(gh, repo)}, look at the releases page")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Choose which published release the apps are offered")
    parser.add_argument("--repo", default="jewguard/cinejoy")
    parser.add_argument("--tag", required=True)
    parser.add_argument("--key", default=KEY_FILE)
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args(argv)
    try:
        offer(run_gh, args.repo, args.tag, args.apply, read_key(args.key))
    except Stop as err:
        print(f"::error::{err}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
