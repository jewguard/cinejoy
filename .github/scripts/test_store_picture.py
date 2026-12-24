import contextlib
import io
import os
import re
import struct
import sys
import tempfile
import unittest
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import store_picture as sp

STORE = os.path.join(sp.ROOT, ".github", "store")
NAME = "cinejoy-ios-screenshot-1.png"


def read(*parts):
    with open(os.path.join(sp.ROOT, *parts), encoding="utf-8") as handle:
        return handle.read()


class StorePictureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.width, cls.height, cls.rows, _ = sp.png_pixels(os.path.join(STORE, NAME))

    def painted(self, left, top, right, bottom, color):
        rows = list(self.rows)
        for y in range(top, bottom):
            rows[y] = rows[y][:left * 3] + bytes(color) * (right - left) + rows[y][right * 3:]
        return sp.problems(self.width, self.height, rows)

    def test_the_store_picture_is_only_the_start_screen(self):
        self.assertEqual([name for name in os.listdir(STORE) if name.endswith(".png")], [NAME])
        self.assertEqual(sp.problems(self.width, self.height, self.rows), [])

    def test_one_spot_from_the_site_is_enough_to_refuse_it(self):
        for spot in ((40, 380, 1160, 700), (0, sp.STATUS_BAR, 1, sp.STATUS_BAR + 1), (600, 1700, 604, 1702), (1205, 2621, 1206, 2622), (100, 1300, 103, 1303)):
            with self.subTest(spot):
                self.assertIn("not the start screen", self.painted(*spot, (6, 5, 5))[0])

    def test_another_logo_or_no_green_line_is_refused(self):
        logo, bar = sp.frame(self.width, self.height)
        self.assertEqual(self.painted(*logo, (149, 255, 80)), ["the logo is not the one in the app"])
        self.assertEqual(self.painted(*logo, sp.BACKGROUND), ["the logo is not the one in the app"])
        self.assertEqual(self.painted(*bar, sp.BACKGROUND), ["the green line under the logo is missing"])

    def test_other_files_are_refused(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            path = os.path.join(folder, "a.png")
            with open(os.path.join(STORE, NAME), "rb") as handle:
                good = handle.read()
            for data in (b"not a picture", good[:200], good[:len(good) // 2]):
                with open(path, "wb") as handle:
                    handle.write(data)
                self.assertEqual(sp.main([path]), 1)
        self.assertIn("not a whole iPhone screen", sp.problems(600, 600, [])[0])

    def test_the_command_passes_the_store_picture_and_stops_a_plain_one(self):
        def part(kind, body):
            return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

        def picture(depth=8, interlace=0):
            rows = (b"\0" + sp.BACKGROUND * self.width) * self.height
            head = struct.pack(">IIBBBBB", self.width, self.height, depth, 2, 0, 0, interlace)
            return sp.SIGNATURE + part(b"IHDR", head) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")

        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "plain.png")
            for data, words in ((picture(), "green line"), (picture(depth=16), "8 bit"), (picture(interlace=1), "not interlaced")):
                with open(path, "wb") as handle:
                    handle.write(data)
                with contextlib.redirect_stdout(io.StringIO()) as out:
                    self.assertEqual(sp.main([path]), 1)
                self.assertIn(words, out.getvalue())
        with contextlib.redirect_stdout(io.StringIO()) as out:
            self.assertEqual(sp.main([os.path.join(STORE, NAME)]), 0)
        self.assertIn("is clean", out.getvalue())

    def test_the_start_screen_in_the_app_still_looks_like_this(self):
        screen = read("ios", "CineJoy", "CineJoyViewController.swift")
        points = [value // sp.SCALE for value in (sp.LOGO_WIDTH, sp.LOGO_HEIGHT, sp.BAR_WIDTH, sp.BAR_HEIGHT, sp.GAP)]
        for line, value in zip(("logoView.widthAnchor.constraint(equalToConstant: {})", "logoView.heightAnchor.constraint(equalToConstant: {})", "accentBar.widthAnchor.constraint(equalToConstant: {})", "accentBar.heightAnchor.constraint(equalToConstant: {})", "stack.spacing = {}\n"), points):
            self.assertIn(line.format(value), screen)
        for name, color in (("backgroundDark", sp.BACKGROUND), ("accentGreen", sp.GREEN)):
            parts = re.search(name + r" = UIColor\(red: ([\d./ ]+), green: ([\d./ ]+), blue: ([\d./ ]+), alpha: 1\.0\)", screen).groups()
            self.assertEqual([round(float(p.split("/")[0]) * (1 if "/" in p else 255)) for p in parts], list(color))


class WorkflowTests(unittest.TestCase):
    def test_a_release_only_uses_the_picture_in_the_repo(self):
        release = read(".github", "scripts", "altstore_release.sh")
        self.assertIn('\nrm -f "${FOLDER}"/cinejoy-ios-screenshot-*.png\ncp .github/store/cinejoy-ios-screenshot-*.png "${FOLDER}/"\n', release)
        self.assertNotIn("nullglob", release)
        build = read(".github", "workflows", "build-and-release.yml")
        for word in ("simctl", "store_picture", "screenshot"):
            self.assertNotIn(word, build)

    def test_the_simulator_can_not_reach_the_site(self):
        script = read(".github", "scripts", "store_picture.sh")
        self.assertLess(script.index("192.0.2.1 cinejoy.pk www.cinejoy.pk"), script.index("simctl launch"))
        self.assertIn("store_picture.py", script)


if __name__ == "__main__":
    unittest.main()
