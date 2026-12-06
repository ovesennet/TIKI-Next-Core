/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * sd.c - SD card in SPI mode, from the SD Physical Layer Simplified
 * Specification: CMD0, CMD8, CMD55 + ACMD41, CMD58 for the card type (SDHC
 * cards use block addresses, older SDSC cards byte addresses and CMD16),
 * CMD17 single-block read, CMD24 single-block write.
 */
#include "sd.h"
#include "hw.h"

static uint8_t sel_mask;      /* chip select of the card in use */
static uint8_t hc[2];         /* per card: 1 = SDHC/SDXC (block addresses) */

static uint8_t spi(uint8_t b)
{
    SPI_DATA = b;
    while (SPI_CTRL & 1)
        ;
    return SPI_DATA;
}

/* 512 bytes in from the card (the byte before them, the data token, has
   just been received with spi()): the first IN only starts the transfer
   of byte 0, then each IN returns one byte and starts the next. One
   transfer too many is started at the end; it is the first CRC byte. */
static void spi_in512(uint8_t *buf) __naked
{
    (void)buf;
    __asm
        in   a, (0x03)
        ld   c, #0x03
        ld   b, #0
        inir
        inir
        ret
    __endasm;
}

static void spi_out512(const uint8_t *buf) __naked
{
    (void)buf;
    __asm
        ld   c, #0x03
        ld   b, #0
        otir
        otir
        ret
    __endasm;
}

static void deselect(void)
{
    SPI_CTRL = 0;
    spi(0xFF);
}

/* send a command, return R1 (0xFF if the card does not answer) */
static uint8_t command(uint8_t cmd, uint32_t arg, uint8_t crc)
{
    uint8_t r, i;
    SPI_CTRL = sel_mask;
    spi(0xFF);
    spi(0x40 | cmd);
    spi((uint8_t)(arg >> 24));
    spi((uint8_t)(arg >> 16));
    spi((uint8_t)(arg >> 8));
    spi((uint8_t)arg);
    spi(crc);
    for (i = 0; i < 10; i++) {
        r = spi(0xFF);
        if (!(r & 0x80))
            break;
    }
    return r;
}

static uint8_t init(uint8_t card);

/* start a card; the SPI clock is back at 10 MHz afterwards, whether the
   card answered or not (a card that is not there must not leave the clock
   at 400 kHz for the other card) */
uint8_t sd_init(uint8_t card)
{
    uint8_t r = init(card);
    deselect();
    SPI_DIV = 0;                        /* 10 MHz */
    return r;
}

static uint8_t init(uint8_t card)
{
    uint8_t r, i, v2;
    uint8_t ocr[4];
    uint16_t t0;

    sel_mask = card ? 2 : 1;
    SPI_CTRL = 0;
    SPI_DIV = 24;                       /* 400 kHz */
    for (i = 0; i < 10; i++)            /* 80 clocks with CS high */
        spi(0xFF);

    if (command(0, 0, 0x95) != 1) {
        deselect();
        return 1;                       /* no card */
    }
    r = command(8, 0x1AA, 0x87);
    v2 = (r == 1);                      /* version 2 card: may be SDHC */
    if (v2) {
        for (i = 0; i < 4; i++)
            ocr[i] = spi(0xFF);
        if (ocr[2] != 0x01 || ocr[3] != 0xAA) {
            deselect();
            return 2;                   /* voltage not accepted */
        }
    }
    t0 = ms_now();
    do {
        command(55, 0, 0xFF);
        r = command(41, v2 ? 0x40000000UL : 0, 0xFF);
        if ((uint16_t)(ms_now() - t0) > 1000) {
            deselect();
            return 3;                   /* not ready within 1 s */
        }
    } while (r != 0);

    hc[card] = 0;
    if (command(58, 0, 0xFF) == 0) {
        for (i = 0; i < 4; i++)
            ocr[i] = spi(0xFF);
        if (ocr[0] & 0x40)
            hc[card] = 1;
    }
    if (!hc[card])
        command(16, 512, 0xFF);
    return 0;
}

uint8_t sd_read(uint8_t card, uint32_t lba, uint8_t *buf)
{
    uint16_t n;
    uint8_t r;
    sel_mask = card ? 2 : 1;
    if (command(17, hc[card] ? lba : lba << 9, 0xFF) != 0) {
        deselect();
        return 1;
    }
    for (n = 0; n < 50000; n++) {
        r = spi(0xFF);
        if (r != 0xFF)
            break;
    }
    if (r != 0xFE) {
        deselect();
        return 2;
    }
    spi_in512(buf);
    while (SPI_CTRL & 1)                /* first CRC byte */
        ;
    spi(0xFF);                          /* second CRC byte */
    deselect();
    return 0;
}

uint8_t sd_write(uint8_t card, uint32_t lba, const uint8_t *buf)
{
    uint8_t r;
    sel_mask = card ? 2 : 1;
    if (command(24, hc[card] ? lba : lba << 9, 0xFF) != 0) {
        deselect();
        return 1;
    }
    spi(0xFF);
    spi(0xFE);
    spi_out512(buf);
    spi(0xFF);                          /* CRC */
    spi(0xFF);
    r = spi(0xFF);
    if ((r & 0x1F) != 0x05) {
        deselect();
        return 2;
    }
    while (spi(0xFF) != 0xFF)           /* busy */
        ;
    deselect();
    return 0;
}
