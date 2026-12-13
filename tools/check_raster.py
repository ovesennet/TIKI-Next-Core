#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Check pictures from the printer port sync test (sim/run_tb_raster.ps1).

Each picture is a P3 or P6 PPM of the Tiki's 1024 x 256 picture, in which
every line should be a single colour and each line's RRRGGGBB value one more
than the line above (the test ROM's interrupt routine writes colour = line
counter + phase). Prints the colour of the first line and fails on the first
line that breaks the rule.

Usage: check_raster.py pic.ppm [...]
"""
import sys


def read_ppm(path):
    data = open(path, 'rb').read()
    toks, pos = [], 0
    magic = data[:2]
    # header: magic, width, height, maxval
    parts = []
    i = 2
    while len(parts) < 3:
        while data[i:i + 1].isspace():
            i += 1
        if data[i:i + 1] == b'#':
            while data[i:i + 1] not in (b'\n', b''):
                i += 1
            continue
        j = i
        while not data[j:j + 1].isspace():
            j += 1
        parts.append(int(data[i:j]))
        i = j
    w, h, maxv = parts
    if magic == b'P6':
        px = list(data[i + 1:i + 1 + w * h * 3])
    else:
        px = [int(t) for t in data[i:].split()]
    return w, h, maxv, px


def to_rgb332(r, g, b, maxv):
    return (round(r * 7 / maxv) << 5) | (round(g * 7 / maxv) << 2) | round(b * 3 / maxv)


def check(path):
    w, h, maxv, px = read_ppm(path)
    prev = None
    first = None
    for y in range(h):
        row = px[y * w * 3:(y + 1) * w * 3]
        cols = {tuple(row[x * 3:x * 3 + 3]) for x in range(w)}
        if len(cols) != 1:
            print(f'{path}: line {y} has {len(cols)} colours')
            return False
        c = to_rgb332(*next(iter(cols)), maxv)
        if prev is not None and c != (prev + 1) & 0xFF:
            print(f'{path}: line {y} colour {c:02X} after {prev:02X}')
            return False
        if first is None:
            first = c
        prev = c
    print(f'{path}: {h} lines, colours {first:02X}..{prev:02X}, one step per line: ok')
    return True


ok = all([check(p) for p in sys.argv[1:]]) and len(sys.argv) > 1
sys.exit(0 if ok else 1)
