#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Make a 400K Tiki-100 test disk whose boot sector prints a line.

    python tools/mkprinttest.py out.dsk [--expect expected.txt]

The monitor ROM loads the boot sector (track 0, sector 1) and runs it. The
code sets up the PIO and prints each character exactly as TIKO 4.01's
printer routine (LST:) does:

    port B bit mode, bits 7-4 in, 3-0 out (CF, F0); port A output (0F);
    OUT (09),07
    per character: wait while BUSY (port B bit 5), stop if NO PAPER (bit 6),
    OUT (08),char, OUT (09),07 / 06 / 07 (STRB low for one write)

It prints ESC E (an Epson command, to be dropped), "Hei [\\]{|}!" and CR LF,
then loops forever. The code is inline (no CALL), so it runs wherever it is
loaded. --expect writes the print file as it must look afterwards: the
job alone (it replaces the file), with the Norwegian letters as UTF-8.
"""
import argparse

SIZE = 409600                      # 40 tracks, 2 sides, 10 x 512
TEXT = b'\x1bEHei [\\]{|}!\r\n'


def assemble():
    code = []
    fixups = []
    labels = {}

    def emit(*b):
        code.extend(b)

    emit(0xF3)                                  # DI
    emit(0x3E, 0xCF, 0xD3, 0x0B)                # port B: bit mode
    emit(0x3E, 0xF0, 0xD3, 0x0B)                # bits 7-4 in, 3-0 out
    emit(0x3E, 0x0F, 0xD3, 0x0A)                # port A: output
    emit(0x3E, 0x07, 0xD3, 0x09)                # STRB high
    for i, c in enumerate(TEXT):
        wait = len(code)
        emit(0xDB, 0x09, 0xE6, 0x60, 0xFE, 0x40)    # IN A,(09) / AND 60 / CP 40
        emit(0x38, 0x02, 0x18, 0xFE)                # JR C,+2 / JR $ (no paper: stop)
        emit(0xB7, 0x20, (wait - (len(code) + 2)) & 0xFF)   # OR A / JR NZ,wait
        emit(0x3E, c, 0xD3, 0x08)                   # the character
        emit(0x3E, 0x07, 0xD3, 0x09)
        emit(0x3E, 0x06, 0xD3, 0x09)                # STRB low
        emit(0x3E, 0x07, 0xD3, 0x09)                # STRB high
    labels['stop'] = len(code)
    emit(0x18, 0xFE)                            # JR $ (stop here)

    for pos, name in fixups:
        off = labels[name] - (pos + 1)
        assert -128 <= off < 128, off
        code[pos] = off & 0xFF
    assert len(code) <= 512, len(code)
    return bytes(code)


def expected():
    t = TEXT[2:].decode('ascii')               # ESC E dropped
    t = t.translate(str.maketrans('[\\]{|}', 'ÆØÅæøå'))
    return t.encode('utf-8')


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
        open(args.expect, 'wb').write(expected())
    print('%s: %d bytes of boot code, prints %d bytes' % (args.out, len(code), len(TEXT)))


if __name__ == '__main__':
    main()
