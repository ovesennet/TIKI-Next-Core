#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Make or show a core.nxi picture for the ZX Spectrum Next cores menu.

The "Select Core" screen (firmware 26.11 and later) shows core.nxi from the
core's folder. Format (28,376 bytes):

  512 bytes  palette: 256 entries x 2 bytes, as nextreg 0x44 takes them:
             byte 1 = RRRGGGBB (the high 8 bits of RGB333),
             byte 2 = bit 0 is the lowest blue bit
  27,864 bytes  258 x 108 pixels, 8 bits each, column by column,
                each column from the top

Entries 0-15 are the menu's own fixed colours and entry 227 is transparent,
so the picture only uses entries 16-255 (except 227).

  python tools/mknxi.py picture.png core.nxi        make (any PNG/BMP/JPG)
                                                   pixels exactly (36,36,109) or
                                                   (0,0,72) become the menu's own
                                                   backdrop colours 5 and 1
  python tools/mknxi.py -d core.nxi preview.png     show
"""

import argparse
import sys

from PIL import Image

W, H = 258, 108
TRANSPARENT = 227
FIRST_FREE = 16
FREE = [i for i in range(FIRST_FREE, 256) if i != TRANSPARENT]  # 239 entries

# Fixed menu colours used as the backdrop by the official pictures (QL, Next):
# entry 5 above the "table" line and entry 1 below it. Input pixels with
# exactly these RGB888 values keep the fixed entry, so the backdrop matches
# the menu screen exactly.
FIXED = {5: (1, 1, 3), 1: (0, 0, 2)}  # entry: RGB333

# Palette entries 0-15 and 227 exactly as in every official core.nxi on the
# KS3 SD card (QL, QL1024, Next): the menu's own colours, and 227 = E3 (the
# Next's standard transparent colour). Pictures that left these at zero did
# not show in the menu.
MENU_PALETTE = bytes.fromhex(
    "0000 0100 2a01 ff01 9201 2501 7b01 e401"
    " 5900 0301 fd00 f000 fc01 b700 5500 1700".replace(" ", ""))
TRANSPARENT_ENTRY = bytes.fromhex("e301")


def rgb333_to_888(c):
    return tuple(v * 255 // 7 for v in c)


def rgb333_to_bytes(r3, g3, b3):
    return bytes(((r3 << 5) | (g3 << 2) | (b3 >> 1), b3 & 1))


def bytes_to_rgb888(b1, b2):
    r3 = b1 >> 5
    g3 = (b1 >> 2) & 7
    b3 = ((b1 & 3) << 1) | (b2 & 1)
    return tuple(v * 255 // 7 for v in (r3, g3, b3))


def encode(src, dst, fit):
    img = Image.open(src).convert("RGB")
    if fit == "stretch":
        img = img.resize((W, H), Image.LANCZOS)
    else:
        # keep aspect ratio, centre on black
        scale = min(W / img.width, H / img.height)
        size = (max(1, round(img.width * scale)), max(1, round(img.height * scale)))
        small = img.resize(size, Image.LANCZOS)
        img = Image.new("RGB", (W, H))
        img.paste(small, ((W - size[0]) // 2, (H - size[1]) // 2))

    # Backdrop pixels (exact menu colours) keep their fixed entries.
    px = img.load()
    fixed_rgb = {rgb333_to_888(c): e for e, c in FIXED.items()}
    fixed_at = {}
    for y in range(H):
        for x in range(W):
            if px[x, y] in fixed_rgb:
                fixed_at[(x, y)] = fixed_rgb[px[x, y]]

    # Palette: the RGB333 colours the picture needs (at most 239), then
    # Floyd-Steinberg dithering onto that palette, as in the official pictures.
    rounded = img.point(lambda v: round(v * 7 / 255) * 255 // 7)
    counts = rounded.getcolors(W * H)
    counts.sort(reverse=True)
    colours = [c for _, c in counts[: len(FREE)]]
    if len(counts) > len(FREE):
        pal_img = rounded.quantize(colors=len(FREE), method=Image.Quantize.MEDIANCUT,
                                   dither=Image.Dither.NONE)
        p = pal_img.getpalette()[: 3 * len(FREE)]
        colours = [tuple(round(v * 7 / 255) * 255 // 7 for v in p[i:i + 3]) for i in range(0, len(p), 3)]
    pal_src = Image.new("P", (1, 1))
    flat = [v for c in colours for v in c]
    pal_src.putpalette(flat + [0] * (768 - len(flat)))
    q = img.quantize(palette=pal_src, dither=Image.Dither.FLOYDSTEINBERG)
    pal = flat
    used = len(colours)

    palette = bytearray(512)
    palette[0:32] = MENU_PALETTE
    palette[2 * TRANSPARENT: 2 * TRANSPARENT + 2] = TRANSPARENT_ENTRY
    for e, c in FIXED.items():
        assert palette[2 * e: 2 * e + 2] == rgb333_to_bytes(*c)
    for i in range(used):
        r, g, b = pal[3 * i: 3 * i + 3]
        e = FREE[i]
        palette[2 * e: 2 * e + 2] = rgb333_to_bytes(round(r * 7 / 255), round(g * 7 / 255), round(b * 7 / 255))

    qp = q.load()
    pixels = bytearray()
    for x in range(W):
        for y in range(H):
            pixels.append(fixed_at.get((x, y), FREE[qp[x, y]]))

    with open(dst, "wb") as f:
        f.write(palette)
        f.write(pixels)
    print(f"{dst}: {len(palette) + len(pixels)} bytes, {used} colours")


def decode(src, dst):
    data = open(src, "rb").read()
    if len(data) != 512 + W * H:
        sys.exit(f"{src}: {len(data)} bytes, expected {512 + W * H}")
    pal = [bytes_to_rgb888(data[2 * i], data[2 * i + 1]) for i in range(256)]
    img = Image.new("RGB", (W, H))
    px = img.load()
    for x in range(W):
        for y in range(H):
            idx = data[512 + x * H + y]
            px[x, y] = (255, 0, 255) if idx == TRANSPARENT else pal[idx]
    img.resize((W * 3, H * 3), Image.NEAREST).save(dst)
    print(f"{dst}: preview at 3x (transparent shown as magenta)")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-d", "--decode", action="store_true", help="show a .nxi as PNG")
    ap.add_argument("--fit", choices=["keep", "stretch"], default="keep",
                    help="keep the aspect ratio (default) or stretch to 258 x 108")
    ap.add_argument("src")
    ap.add_argument("dst")
    a = ap.parse_args()
    if a.decode:
        decode(a.src, a.dst)
    else:
        encode(a.src, a.dst, a.fit)


if __name__ == "__main__":
    main()
