# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Draws the block diagram of the core on the ZX Spectrum Next KS3.

    python tools/mkarchdiagram.py [docs/images/architecture.png]

Needs Pillow and the Segoe UI font (Windows). Drawn at twice the size and
scaled down, for smooth lines and text.
"""
import sys
from PIL import Image, ImageDraw, ImageFont

S = 2                                   # drawing scale
W, H = 1900, 1070

C_TIKI = ('#DCE8F7', '#3B6EA8')         # fill, border: the Tiki-100 itself
C_SUB = ('#F4F8FD', '#7FA3CC')
C_PLAT = ('#E3F1E4', '#4A8A55')         # the Next platform
C_EXT = ('#F1EFE8', '#8A867C')          # outside the FPGA
C_LINE = '#4D4C48'
C_TEXT = '#22211F'

FONT = 'C:/Windows/Fonts/segoeui.ttf'
BOLD = 'C:/Windows/Fonts/segoeuib.ttf'


def font(size, bold=False):
    return ImageFont.truetype(BOLD if bold else FONT, size * S)


img = Image.new('RGB', (W * S, H * S), 'white')
d = ImageDraw.Draw(img)


def sc(*v):
    return [x * S for x in v]


def box(x0, y0, x1, y1, colours, title, lines=(), size=15, tsize=17, centre=False):
    fill, border = colours
    d.rounded_rectangle(sc(x0, y0, x1, y1), radius=8 * S, fill=fill, outline=border, width=2 * S)
    ft, fl = font(tsize, True), font(size)
    rows = [(title, ft)] + [(l, fl) for l in lines]
    heights = [d.textbbox((0, 0), t, font=f)[3] for t, f in rows]
    gap = 4 * S
    total = sum(heights) + gap * (len(rows) - 1)
    y = (y0 + y1) * S / 2 - total / 2 if centre or len(rows) <= 3 else y0 * S + 10 * S
    for (t, f), h in zip(rows, heights):
        w = d.textlength(t, font=f)
        d.text(((x0 + x1) * S / 2 - w / 2, y), t, font=f, fill=C_TEXT)
        y += h + gap


def head(x, y, dx, dy):
    """arrow head at (x, y) pointing along (dx, dy), a unit axis direction"""
    L, Wd = 12, 6
    px, py = -dy, dx
    pts = [(x, y), (x - dx * L + px * Wd, y - dy * L + py * Wd),
           (x - dx * L - px * Wd, y - dy * L - py * Wd)]
    d.polygon([(a * S, b * S) for a, b in pts], fill=C_LINE)


def unit(a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    n = abs(dx) + abs(dy)
    return dx / n, dy / n


def arrow(pts, both=False, label=None, lpos=None):
    d.line([(x * S, y * S) for x, y in pts], fill=C_LINE, width=2 * S, joint='curve')
    head(*pts[-1], *unit(pts[-2], pts[-1]))
    if both:
        head(*pts[0], *unit(pts[1], pts[0]))
    if label:
        f = font(13)
        x, y = lpos
        d.text((x * S, y * S), label, font=f, fill='#5F5E5A')


# title
d.text(sc(30, 18), 'TIKI-100 core on the ZX Spectrum Next KS3', font=font(26, True), fill=C_TEXT)

# the FPGA
d.rounded_rectangle(sc(330, 70, 1565, 1040), radius=14 * S, outline='#6B6A65', width=3 * S)
d.text(sc(350, 80), 'FPGA: Xilinx Artix-7 XC7A35T  (tiki100_top_ks3)', font=font(16, True), fill='#4D4C48')

# outside, left
box(30, 140, 290, 250, C_EXT, '4 MB SRAM', ['ROM, helper program,', 'drive sounds, floppy images'])
box(30, 340, 290, 440, C_EXT, 'SD cards 0 and 1', ['FAT16 / FAT32: disk images,', 'settings, print file'])
box(30, 470, 290, 540, C_EXT, 'Buttons', ['DRIVE, NMI, reset'])
box(30, 590, 290, 650, C_EXT, 'Next keyboard')
box(30, 685, 290, 745, C_EXT, 'PS/2 keyboard')
box(30, 830, 290, 890, C_EXT, '50 MHz oscillator')

# outside, right
box(1605, 390, 1870, 470, C_EXT, 'VGA')
box(1605, 480, 1870, 545, C_EXT, 'HDMI', ['picture and sound'])
box(1605, 565, 1870, 635, C_EXT, 'Audio jack, speaker')
box(1605, 800, 1870, 880, C_EXT, 'ESP Wi-Fi module')

# column A: the Next side
box(360, 140, 600, 250, C_PLAT, 'SRAM arbiter', ['ROM loader, helper, floppy', 'controller, drive sounds'])
box(360, 300, 600, 540, C_PLAT, 'Helper CPU', ['T80 at 20 MHz, TIKIHELP.BIN', '', 'SD cards (FatFs)', 'disk images', 'disk menu, key help', 'settings', 'printing to file'])
box(360, 590, 600, 750, C_PLAT, 'Keyboard', ['Next membrane scan', 'and key map', 'PS/2 receiver and key map'], centre=True)
box(360, 800, 600, 920, C_PLAT, 'Clocks', ['20 MHz: Tiki core, helper', '54.0625 MHz: video', '270.3 MHz: HDMI serializers'], centre=True)

# column B: the Tiki-100
d.rounded_rectangle(sc(660, 130, 1200, 670), radius=10 * S, fill=C_TIKI[0], outline=C_TIKI[1], width=3 * S)
d.text(sc(680, 140), 'Tiki-100 core  (rtl/tiki)', font=font(18, True), fill=C_TEXT)
d.text(sc(680, 166), 'one 20 MHz clock with clock enables', font=font(13), fill='#4D4C48')
cells = [
    ('Z80 CPU', 'T80, 4 MHz'), ('Memory', '64 KB RAM, 8 KB ROM'), ('Memory decoder', 'from the PROM'),
    ('Video', '32 KB graphics RAM'), ('Z80 CTC', 'timers, baud rates'), ('Z80 DART', 'serial A and B'),
    ('Z80 PIO', 'printer port'), ('Printer', '256-byte buffer'), ('AY-3-8912', 'sound, keyboard'),
    ('FD1767', 'floppy controller'), ('WD1010', 'hard disk card'), ('Keyboard', 'matrix columns'),
]
cw, ch, gx, gy = 160, 100, 10, 13
for i, (t, l) in enumerate(cells):
    cx = 680 + (i % 3) * (cw + gx)
    cy = 200 + (i // 3) * (ch + gy)
    box(cx, cy, cx + cw, cy + ch, C_SUB, t, [l], size=14, tsize=16, centre=True)

box(900, 790, 1200, 890, C_PLAT, 'Modem CPU', ['T80 at 10 MHz, 16 KB RAM', 'Hayes AT commands, telnet'])

# legend
lx, ly = 660, 940
for i, (c, t) in enumerate([(C_TIKI, 'Tiki-100 (rtl/tiki, rtl/common)'),
                            (C_PLAT, 'Next platform (platform/zxnext_ks3)'),
                            (C_EXT, 'Outside the FPGA')]):
    y = ly + i * 30
    d.rounded_rectangle(sc(lx, y, lx + 26, y + 20), radius=4 * S, fill=c[0], outline=c[1], width=2 * S)
    d.text(sc(lx + 36, y - 1), t, font=font(14), fill=C_TEXT)

# column C: video, sound, Wi-Fi
box(1260, 140, 1530, 240, C_PLAT, 'Video out', ['each line twice: 1440 x 576,', '50 Hz, locked to the Tiki frame'])
box(1260, 280, 1530, 345, C_PLAT, 'On-screen menu', ['text from the helper CPU'])
box(1260, 395, 1390, 465, C_PLAT, 'HDMI', ['TMDS, sound'])
box(1400, 395, 1530, 465, C_PLAT, 'VGA', ['colour pins'])
box(1260, 545, 1530, 635, C_PLAT, 'Audio', ['mix, low-pass,', 'sigma-delta DAC'])
box(1260, 690, 1530, 760, C_PLAT, 'Floppy drive sounds', ['MAME samples from the SRAM'])
box(1260, 800, 1530, 880, C_PLAT, 'ESP UART', ['serial link, receive buffer'])

# connections, left
arrow([(290, 195), (360, 195)], both=True)
arrow([(290, 390), (360, 390)], both=True, label='SPI', lpos=(298, 366))
arrow([(290, 505), (360, 505)])
arrow([(290, 620), (360, 620)])
arrow([(290, 715), (360, 715)])
arrow([(290, 860), (360, 860)])
arrow([(480, 250), (480, 300)], both=True)
arrow([(600, 195), (660, 195)], both=True)
arrow([(600, 420), (660, 420)], both=True)
arrow([(600, 670), (630, 670), (630, 640), (660, 640)])

# connections, right
arrow([(1200, 190), (1260, 190)])
arrow([(1395, 240), (1395, 280)])
arrow([(1325, 345), (1325, 395)])
arrow([(1465, 345), (1465, 395)])
arrow([(1530, 430), (1605, 430)])
arrow([(1325, 465), (1325, 512), (1605, 512)])
arrow([(1290, 545), (1290, 465)], label='sound', lpos=(1244, 492))
arrow([(1200, 590), (1260, 590)])
arrow([(1530, 600), (1605, 600)])
arrow([(1395, 690), (1395, 635)])
arrow([(1050, 670), (1050, 790)], both=True, label='DART channel A', lpos=(1060, 720))
arrow([(1200, 840), (1260, 840)], both=True)
arrow([(1530, 840), (1605, 840)], both=True)

out = sys.argv[1] if len(sys.argv) > 1 else 'docs/images/architecture.png'
img.resize((W, H), Image.LANCZOS).save(out, optimize=True)
print(out)
