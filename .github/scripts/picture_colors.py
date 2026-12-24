import struct
import sys

STEP, WANTED = 7, 1500


def colors(data, step=STEP):
    if data[:2] != b"BM":
        raise ValueError("not a BMP picture")
    start, _, width, height, _, bits, packing = struct.unpack_from("<IIiiHHI", data, 10)
    size = {24: 3, 32: 4}.get(bits)
    height = abs(height)
    if not size or packing not in (0, 3) or width <= 0 or not height:
        raise ValueError("this kind of BMP is not read here")
    row = (width * size + 3) // 4 * 4
    if len(data) < start + row * height:
        raise ValueError("the picture is cut short")
    return len({data[at:at + 3] for y in range(0, height, step) for at in range(start + y * row, start + y * row + width * size, step * size)})


def main(path):
    with open(path, "rb") as handle:
        count = colors(handle.read())
    print(f"{count} colors")
    return 0 if count >= WANTED else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
