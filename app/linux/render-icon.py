# SPDX-License-Identifier: LGPL-2.1-or-later
# Draws app/linux/cocoaterminal.png (256x256 RGBA), the same picture as cocoaterminal.svg, with the Python standard
# library only, so packaging needs no SVG renderer. Usage: python render-icon.py <output.png>
import struct
import sys
import zlib

SIZE = 256
SAMPLES = 4  # 4x4 supersampling per pixel

BODY = (0x1E, 0x1F, 0x24)
BAR = (0x3A, 0x3C, 0x44)
INK = (0xD8, 0xDE, 0xE9)


def in_round_rect(x, y, left, top, width, height, radius):
    if x < left or x > left + width or y < top or y > top + height:
        return False
    cx = min(max(x, left + radius), left + width - radius)
    cy = min(max(y, top + radius), top + height - radius)
    return (x - cx) ** 2 + (y - cy) ** 2 <= radius * radius


def near_segment(x, y, ax, ay, bx, by, half_width):
    dx, dy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((x - ax) * dx + (y - ay) * dy) / float(dx * dx + dy * dy)))
    px, py = ax + t * dx, ay + t * dy
    return (x - px) ** 2 + (y - py) ** 2 <= half_width * half_width


def color_at(x, y):
    """The colour at one sample point, or None outside the icon (painter's order, as in the SVG)."""
    if not in_round_rect(x, y, 16, 32, 224, 192, 20):
        return None
    color = BODY
    if in_round_rect(x, y, 16, 32, 224, 36, 20) or (16 <= x <= 240 and 52 <= y <= 68):
        color = BAR
    if near_segment(x, y, 56, 108, 96, 136, 7) or near_segment(x, y, 96, 136, 56, 164, 7):
        color = INK
    if in_round_rect(x, y, 112, 156, 72, 14, 7):
        color = INK
    return color


def render():
    rows = []
    for py in range(SIZE):
        row = bytearray([0])  # filter type 0
        for px in range(SIZE):
            r = g = b = a = 0
            for sy in range(SAMPLES):
                for sx in range(SAMPLES):
                    c = color_at(px + (sx + 0.5) / SAMPLES, py + (sy + 0.5) / SAMPLES)
                    if c is not None:
                        r += c[0]
                        g += c[1]
                        b += c[2]
                        a += 1
            n = SAMPLES * SAMPLES
            if a:
                row += bytes((r // a, g // a, b // a, 255 * a // n))
            else:
                row += bytes((0, 0, 0, 0))
        rows.append(bytes(row))
    return b"".join(rows)


def chunk(kind, data):
    body = kind + data
    return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)


def main(path):
    header = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0)  # 8-bit RGBA
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(render(), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as out:
        out.write(png)


if __name__ == "__main__":
    main(sys.argv[1])
