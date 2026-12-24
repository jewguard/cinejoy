import struct
import sys

SYSTEM_FOLDER_ONLY = 0x800


class ExeError(Exception):
    pass


def load_flags(data):
    start = struct.unpack_from("<I", data, 0x3C)[0]
    if data[:2] != b"MZ" or data[start:start + 4] != b"PE\0\0" or struct.unpack_from("<H", data, start + 24)[0] != 0x20B:
        raise ExeError("not a 64 bit Windows app")
    sections, optional = struct.unpack_from("<H", data, start + 6)[0], struct.unpack_from("<H", data, start + 20)[0]
    where = struct.unpack_from("<I", data, start + 24 + 112 + 10 * 8)[0]
    for number in range(sections):
        size, address, raw, offset = struct.unpack_from("<4I", data, start + 24 + optional + 40 * number + 8)
        if where and address <= where < address + min(size, raw):
            return struct.unpack_from("<H", data, offset + where - address + 78)[0]
    raise ExeError("the app has no load settings")


def main(paths):
    if not paths:
        raise ExeError("name the apps to check")
    for path in paths:
        with open(path, "rb") as handle:
            flags = load_flags(handle.read())
        if flags != SYSTEM_FOLDER_ONLY:
            raise ExeError(f"{path} may load Windows files from its own folder, load flags {flags:#x}")
        print(f"{path} loads Windows files only from the system folder")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (ExeError, struct.error) as problem:
        sys.exit(str(problem))
