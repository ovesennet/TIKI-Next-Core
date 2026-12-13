/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * osd.h - the on-screen text window (48 x 24 characters, see osd_text.vhd)
 */
#ifndef OSD_H
#define OSD_H

#include <stdint.h>

#define OSD_COLS 48
#define OSD_ROWS 24

void osd_show(uint8_t on);
void osd_clear(void);
/* text at row/col, padded with spaces or cut to width; inv = cursor bar */
void osd_text(uint8_t row, uint8_t col, const char *s, uint8_t width, uint8_t inv);

#endif
