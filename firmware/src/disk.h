/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * disk.h - disk images for the Tiki's drives A and B
 */
#ifndef DISK_H
#define DISK_H

#include <stdint.h>

#define PATH_LEN 128

extern uint32_t dsize[2];          /* image size, 0 = no image */
extern char     dpath[2][PATH_LEN];/* "0:/TIKI100/A.DSK", "" = none */
extern uint8_t  dwp[2];            /* write protected */
extern uint8_t  dro[2];            /* the file is read-only */
extern uint8_t  card_ok[2];        /* card mounted (volume 0: / 1:) */
extern uint8_t  card_st[2];        /* CARD_NONE, CARD_FAT or CARD_NOFAT */
#define CARD_NONE  0               /* no card, or it does not answer */
#define CARD_FAT   1               /* FAT16 / FAT32, mounted */
#define CARD_NOFAT 2               /* a card, but no FAT volume (e.g. exFAT) */
extern uint8_t  cfg_card;          /* card with the settings file */
extern uint8_t  boot_card;         /* card the core was started from: C:, the other is D: */
extern uint8_t  snd_drive;         /* floppy drive sounds on (default) */
extern uint8_t  pr_sync;           /* printer port sync cable on (default) */
extern uint8_t  pr_file;           /* printing to a file on (off by default) */

uint8_t  size_ok(uint32_t size);
void     disk_start(void);                 /* mount cards, load settings, insert images */
uint8_t  disk_insert(uint8_t drive, const char *path);
void     disk_eject(uint8_t drive);
void     disk_set_wp(uint8_t drive, uint8_t wp);
uint16_t disk_write_back(uint8_t drive);
void     cfg_set(uint8_t snd, uint8_t sync, uint8_t prn); /* the settings to the hardware;
                                                     printing turns the sync cable off */
uint8_t  settings_save(void);                /* FR_OK, or the FatFs error */

#endif
