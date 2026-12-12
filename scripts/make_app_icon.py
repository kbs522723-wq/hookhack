#!/usr/bin/env python3
"""アプリアイコン（1024×1024、透過なし）を作る。

オフホワイトの地に、深緑の鉤（フック）と、きっかけを表す点を1つ置く。
外部のライブラリは使わない。

使い方: make_app_icon.py <出力する PNG のパス>
"""
import math
import struct
import sys
import zlib

SIZE = 1024
BACKGROUND = (0xFA, 0xFA, 0xF7)
ACCENT = (0x2E, 0x5E, 0x4E)

HALF = 44.0  # 線の太さの半分
STEM_TOP = (640.0, 268.0)
STEM_BOTTOM = (640.0, 628.0)
ARC_CENTER = (512.0, 628.0)
ARC_RADIUS = 128.0
TIP_BOTTOM = (384.0, 628.0)
TIP_TOP = (384.0, 538.0)
DOT_CENTER = (408.0, 330.0)
DOT_RADIUS = 50.0


def segment_distance(px, py, a, b):
    ax, ay = a
    bx, by = b
    dx, dy = bx - ax, by - ay
    length_sq = dx * dx + dy * dy
    t = 0.0 if length_sq == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / length_sq))
    cx, cy = ax + t * dx, ay + t * dy
    return math.hypot(px - cx, py - cy)


def lower_arc_distance(px, py):
    """中心より下側の半円の線までの距離。"""
    cx, cy = ARC_CENTER
    if py >= cy:
        return abs(math.hypot(px - cx, py - cy) - ARC_RADIUS)
    left = math.hypot(px - (cx - ARC_RADIUS), py - cy)
    right = math.hypot(px - (cx + ARC_RADIUS), py - cy)
    return min(left, right)


def coverage(px, py):
    stroke = min(
        segment_distance(px, py, STEM_TOP, STEM_BOTTOM),
        lower_arc_distance(px, py),
        segment_distance(px, py, TIP_BOTTOM, TIP_TOP),
    ) - HALF
    dot = math.hypot(px - DOT_CENTER[0], py - DOT_CENTER[1]) - DOT_RADIUS
    distance = min(stroke, dot)
    return max(0.0, min(1.0, 0.5 - distance))


def main():
    out_path = sys.argv[1]
    rows = bytearray()
    for y in range(SIZE):
        rows.append(0)
        py = y + 0.5
        for x in range(SIZE):
            a = coverage(x + 0.5, py)
            if a <= 0.0:
                rows.extend(BACKGROUND)
            elif a >= 1.0:
                rows.extend(ACCENT)
            else:
                rows.extend(round(BACKGROUND[i] + (ACCENT[i] - BACKGROUND[i]) * a) for i in range(3))

    def chunk(kind, data):
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(bytes(rows), 9))
    png += chunk(b"IEND", b"")
    with open(out_path, "wb") as f:
        f.write(png)
    print(f"{out_path} を書いた（{len(png)} バイト）")


if __name__ == "__main__":
    main()
