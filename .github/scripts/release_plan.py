import argparse
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from release_notes import WRITTEN, previous_tag, written_notes

NOT_IN_THE_APPS = (".github/", "docs/", "app/src/test/", "app/src/testFirestick/", "ios/Tests/", "macos/Tests/", "windows/tests/")
NOT_IN_THE_APPS_FILES = ("LICENSE", "altstore.json", ".gitignore")


def in_the_apps(names):
    return [
        name for name in names
        if not name.startswith(NOT_IN_THE_APPS) and name not in NOT_IN_THE_APPS_FILES and not ("/" not in name and name.endswith(".md"))
    ]


def changed_since(tag):
    out = subprocess.check_output(["git", "diff", "--name-only", "-z", tag, "HEAD"])
    return [name for name in out.decode("utf-8", "surrogateescape").split("\0") if name]


def plan(tag, notes, names):
    if not tag:
        return "true", "no earlier release was found"
    if notes:
        return "true", f"new notes since {tag}"
    apps = in_the_apps(names)
    if apps:
        return "stop", f"the apps changed since {tag}, first {apps[0]}, but {WRITTEN} still has the notes of an earlier release. Write what changed there, then move main again"
    return "false", f"nothing in the apps changed since {tag}"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Decide whether this commit is a release")
    parser.add_argument("--practice", action="store_true")
    args = parser.parse_args(argv)
    tag = previous_tag()
    go, why = plan(tag, written_notes(tag), changed_since(tag) if tag else [])
    if args.practice:
        words = {"true": "Main would publish this", "false": "Main would publish nothing", "stop": "Main would refuse to publish this"}[go]
        print(f"::{'warning' if go == 'stop' else 'notice'}::{words}, {why}")
        return 0
    if go == "stop":
        print(f"::error::Nothing was published, {why}")
        return 1
    print(f"::notice::{'This is a release' if go == 'true' else 'No release'}, {why}")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as handle:
            handle.write(f"go={go}\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
