/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * main.c - helper CPU firmware for the Tiki-100 core on the ZX Spectrum Next.
 *
 * This first version mounts fixed images at start-up: TIKI100/A.DSK in drive
 * A and TIKI100/B.DSK in drive B, from SD card 0 (or card 1 if card 0 has
 * none). The Tiki is held in reset while the images are copied into the
 * SRAM, then started. The menu and writing back come in the next steps.
 */
#include <stdint.h>
#include "hw.h"
#include "ff.h"

#define FW_VERSION 1

void diskio_card(uint8_t c);

static FATFS fs;
static FIL file[2];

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

static void set_drive(uint8_t drive, uint32_t size)
{
    if (drive == 0) {
        DRV_A_SZ0 = (uint8_t)size;
        DRV_A_SZ1 = (uint8_t)(size >> 8);
        DRV_A_SZ2 = (uint8_t)(size >> 16);
    } else {
        DRV_B_SZ0 = (uint8_t)size;
        DRV_B_SZ1 = (uint8_t)(size >> 8);
        DRV_B_SZ2 = (uint8_t)(size >> 16);
    }
}

/* copy an image file into the drive's SRAM area */
static uint8_t mount(uint8_t drive, const char *path)
{
    FIL *f = &file[drive];
    uint32_t size, left;
    uint8_t page;
    UINT n, br;

    set_drive(drive, 0);
    dbg_puts(path);
    if (f_open(f, path, FA_READ | FA_WRITE) != FR_OK) {
        dbg_puts(": not found\n");
        return 1;
    }
    size = f_size(f);
    if (!size_ok(size)) {
        dbg_puts(": wrong size ");
        dbg_hex(size, 6);
        dbg_puts("\n");
        f_close(f);
        return 2;
    }
    page = drive ? PAGE_B : PAGE_A;
    for (left = size; left; left -= n) {
        n = left > 16384 ? 16384 : (UINT)left;
        BANK = page++;
        if (f_read(f, WINDOW, n, &br) != FR_OK || br != n) {
            dbg_puts(": read error\n");
            f_close(f);
            return 3;
        }
    }
    set_drive(drive, size);
    dbg_puts(": ");
    dbg_hex(size, 6);
    dbg_puts(" bytes\n");
    return 0;
}

void main(void)
{
    uint8_t card;

    dbg_puts("TIKIHELP ");
    dbg_hex(FW_VERSION, 2);
    dbg_puts("\n");
    if (HW_VERSION != HW_VERSION_EXPECTED) {
        dbg_puts("hardware version mismatch\n");
        for (;;)
            ;
    }

    TIKI_CTRL = 2;                      /* hold the Tiki while mounting */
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

    for (;;)
        ;
}
