import base64
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "build-and-release.yml")
KEY_FILE = os.path.join(ROOT, ".github", "stable-sums-public-key.txt")
P256_SPKI_PREFIX = bytes.fromhex("3059301306072a8648ce3d020106082a8648ce3d030107034200" + "04")
APP_FILES = [
    "app/src/main/java/pk/cinejoy/tv/StableSumsSignature.kt",
    "macos/CineJoy/GitHubUpdater.swift",
    "ios/CineJoy/GitHubUpdateNotifier.swift",
    "windows/src/updater_core.hpp",
]


def read(rel):
    with open(os.path.join(ROOT, rel), "r", encoding="utf-8") as handle:
        return handle.read()


def pinned():
    with open(KEY_FILE, "r", encoding="utf-8") as handle:
        return handle.read().strip()


def sign_step():
    lines = read(".github/workflows/build-and-release.yml").splitlines()
    start = lines.index("      - name: Sign SHA256SUMS.txt")
    run_at = next(i for i in range(start, len(lines)) if lines[i].strip() == "run: |")
    body = []
    for line in lines[run_at + 1:]:
        if line.strip() and not line.startswith("          "):
            break
        body.append(line[10:])
    return "\n".join(body).strip() + "\n"


def have_openssl():
    return shutil.which("openssl") is not None


class StableSumsKeyTests(unittest.TestCase):
    def test_pinned_key_is_p256(self):
        der = base64.b64decode(pinned(), validate=True)
        self.assertEqual(len(der), 91)
        self.assertTrue(der.startswith(P256_SPKI_PREFIX))

    def test_every_app_pins_the_same_key(self):
        key = pinned()
        for rel in APP_FILES:
            text = read(rel)
            self.assertEqual(text.count(key), 1, rel)
            self.assertIn("SHA256SUMS.txt.sig", text, rel)
            self.assertNotIn("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE", text, rel)

    def test_release_job_uses_protected_environment(self):
        text = read(".github/workflows/build-and-release.yml")
        job = text[text.index("  publish-release:"):]
        self.assertIn("    environment: stable-release\n", job)
        self.assertIn("${{ secrets.STABLE_SUMS_SIGNING_KEY }}", job)
        self.assertEqual(text.count("STABLE_SUMS_SIGNING_KEY }}"), 1)
        self.assertIn("./release-assets/SHA256SUMS.txt.sig \\", job)
        self.assertIn("./release-assets/SHA256SUMS.txt.sig; do", job)
        self.assertLess(job.index("Sign SHA256SUMS.txt"), job.index("Create GitHub Release"))
        self.assertLess(job.index("Sign SHA256SUMS.txt"), job.index("Sync Gitea Mirror Release"))
        self.assertNotIn("set -x", sign_step())

    def test_gitea_release_waits_for_mirror_commit(self):
        text = read(".github/workflows/build-and-release.yml")
        step = text[text.index("      - name: Sync Gitea Mirror Release"):]
        self.assertIn("/mirror-sync", step)
        self.assertIn('/git/commits/${GITHUB_SHA}', step)
        self.assertIn('"target_commitish": os.environ["GITHUB_SHA"]', step)
        self.assertLess(step.index("/git/commits/"), step.index("-X DELETE"))
        self.assertLess(step.index("TAG_SHA"), step.index("-X DELETE"))


@unittest.skipUnless(have_openssl(), "openssl not installed")
class StableSumsSignStepTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        os.makedirs(os.path.join(self.tmp, ".github"))
        os.makedirs(os.path.join(self.tmp, "release-assets"))
        os.makedirs(os.path.join(self.tmp, "runner"))
        self.sums = "".join(c * 64 + "  file-" + c + "\n" for c in "abcdef")
        with open(os.path.join(self.tmp, "release-assets", "SHA256SUMS.txt"), "w", encoding="utf-8") as handle:
            handle.write(self.sums)
        self.key = self.make_key("key.pem")
        self.write_pinned(self.public_b64(self.key))
        self.script = os.path.join(self.tmp, "sign.sh")
        with open(self.script, "w", encoding="utf-8") as handle:
            handle.write(sign_step())

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def make_key(self, name):
        path = os.path.join(self.tmp, name)
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", path], check=True)
        return path

    def public_b64(self, key):
        der = subprocess.run(["openssl", "pkey", "-in", key, "-pubout", "-outform", "DER"], check=True, capture_output=True).stdout
        return base64.b64encode(der).decode()

    def write_pinned(self, value):
        with open(os.path.join(self.tmp, ".github", "stable-sums-public-key.txt"), "w", encoding="utf-8") as handle:
            handle.write(value + "\n")

    def run_step(self, key_text):
        env = dict(os.environ)
        env["RUNNER_TEMP"] = os.path.join(self.tmp, "runner")
        env["STABLE_SUMS_SIGNING_KEY"] = key_text
        return subprocess.run(["bash", self.script], cwd=self.tmp, env=env, capture_output=True, text=True)

    def key_text(self, path):
        with open(path, "r", encoding="utf-8") as handle:
            return handle.read()

    def test_signs_with_matching_key_and_leaves_no_key_behind(self):
        result = self.run_step(self.key_text(self.key))
        self.assertEqual(result.returncode, 0, result.stderr)
        sig_path = os.path.join(self.tmp, "release-assets", "SHA256SUMS.txt.sig")
        with open(sig_path, "r", encoding="utf-8") as handle:
            sig_text = handle.read()
        self.assertTrue(sig_text.endswith("\n"))
        der = base64.b64decode(sig_text.strip(), validate=True)
        self.assertEqual(der[0], 0x30)
        self.assertLessEqual(len(der), 72)
        sig_der = os.path.join(self.tmp, "check.der")
        with open(sig_der, "wb") as handle:
            handle.write(der)
        pub_pem = os.path.join(self.tmp, "pub.pem")
        subprocess.run(["openssl", "pkey", "-in", self.key, "-pubout", "-out", pub_pem], check=True)
        verify = subprocess.run(
            ["openssl", "dgst", "-sha256", "-verify", pub_pem, "-signature", sig_der, os.path.join(self.tmp, "release-assets", "SHA256SUMS.txt")],
            capture_output=True,
        )
        self.assertEqual(verify.returncode, 0)
        self.assertEqual(os.listdir(os.path.join(self.tmp, "runner")), [])
        self.assertNotIn("PRIVATE KEY", result.stdout + result.stderr)

    def test_refuses_missing_key(self):
        result = self.run_step("")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "release-assets", "SHA256SUMS.txt.sig")))

    def test_refuses_key_that_is_not_pinned(self):
        other = self.make_key("other.pem")
        result = self.run_step(self.key_text(other))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match", result.stdout + result.stderr)
        self.assertFalse(os.path.exists(os.path.join(self.tmp, "release-assets", "SHA256SUMS.txt.sig")))
        self.assertEqual(os.listdir(os.path.join(self.tmp, "runner")), [])


if __name__ == "__main__":
    unittest.main()
