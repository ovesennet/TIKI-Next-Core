/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * diskio.c - FatFs disk I/O layer on top of sd.c. One drive: the card
 * chosen with diskio_card() before f_mount().
 */
#include "ff.h"
#include "diskio.h"
#include "sd.h"

static uint8_t card;
static DSTATUS stat = STA_NOINIT;

void diskio_card(uint8_t c)
{
    card = c;
    stat = STA_NOINIT;
}

DSTATUS disk_status(BYTE pdrv)
{
    (void)pdrv;
    return stat;
}

DSTATUS disk_initialize(BYTE pdrv)
{
    (void)pdrv;
    stat = sd_init(card) ? STA_NOINIT : 0;
    return stat;
}

DRESULT disk_read(BYTE pdrv, BYTE *buff, LBA_t sector, UINT count)
{
    (void)pdrv;
    while (count--) {
        if (sd_read(sector++, buff))
            return RES_ERROR;
        buff += 512;
    }
    return RES_OK;
}

DRESULT disk_write(BYTE pdrv, const BYTE *buff, LBA_t sector, UINT count)
{
    (void)pdrv;
    while (count--) {
        if (sd_write(sector++, buff))
            return RES_ERROR;
        buff += 512;
    }
    return RES_OK;
}

DRESULT disk_ioctl(BYTE pdrv, BYTE cmd, void *buff)
{
    (void)pdrv;
    (void)buff;
    return cmd == CTRL_SYNC ? RES_OK : RES_PARERR;
}
