/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * hw.h - I/O ports of the helper CPU (see platform/zxnext_ks3/rtl/ks3_helper.vhd)
 */
#ifndef HW_H
#define HW_H

#include <stdint.h>

#define HW_VERSION_EXPECTED 5

__sfr __at 0x00 SPI_DATA;     /* write: send a byte; read: last byte received */
__sfr __at 0x01 SPI_CTRL;     /* read: bit 0 busy; write: chip selects (bit 0 card 0, bit 1 card 1) */
__sfr __at 0x02 SPI_DIV;      /* SCK = 10 MHz / (div + 1) */
__sfr __at 0x03 SPI_STREAM;   /* waits for the SPI; read: last byte + start next, write: send */
__sfr __at 0x08 BANK;         /* SRAM page shown at C000-FFFF */
__sfr __at 0x10 DRV_A_SZ0;    /* drive A image size, bytes 0-2, and write protect */
__sfr __at 0x11 DRV_A_SZ1;
__sfr __at 0x12 DRV_A_SZ2;
__sfr __at 0x13 DRV_A_WP;
__sfr __at 0x14 DRV_B_SZ0;
__sfr __at 0x15 DRV_B_SZ1;
__sfr __at 0x16 DRV_B_SZ2;
__sfr __at 0x17 DRV_B_WP;
__sfr __at 0x18 FDC_WCOUNT;   /* +1 for every byte the FDC writes */
__sfr __at 0x20 DIRTY_LO;     /* dirty bitmap index */
__sfr __at 0x21 DIRTY_HI;
__sfr __at 0x22 DIRTY_DATA;   /* read and clear, index + 1 */
__sfr __at 0x30 MS_LO;        /* millisecond timer; read LO first */
__sfr __at 0x31 MS_HI;
__sfr __at 0x41 CFG_CTRL;     /* bit 0: floppy drive sounds on, bit 1: printer port sync, bit 2: printer */
__sfr __at 0x42 PRN_STAT;     /* bit 0: a printed byte is waiting */
__sfr __at 0x43 PRN_DATA;     /* the next printed byte */
__sfr __at 0x40 TIKI_CTRL;    /* bit 0 pause, bit 1 hold in reset, bit 2 no keys to the Tiki */
__sfr __at 0x50 OSD_ADDR_LO;  /* text address: row * 64 + column */
__sfr __at 0x51 OSD_ADDR_HI;
__sfr __at 0x52 OSD_DATA;     /* write a character, address + 1 */
__sfr __at 0x53 OSD_SHOW;     /* bit 0: show the text window */
__sfr __at 0x70 HD_REQ;       /* read: bit 0 read, bit 1 write, bit 2 drive; write: done, bit 0 = failed */
__sfr __at 0x71 HD_BLK_LO;    /* the request's 512-byte block in the image */
__sfr __at 0x72 HD_BLK_HI;
__sfr __at 0x73 HD_BUF_RST;   /* write: buffer index to 0 */
__sfr __at 0x74 HD_BUF;       /* buffer byte at the index, index + 1 */
__sfr __at 0x75 HD_MOUNT;     /* bits 1-0: hard disk 0/1 has an image */
__sfr __at 0x6C MENU_BTN;     /* bit 0: DRIVE side button or F12, bit 1: NMI side button or F11 */
__sfr __at 0xFE HW_VERSION;
__sfr __at 0xFF DEBUG_OUT;

#define TIKI_PAUSE  1
#define TIKI_RESET  2
#define TIKI_NOKEYS 4

#define KEY_PORT 0x60          /* 60-6B: Tiki key matrix columns, 1 = pressed */

#define WINDOW ((uint8_t *)0xC000)
#define PAGE_A (0x100000UL / 16384)     /* first SRAM page of drive A */
#define PAGE_B (0x200000UL / 16384)

static inline uint16_t ms_now(void)
{
    uint8_t lo = MS_LO;
    return ((uint16_t)MS_HI << 8) | lo;
}

/* read any I/O port (for the key matrix) */
uint8_t io_in(uint8_t port);

void dbg_puts(const char *s);
void dbg_hex(uint32_t v, uint8_t digits);

#endif
