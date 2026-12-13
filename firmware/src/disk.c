/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * disk.c - disk images for the Tiki's drives A and B.
 *
 * An image is copied from its file into the drive's SRAM area (drive A at
 * 1M, B at 2M), where the Tiki's floppy controller reads and writes it.
 * Every byte the FDC writes marks its 512-byte block in the dirty bitmap
 * (hardware); disk_write_back() copies the marked blocks back into the file.
 *
 * Settings: machines/tiki100/TIKI100.CFG on the card the Next started the
 * core from (the one with machines/tiki100/core.cfg; else card 0), lines "A=<path>" and "B=<path>", and "HD0=<path>" and
 * "HD1=<path>" for the hard disks (hd.c), "SND=1" / "SND=0" for the floppy
 * drive sounds and "SYNC=1" / "SYNC=0" for the printer port sync cable
 * (both on when missing), "PRN=1" / "PRN=0" for printing to a file (off
 * when missing; turns the sync cable off) and "PRNFILE=<name>" for its file
 * (print.c). Read at start-up, written when an
 * image is changed. Without settings: TIKI100/A.DSK and B.DSK.
 * Paths are always "<card>:/folder/file" (0: = card 0, 1: = card 1).
 */
#include <string.h>
#include "disk.h"
#include "hd.h"
#include "hw.h"
#include "ff.h"
#include "print.h"

#define CFG_NAME "/machines/tiki100/TIKI100.CFG"

uint32_t dsize[2];
char     dpath[2][PATH_LEN];
uint8_t  dwp[2];
uint8_t  dro[2];
uint8_t  card_ok[2];
uint8_t  card_st[2];
uint8_t  cfg_card;
uint8_t  boot_card;
uint8_t  snd_drive = 1;
uint8_t  pr_sync = 1;
uint8_t  pr_file;

void cfg_set(uint8_t snd, uint8_t sync, uint8_t prn)
{
    if (prn)
        sync = 0;               /* printing and the sync cable share port A */
    if (pr_file && !prn)
        print_flush();
    snd_drive = snd;
    pr_sync = sync;
    pr_file = prn;
    CFG_CTRL = (prn ? 4 : 0) | (sync ? 2 : 0) | (snd ? 1 : 0);
}

static FATFS fs[2];
static FIL   file[2];
static char  cfg_buf[4 * PATH_LEN + 48];

uint8_t size_ok(uint32_t size)
{
    return size == 92160UL || size == 204800UL || size == 368640UL ||
           size == 409600UL || size == 819200UL;
}

static uint8_t first_page(uint8_t drive)
{
    return drive ? PAGE_B : PAGE_A;
}

/* tell the FDC about the drive (size 0 = no disk) */
static void set_drive(uint8_t drive, uint32_t size, uint8_t wp)
{
    if (drive == 0) {
        DRV_A_SZ0 = 0;
        DRV_A_SZ1 = (uint8_t)(size >> 8);
        DRV_A_SZ2 = (uint8_t)(size >> 16);
        DRV_A_WP  = wp;
        DRV_A_SZ0 = (uint8_t)size;
    } else {
        DRV_B_SZ0 = 0;
        DRV_B_SZ1 = (uint8_t)(size >> 8);
        DRV_B_SZ2 = (uint8_t)(size >> 16);
        DRV_B_WP  = wp;
        DRV_B_SZ0 = (uint8_t)size;
    }
}

/* empty one drive's part of the dirty bitmap */
static void dirty_clear(uint8_t drive)
{
    uint16_t i;
    DIRTY_LO = 0;
    DIRTY_HI = drive;
    for (i = 0; i < 256; i++)
        (void)DIRTY_DATA;
}

uint8_t disk_insert(uint8_t drive, const char *path)
{
    FIL *f = &file[drive];
    uint32_t size, left;
    uint8_t page, ro = 0;
    UINT n, br;

    disk_eject(drive);
    dbg_puts(path);
    if (f_open(f, path, FA_READ | FA_WRITE) != FR_OK) {
        if (f_open(f, path, FA_READ) != FR_OK) {
            dbg_puts(": not found\n");
            return 1;
        }
        ro = 1;                         /* read-only file */
    }
    size = f_size(f);
    if (!size_ok(size)) {
        dbg_puts(": wrong size\n");
        f_close(f);
        return 2;
    }
    page = first_page(drive);
    for (left = size; left; left -= n) {
        n = left > 16384 ? 16384 : (UINT)left;
        BANK = page++;
        if (f_read(f, WINDOW, n, &br) != FR_OK || br != n) {
            dbg_puts(": read error\n");
            f_close(f);
            return 3;
        }
    }
    dirty_clear(drive);
    dsize[drive] = size;
    dro[drive] = ro;
    dwp[drive] = ro;
    strncpy(dpath[drive], path, PATH_LEN - 1);
    dpath[drive][PATH_LEN - 1] = 0;
    set_drive(drive, size, ro);
    dbg_puts(": ");
    dbg_hex(size, 6);
    dbg_puts(ro ? " bytes, read-only\n" : " bytes\n");
    return 0;
}

void disk_eject(uint8_t drive)
{
    if (dsize[drive]) {
        disk_write_back(drive);
        f_close(&file[drive]);
    }
    set_drive(drive, 0, 0);
    dsize[drive] = 0;
    dwp[drive] = 0;
    dro[drive] = 0;
    dpath[drive][0] = 0;
}

void disk_set_wp(uint8_t drive, uint8_t wp)
{
    if (!dsize[drive])
        return;
    dwp[drive] = wp || dro[drive];
    set_drive(drive, dsize[drive], dwp[drive]);
}

/* write one 512-byte block of a drive's image from the SRAM to its file */
static uint8_t write_block(uint8_t drive, uint16_t block)
{
    FIL *f = &file[drive];
    UINT bw;
    BANK = first_page(drive) + (uint8_t)(block >> 5);
    if (f_lseek(f, (FSIZE_t)block * 512) != FR_OK)
        return 1;
    if (f_write(f, WINDOW + (block & 31) * 512, 512, &bw) != FR_OK || bw != 512)
        return 2;
    return 0;
}

uint16_t disk_write_back(uint8_t drive)
{
    uint16_t blocks = (uint16_t)(dsize[drive] / 512);
    uint16_t nbytes = (blocks + 7) / 8;
    uint16_t i, n = 0, block;
    uint8_t bits, b;

    if (!dsize[drive] || dro[drive])
        return 0;
    DIRTY_LO = 0;
    DIRTY_HI = drive;                   /* drive B: bytes 256-511 */
    for (i = 0; i < nbytes; i++) {
        bits = DIRTY_DATA;              /* read and clear, index + 1 */
        if (!bits)
            continue;
        for (b = 0; b < 8; b++) {
            if (bits & (1 << b)) {
                block = i * 8 + b;
                if (block < blocks && write_block(drive, block) == 0)
                    n++;
            }
        }
    }
    if (n)
        f_sync(&file[drive]);
    return n;
}

/* settings file: "A=<path>\nB=<path>\n" */
static void cfg_path(char *p, uint8_t card)
{
    p[0] = '0' + card;
    p[1] = ':';
    strcpy(p + 2, CFG_NAME);
}

static uint8_t settings_load(void)
{
    FIL f;
    UINT br;
    char name[40], *p, *line;
    uint8_t card, d;

    /* the settings card first, then the other one */
    for (d = 0; d < 2; d++) {
        card = d ? 1 - cfg_card : cfg_card;
        if (!card_ok[card])
            continue;
        cfg_path(name, card);
        if (f_open(&f, name, FA_READ) != FR_OK)
            continue;
        f_read(&f, cfg_buf, sizeof(cfg_buf) - 1, &br);
        f_close(&f);
        cfg_buf[br] = 0;
        cfg_card = card;
        for (line = cfg_buf; *line; line = p) {
            p = line;
            while (*p && *p != '\n' && *p != '\r')
                p++;
            if (*p)
                *p++ = 0;
            if ((line[0] == 'A' || line[0] == 'B') && line[1] == '=' && line[2]) {
                disk_insert(line[0] - 'A', line + 2);
            } else if (line[0] == 'H' && line[1] == 'D' && (line[2] == '0' || line[2] == '1') &&
                       line[3] == '=' && line[4]) {
                hd_insert(line[2] - '0', line + 4);
            } else if (line[0] == 'S' && line[1] == 'N' && line[2] == 'D' && line[3] == '=') {
                cfg_set(line[4] != '0', pr_sync, pr_file);
            } else if (line[0] == 'S' && line[1] == 'Y' && line[2] == 'N' && line[3] == 'C' &&
                       line[4] == '=') {
                cfg_set(snd_drive, line[5] != '0', pr_file);
            } else if (!strncmp(line, "PRN=", 4)) {
                cfg_set(snd_drive, pr_sync, line[4] != '0');
            } else if (!strncmp(line, "PRNFILE=", 8) && line[8] &&
                       strlen(line + 8) < PRN_NAME_LEN) {
                strcpy(prn_name, line + 8);
            }
        }
        return 1;
    }
    return 0;
}

/* write the settings file on one card; FR_OK or the FatFs error */
static uint8_t settings_write(uint8_t card)
{
    FIL f;
    UINT bw;
    char name[40];
    uint8_t r;

    cfg_path(name, card);
    r = f_open(&f, name, FA_WRITE | FA_CREATE_ALWAYS);
    if (r != FR_OK)
        return r;
    r = f_write(&f, cfg_buf, strlen(cfg_buf), &bw);
    if (f_close(&f) != FR_OK && r == FR_OK)
        r = FR_DISK_ERR;
    if (r == FR_OK && bw != strlen(cfg_buf))
        r = FR_DENIED;
    return r;
}

uint8_t settings_save(void)
{
    uint8_t d, r = FR_NOT_READY;

    cfg_buf[0] = 0;
    for (d = 0; d < 2; d++) {
        strcat(cfg_buf, d ? "B=" : "A=");
        strcat(cfg_buf, dpath[d]);
        strcat(cfg_buf, "\n");
    }
    for (d = 0; d < 2; d++) {
        strcat(cfg_buf, d ? "HD1=" : "HD0=");
        strcat(cfg_buf, hpath[d]);
        strcat(cfg_buf, "\n");
    }
    strcat(cfg_buf, snd_drive ? "SND=1\n" : "SND=0\n");
    strcat(cfg_buf, pr_sync ? "SYNC=1\n" : "SYNC=0\n");
    strcat(cfg_buf, pr_file ? "PRN=1\nPRNFILE=" : "PRN=0\nPRNFILE=");
    strcat(cfg_buf, prn_name);
    strcat(cfg_buf, "\n");
    /* the settings card first, then the other one */
    for (d = 0; d < 2; d++) {
        uint8_t card = d ? 1 - cfg_card : cfg_card;
        if (!card_ok[card])
            continue;
        r = settings_write(card);
        if (r == FR_OK) {
            cfg_card = card;
            dbg_puts("settings saved on card ");
            DEBUG_OUT = '0' + card;
            DEBUG_OUT = '\n';
            return FR_OK;
        }
    }
    dbg_puts("settings not saved, error ");
    dbg_hex(r, 2);
    DEBUG_OUT = '\n';
    return r;
}

void disk_start(void)
{
    char vol[3] = "0:";
    char path[40];
    uint8_t card, d;

    for (card = 0; card < 2; card++) {
        vol[0] = '0' + card;
        d = f_mount(&fs[card], vol, 1);
        card_ok[card] = d == FR_OK;
        card_st[card] = d == FR_OK ? CARD_FAT :
                        d == FR_NO_FILESYSTEM ? CARD_NOFAT : CARD_NONE;
        dbg_puts("card ");
        DEBUG_OUT = vol[0];
        dbg_puts(card_st[card] == CARD_FAT ? ": FAT\n" :
                 card_st[card] == CARD_NOFAT ? ": not FAT16/FAT32\n" : ": none\n");
    }
    /* the settings card: the one the Next started the core from (it has
       machines/tiki100/core.cfg), else card 0 if it is there */
    cfg_set(1, 1, 0);
    cfg_card = card_ok[0] ? 0 : 1;
    for (card = 0; card < 2; card++) {
        FIL f;
        strcpy(path, "0:/machines/tiki100/core.cfg");
        path[0] = '0' + card;
        if (card_ok[card] && f_open(&f, path, FA_READ) == FR_OK) {
            f_close(&f);
            cfg_card = card;
            break;
        }
    }
    boot_card = cfg_card;           /* C: as in NextZXOS, the other card is D: */
    dbg_puts("settings card ");
    DEBUG_OUT = '0' + cfg_card;
    DEBUG_OUT = '\n';
    if (!card_ok[0] && !card_ok[1])
        return;
    if (!settings_load()) {
        for (d = 0; d < 2; d++) {
            path[0] = '0' + cfg_card;
            strcpy(path + 1, d ? ":/TIKI100/B.DSK" : ":/TIKI100/A.DSK");
            disk_insert(d, path);
        }
    }
}
