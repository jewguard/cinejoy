import contextlib
import io
import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import wait_for_jobs

WANTED = ["tests", "app (one)"]


def answer(count=None, **results):
    jobs = [{"name": "other", "status": "completed", "conclusion": "failure"}]
    for name, result in results.items():
        done = result != "running"
        jobs.append({"name": {"tests": "tests", "app": "app (one)"}[name], "status": "completed" if done else "in_progress", "conclusion": result if done else None})
    return {"total_count": len(jobs) if count is None else count, "jobs": jobs}


class WaitTests(unittest.TestCase):
    def go(self, *answers):
        left, self.now = list(answers), 0

        def look():
            got = left.pop(0) if len(left) > 1 else left[0]
            if isinstance(got, Exception):
                raise got
            return got

        def sleep(seconds):
            self.now += seconds
        with contextlib.redirect_stdout(io.StringIO()):
            return wait_for_jobs.wait(WANTED, look, sleep, lambda: self.now)

    def test_passes_only_when_every_job_passed(self):
        self.assertTrue(self.go(answer(tests="running"), answer(tests="success", app="running"), answer(tests="success", app="success")))
        for result in ("failure", "cancelled", "skipped", "timed_out", "neutral", None):
            self.assertFalse(self.go(answer(tests="success", app=result)), result)

    def test_one_failure_stops_it_at_once(self):
        self.assertFalse(self.go(answer(tests="failure", app="running")))
        self.assertEqual(self.now, wait_for_jobs.FIRST_LOOK)

    def test_a_job_that_never_shows_up_or_ends_is_not_a_pass(self):
        self.assertFalse(self.go(answer(tests="success")))
        self.assertFalse(self.go(answer(tests="success", app="running")))
        self.assertGreater(self.now, wait_for_jobs.LIMIT)

    def test_a_short_outage_is_fine_and_a_long_one_fails(self):
        broken = subprocess.CalledProcessError(1, "gh")
        good = answer(tests="success", app="success")
        self.assertTrue(self.go(broken, ValueError(), {}, OSError(), good))
        self.assertFalse(self.go(broken))
        self.assertFalse(self.go(answer(count=200, tests="success", app="success")))

    def test_two_jobs_with_one_name_fail(self):
        twice = answer(tests="success", app="success")
        twice["jobs"].append(dict(twice["jobs"][1]))
        twice["total_count"] += 1
        self.assertFalse(self.go(twice))

    def test_the_build_waits_for_every_android_job(self):
        with open(os.path.join(HERE, "..", "workflows", "build-and-release.yml"), encoding="utf-8") as handle:
            body = handle.read()
        gate = body[body.index("\n  build-android:\n"):body.index("\n  build-ios:\n")]
        self.assertIn('wait_for_jobs.py test-android lint-android "app-android (firestick)" "app-android (android)"\n', gate)
        self.assertIn("        app: [firestick, android]\n", body)
        self.assertNotIn("continue-on-error", gate)
        self.assertNotIn("if:", gate)


if __name__ == "__main__":
    unittest.main()
