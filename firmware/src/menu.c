/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * menu.c - the on-screen disk menu.
 *
 * Main screen: floppy drives A and B and hard disks 0 and 1 with their
 * images, and a list of actions (choose an image, eject, write protect,
 * settings, reset the Tiki, close). The settings page has floppy drive
 * sounds on/off (saved in the settings file). The file browser lists the cards, folders and image
 * files: for a floppy drive .dsk files of the five floppy sizes, for a hard
 * disk .dsk and .hdd files of 8 MB.
 * Keys: cursor up/down and SIDEOPP/SIDENED to move, RETUR to choose, BRYT to
 * go back. The menu button (DRIVE side button or F12) closes the menu too.
 *
 * Key help page (NMI side button or F11, also from the menu): where the
 * Tiki's own keys are on the Next keyboard and on a PS/2 keyboard.
 */
#include <string.h>
#include "menu.h"
#include "osd.h"
#include "keys.h"
#include "disk.h"
#include "hd.h"
#include "hw.h"
#include "ff.h"
#include "print.h"
#include "version.h"     /* CORE_VERSION, made by build.ps1 from VERSION */

#define LIST_TOP  3
#define LIST_ROWS 19

static char line[OSD_COLS + 1];
static uint8_t btn_prev, hbtn_prev;

/* the menu button was pressed (not held) */
static uint8_t button(void)
{
    uint8_t b = MENU_BTN & 1, edge = b && !btn_prev;
    btn_prev = b;
    return edge;
}

/* the help button was pressed (not held) */
static uint8_t help_button(void)
{
    uint8_t b = (MENU_BTN >> 1) & 1, edge = b && !hbtn_prev;
    hbtn_prev = b;
    return edge;
}

static void title(const char *t)
{
    osd_text(0, 0, t, OSD_COLS, 1);
}

static void help(const char *h)
{
    osd_text(OSD_ROWS - 1, 0, h, OSD_COLS, 0);
}

/* the end of a path that does not fit in w characters: "..." + its tail */
static const char *path_tail(const char *p, uint8_t w)
{
    static char t[OSD_COLS + 1];
    uint16_t n = strlen(p);
    if (n <= w)
        return p;
    strcpy(t, "...");
    strcpy(t + 3, p + n - (w - 3));
    return t;
}

static void message(const char *m)
{
    osd_text(OSD_ROWS - 2, 0, m, OSD_COLS, 0);
}

/* save the settings; say so in the menu if that failed */
static void save(void)
{
    static char t[] = " Settings not saved (error nn)";
    uint8_t e = settings_save();
    if (e) {
        t[27] = '0' + e / 10;
        t[28] = '0' + e % 10;
        message(t);
    }
}

/*---------------------------------------------------------------------------
 * File browser
 *-------------------------------------------------------------------------*/

static char bpath[PATH_LEN];     /* "" = list of cards, "0:" = card root, "0:/DIR" */
static char chosen[PATH_LEN];
static DIR dir;
static FILINFO fno;
static uint8_t want_hd;          /* browsing for a hard disk image */

/* an image file of a size that fits the drive: .dsk (or .hdd for a hard
   disk) (written with indexes: SDCC 4.6.0 stopped with an internal error on a
   pointer into fno.fname here) */
static uint8_t is_dsk(void)
{
    uint16_t n = strlen(fno.fname);
    char a, b, c;
    if (n < 5 || fno.fname[n - 4] != '.')
        return 0;
    a = fno.fname[n - 3] | 0x20;
    b = fno.fname[n - 2] | 0x20;
    c = fno.fname[n - 1] | 0x20;
    if (want_hd)
        return ((a == 'd' && b == 's' && c == 'k') || (a == 'h' && b == 'd' && c == 'd')) &&
               fno.fsize == HD_SIZE;
    if (a != 'd' || b != 's' || c != 'k')
        return 0;
    return size_ok(fno.fsize);
}

/* next folder or image in the open folder; 0 at the end */
static uint8_t next_entry(void)
{
    for (;;) {
        if (f_readdir(&dir, &fno) != FR_OK || fno.fname[0] == 0)
            return 0;
        if (fno.fattrib & (AM_HID | AM_SYS))
            continue;
        if (fno.fattrib & AM_DIR) {
            if (fno.fname[0] != '.')
                return 1;
        } else if (is_dsk()) {
            return 1;
        }
    }
}

/* The list, read in order: in a folder "..", then the folder's entries; in
   the card list the cards. list_next() puts the next entry in fno. A full
   redraw reads the folder once (reading it from the start for every row made
   moving the cursor slow in big folders). */
static uint16_t li;             /* index of the next entry */
static uint8_t  lopen;          /* the folder is open */

static void list_begin(void)
{
    li = 0;
    lopen = 0;
}

static void list_end(void)
{
    if (lopen)
        f_closedir(&dir);
    lopen = 0;
}

static uint8_t list_next(void)
{
    uint8_t c, k;
    if (!bpath[0]) {
        k = (uint8_t)li++;
        for (c = 0; c < 2; c++) {
            if (card_ok[c] && k-- == 0) {
                fno.fname[0] = '0' + c;
                fno.fname[1] = ':';
                fno.fname[2] = 0;
                fno.fattrib = AM_DIR;
                return 1;
            }
        }
        return 0;
    }
    if (li == 0) {
        li++;
        strcpy(fno.fname, "..");
        fno.fattrib = AM_DIR;
        return 1;
    }
    if (!lopen) {
        if (f_opendir(&dir, bpath) != FR_OK)
            return 0;
        lopen = 1;
    }
    if (next_entry()) {
        li++;
        return 1;
    }
    return 0;
}

/* entry i in fno; 0 if there is none */
static uint8_t get_entry(uint16_t i)
{
    uint8_t ok;
    list_begin();
    while ((ok = list_next()) && i--)
        ;
    list_end();
    return ok;
}

static uint16_t count_entries(void)
{
    uint16_t n = 0;
    list_begin();
    while (list_next())
        n++;
    list_end();
    return n;
}

static const char *size_text(uint32_t s)
{
    if (s == 92160UL)  return "  90K";
    if (s == 204800UL) return " 200K";
    if (s == 368640UL) return " 360K";
    if (s == 409600UL) return " 400K";
    if (s == HD_SIZE)  return "   8M";
    return " 800K";
}

static void draw_entry(uint8_t row, uint8_t sel)
{
    uint8_t n;
    strncpy(line, fno.fname, OSD_COLS - 10);
    line[OSD_COLS - 10] = 0;
    n = strlen(line);
    if (!bpath[0]) {                /* a card: "1:  SD card 1 (C:)" */
        strcpy(line + n, "  SD card 0 (C:)");
        line[n + 10] = fno.fname[0];
        line[n + 13] = fno.fname[0] - '0' == boot_card ? 'C' : 'D';
    } else if (fno.fattrib & AM_DIR) {
        if (strcmp(fno.fname, ".."))
            line[n++] = '/';
        line[n] = 0;
    } else {
        while (n < OSD_COLS - 8)
            line[n++] = ' ';
        line[n] = 0;
        strcat(line, size_text(fno.fsize));
    }
    osd_text(row, 1, line, OSD_COLS - 2, sel);
}

static void draw_list(uint16_t top, uint16_t sel, uint16_t count)
{
    uint8_t r = 0;
    uint16_t i = 0;
    osd_text(1, 0, bpath[0] ? path_tail(bpath, OSD_COLS) : "SD cards", OSD_COLS, 0);
    list_begin();
    while (r < LIST_ROWS && i < count && list_next()) {
        if (i >= top) {
            draw_entry(LIST_TOP + r, i == sel);
            r++;
        }
        i++;
    }
    list_end();
    for (; r < LIST_ROWS; r++)
        osd_text(LIST_TOP + r, 0, "", OSD_COLS, 0);
}

/* redraw one row of the list */
static void draw_row(uint16_t i, uint16_t top, uint8_t sel)
{
    if (get_entry(i))
        draw_entry(LIST_TOP + (uint8_t)(i - top), sel);
}

/*---------------------------------------------------------------------------
 * The four drives: 0 = A, 1 = B (floppy), 2 = hard disk 0, 3 = hard disk 1
 *-------------------------------------------------------------------------*/

static const char *const dnames[4] = { "drive A", "drive B", "hard disk 0", "hard disk 1" };

static const char *path_of(uint8_t d)
{
    return d < 2 ? dpath[d] : hpath[d - 2];
}

static uint8_t wp_of(uint8_t d)
{
    return d < 2 ? dwp[d] : hwp[d - 2];
}

/* choose an image; returns its path in "chosen", or 0 if cancelled */
static uint8_t browse(uint8_t drive)
{
    uint16_t count, top = 0, sel = 0, osel, otop;
    uint8_t full;
    char *p;
    uint8_t k, len;

    osd_clear();
    strcpy(line, " Choose an image for ");
    strcat(line, dnames[drive]);
    title(line);
    want_hd = drive >= 2;
    help(" Up/Down: move   RETUR: open/choose   BRYT: back");
    /* start in the folder of the drive's image */
    strcpy(bpath, path_of(drive));
    p = strrchr(bpath, '/');
    if (p)
        *p = 0;
    else
        bpath[0] = 0;
    if (bpath[0] && f_opendir(&dir, bpath) != FR_OK)
        bpath[0] = 0;
    else if (bpath[0])
        f_closedir(&dir);

    count = count_entries();
    draw_list(top, sel, count);
    for (;;) {
        k = key_get();
        if (button())
            return 0;
        if (k == K_NONE)
            continue;
        if (k == K_BACK)
            return 0;
        osel = sel;
        otop = top;
        full = 0;
        if (k == K_UP && sel > 0)
            sel--;
        else if (k == K_DOWN && sel + 1 < count)
            sel++;
        else if (k == K_PGUP)
            sel = sel > LIST_ROWS ? sel - LIST_ROWS : 0;
        else if (k == K_PGDN)
            sel = sel + LIST_ROWS < count ? sel + LIST_ROWS : (count ? count - 1 : 0);
        else if (k == K_ENTER && get_entry(sel)) {
            if (!bpath[0]) {                          /* a card */
                strcpy(bpath, fno.fname);
            } else if (!strcmp(fno.fname, "..")) {     /* up */
                p = strrchr(bpath, '/');
                if (p)
                    *p = 0;
                else
                    bpath[0] = 0;
            } else {
                len = strlen(bpath);
                if (len + strlen(fno.fname) + 2 >= PATH_LEN)
                    continue;
                bpath[len] = '/';
                strcpy(bpath + len + 1, fno.fname);
                if (!(fno.fattrib & AM_DIR)) {
                    strcpy(chosen, bpath);
                    return 1;
                }
            }
            count = count_entries();
            top = sel = 0;
            full = 1;
        }
        if (sel < top)
            top = sel;
        if (sel >= top + LIST_ROWS)
            top = sel - LIST_ROWS + 1;
        if (full || top != otop) {
            draw_list(top, sel, count);
        } else if (sel != osel) {          /* only the two rows that change */
            draw_row(osel, top, 0);
            draw_row(sel, top, 1);
        }
    }
}

/*---------------------------------------------------------------------------
 * Key help page
 *-------------------------------------------------------------------------*/

/* columns: Tiki key (12), Next keyboard (18), PS/2 keyboard; code page 865:
   91 ae, 9B oe, 86 aa, 92 AE, 8F AA */
static const char *const help_lines[] = {
    "CTRL        EXTEND + key      Ctrl",
    "GRAFIKK     GRAPH             Alt, AltGr",
    "LOCK        CAPS LOCK         Caps Lock",
    "BRYT        BREAK             Esc",
    "ANGRE       EDIT              Delete",
    "SLETT       DELETE            Backspace",
    "UTVID       INV VIDEO         Insert",
    "HJELP       EXTEND + 7        F7",
    "F1 - F6     EXTEND + 1 - 6    F1 - F6",
    "HJEM        EXTEND + 8        Home",
    "SIDEOPP/NED EXTEND + Up/Down  Page Up/Down",
    "VTAB  |<-   EXTEND + 9        F8",
    "HTAB  ->|   TRUE VIDEO        Tab",
    "< >         SYM + R / T       < > key",
    "\x91" " \x9B" " \x86" "       SYM + A / S / D   \x91" " \x9B" " \x86" " keys",
    "@           SYM + 2           left of Bksp",
    "^           SYM + H           right of \x8F",
    "'  *        SYM + 7 / B       right of \x92",
    "Keypad      -                 Numeric keypad",
    "Keypad % =  -                 F9 / F10",
    "Disk menu   DRIVE button      F12",
    "This help   NMI button        F11"
};
#define NHELP (sizeof(help_lines) / sizeof(help_lines[0]))

/* draw the page and wait for a key or button (pressed after all were let go) */
static void help_page(void)
{
    uint8_t i;
    uint16_t t;
    osd_clear();
    title(" Tiki key    Next keyboard     PS/2 keyboard");
    for (i = 0; i < NHELP; i++)
        osd_text(1 + i, 1, help_lines[i], OSD_COLS - 2, 0);
    help(" Any key or button: back");
    osd_show(1);
    t = ms_now();
    while ((keys_any() || (MENU_BTN & 3)) && (uint16_t)(ms_now() - t) < 2000)
        ;
    while (!keys_any() && !(MENU_BTN & 3))
        ;
    t = ms_now();
    while ((keys_any() || (MENU_BTN & 3)) && (uint16_t)(ms_now() - t) < 2000)
        ;
    btn_prev = hbtn_prev = 0;
    (void)key_get();
}

void help_open(void)
{
    TIKI_CTRL = TIKI_PAUSE | TIKI_NOKEYS;
    help_page();
    osd_show(0);
    TIKI_CTRL = 0;
}

/*---------------------------------------------------------------------------
 * Settings page
 *-------------------------------------------------------------------------*/

#define NCONF  5
#define C_SND  0
#define C_SYNC 1
#define C_PRN  2
#define C_FILE 3
#define C_BACK 4

/* where the print file really goes, and why if it is not the card asked for */
static void draw_print_card(void)
{
    uint8_t wanted, card = print_card(&wanted);

    if (card == 0xFF) {
        strcpy(line, "No FAT16/FAT32 card: nothing can be printed.");
    } else {
        strcpy(line, "Prints to C: (SD card 0)");
        line[10] = card == boot_card ? 'C' : 'D';
        line[22] = '0' + card;
        if (card != wanted) {
            strcat(line, card_st[wanted] == CARD_NOFAT ?
                   ", ? is not FAT" : ", there is no ?");
            *strchr(line, '?') = wanted == boot_card ? 'C' : 'D';
        }
    }
    osd_text(15, 1, line, OSD_COLS - 2, 0);
}

static void draw_config(uint8_t sel)
{
    title(" Settings");
    strcpy(line, "Floppy drive sounds:     ");
    strcat(line, snd_drive ? "on" : "off");
    osd_text(2, 1, line, OSD_COLS - 2, sel == C_SND);
    strcpy(line, "Printer port sync:       ");
    strcat(line, pr_sync ? "on" : "off");
    osd_text(3, 1, line, OSD_COLS - 2, sel == C_SYNC);
    strcpy(line, "Enable printing to file: ");
    strcat(line, pr_file ? "on" : "off");
    osd_text(4, 1, line, OSD_COLS - 2, sel == C_PRN);
    strcpy(line, "Filename:                ");
    strcat(line, prn_name);
    osd_text(5, 1, line, OSD_COLS - 2, sel == C_FILE);
    osd_text(6, 1, "Back", OSD_COLS - 2, sel == C_BACK);
    osd_text(8, 1, "Printer port sync: VSYNC and HSYNC on the", OSD_COLS - 2, 0);
    osd_text(9, 1, "printer port, the cable some demos need.", OSD_COLS - 2, 0);
    osd_text(11, 1, "Printing to file: each print job replaces the", OSD_COLS - 2, 0);
    osd_text(12, 1, "file. C: is the card the core started from, D:", OSD_COLS - 2, 0);
    osd_text(13, 1, "the other card. Turns printer port sync off.", OSD_COLS - 2, 0);
    draw_print_card();
    help(" Up/Down: move   RETUR: change   BRYT: back");
}

/* type a new print file name on the Filename line; 1 if it was changed */
static uint8_t edit_name(void)
{
    char t[PRN_NAME_LEN];
    uint8_t n, k;

    strcpy(t, prn_name);
    n = strlen(t);
    help(" Type the name   SLETT: delete   RETUR: done   BRYT: cancel");
    for (;;) {
        strcpy(line, "Filename:                ");
        strcat(line, t);
        strcat(line, "_");
        osd_text(5, 1, line, OSD_COLS - 2, 1);
        do {
            k = key_get();
            if (button())
                return 0;
        } while (k == K_NONE);
        if (k == K_BACK)
            return 0;
        if (k == K_ENTER) {
            if (!n)
                return 0;
            strcpy(prn_name, t);
            return 1;
        }
        if (k == K_DEL && n)
            t[--n] = 0;
        else if (n + 1 < PRN_NAME_LEN &&
                 ((k >= 'A' && k <= 'Z') || (k >= '0' && k <= '9') || k == '.' || k == ':')) {
            t[n++] = k;
            t[n] = 0;
        }
    }
}

/* the settings page; changes are saved when it is left */
static void config_page(void)
{
    uint8_t sel = 0, k, changed = 0;

    osd_clear();
    draw_config(sel);
    for (;;) {
        k = key_get();
        if (button() || k == K_BACK)
            break;
        if (k == K_UP && sel > 0)
            sel--;
        else if (k == K_DOWN && sel + 1 < NCONF)
            sel++;
        else if (k == K_ENTER) {
            if (sel == C_BACK)
                break;
            if (sel == C_SND)
                cfg_set(!snd_drive, pr_sync, pr_file);
            else if (sel == C_SYNC)                 /* sync on: printing off */
                cfg_set(snd_drive, !pr_sync, pr_sync ? pr_file : 0);
            else if (sel == C_PRN)                  /* printing on: sync off */
                cfg_set(snd_drive, pr_sync, !pr_file);
            else if (!edit_name()) {
                draw_config(sel);
                continue;
            }
            changed = 1;
        } else if (k == K_NONE) {
            continue;
        }
        draw_config(sel);
    }
    osd_clear();
    if (changed)
        save();
}

/*---------------------------------------------------------------------------
 * Main screen
 *-------------------------------------------------------------------------*/

#define NITEMS    15
#define ITEM_TOP  7
#define I_CONFIG  12
#define I_RESET   13
#define I_CLOSE   14
static const char *const items[NITEMS] = {
    "Drive A: choose an image",
    "Drive A: eject",
    "Drive A: write protect on/off",
    "Drive B: choose an image",
    "Drive B: eject",
    "Drive B: write protect on/off",
    "Hard disk 0: choose an image",
    "Hard disk 0: eject",
    "Hard disk 0: write protect on/off",
    "Hard disk 1: choose an image",
    "Hard disk 1: eject",
    "Hard disk 1: write protect on/off",
    "Settings",
    "Reset the Tiki",
    "Close the menu"
};

static void draw_drive(uint8_t d)
{
    static const char *const pre[4] = { "A:   ", "B:   ", "HD0: ", "HD1: " };
    const char *p = path_of(d);
    strcpy(line, pre[d]);
    if (p[0]) {
        strcat(line, path_tail(p, OSD_COLS - 7 - (wp_of(d) ? 12 : 0)));
        if (wp_of(d))
            strcat(line, " (protected)");
    } else {
        strcat(line, "(none)");
    }
    osd_text(2 + d, 1, line, OSD_COLS - 2, 0);
}

static void draw_main(uint8_t sel)
{
    uint8_t i;
    title(" TIKI-100 disk menu                v" CORE_VERSION);
    for (i = 0; i < 4; i++)
        draw_drive(i);
    for (i = 0; i < NITEMS; i++)
        osd_text(ITEM_TOP + i, 1, items[i], OSD_COLS - 2, i == sel);
    help(" Up/Down: move   RETUR: choose   BRYT: close");
}

void menu_run(void)
{
    uint8_t sel = 0, k, d, reset = 0;
    uint16_t t;

    TIKI_CTRL = TIKI_PAUSE | TIKI_NOKEYS;
    btn_prev = MENU_BTN & 1;
    hbtn_prev = (MENU_BTN >> 1) & 1;
    osd_clear();
    draw_main(sel);
    osd_show(1);
    (void)key_get();                 /* keys held now do not count */

    for (;;) {
        k = key_get();
        if (button() || k == K_BACK)
            break;
        if (help_button()) {
            help_page();
            osd_clear();
            draw_main(sel);
            continue;
        }
        if (k == K_UP && sel > 0)
            sel--;
        else if (k == K_DOWN && sel + 1 < NITEMS)
            sel++;
        else if (k == K_ENTER) {
            d = sel / 3;
            if (sel == I_RESET) {
                reset = 1;
                break;
            }
            if (sel == I_CLOSE)
                break;
            if (sel == I_CONFIG) {
                config_page();
                draw_main(sel);
                continue;
            }
            switch (sel % 3) {
            case 0:
                if (browse(d)) {
                    osd_clear();
                    draw_main(sel);
                    message(" Loading ...");
                    if (d < 2 ? disk_insert(d, chosen) : hd_insert(d - 2, chosen))
                        message(" Could not load the image");
                    else
                        message("");
                    save();
                } else {
                    osd_clear();
                }
                break;
            case 1:
                if (d < 2)
                    disk_eject(d);
                else
                    hd_eject(d - 2);
                message("");
                save();
                break;
            case 2:
                if (d < 2)
                    disk_set_wp(d, !dwp[d]);
                else
                    hd_set_wp(d - 2, !hwp[d - 2]);
                break;
            }
        } else if (k == K_NONE) {
            continue;
        }
        draw_main(sel);
    }

    osd_show(0);
    if (reset) {
        TIKI_CTRL = TIKI_PAUSE | TIKI_RESET | TIKI_NOKEYS;
        t = ms_now();
        while ((uint16_t)(ms_now() - t) < 20)
            ;
    }
    /* wait until the keys are let go, so the Tiki does not see them */
    t = ms_now();
    while (keys_any() && (uint16_t)(ms_now() - t) < 2000)
        ;
    TIKI_CTRL = 0;
}
