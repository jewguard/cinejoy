import contextlib
import io
import os
import struct
import sys
import tempfile
import unittest
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import altstore_source
import picture_colors


def pixel(x, y):
    return (x * 5 % 256, y * 3 % 256, (x + y) % 256)


def bmp(width, height, bits=32, down=False):
    size = bits // 8
    row = (width * size + 3) // 4 * 4
    lines = []
    for y in range(height) if down else reversed(range(height)):
        lines.append(b"".join(bytes(reversed(pixel(x, y))) + b"\xff" * (size - 3) for x in range(width)).ljust(row, b"\0"))
    body = b"".join(lines)
    head = struct.pack("<IIiiHHIIiiII", 54, 40, width, -height if down else height, 1, bits, 0, len(body), 0, 0, 0, 0)
    return b"BM" + struct.pack("<IHH", 54 + len(body), 0, 0) + head + body


def png(width, height):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    raw = b"".join(b"\0" + b"".join(bytes(pixel(x, y)) for x in range(width)) for y in range(height))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")


class PictureColorTests(unittest.TestCase):
    def test_counts_the_same_colors_as_the_release_check(self):
        width, height = 99, 155
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "a.png")
            with open(path, "wb") as handle:
                handle.write(png(width, height))
            wanted = altstore_source.screenshot_color_count(path)
        self.assertGreater(wanted, 200)
        self.assertEqual(picture_colors.colors(bmp(width, height, down=True)), wanted)
        self.assertEqual(picture_colors.colors(bmp(width, height, bits=24, down=True)), wanted)
        self.assertEqual(picture_colors.colors(bmp(width, height)), wanted)

    def test_an_empty_screen_does_not_pass(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            path = os.path.join(folder, "a.bmp")
            for data, code in ((bmp(400, 500), 0), (bmp(1, 1)[:54] + b"\0" * 4, 1), (bmp(20, 20), 1)):
                with open(path, "wb") as handle:
                    handle.write(data)
                self.assertEqual(picture_colors.main(path), code)

    def test_other_files_are_refused(self):
        for data in (b"PNG" * 40, bmp(50, 50)[:300], bmp(50, 50)[:28] + b"\x08\0" + bmp(50, 50)[30:]):
            with self.assertRaises(ValueError):
                picture_colors.colors(data)


if __name__ == "__main__":
    unittest.main()
