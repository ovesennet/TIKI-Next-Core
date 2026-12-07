#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Build a small SD card image for simulation: an MBR with one FAT16
partition holding the given files (folders and long file names allowed).

    python tools/mkfatimg.py out.img [--size-mb 16] PATH=HOSTFILE ...

PATH is the path on the card, e.g. TIKI100/A.DSK or "Disks/TIKO kjerne.dsk".
Names that are not plain upper-case 8.3 names get long-name (LFN) entries
and a ~1 short name, as Windows does (short names in code page 850, as on
a Norwegian Windows: ae oe aa are kept). FAT16 keeps the image small (FAT32
needs at least 32 MB); FatFs reads both the same way.
"""
import argparse
import struct

SECTOR = 512
SPC = 4                      # sectors per cluster (2 KB)
ROOT_ENTRIES = 512
PART_START = 64              # first sector of the partition


def short_name(name, used):
    """8.3 name (11 bytes) and whether a long name entry is needed."""
    base, dot, ext = name.rpartition('.')
    if not dot:
        base, ext = name, ''
    def oem(c):
        try:
            c.encode('cp850')
            return True
        except UnicodeEncodeError:
            return False
    legal = lambda s: ''.join(c for c in s.upper()
                              if (c.isalnum() or c in '_-~!#$%&()@^{}') and oem(c))
    plain = (name == name.upper() and len(base) <= 8 and len(ext) <= 3 and
             legal(base) == base and legal(ext) == ext and base != '')
    b, e = legal(base), legal(ext)[:3]
    if plain:
        return (b.ljust(8) + e.ljust(3)).encode('cp850'), False
    for n in range(1, 100):
        tail = '~%d' % n
        s = (b[:8 - len(tail)] + tail).ljust(8) + e.ljust(3)
        if s not in used:
            used.add(s)
            return s.encode('cp850'), True
    raise ValueError('too many similar names')


def lfn_entries(name, short):
    csum = 0
    for c in short:
        csum = (((csum & 1) << 7) + (csum >> 1) + c) & 0xFF
    chars = [ord(c) for c in name] + [0]
    while len(chars) % 13:
        chars.append(0xFFFF)
    parts = [chars[i:i + 13] for i in range(0, len(chars), 13)]
    out = []
    for i, p in enumerate(parts):
        seq = i + 1 + (0x40 if i == len(parts) - 1 else 0)
        e = bytes([seq]) + b''.join(struct.pack('<H', c) for c in p[0:5])
        e += bytes([0x0F, 0, csum]) + b''.join(struct.pack('<H', c) for c in p[5:11])
        e += b'\0\0' + b''.join(struct.pack('<H', c) for c in p[11:13])
        out.append(e)
    return list(reversed(out))


def dir_entry(short, attr, cluster, size):
    return short + struct.pack('<BBBHHHHHHHL', attr, 0, 0, 0, 0x2C21, 0x5A21, 0,
                               0x0000, 0x5A21, cluster, size)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('out')
    ap.add_argument('--size-mb', type=int, default=16)
    ap.add_argument('files', nargs='*', help='PATH=HOSTFILE')
    args = ap.parse_args()

    total = args.size_mb * 1024 * 1024 // SECTOR
    vol = total - PART_START
    root_secs = ROOT_ENTRIES * 32 // SECTOR
    fat_secs = 1
    while True:
        data = vol - 1 - 2 * fat_secs - root_secs
        clusters = data // SPC
        need = ((clusters + 2) * 2 + SECTOR - 1) // SECTOR
        if need <= fat_secs:
            break
        fat_secs = need
    assert 4085 <= clusters < 65525, 'not a FAT16 size'

    img = bytearray(total * SECTOR)
    fat = [0] * (clusters + 2)
    fat[0], fat[1] = 0xFFF8, 0xFFFF
    next_cl = [2]
    data_start = PART_START + 1 + 2 * fat_secs + root_secs

    def alloc(nbytes):
        n = max(1, (nbytes + SPC * SECTOR - 1) // (SPC * SECTOR))
        first = next_cl[0]
        for i in range(n):
            fat[first + i] = first + i + 1 if i < n - 1 else 0xFFFF
        next_cl[0] += n
        assert next_cl[0] <= clusters + 2, 'card image full'
        return first, n

    def cl_offset(cl):
        return (data_start + (cl - 2) * SPC) * SECTOR

    # tree: dict name -> dict (folder) or host path (file)
    tree = {}
    for spec in args.files:
        path, host = spec.split('=', 1)
        parts = path.replace('\\', '/').strip('/').split('/')
        node = tree
        for p in parts[:-1]:
            node = node.setdefault(p, {})
        node[parts[-1]] = host

    def write_dir(node, cluster, parent):
        entries = []
        if cluster:
            entries.append(dir_entry(b'.          ', 0x10, cluster, 0))
            entries.append(dir_entry(b'..         ', 0x10, parent, 0))
        used = set()
        for name, val in node.items():
            short, need_lfn = short_name(name, used)
            if need_lfn:
                entries += lfn_entries(name, short)
            if isinstance(val, dict):
                sub, _ = alloc(SPC * SECTOR)
                write_dir(val, sub, cluster)
                entries.append(dir_entry(short, 0x10, sub, 0))
            else:
                content = open(val, 'rb').read()
                first, _ = alloc(len(content))
                img[cl_offset(first):cl_offset(first) + len(content)] = content
                entries.append(dir_entry(short, 0x20, first, len(content)))
        raw = b''.join(entries)
        if cluster:
            assert len(raw) <= SPC * SECTOR, 'folder too big for one cluster'
            img[cl_offset(cluster):cl_offset(cluster) + len(raw)] = raw
        else:
            assert len(raw) <= ROOT_ENTRIES * 32, 'root folder full'
            off = (PART_START + 1 + 2 * fat_secs) * SECTOR
            img[off:off + len(raw)] = raw

    write_dir(tree, 0, 0)

    # boot sector
    bs = bytearray(SECTOR)
    bs[0:3] = b'\xEB\x3C\x90'
    bs[3:11] = b'MKFATIMG'
    struct.pack_into('<HBHBHHBHHHLL', bs, 11, SECTOR, SPC, 1, 2, ROOT_ENTRIES,
                     vol if vol < 65536 else 0, 0xF8, fat_secs, 63, 255,
                     PART_START, vol if vol >= 65536 else 0)
    struct.pack_into('<BBBL11s8s', bs, 36, 0x80, 0, 0x29, 0x12345678,
                     b'TIKI SIM   ', b'FAT16   ')
    bs[510:512] = b'\x55\xAA'
    img[PART_START * SECTOR:(PART_START + 1) * SECTOR] = bs

    fat_bytes = b''.join(struct.pack('<H', v) for v in fat)
    for i in range(2):
        off = (PART_START + 1 + i * fat_secs) * SECTOR
        img[off:off + len(fat_bytes)] = fat_bytes

    # MBR with one FAT16 (LBA) partition
    mbr = bytearray(SECTOR)
    struct.pack_into('<B3sB3sLL', mbr, 446, 0, b'\0\x02\0', 0x0E, b'\xFE\xFF\xFF',
                     PART_START, vol)
    mbr[510:512] = b'\x55\xAA'
    img[0:SECTOR] = mbr

    open(args.out, 'wb').write(img)
    print('%s: %d MB, FAT16, %d clusters of %d bytes, %d used' %
          (args.out, args.size_mb, clusters, SPC * SECTOR, next_cl[0] - 2))


if __name__ == '__main__':
    main()
