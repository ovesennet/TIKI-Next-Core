#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Make the cores-menu picture (258 x 108) in the style of the official
Next pictures (QL, Next): the machine on the menu's own blue backdrop, with a
darker "table" from row 81 and a soft shadow under the machine.

Input is either
  - a PNG with a transparent background (the machine already cut out), which
    gives the best result, or
  - a photo of the machine on a plain blue background. The blue is removed by
    colour (only blue connected to the edge of the photo). Parts of the
    machine that reflect the blue can be lost, so check the result.
The machine is cut to its bounding box, scaled to fit and placed standing on
the table line.

  python tools/make_core_picture.py photo.jpg picture.png
  python tools/mknxi.py picture.png platform/zxnext_ks3/sdcard/machines/tiki100/core.nxi
"""

import argparse

from PIL import Image, ImageDraw, ImageFilter

W, H = 258, 108
TABLE_Y = 81                  # first row of the dark "table", as in the QL/Next pictures
BACK = (36, 36, 109)          # menu entry 5 (RGB333 1,1,3), see mknxi.py
TABLE = (0, 0, 72)            # menu entry 1 (RGB333 0,0,2)
SHADOW = (0, 0, 0)            # shadow on the table


def machine_mask(img, blue_margin):
    """255 where the pixel belongs to the machine, 0 for the blue background.

    Only blue areas connected to the edge of the photo count as background,
    so blue parts of the machine itself (the TIKI 100 badge) are kept.
    """
    blue = Image.new("L", img.size, 0)
    src = img.load()
    b_px = blue.load()
    for y in range(img.height):
        for x in range(img.width):
            r, g, b = src[x, y]
            if b > r + blue_margin and b > 90:
                b_px[x, y] = 255
    blue = blue.filter(ImageFilter.MedianFilter(5))
    # flood fill the background from every blue pixel on the border
    w, h = img.size
    border = [(x, 0) for x in range(w)] + [(x, h - 1) for x in range(w)] +              [(0, y) for y in range(h)] + [(w - 1, y) for y in range(h)]
    for p in border:
        if blue.getpixel(p) == 255:
            ImageDraw.floodfill(blue, p, 128)
    mask = blue.point(lambda v: 0 if v == 128 else 255)
    # keep only the machine: the part connected to the centre of the photo
    ImageDraw.floodfill(mask, (w // 2, h // 2), 200)
    return mask.point(lambda v: 255 if v == 200 else 0)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("photo")
    ap.add_argument("out")
    ap.add_argument("--blue-margin", type=int, default=40,
                    help="how much bluer than red a pixel must be to count as background (default 40)")
    ap.add_argument("--width", type=int, default=230, help="machine width in the picture (default 230)")
    ap.add_argument("--sink", type=int, default=12,
                    help="rows of the machine below the table line (default 12)")
    a = ap.parse_args()

    src = Image.open(a.photo)
    if src.mode in ("RGBA", "LA", "PA") or "transparency" in src.info:
        # already cut out: use the alpha channel as the mask
        rgba = src.convert("RGBA")
        mask = rgba.getchannel("A").point(lambda v: 255 if v >= 128 else 0)
        photo = rgba.convert("RGB")
    else:
        photo = src.convert("RGB")
        mask = machine_mask(photo, a.blue_margin)
    box = mask.getbbox()
    photo, mask = photo.crop(box), mask.crop(box)

    # Everything is drawn at SS times the final size and then box-filtered
    # down, so the machine's edge and the shadow blend smoothly into the
    # backdrop. The box filter keeps flat backdrop areas exactly at the menu
    # colours (the table line is on a block boundary).
    SS = 4
    bottom = min(H - 2, TABLE_Y + a.sink)
    scale = min(a.width / photo.width, (bottom - 3) / photo.height)
    size = (round(photo.width * scale), round(photo.height * scale))
    big = (size[0] * SS, size[1] * SS)
    photo = photo.resize(big, Image.LANCZOS)
    # soft edge: smooth the hard cut-out before scaling
    mask = mask.filter(ImageFilter.GaussianBlur(max(1, mask.width // 400)))
    mask = mask.resize(big, Image.LANCZOS)

    pic = Image.new("RGB", (W * SS, H * SS), BACK)
    pic.paste(TABLE, (0, TABLE_Y * SS, W * SS, H * SS))

    x0 = (W - size[0]) // 2 * SS
    y0 = (bottom - size[1]) * SS

    # shadow: the machine's outline, moved down and right, blurred, on the table only
    shadow = Image.new("L", pic.size, 0)
    shadow.paste(mask, (x0 + 3 * SS, y0 + 4 * SS))
    shadow = shadow.filter(ImageFilter.GaussianBlur(2 * SS))
    table_only = Image.new("L", pic.size, 0)
    table_only.paste(255, (0, TABLE_Y * SS, W * SS, H * SS))
    shadow = Image.composite(shadow, Image.new("L", pic.size, 0), table_only)
    pic.paste(SHADOW, (0, 0), shadow.point(lambda v: v * 3 // 4))

    pic.paste(photo, (x0, y0), mask)
    pic = pic.resize((W, H), Image.BOX)
    pic.save(a.out)
    print(f"{a.out}: machine {size[0]} x {size[1]} at ({x0 // SS}, {y0 // SS})")


if __name__ == "__main__":
    main()
