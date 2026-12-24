import os
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import windows_exe


def exe(flags, where=0x2010, magic=0x20B):
    data = bytearray(0x600)
    data[:2] = b"MZ"
    struct.pack_into("<I", data, 0x3C, 0x80)
    data[0x80:0x84] = b"PE\0\0"
    struct.pack_into("<H", data, 0x86, 2)
    struct.pack_into("<H", data, 0x94, 240)
    struct.pack_into("<H", data, 0x98, magic)
    struct.pack_into("<I", data, 0x98 + 112 + 80, where)
    struct.pack_into("<4I", data, 0x98 + 240 + 8, 0x200, 0x1000, 0x200, 0x200)
    struct.pack_into("<4I", data, 0x98 + 280 + 8, 0x200, 0x2000, 0x200, 0x400)
    struct.pack_into("<H", data, 0x400 + 0x10 + 78, flags)
    return bytes(data)


class WindowsExeTests(unittest.TestCase):
    def check(self, data):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "app.exe")
            with open(path, "wb") as handle:
                handle.write(data)
            windows_exe.main([path])

    def test_only_the_system_folder_setting_passes(self):
        self.assertEqual(windows_exe.load_flags(exe(0x800)), 0x800)
        self.check(exe(0x800))
        for flags in (0, 0x200, 0x1000, 0xA00):
            with self.assertRaises(windows_exe.ExeError):
                self.check(exe(flags))

    def test_other_files_never_pass(self):
        for data in (exe(0x800, where=0), exe(0x800, where=0x9000), exe(0x800, magic=0x10B), b"\0" * 0x600):
            with self.assertRaises(windows_exe.ExeError):
                self.check(data)
        with self.assertRaises(windows_exe.ExeError):
            windows_exe.main([])


if __name__ == "__main__":
    unittest.main()
