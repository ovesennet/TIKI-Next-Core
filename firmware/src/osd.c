/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * osd.c - the on-screen text window. Text from FatFs is in code page 865 (Nordic);
 * the window's font has ae oe aa AE OE AA at codes 1-6 and ASCII at 20-7E.
 */
#include "osd.h"
#include "hw.h"

void osd_show(uint8_t on)
{
    OSD_SHOW = on;
}

static uint8_t glyph(uint8_t c)
{
    if (c >= 0x20 && c < 0x7F)
        return c;
    switch (c) {
    case 0x91: return 1;     /* ae */
    case 0x9B: return 2;     /* oe (o with stroke) */
    case 0x86: return 3;     /* aa (a with ring) */
    case 0x92: return 4;     /* AE */
    case 0x9D: return 5;     /* OE */
    case 0x8F: return 6;     /* AA */
    default:   return '?';
    }
}

void osd_text(uint8_t row, uint8_t col, const char *s, uint8_t width, uint8_t inv)
{
    uint8_t c;
    uint16_t a = (uint16_t)row * 64 + col;
    inv = inv ? 0x80 : 0;
    OSD_ADDR_LO = (uint8_t)a;
    OSD_ADDR_HI = (uint8_t)(a >> 8);
    while (width--) {
        c = *s ? glyph((uint8_t)*s++) : ' ';
        OSD_DATA = c | inv;
    }
}

void osd_clear(void)
{
    uint8_t r;
    for (r = 0; r < OSD_ROWS; r++)
        osd_text(r, 0, "", OSD_COLS, 0);
}
