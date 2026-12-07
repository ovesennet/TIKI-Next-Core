/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * hd.h - hard disk images for the Tiki's hard disk card (drives 0 and 1)
 */
#ifndef HD_H
#define HD_H

#include <stdint.h>
#include "disk.h"

#define HD_SIZE 8388608UL          /* 256 cylinders x 2 heads x 16 x 512 */

extern char    hpath[2][PATH_LEN]; /* "" = none */
extern uint8_t hwp[2];             /* write protected */

uint8_t hd_insert(uint8_t drive, const char *path);
void    hd_eject(uint8_t drive);
void    hd_set_wp(uint8_t drive, uint8_t wp);
void    hd_service(void);          /* serve a sector request, if there is one */

#endif
