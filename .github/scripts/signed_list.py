import base64
import binascii
import hashlib
import os
import re
import subprocess
import tempfile

APPS = (
    "cinejoy-firestick.apk",
    "cinejoy-android.apk",
    "cinejoy-ios.ipa",
    "cinejoy-macos-arm64.zip",
    "cinejoy-macos-arm64.dmg",
    "cinejoy-windows.exe",
)
SUMS = "SHA256SUMS.txt"
SIGNATURE = "SHA256SUMS.txt.sig"
KEY_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "stable-sums-public-key.txt")
FIRST_SIGNED = (1, 0, 60)
LINE = re.compile(r"^([0-9a-f]{64})  ([A-Za-z0-9][A-Za-z0-9._-]{0,99})$")


class ListError(ValueError):
    pass


def read_key(path=KEY_FILE):
    with open(path, encoding="ascii") as handle:
        return "".join(handle.read().split())


def parse(raw):
    try:
        lines = raw.decode("ascii").splitlines()
    except UnicodeDecodeError:
        raise ListError(f"{SUMS} is not plain text") from None
    out = {}
    for line in lines:
        match = LINE.match(line)
        if not match:
            raise ListError(f"{SUMS} has a bad line")
        if match.group(2) in out:
            raise ListError(f"{SUMS} names {match.group(2)} twice")
        out[match.group(2)] = match.group(1)
    if sorted(out) != sorted(APPS):
        raise ListError(f"{SUMS} must name exactly the six apps")
    return out


def check_signature(raw, signature, key):
    try:
        der = base64.b64decode(b"".join(signature.split()), validate=True)
        public = base64.b64decode(key, validate=True)
    except (binascii.Error, ValueError):
        raise ListError(f"{SIGNATURE} is not a signature") from None
    with tempfile.TemporaryDirectory() as work:
        for name, data in (("sums", raw), ("sig", der), ("key", public)):
            with open(os.path.join(work, name), "wb") as handle:
                handle.write(data)
        done = subprocess.run(
            ["openssl", "dgst", "-sha256", "-keyform", "DER", "-verify", "key", "-signature", "sig", "sums"],
            cwd=work, capture_output=True, text=True,
        )
    if done.returncode != 0 or "Verified OK" not in done.stdout:
        raise ListError(f"{SIGNATURE} does not fit {SUMS} and the key pinned in the apps")


def check(digests, raw, signature, key):
    wanted = parse(raw)
    check_signature(raw, signature, key)
    for name, digest in wanted.items():
        if name not in digests:
            raise ListError(f"{name} is missing")
        if digests[name] != digest:
            raise ListError(f"{name} is not the file that was signed")


def digest_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()
