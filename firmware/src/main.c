/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * main.c - helper CPU firmware for the Tiki-100 core on the ZX Spectrum Next.
 *
 * At start-up: mounts TIKI100/A.DSK in drive A and TIKI100/B.DSK in drive B,
 * from SD card 0 (or card 1 if card 0 has none). The Tiki is held in reset
 * while the images are copied into the SRAM, then started.
 *
 * Writing back: every byte the Tiki's floppy controller writes marks its
 * 512-byte block of the image in the dirty bitmap (hardware). When the FDC
 * has written nothing for WRITE_BACK_MS, the marked blocks are copied from
 * the SRAM into the image file and the file is synced. A block written again
 * while it is being copied is marked again and copied in the next round.
 * An image file that can not be opened for writing (read-only) is mounted
 * write-protected.
 *
 * The menu comes in the next step.
 */
#include <stdint.h>
#include "hw.h"
#include "ff.h"

#define FW_VERSION    2
#define WRITE_BACK_MS 1000

void diskio_card(uint8_t c);

static FATFS fs;
static FIL file[2];
static uint32_t dsize[2];          /* image size, 0 = no image */

void dbg_puts(const char *s)
{
    while (*s)
        DEBUG_OUT = *s++;
}

void dbg_hex(uint32_t v, uint8_t digits)
{
    while (digits--) {
        uint8_t d = (v >> (digits * 4)) & 15;
        DEBUG_OUT = d < 10 ? '0' + d : 'A' - 10 + d;
    }
}

static uint8_t size_ok(uint32_t size)
{
    return size == 92160UL || size == 204800UL || size == 368640UL ||
           size == 409600UL || size == 819200UL;
}

static uint8_t first_page(uint8_t drive)
{
    return drive ? PAGE_B : PAGE_A;
}

static void set_drive(uint8_t drive, uint32_t size, uint8_t wp)
{
    if (drive == 0) {
        DRV_A_SZ0 = 0;                  /* no disk while changing */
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

/* empty the dirty bitmap (both drives) */
static void dirty_clear(void)
{
    uint16_t i;
    DIRTY_LO = 0;
    DIRTY_HI = 0;
    for (i = 0; i < 512; i++)
        (void)DIRTY_DATA;
}

/* copy an image file into the drive's SRAM area */
static uint8_t mount(uint8_t drive, const char *path)
{
    FIL *f = &file[drive];
    uint32_t size, left;
    uint8_t page, wp = 0;
    UINT n, br;

    set_drive(drive, 0, 0);
    dsize[drive] = 0;
    dbg_puts(path);
    if (f_open(f, path, FA_READ | FA_WRITE) != FR_OK) {
        if (f_open(f, path, FA_READ) != FR_OK) {
            dbg_puts(": not found\n");
            return 1;
        }
        wp = 1;                         /* read-only file */
    }
    size = f_size(f);
    if (!size_ok(size)) {
        dbg_puts(": wrong size ");
        dbg_hex(size, 6);
        dbg_puts("\n");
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
    dsize[drive] = size;
    set_drive(drive, size, wp);
    dbg_puts(": ");
    dbg_hex(size, 6);
    dbg_puts(wp ? " bytes, write-protected\n" : " bytes\n");
    return 0;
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

/* write back the dirty blocks of one drive; returns the number written */
static uint16_t write_back(uint8_t drive)
{
    uint16_t blocks = (uint16_t)(dsize[drive] / 512);
    uint16_t nbytes = (blocks + 7) / 8;
    uint16_t i, n = 0, block;
    uint8_t bits, b;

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

void main(void)
{
    uint8_t card, d, wcount_last;
    uint8_t pending = 0;
    uint16_t last_change, now, n;

    dbg_puts("TIKIHELP ");
    dbg_hex(FW_VERSION, 2);
    dbg_puts("\n");
    if (HW_VERSION != HW_VERSION_EXPECTED) {
        dbg_puts("hardware version mismatch\n");
        for (;;)
            ;
    }

    TIKI_CTRL = 2;                      /* hold the Tiki while mounting */
    dirty_clear();
    for (card = 0; card < 2; card++) {
        diskio_card(card);
        if (f_mount(&fs, "", 1) == FR_OK)
            break;
    }
    if (card == 2) {
        dbg_puts("no card\n");
    } else {
        dbg_puts("card ");
        dbg_hex(card, 1);
        dbg_puts("\n");
        mount(0, "TIKI100/A.DSK");
        mount(1, "TIKI100/B.DSK");
    }
    TIKI_CTRL = 0;                      /* start the Tiki */

    wcount_last = FDC_WCOUNT;
    last_change = ms_now();
    for (;;) {
        now = ms_now();
        if (FDC_WCOUNT != wcount_last) {
            wcount_last = FDC_WCOUNT;
            last_change = now;
            pending = 1;
        } else if (pending && (uint16_t)(now - last_change) >= WRITE_BACK_MS) {
            pending = 0;
            for (d = 0; d < 2; d++) {
                if (!dsize[d])
                    continue;
                n = write_back(d);
                if (n) {
                    dbg_puts("write-back ");
                    DEBUG_OUT = 'A' + d;
                    dbg_puts(": ");
                    dbg_hex(n, 4);
                    dbg_puts(" blocks\n");
                }
            }
        }
    }
}
