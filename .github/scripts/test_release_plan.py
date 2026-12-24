import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import release_plan as rp

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))


class RuleTests(unittest.TestCase):
    def test_what_counts_as_the_apps(self):
        names = [
            "app/src/main/java/pk/cinejoy/tv/MainActivity.kt", "app/src/test/js/a.test.js", "ios/CineJoy/App.swift", "ios/Tests/run_tests.swift",
            "macos/CineJoy/App.swift", "macos/Tests/run_tests.swift", "windows/src/main.cpp", "windows/tests/test_core.cpp", ".github/workflows/codeql.yml",
            "README.md", "LICENSE", "docs/a.md", "gradle.properties", "app/build.gradle.kts", "app/src/main/assets/README.md",
        ]
        self.assertEqual(rp.in_the_apps(names), [
            "app/src/main/java/pk/cinejoy/tv/MainActivity.kt", "ios/CineJoy/App.swift", "macos/CineJoy/App.swift", "windows/src/main.cpp",
            "gradle.properties", "app/build.gradle.kts", "app/src/main/assets/README.md",
        ])

    def test_plan(self):
        self.assertEqual(rp.plan("v1.0.1", ["- a"], ["README.md"])[0], "true")
        self.assertEqual(rp.plan("v1.0.1", [], ["README.md", ".github/a.py"])[0], "false")
        self.assertEqual(rp.plan("v1.0.1", [], [])[0], "false")
        self.assertEqual(rp.plan("v1.0.1", [], ["windows/src/main.cpp"])[0], "stop")
        self.assertEqual(rp.plan(None, [], [])[0], "true")


class RealGitTests(unittest.TestCase):
    def setUp(self):
        self.work = tempfile.TemporaryDirectory()
        self.addCleanup(self.work.cleanup)
        self.git("init", "-q", "-b", "main")
        self.put("app/src/main/a.kt", "1")
        self.put(".github/NEXT_RELEASE.md", "### Fixed\n- Old notes\n")
        self.commit()
        self.git("tag", "v1.0.1")
        self.git("tag", "beta-9")

    def git(self, *args):
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args], cwd=self.work.name, check=True, capture_output=True)

    def put(self, name, text):
        path = os.path.join(self.work.name, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(text)

    def commit(self):
        self.git("add", "-A")
        self.git("commit", "-qm", "change")

    def run_plan(self, *args):
        out = os.path.join(self.work.name, "..", f"plan-{os.getpid()}.txt")
        self.addCleanup(lambda: os.path.exists(out) and os.remove(out))
        with open(out, "w", encoding="utf-8"):
            pass
        done = subprocess.run([sys.executable, os.path.join(HERE, "release_plan.py"), *args], cwd=self.work.name, capture_output=True, text=True, env={**os.environ, "GITHUB_OUTPUT": out})
        with open(out, encoding="utf-8") as handle:
            return done.returncode, handle.read().strip(), done.stdout

    def test_only_checks_changed(self):
        self.put(".github/workflows/codeql.yml", "a")
        self.commit()
        self.assertEqual(self.run_plan()[:2], (0, "go=false"))

    def test_apps_changed_without_new_notes_stops(self):
        self.put("app/src/main/a.kt", "2")
        self.commit()
        code, out, text = self.run_plan()
        self.assertEqual((code, out), (1, ""))
        self.assertIn("app/src/main/a.kt", text)
        self.assertEqual(self.run_plan("--practice")[:2], (0, ""))

    def test_apps_changed_with_new_notes_is_a_release(self):
        self.put("app/src/main/a.kt", "2")
        self.put(".github/NEXT_RELEASE.md", "### Fixed\n- New notes\n")
        self.commit()
        self.assertEqual(self.run_plan()[:2], (0, "go=true"))


class WorkflowTests(unittest.TestCase):
    def test_nothing_is_published_without_the_plan(self):
        with open(os.path.join(ROOT, ".github", "workflows", "build-and-release.yml"), "r", encoding="utf-8") as handle:
            text = handle.read()
        plan = text[text.index("\n  release-plan:"):text.index("\n  practice-release:")]
        self.assertIn("run: python3 .github/scripts/release_plan.py\n", plan)
        self.assertIn("fetch-depth: 0", plan)
        publish = text[text.index("\n  publish-release:"):text.index("\n  mirror-release:")]
        self.assertIn("      - release-plan\n", publish)
        self.assertIn("needs.release-plan.outputs.go == 'true'", publish)


if __name__ == "__main__":
    unittest.main()
