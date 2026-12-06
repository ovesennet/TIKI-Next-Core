/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * diskio.c - FatFs disk I/O layer on top of sd.c. Two drives: volume 0:
 * is SD card 0, volume 1: is SD card 1.
 */
#include "ff.h"
#include "diskio.h"
#include "sd.h"

static DSTATUS stat[2] = { STA_NOINIT, STA_NOINIT };

DSTATUS disk_status(BYTE pdrv)
{
    return pdrv < 2 ? stat[pdrv] : STA_NOINIT;
}

DSTATUS disk_initialize(BYTE pdrv)
{
    if (pdrv > 1)
        return STA_NOINIT;
    stat[pdrv] = sd_init(pdrv) ? STA_NOINIT : 0;
    return stat[pdrv];
}

DRESULT disk_read(BYTE pdrv, BYTE *buff, LBA_t sector, UINT count)
{
    while (count--) {
        if (sd_read(pdrv, sector++, buff))
            return RES_ERROR;
        buff += 512;
    }
    return RES_OK;
}

DRESULT disk_write(BYTE pdrv, const BYTE *buff, LBA_t sector, UINT count)
{
    while (count--) {
        if (sd_write(pdrv, sector++, buff))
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
