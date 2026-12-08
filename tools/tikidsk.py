#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""tikidsk.py - make Tiki-100 floppy images and put CP/M files on them.

The images are raw sector dumps, as used by the core, TIKIEMUL and MAME.
Geometry by image size (as in the Tiki-Elite port's dsk-addfile.py, which
was checked against what TIKO's own KAT reports):

  size   tracks sides  sectors  reserved  block  dir     block numbers
  200K   40     1      10 x 512 1 track   1 KB   64      8 bit
  400K   40     2      10 x 512 1 track   2 KB   128     8 bit
  800K   80     2      10 x 512 1 track   2 KB   128     16 bit

(The 90K single-density format is not handled: it interleaves its sectors.)
The reserved track (the boot track) of a new image is left blank (E5), so a
new image is a data disk: TIKO reads it in any drive but cannot boot from it.

Usage:
  python tools/tikidsk.py new  IMAGE.DSK [--size 200|400|800]
  python tools/tikidsk.py add  IMAGE.DSK HOSTFILE [--name NAME.EXT]
  python tools/tikidsk.py list IMAGE.DSK
  python tools/tikidsk.py get  IMAGE.DSK NAME.EXT OUTFILE
"""
import argparse
import os
import sys

EMPTY = 0xE5
RECORD = 128

# size in bytes -> (reserved bytes, block size, directory entries, 16-bit)
GEOMETRY = {
    200 * 1024: (1 * 1 * 10 * 512, 1024, 64, False),
    400 * 1024: (1 * 2 * 10 * 512, 2048, 128, False),
    800 * 1024: (1 * 2 * 10 * 512, 2048, 128, True),
}


class Disk:
    def __init__(self, data):
        if len(data) not in GEOMETRY:
            raise SystemExit("unknown image size %d (want 200K, 400K or 800K)" % len(data))
        self.data = bytearray(data)
        self.res, self.bsize, self.ndir, self.wide = GEOMETRY[len(data)]
        self.nblocks = (len(data) - self.res) // self.bsize
        self.dirblocks = (self.ndir * 32 + self.bsize - 1) // self.bsize
        self.ptrs = 8 if self.wide else 16              # block numbers per entry
        self.recs_per_entry = self.ptrs * self.bsize // RECORD

    def entry(self, i):
        off = self.res + 32 * i
        return off, self.data[off:off + 32]

    def blocks_of(self, e):
        out = []
        for k in range(self.ptrs):
            b = e[16 + 2 * k] | (e[17 + 2 * k] << 8) if self.wide else e[16 + k]
            if b:
                out.append(b)
        return out

    @staticmethod
    def name_bytes(name):
        base, _, ext = name.upper().partition(".")
        if not base or len(base) > 8 or len(ext) > 3:
            raise SystemExit("bad CP/M file name %r" % name)
        return (base.ljust(8) + ext.ljust(3)).encode("ascii")

    def files(self):
        """{name: [(extent number, entry)]} for user area 0..15."""
        out = {}
        for i in range(self.ndir):
            _, e = self.entry(i)
            if e[0] == EMPTY or e[0] > 15:
                continue
            raw = bytes(c & 0x7F for c in e[1:12])
            name = raw[:8].decode("ascii").rstrip() + "." + raw[8:].decode("ascii").rstrip()
            ext_no = (e[14] << 5) | (e[12] & 0x1F)
            out.setdefault(name, []).append((ext_no, i))
        return out

    def delete(self, name):
        want = self.name_bytes(name)
        for i in range(self.ndir):
            off, e = self.entry(i)
            if e[0] != EMPTY and e[0] <= 15 and bytes(c & 0x7F for c in e[1:12]) == want:
                self.data[off] = EMPTY

    def add(self, name, content):
        self.delete(name)
        used = set(range(self.dirblocks))
        for i in range(self.ndir):
            _, e = self.entry(i)
            if e[0] != EMPTY:
                used.update(self.blocks_of(e))
        free = [b for b in range(self.nblocks) if b not in used]
        records = max(1, (len(content) + RECORD - 1) // RECORD)
        nblk = (records * RECORD + self.bsize - 1) // self.bsize
        nent = (nblk + self.ptrs - 1) // self.ptrs
        slots = [i for i in range(self.ndir) if self.entry(i)[1][0] == EMPTY]
        if len(free) < nblk:
            raise SystemExit("disk full: %s needs %d blocks, %d free" % (name, nblk, len(free)))
        if len(slots) < nent:
            raise SystemExit("directory full")
        padded = bytes(content) + b"\x1A" * (nblk * self.bsize - len(content))
        blocks = free[:nblk]
        for k, b in enumerate(blocks):
            off = self.res + b * self.bsize
            self.data[off:off + self.bsize] = padded[k * self.bsize:(k + 1) * self.bsize]
        for n in range(nent):
            first = n * self.recs_per_entry
            count = min(self.recs_per_entry, records - first)
            last = first + count - 1                  # last record in this entry
            ext_no = last // RECORD                   # its logical extent
            e = bytearray(32)
            e[1:12] = self.name_bytes(name)
            e[12] = ext_no & 0x1F
            e[14] = ext_no >> 5
            e[15] = last % RECORD + 1                 # records in that extent
            mine = blocks[n * self.ptrs:(n + 1) * self.ptrs]
            for k, b in enumerate(mine):
                if self.wide:
                    e[16 + 2 * k] = b & 0xFF
                    e[17 + 2 * k] = b >> 8
                else:
                    e[16 + k] = b
            off = self.res + 32 * slots[n]
            self.data[off:off + 32] = e

    def get(self, name):
        ents = self.files().get(name.upper())
        if not ents:
            raise SystemExit("%s not on the disk" % name)
        out = bytearray()
        for ext_no, i in sorted(ents):
            _, e = self.entry(i)
            ex_in_entry = ext_no % (self.recs_per_entry // RECORD)
            records = ex_in_entry * RECORD + e[15]
            for b in self.blocks_of(e):
                off = self.res + b * self.bsize
                out += self.data[off:off + self.bsize]
            out = out[:len(out) - (len(self.blocks_of(e)) * self.bsize - records * RECORD)]
        return bytes(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("new")
    p.add_argument("image")
    p.add_argument("--size", type=int, choices=(200, 400, 800), default=400)
    p = sub.add_parser("add")
    p.add_argument("image")
    p.add_argument("hostfile")
    p.add_argument("--name")
    p = sub.add_parser("list")
    p.add_argument("image")
    p = sub.add_parser("get")
    p.add_argument("image")
    p.add_argument("name")
    p.add_argument("outfile")
    a = ap.parse_args()

    if a.cmd == "new":
        with open(a.image, "wb") as f:
            f.write(bytes([EMPTY]) * (a.size * 1024))
        print("%s: blank %dK data disk" % (a.image, a.size))
        return 0

    with open(a.image, "rb") as f:
        disk = Disk(f.read())
    if a.cmd == "add":
        name = a.name or os.path.basename(a.hostfile)
        with open(a.hostfile, "rb") as f:
            disk.add(name, f.read())
        with open(a.image, "wb") as f:
            f.write(disk.data)
        print("%s: added %s" % (a.image, name.upper()))
    elif a.cmd == "list":
        for name, ents in sorted(disk.files().items()):
            size = 0
            for ext_no, i in ents:
                _, e = disk.entry(i)
                size += len(disk.blocks_of(e)) * disk.bsize
            print("%-12s %5dK" % (name, size // 1024))
    elif a.cmd == "get":
        with open(a.outfile, "wb") as f:
            f.write(disk.get(a.name))
    return 0


if __name__ == "__main__":
    sys.exit(main())
