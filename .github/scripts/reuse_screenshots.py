import argparse
import hashlib
import io
import json
import os
import re
import subprocess
import sys
import zipfile

SHOT = re.compile(r"^cinejoy-ios-screenshot-\d+\.png$")
INPUTS = ["ios", ".github/scripts/ios_screenshots.sh", ".github/scripts/altstore_source.py"]
SMALL_PRINT = re.compile(r"^ios/Tests/")
MAX_BYTES = 20 * 1024 * 1024


def fingerprint(listing):
    lines = [line for line in listing.splitlines() if line and not SMALL_PRINT.match(line.split("\t", 1)[-1])]
    if not lines:
        raise ValueError("no iOS files listed")
    return hashlib.sha256("\n".join(sorted(lines)).encode()).hexdigest()[:24]


def pick(artifacts, name):
    good = []
    for item in artifacts:
        run = item.get("workflow_run") or {}
        same_repo = run.get("repository_id") and run.get("repository_id") == run.get("head_repository_id")
        if item.get("name") == name and not item.get("expired") and same_repo and 0 < item.get("size_in_bytes", 0) <= MAX_BYTES:
            good.append(item)
    return max(good, key=lambda item: item["id"]) if good else None


def unpack(data, out):
    count = 0
    with zipfile.ZipFile(io.BytesIO(data)) as pack:
        for info in pack.infolist():
            if SHOT.match(info.filename) and 0 < info.file_size <= MAX_BYTES:
                with open(os.path.join(out, info.filename), "wb") as handle:
                    handle.write(pack.read(info))
                count += 1
    return count


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--out", required=True)
    args = parser.parse_args(argv)
    listing = subprocess.run(["git", "ls-tree", "-r", "HEAD", "--", *INPUTS], capture_output=True, text=True, check=True).stdout
    name = f"cinejoy-ios-pictures-{fingerprint(listing)}"
    found = False
    os.makedirs(args.out, exist_ok=True)
    try:
        listed = subprocess.run(["gh", "api", f"repos/{args.repo}/actions/artifacts?per_page=100&name={name}"], capture_output=True, text=True, check=True).stdout
        item = pick(json.loads(listed)["artifacts"], name)
        if item:
            data = subprocess.run(["gh", "api", f"repos/{args.repo}/actions/artifacts/{item['id']}/zip"], capture_output=True, check=True).stdout
            found = unpack(data, args.out) > 0
    except (subprocess.CalledProcessError, ValueError, KeyError, zipfile.BadZipFile) as err:
        print(f"no earlier pictures, {type(err).__name__}", file=sys.stderr)
    print(f"name={name}")
    print(f"found={'true' if found else 'false'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
