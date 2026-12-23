import io
import os
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import reuse_screenshots as rs


def item(number, **extra):
    base = {"id": number, "name": "n", "expired": False, "size_in_bytes": 5, "workflow_run": {"repository_id": 1, "head_repository_id": 1}}
    base.update(extra)
    return base


class ReuseTests(unittest.TestCase):
    def test_any_app_change_asks_for_new_pictures(self):
        one = "100644 blob aaa\tios/CineJoy/A.swift\n100644 blob bbb\tios/Tests/run_tests.swift\n"
        self.assertEqual(rs.fingerprint(one), rs.fingerprint(one.replace("bbb", "ccc")))
        self.assertNotEqual(rs.fingerprint(one), rs.fingerprint(one.replace("aaa", "ccc")))
        with self.assertRaises(ValueError):
            rs.fingerprint("")

    def test_only_fresh_pictures_from_this_repo_count(self):
        fork = item(9, workflow_run={"repository_id": 1, "head_repository_id": 2})
        self.assertEqual(rs.pick([item(3), item(7), fork, item(8, expired=True), item(10, name="other")], "n")["id"], 7)
        self.assertIsNone(rs.pick([fork, item(1, workflow_run=None), item(2, size_in_bytes=0)], "n"))

    def test_only_picture_files_are_unpacked(self):
        data = io.BytesIO()
        with zipfile.ZipFile(data, "w") as pack:
            pack.writestr("cinejoy-ios-screenshot-1.png", b"x")
            pack.writestr("../cinejoy-ios-screenshot-2.png", b"x")
            pack.writestr("run.sh", b"x")
        with tempfile.TemporaryDirectory() as out:
            self.assertEqual(rs.unpack(data.getvalue(), out), 1)
            self.assertEqual(os.listdir(out), ["cinejoy-ios-screenshot-1.png"])


if __name__ == "__main__":
    unittest.main()
