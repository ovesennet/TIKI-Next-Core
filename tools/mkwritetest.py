#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Make a 400K Tiki-100 test disk whose boot sector writes a sector.

    python tools/mkwritetest.py out.dsk [--expect expected.dsk]

The monitor ROM loads the boot sector (track 0, sector 1) and runs it. The
code here uses only relative jumps and I/O, so it runs wherever it is
loaded, and leaves the system register (drive 0, motor on, double density)
as the monitor set it:
    seek to track 2, write sector 3 on side 0 with the bytes 5A 5B 5C ...
    (512 bytes, wrapping), then loop forever.
The rest of the disk is E5. --expect also writes the image as it must look
afterwards, for checking the image file that was written back.
"""
import argparse

TRACK, SECTOR, FIRST = 2, 3, 0x5A
SIZE = 409600                      # 40 tracks, 2 sides, 10 x 512


def assemble():
    code = []
    labels = {}
    fixups = []                    # (position of offset byte, label)

    def emit(*b):
        code.extend(b)

    def label(name):
        labels[name] = len(code)

    def jr(op, name):              # JR / JR cc to a label
        emit(op, 0)
        fixups.append((len(code) - 1, name))

    emit(0xF3)                                 # DI
    emit(0x3E, TRACK, 0xD3, 0x13)              # LD A,2 / OUT (13),A   data = target
    emit(0x3E, 0x18, 0xD3, 0x10)               # LD A,18 / OUT (10),A  seek, head load
    label('seek')
    emit(0xDB, 0x10, 0xE6, 0x01)               # IN A,(10) / AND 1
    jr(0x20, 'seek')                           # JR NZ,seek            busy
    emit(0x3E, SECTOR, 0xD3, 0x12)             # LD A,3 / OUT (12),A
    emit(0x3E, 0xA0, 0xD3, 0x10)               # LD A,A0 / OUT (10),A  write sector, side 0
    emit(0x06, FIRST)                          # LD B,5A
    label('loop')
    emit(0xDB, 0x10)                           # IN A,(10)
    emit(0xCB, 0x4F)                           # BIT 1,A               DRQ?
    jr(0x28, 'nodrq')                          # JR Z,nodrq
    emit(0x78, 0xD3, 0x13, 0x04)               # LD A,B / OUT (13),A / INC B
    jr(0x18, 'loop')                           # JR loop
    label('nodrq')
    emit(0xE6, 0x01)                           # AND 1                 busy?
    jr(0x20, 'loop')                           # JR NZ,loop
    label('done')
    jr(0x18, 'done')                           # JR done

    for pos, name in fixups:
        off = labels[name] - (pos + 1)
        assert -128 <= off < 128
        code[pos] = off & 0xFF
    return bytes(code)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('out')
    ap.add_argument('--expect')
    args = ap.parse_args()

    img = bytearray([0xE5]) * SIZE
    code = assemble()
    img[0:len(code)] = code
    open(args.out, 'wb').write(img)

    if args.expect:
        off = ((TRACK * 2 + 0) * 10 + SECTOR - 1) * 512
        for i in range(512):
            img[off + i] = (FIRST + i) & 0xFF
        open(args.expect, 'wb').write(img)
    print('%s: %d bytes of boot code, writes track %d sector %d at offset %d' %
          (args.out, len(code), TRACK, SECTOR, ((TRACK * 2) * 10 + SECTOR - 1) * 512))


if __name__ == '__main__':
    main()
