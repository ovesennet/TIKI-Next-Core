/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * main.c - helper CPU firmware for the Tiki-100 core on the ZX Spectrum Next.
 *
 * Start-up: mounts SD cards 0 and 1 (volumes 0: and 1:), inserts the images
 * from the settings file (or TIKI100/A.DSK and B.DSK) while the Tiki is held
 * in reset, then starts the Tiki.
 *
 * Then, in a loop:
 *   - writing back: when the FDC has written nothing for WRITE_BACK_MS, the
 *     blocks it wrote are copied from the SRAM into the image files
 *   - hard disk: a sector the Tiki's hard disk card asks for is read from or
 *     written to the image file (hd.c)
 *   - printing: bytes the Tiki prints go into the print file (print.c)
 *   - the menu button (DRIVE side button or F12) opens the disk menu, the
 *     help button (NMI side button or F11) the key help page
 */
#include <stdint.h>
#include "hw.h"
#include "disk.h"
#include "menu.h"
#include "hd.h"
#include "print.h"

#define FW_VERSION    12
#define WRITE_BACK_MS 1000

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

static void write_back_all(void)
{
    uint8_t d;
    uint16_t n;
    for (d = 0; d < 2; d++) {
        n = disk_write_back(d);
        if (n) {
            dbg_puts("write-back ");
            DEBUG_OUT = 'A' + d;
            dbg_puts(": ");
            dbg_hex(n, 4);
            dbg_puts(" blocks\n");
        }
    }
}

void main(void)
{
    uint8_t wcount_last, btn, btn_prev, hbtn, hbtn_prev;
    uint8_t pending = 0;
    uint16_t last_change, now;

    dbg_puts("TIKIHELP ");
    dbg_hex(FW_VERSION, 2);
    dbg_puts("\n");
    if (HW_VERSION != HW_VERSION_EXPECTED) {
        dbg_puts("hardware version mismatch\n");
        for (;;)
            ;
    }

    TIKI_CTRL = TIKI_RESET;             /* hold the Tiki while inserting */
    disk_start();
    TIKI_CTRL = 0;                      /* start the Tiki */

    wcount_last = FDC_WCOUNT;
    last_change = ms_now();
    btn_prev = MENU_BTN & 1;
    hbtn_prev = (MENU_BTN >> 1) & 1;
    for (;;) {
        hd_service();
        print_service();
        now = ms_now();
        if (FDC_WCOUNT != wcount_last) {
            wcount_last = FDC_WCOUNT;
            last_change = now;
            pending = 1;
        } else if (pending && (uint16_t)(now - last_change) >= WRITE_BACK_MS) {
            pending = 0;
            write_back_all();
        }
        btn = MENU_BTN & 1;
        if (btn && !btn_prev) {
            dbg_puts("menu\n");
            write_back_all();
            menu_run();
            dbg_puts("menu closed\n");
            btn = MENU_BTN & 1;
        }
        btn_prev = btn;
        hbtn = (MENU_BTN >> 1) & 1;
        if (hbtn && !hbtn_prev) {
            dbg_puts("help\n");
            help_open();
            hbtn = (MENU_BTN >> 1) & 1;
            btn_prev = MENU_BTN & 1;
        }
        hbtn_prev = hbtn;
    }
}
