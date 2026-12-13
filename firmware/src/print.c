/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * print.c - printing to a file on the SD card.
 *
 * When "Enable printing to file" is on, the core has a printer on the
 * Tiki's printer port (tiki_printer.vhd), and each printed byte waits in a
 * 256-byte buffer (ports 42 / 43). print_service() takes them, translates
 * them and collects them here; they are written to the print file when
 * the collection is full, and when nothing has been printed for
 * PRINT_IDLE_MS (the end of a job). Each job replaces the file: its first
 * write creates the file anew, later ones append. The file is opened,
 * written and closed each time, so it is always complete on the card.
 *
 * The file: prn_name, "D:PRINT.TXT" by default. As in NextZXOS, C: is the
 * card the core was started from (boot_card) and D: the other card; the
 * file is in the card's root folder. If that card is not there or has no
 * FAT16/FAT32 volume, the other one is used.
 *
 * Characters: the Tiki prints 7-bit Norwegian ASCII, so [ \ ] { | } are
 * Æ Ø Å æ ø å; they are written as UTF-8. CR, LF, TAB and form feed are
 * kept; other control characters, bytes 7F-FF and ESC with the byte after
 * it (Epson printer commands such as ESC E) are dropped.
 */
#include <string.h>
#include "print.h"
#include "disk.h"
#include "hw.h"
#include "ff.h"

#define PRINT_IDLE_MS 10000
#define COLLECT       128

char prn_name[PRN_NAME_LEN] = PRN_NAME_DEFAULT;

static uint8_t  collect[COLLECT + 4];
static uint8_t  count;
static uint8_t  active, esc, fresh;
static uint16_t last;

static const char nordic[] = "[\\]{|}";
static const uint8_t utf8_2nd[] = { 0x86, 0x98, 0x85, 0xA6, 0xB8, 0xA5 };

uint8_t print_card(uint8_t *wanted)
{
    uint8_t card = boot_card;

    if (prn_name[0] && prn_name[1] == ':' && (prn_name[0] == 'D' || prn_name[0] == 'd'))
        card = 1 - boot_card;
    *wanted = card;
    if (!card_ok[card])
        card = 1 - card;
    return card_ok[card] ? card : 0xFF;
}

static void write_out(const void *p, uint8_t n)
{
    FIL f;
    UINT bw;
    char path[PRN_NAME_LEN + 4];
    const char *name = prn_name;
    uint8_t wanted, card = print_card(&wanted);

    if (card == 0xFF || (!n && !fresh))
        return;
    if (name[0] && name[1] == ':')
        name += 2;
    path[0] = '0' + card;
    path[1] = ':';
    path[2] = '/';
    strcpy(path + 3, name);
    if (f_open(&f, path, FA_WRITE | (fresh ? FA_CREATE_ALWAYS : FA_OPEN_APPEND)) != FR_OK) {
        dbg_puts("print file not opened\n");
        return;
    }
    fresh = 0;
    f_write(&f, p, n, &bw);
    f_close(&f);
}

static void add(uint8_t c)
{
    collect[count++] = c;
    if (count >= COLLECT) {
        write_out(collect, count);
        count = 0;
    }
}

static void take(uint8_t c)
{
    const char *p;

    if (esc) {                      /* the byte after ESC */
        esc = 0;
        return;
    }
    if (c == 27) {
        esc = 1;
        return;
    }
    if (c >= 0x7F || (c < ' ' && c != 9 && c != 10 && c != 12 && c != 13))
        return;
    p = strchr(nordic, c);
    if (c && p) {
        add(0xC3);
        add(utf8_2nd[p - nordic]);
    } else {
        add(c);
    }
}

void print_flush(void)
{
    if (!active)
        return;
    write_out(collect, count);
    count = 0;
    active = 0;
    esc = 0;
    dbg_puts("print job written\n");
}

void print_service(void)
{
    uint16_t now = ms_now();

    while (PRN_STAT & 1) {
        if (!active)
            fresh = 1;              /* a new job: replace the file */
        take(PRN_DATA);
        active = 1;
        last = now;
    }
    if (active && (uint16_t)(now - last) >= PRINT_IDLE_MS)
        print_flush();
}
