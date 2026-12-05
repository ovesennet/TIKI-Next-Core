# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Converts a P3 PPM (from the testbenches) to PNG. Standard library only.

Usage: python tools/ppm2png.py sim/out/tiki_frame_16c.ppm [out.png] [--yscale N]
"""
import struct, sys, zlib

def read_p3(path):
    tok = open(path).read().split()
    assert tok[0] == "P3", "not a P3 PPM"
    w, h, mx = int(tok[1]), int(tok[2]), int(tok[3])
    vals = list(map(int, tok[4:4 + w * h * 3]))
    rows = [bytes(vals[y * w * 3:(y + 1) * w * 3]) for y in range(h)]
    return w, h, rows

def write_png(path, w, rows):
    raw = b"".join(b"\x00" + r for r in rows)
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, len(rows), 8, 2, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    open(path, "wb").write(png)

if __name__ == "__main__":
    argv = sys.argv[1:]
    ys = 2
    if "--yscale" in argv:
        i = argv.index("--yscale")
        ys = int(argv[i + 1])
        del argv[i:i + 2]
    args = [a for a in argv if not a.startswith("--")]
    src = args[0]
    dst = args[1] if len(args) > 1 else src.rsplit(".", 1)[0] + ".png"
    w, h, rows = read_p3(src)
    write_png(dst, w, [r for r in rows for _ in range(ys)])
    print(f"{dst}: {w}x{h * ys}")
