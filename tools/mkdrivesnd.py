#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
"""Make DRIVESND.BIN, the floppy drive sounds for the core, from MAME's
5.25" drive samples (samples/floppy/525_*.wav in the MAME source tree,
mono 16-bit 44.1 kHz, licensed CC0 1.0).

    python tools/mkdrivesnd.py <folder with the WAVs> <DRIVESND.BIN>

Each sample is low-pass filtered (windowed sinc, 11 kHz), resampled to
25 kHz, and all are scaled by one common gain to a peak of 16000.

File layout (16-bit little-endian words):
    word 0-1   "TK" "DS" (bytes 54 4B 44 53)
    word 2     number of samples (9)
    word 3+2i  start of sample i, in 16-bit words from byte 64
    word 4+2i  length of sample i, in 16-bit words
    byte 64-   the samples, signed 16-bit, one after the other
Sample order (the player depends on it): see SAMPLES.
"""
import sys
import wave

import numpy as np

SAMPLES = [
    '525_spin_start_empty',   # 0
    '525_spin_start_loaded',  # 1
    '525_spin_empty',         # 2  (looped)
    '525_spin_loaded',        # 3  (looped)
    '525_spin_end',           # 4
    '525_step_1_1',           # 5
    '525_seek_6ms',           # 6  (looped)
    '525_seek_12ms',          # 7  (looped)
    '525_seek_20ms',          # 8  (looped)
]
RATE_IN = 44100
RATE_OUT = 25000
PEAK = 16000
HEADER = 64


def read_wav(path):
    with wave.open(path) as w:
        if w.getnchannels() != 1 or w.getsampwidth() != 2 or w.getframerate() != RATE_IN:
            raise SystemExit('%s: expected mono 16-bit 44.1 kHz' % path)
        return np.frombuffer(w.readframes(w.getnframes()), dtype='<i2').astype(np.float64)


def resample(x):
    # low-pass: windowed sinc, cut-off 11 kHz, 127 taps
    n = np.arange(-63, 64)
    fc = 11000 / RATE_IN
    h = 2 * fc * np.sinc(2 * fc * n) * np.blackman(len(n))
    y = np.convolve(x, h / h.sum(), mode='same')
    # linear interpolation at the output rate
    t = np.arange(int(len(x) * RATE_OUT / RATE_IN)) * RATE_IN / RATE_OUT
    return np.interp(t, np.arange(len(y)), y)


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    folder, out = sys.argv[1], sys.argv[2]
    data = [resample(read_wav('%s/%s.wav' % (folder, name))) for name in SAMPLES]
    gain = PEAK / max(np.abs(d).max() for d in data)
    words = [np.clip(np.round(d * gain), -32768, 32767).astype('<i2') for d in data]

    header = [0x4B54, 0x5344, len(SAMPLES)]       # "TK" "DS"
    pos = 0
    for w in words:
        header += [pos, len(w)]
        pos += len(w)
    if pos > 0xFFFF:
        raise SystemExit('too long: %d words' % pos)
    head = np.array(header, dtype='<u2').tobytes().ljust(HEADER, b'\0')
    with open(out, 'wb') as f:
        f.write(head)
        for w in words:
            f.write(w.tobytes())
    for name, w in zip(SAMPLES, words):
        print('%-22s %6d samples, %4d ms' % (name, len(w), len(w) * 1000 // RATE_OUT))
    print('%s: %d bytes, gain %.3f' % (out, HEADER + 2 * pos, gain))


if __name__ == '__main__':
    main()
