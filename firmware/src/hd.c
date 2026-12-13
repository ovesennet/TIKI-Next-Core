/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * hd.c - hard disk images for the Tiki's hard disk card.
 *
 * An 8 MB image is too big for the SRAM, so it stays on the SD card and is
 * used one sector at a time. The card's controller (tiki_hdc) asks for a
 * 512-byte block of a drive's image and is busy until the helper is done:
 *   read   the block is read from the file into the controller's buffer
 *   write  the controller's buffer is written into the file's block
 * The Tiki's ROM waits as long as the controller is busy.
 *
 * Each image gets a FatFs fast-seek table when it is inserted. A file in
 * more than HD_FRAGS pieces is refused. A file in one piece (an 8 MB file
 * copied to a card nearly always is) is then used without FatFs: block n is
 * card block lba0 + n, read and written with sd_read / sd_write. That saves
 * a few milliseconds per sector over f_lseek + f_read, whose 32-bit
 * arithmetic is slow on the Z80. Other files go through FatFs, which finds a
 * block from the table without reading FAT sectors.
 */
#include <string.h>
#include "hd.h"
#include "hw.h"
#include "ff.h"
#include "sd.h"

#define HD_FRAGS 15                 /* table: 1 + 2 per piece + 1 */

char    hpath[2][PATH_LEN];
uint8_t hwp[2];
static uint8_t hro[2];              /* the file is read-only */
static uint8_t mounted;             /* bit per drive */
static FIL     hfile[2];
static DWORD   clmt[2][2 * HD_FRAGS + 2];
static uint8_t sbuf[512];
static DWORD   lba0[2];             /* first card block of a file in one piece, else 0 */
static uint8_t card[2];             /* the card the file is on */

uint8_t hd_insert(uint8_t drive, const char *path)
{
    FIL *f = &hfile[drive];
    uint8_t ro = 0;

    hd_eject(drive);
    dbg_puts("HD");
    DEBUG_OUT = '0' + drive;
    dbg_puts(": ");
    dbg_puts(path);
    if (f_open(f, path, FA_READ | FA_WRITE) != FR_OK) {
        if (f_open(f, path, FA_READ) != FR_OK) {
            dbg_puts(": not found\n");
            return 1;
        }
        ro = 1;
    }
    if (f_size(f) != HD_SIZE) {
        dbg_puts(": wrong size\n");
        f_close(f);
        return 2;
    }
    clmt[drive][0] = 2 * HD_FRAGS + 2;
    f->cltbl = clmt[drive];
    if (f_lseek(f, CREATE_LINKMAP) != FR_OK) {
        dbg_puts(": too fragmented\n");
        f_close(f);
        return 3;
    }
    /* in one piece: the table is { 4, clusters, first cluster, 0 } */
    lba0[drive] = 0;
    card[drive] = f->obj.fs->pdrv;
    if (clmt[drive][0] == 4)
        lba0[drive] = f->obj.fs->database + (clmt[drive][2] - 2) * f->obj.fs->csize;
    hro[drive] = ro;
    hwp[drive] = ro;
    strncpy(hpath[drive], path, PATH_LEN - 1);
    hpath[drive][PATH_LEN - 1] = 0;
    mounted |= 1 << drive;
    HD_MOUNT = mounted;
    dbg_puts(lba0[drive] ? ": one piece" : ": in pieces");
    dbg_puts(ro ? ", read-only\n" : "\n");
    return 0;
}

void hd_eject(uint8_t drive)
{
    hd_service();                   /* finish a request for it first */
    if (mounted & (1 << drive)) {
        mounted &= ~(1 << drive);
        HD_MOUNT = mounted;
        f_close(&hfile[drive]);
    }
    hwp[drive] = 0;
    hro[drive] = 0;
    hpath[drive][0] = 0;
}

void hd_set_wp(uint8_t drive, uint8_t wp)
{
    if (mounted & (1 << drive))
        hwp[drive] = wp || hro[drive];
}

/* 512 bytes to / from the controller's buffer (port 74) with OTIR / INIR;
   a C loop here was most of the time a sector took */
static void buf_out512(const uint8_t *buf) __naked
{
    (void)buf;
    __asm
        ld   c, #0x74
        ld   b, #0
        otir
        otir
        ret
    __endasm;
}

static void buf_in512(uint8_t *buf) __naked
{
    (void)buf;
    __asm
        ld   c, #0x74
        ld   b, #0
        inir
        inir
        ret
    __endasm;
}

static uint8_t hd_read(uint8_t d, uint16_t block)
{
    FIL *f = &hfile[d];
    UINT n;
    if (lba0[d]) {
        if (sd_read(card[d], lba0[d] + block, sbuf))
            return 1;
    } else if (f_lseek(f, (FSIZE_t)block * 512) != FR_OK ||
               f_read(f, sbuf, 512, &n) != FR_OK || n != 512) {
        return 1;
    }
    HD_BUF_RST = 0;
    buf_out512(sbuf);
    return 0;
}

static uint8_t hd_write(uint8_t d, uint16_t block)
{
    FIL *f = &hfile[d];
    UINT n;
    HD_BUF_RST = 0;
    buf_in512(sbuf);
    if (lba0[d])
        return sd_write(card[d], lba0[d] + block, sbuf) ? 1 : 0;
    if (f_lseek(f, (FSIZE_t)block * 512) != FR_OK ||
        f_write(f, sbuf, 512, &n) != FR_OK || n != 512)
        return 1;
    return 0;
}

void hd_service(void)
{
    uint8_t r = HD_REQ, d, err = 1;
    uint16_t block;

    if (!(r & 3))
        return;
    d = (r >> 2) & 1;
    block = HD_BLK_LO | ((uint16_t)HD_BLK_HI << 8);
    if (mounted & (1 << d)) {
        if (r & 1)
            err = hd_read(d, block);
        else if (!hwp[d])
            err = hd_write(d, block);
    }
    HD_REQ = err;                   /* done */
}
