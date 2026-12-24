import atexit
import base64
import functools
import hashlib
import os
import shutil
import subprocess
import tempfile

from signed_list import APPS


class Signer:
    def __init__(self):
        self.work = tempfile.mkdtemp()
        atexit.register(shutil.rmtree, self.work, ignore_errors=True)
        self.path = os.path.join(self.work, "key.pem")
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", self.path], check=True)
        der = subprocess.run(["openssl", "pkey", "-in", self.path, "-pubout", "-outform", "DER"], check=True, capture_output=True).stdout
        self.public = base64.b64encode(der).decode()

    @functools.lru_cache(maxsize=None)
    def sign(self, raw):
        done = subprocess.run(["openssl", "dgst", "-sha256", "-sign", self.path], input=raw, check=True, capture_output=True)
        return base64.b64encode(done.stdout) + b"\n"


@functools.lru_cache(maxsize=1)
def signer():
    return Signer()


def signed_files(label, signed=True):
    files = {name: f"{label}-{name}".encode() for name in APPS}
    sums = "".join(f"{hashlib.sha256(files[name]).hexdigest()}  {name}\n" for name in APPS).encode()
    files["SHA256SUMS.txt"] = sums
    if signed:
        files["SHA256SUMS.txt.sig"] = signer().sign(sums)
    files["altstore.json"] = b"{}"
    return files
