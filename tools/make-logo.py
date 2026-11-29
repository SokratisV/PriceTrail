"""Draws logo.png (512x512): the CurseForge project avatar, in the family style of the other addon logos
(dark rounded square, thick coloured border, glowing icon, one sparkle).

  python -I tools/make-logo.py

The picture: a gold price line climbing over bronze quantity bars to a gold coin.
Pure Python (no imaging library), 3x3 supersampled.
"""
import math
import struct
import zlib
from pathlib import Path

HERE = Path(__file__).resolve().parent
SIZE, SS = 512, 3
BORDER = (150, 98, 232)                 # violet, beside the gold, green, teal, blue and orange logos
OUTLINE = (27, 29, 35)
DARK = (74, 50, 18)                     # the dark brown rim round the gold shapes
HALF, RADIUS = 240, 96
CREAM = (255, 244, 214)
GOLD_TOP, GOLD_BOTTOM = (255, 216, 96), (222, 152, 38)
BRONZE_TOP, BRONZE_BOTTOM = (176, 124, 60), (120, 80, 34)

BARS = [(150, 92), (222, 140), (294, 112), (366, 182)]   # (centre x, height), bottom at BAR_BASE
BAR_W, BAR_BASE = 50, 392
LINE = [(118, 318), (202, 254), (288, 286), (378, 168)]
LINE_W, LINE_RIM = 11, 8                # half widths: gold, then the dark rim round it
DOT_R = 17
COIN = (378, 168, 46)                   # the coin at the end of the line
SPARKLE = (126, 122, 30)


def rrect_d(x, y, cx=256, cy=256, half_w=HALF, half_h=HALF, radius=RADIUS):
    dx, dy = abs(x - cx) - (half_w - radius), abs(y - cy) - (half_h - radius)
    return math.hypot(max(dx, 0.0), max(dy, 0.0)) + min(max(dx, dy), 0.0) - radius


def seg_d(x, y, a, b):
    ax, ay = a
    bx, by = b
    vx, vy = bx - ax, by - ay
    t = max(0.0, min(1.0, ((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)))
    return math.hypot(x - ax - t * vx, y - ay - t * vy)


def blend(base, top, a):
    return tuple(base[i] * (1 - a) + top[i] * a for i in range(3))


def vgrad(top, bottom, y, y0, y1):
    t = max(0.0, min(1.0, (y - y0) / (y1 - y0)))
    return blend(top, bottom, t)


def sample(x, y):
    d = rrect_d(x, y)
    if d > 0:
        return None
    if d > -7:
        return OUTLINE
    if d > -27:
        return BORDER

    # interior: vertical gradient and a warm glow behind the chart
    t = (y - 40) / 432
    col = (32 - 15 * t, 35 - 16 * t, 43 - 19 * t)
    r = math.hypot(x - 256, y - 270)
    if r < 210:
        col = blend(col, (240, 180, 60), 0.30 * (1 - r / 210) ** 2)

    # quantity bars: rounded bronze blocks with a dark rim
    if 100 < x < 420 and 180 < y < 400:
        for cx, h in BARS:
            bd = rrect_d(x, y, cx, BAR_BASE - h / 2, BAR_W / 2, h / 2, 9)
            if bd <= 0:
                col = DARK if bd > -6 else vgrad(BRONZE_TOP, BRONZE_BOTTOM, y, BAR_BASE - h, BAR_BASE)
                break

    # the price line: dark rim, gold stroke, dots at each day
    if 80 < x < 430 and 110 < y < 360:
        ld = min(seg_d(x, y, LINE[i], LINE[i + 1]) for i in range(len(LINE) - 1))
        if ld <= LINE_W + LINE_RIM:
            col = DARK if ld > LINE_W else vgrad(GOLD_TOP, GOLD_BOTTOM, y, 160, 330)
        for px, py in LINE[:-1]:
            dd = math.hypot(x - px, y - py)
            if dd <= DOT_R + 7:
                col = DARK if dd > DOT_R else CREAM if dd < DOT_R * 0.45 else vgrad(GOLD_TOP, GOLD_BOTTOM, y, py - DOT_R, py + DOT_R)

    # the coin: rim, face, inner ring, a highlight
    cx, cy, cr = COIN
    cd = math.hypot(x - cx, y - cy)
    if cd <= cr:
        if cd > cr - 8:
            col = DARK
        elif cr - 20 < cd <= cr - 15:
            col = blend(GOLD_BOTTOM, DARK, 0.55)
        else:
            col = vgrad(GOLD_TOP, GOLD_BOTTOM, y, cy - cr, cy + cr)
            hx, hy = x - (cx - 12), y - (cy - 12)
            if (hx / 11) ** 2 + (hy / 7) ** 2 <= 1:
                col = blend(col, CREAM, 0.8)

    # one sparkle (a four-point star)
    sx, sy, sr = SPARKLE
    if (abs(x - sx) / sr) ** 0.6 + (abs(y - sy) / sr) ** 0.6 <= 1.0:
        col = CREAM
    return col


def render():
    out = []
    for y in range(SIZE):
        for x in range(SIZE):
            r = g = b = a = 0.0
            for sy in range(SS):
                for sx in range(SS):
                    c = sample(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS)
                    if c:
                        r += c[0]; g += c[1]; b += c[2]; a += 1
            n = SS * SS
            out.append((round(r / a), round(g / a), round(b / a), round(255 * a / n)) if a else (0, 0, 0, 0))
    return out


def write_png(path, px):
    raw = b"".join(b"\x00" + b"".join(struct.pack("BBBB", *px[y * SIZE + x]) for x in range(SIZE)) for y in range(SIZE))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


if __name__ == "__main__":
    write_png(HERE.parent / "logo.png", render())
    print("wrote logo.png")
