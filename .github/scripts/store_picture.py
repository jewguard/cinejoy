import argparse
import functools
import os
import struct
import sys
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
LOGO = os.path.join(ROOT, "ios", "CineJoy", "Assets.xcassets", "SplashLogo.imageset", "splash_logo@3x.png")
SIGNATURE = b"\x89PNG\r\n\x1a\n"
BACKGROUND = bytes((5, 5, 5))
GREEN = bytes((149, 255, 80))
SCALE = 3
STATUS_BAR = 62 * SCALE
LOGO_WIDTH, LOGO_HEIGHT, GAP, BAR_WIDTH, BAR_HEIGHT = (points * SCALE for points in (136, 144, 18, 96, 3))
CELLS = 24
CLOSE_ENOUGH = 30


class PictureError(Exception):
    pass


def png_size(path):
    with open(path, "rb") as fh:
        head = fh.read(24)
    if len(head) < 24 or head[:8] != SIGNATURE or head[12:16] != b"IHDR":
        raise PictureError(f"{path} is not a PNG")
    return struct.unpack(">II", head[16:24])


def png_pixels(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:8] != SIGNATURE:
        raise PictureError(f"{path} is not a PNG")
    pos = 8
    width = height = depth = color = interlace = None
    idat = []
    while pos + 8 <= len(data):
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, depth, color, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.append(body)
        elif kind == b"IEND":
            break
        pos += 12 + length
    channels = {2: 3, 6: 4}.get(color)
    if channels is None or depth != 8 or interlace != 0:
        raise PictureError(f"{path} must be an 8 bit color PNG that is not interlaced")
    raw = zlib.decompress(b"".join(idat))
    stride = width * channels
    if len(raw) != height * (stride + 1):
        raise PictureError(f"{path} is cut short")
    rows = []
    prev = bytearray(stride)
    for y in range(height):
        kind = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if kind == 2 and not any(line):
            line = prev
        elif kind:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                up = prev[i]
                corner = prev[i - channels] if i >= channels else 0
                if kind == 1:
                    line[i] = (line[i] + left) & 0xFF
                elif kind == 2:
                    line[i] = (line[i] + up) & 0xFF
                elif kind == 3:
                    line[i] = (line[i] + ((left + up) >> 1)) & 0xFF
                elif kind == 4:
                    p = left + up - corner
                    pa, pb, pc = abs(p - left), abs(p - up), abs(p - corner)
                    pred = left if pa <= pb and pa <= pc else (up if pb <= pc else corner)
                    line[i] = (line[i] + pred) & 0xFF
        rows.append(bytes(line))
        prev = line
    if channels == 4:
        return width, height, [bytes(b for i, b in enumerate(row) if i % 4 != 3) for row in rows], [row[3::4] for row in rows]
    return width, height, rows, None


def frame(width, height):
    tall = LOGO_HEIGHT + GAP + BAR_HEIGHT
    top = (height - tall + 1) // 2
    logo = ((width - LOGO_WIDTH) // 2, top, (width + LOGO_WIDTH) // 2, top + LOGO_HEIGHT)
    bar_top = top + LOGO_HEIGHT + GAP
    bar = ((width - BAR_WIDTH) // 2, bar_top, (width + BAR_WIDTH) // 2, bar_top + BAR_HEIGHT)
    return logo, bar


def around(box, by=2):
    return box[0] - by, box[1] - by, box[2] + by, box[3] + by


@functools.lru_cache(maxsize=None)
def logo_cells():
    width, height, rows, clear = png_pixels(LOGO)
    fit = min(LOGO_WIDTH / width, LOGO_HEIGHT / height)
    left, top = (LOGO_WIDTH - width * fit) / 2, (LOGO_HEIGHT - height * fit) / 2

    def pixel(x, y):
        at, line = int((x + 0.5 - left) / fit), int((y + 0.5 - top) / fit)
        if not (0 <= at < width and 0 <= line < height):
            return BACKGROUND
        share = clear[line][at] / 255 if clear else 1
        return tuple(rows[line][at * 3 + c] * share + BACKGROUND[c] * (1 - share) for c in range(3))

    return cells(pixel)


def cells(pixel):
    wide, tall = LOGO_WIDTH // CELLS, LOGO_HEIGHT // CELLS
    out = []
    for row in range(CELLS):
        for column in range(CELLS):
            spots = [pixel(column * wide + x, row * tall + y) for y in range(1, tall, 3) for x in range(1, wide, 3)]
            out.append(tuple(sum(spot[c] for spot in spots) / len(spots) for c in range(3)))
    return out


def problems(width, height, rows):
    if width < 1000 or width % SCALE or not 2.1 < height / width < 2.25:
        return [f"{width}x{height} is not a whole iPhone screen"]
    logo, bar = frame(width, height)
    allowed = [around(logo), around(bar)]
    empty = BACKGROUND * width
    stray = []
    for y in range(STATUS_BAR, height):
        row = bytearray(rows[y])
        for left, top, right, bottom in allowed:
            if top <= y < bottom:
                row[left * 3:right * 3] = BACKGROUND * (right - left)
        if row != empty:
            stray.append(y)
    found = []
    if stray:
        found.append(f"{len(stray)} rows show something that is not the start screen of the app, first row {stray[0]}")
    middle = rows[(bar[1] + bar[3]) // 2][(bar[0] + 6) * 3:(bar[2] - 6) * 3]
    if middle != GREEN * (len(middle) // 3):
        found.append("the green line under the logo is missing")
    shown = cells(lambda x, y: rows[logo[1] + y][(logo[0] + x) * 3:(logo[0] + x) * 3 + 3])
    worst = max(abs(a[c] - b[c]) for a, b in zip(shown, logo_cells()) for c in range(3))
    if worst > CLOSE_ENOUGH:
        found.append("the logo is not the one in the app")
    return found


def check_picture(path):
    width, height, rows, _ = png_pixels(path)
    found = problems(width, height, rows)
    if found:
        raise PictureError(f"{os.path.basename(path)}: {', '.join(found)}")
    return width, height


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check that a store picture shows only the start screen of the app")
    parser.add_argument("picture", nargs="+")
    args = parser.parse_args(argv)
    try:
        for path in args.picture:
            width, height = check_picture(path)
            print(f"{os.path.basename(path)} is clean, {width}x{height}")
    except (PictureError, zlib.error, struct.error) as err:
        print(f"not clean, {err}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
