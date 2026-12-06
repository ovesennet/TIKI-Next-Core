/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * sd.h - SD card in SPI mode (SD, SDHC, SDXC; single-block reads and writes)
 */
#ifndef SD_H
#define SD_H

#include <stdint.h>

/* card 0 or 1; returns 0 when the card is ready */
uint8_t sd_init(uint8_t card);
uint8_t sd_read(uint8_t card, uint32_t lba, uint8_t *buf);
uint8_t sd_write(uint8_t card, uint32_t lba, const uint8_t *buf);

#endif
