/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * keys.c - menu keys from the Tiki key matrix. Positions as in MAME's
 * tiki100 driver: column (Y1 = 0) * 8 + bit.
 */
#include "keys.h"
#include "hw.h"

#define POS(col, bit) ((col) * 8 + (bit))

static const uint8_t special_pos[] = {
    POS(8, 4), POS(8, 7), POS(7, 7), POS(8, 5), POS(0, 3), POS(0, 2), POS(0, 6)
};                         /* up, down, SIDEOPP, SIDENED, RETUR, BRYT, SLETT */
static const uint8_t special_code[] = { K_UP, K_DOWN, K_PGUP, K_PGDN, K_ENTER, K_BACK, K_DEL };

/* 0-9 and . (for typing a file name); SHIFT + . is : */
static const uint8_t digit_pos[10] = {
    POS(6, 0), POS(1, 1), POS(2, 0), POS(2, 4), POS(3, 0),
    POS(3, 4), POS(4, 0), POS(4, 4), POS(5, 0), POS(5, 4)
};
#define POS_DOT   POS(5, 7)
#define POS_SHIFT POS(0, 1)

static const uint8_t letter_pos[26] = {
    POS(1, 3), POS(3, 7), POS(2, 7), POS(2, 6), POS(2, 5), POS(3, 2), POS(3, 6),  /* A-G */
    POS(4, 2), POS(5, 1), POS(4, 6), POS(5, 2), POS(5, 6), POS(4, 7), POS(4, 3),  /* H-N */
    POS(5, 5), POS(6, 1), POS(1, 6), POS(3, 1), POS(2, 2), POS(3, 5), POS(4, 5),  /* O-U */
    POS(3, 3), POS(2, 1), POS(2, 3), POS(4, 1), POS(1, 5)                         /* V-Z */
};

static uint8_t now[12], before[12];
static uint8_t held_code;
static uint16_t held_since, last_repeat;

uint8_t io_in(uint8_t port) __naked
{
    (void)port;
    __asm
        ld   c, a
        in   a, (c)
        ret
    __endasm;
}

static uint8_t down(const uint8_t *m, uint8_t pos)
{
    return (m[pos >> 3] >> (pos & 7)) & 1;
}

uint8_t keys_any(void)
{
    uint8_t c, any = 0;
    for (c = 0; c < 12; c++)
        any |= io_in(KEY_PORT + c);
    return any != 0;
}

uint8_t key_get(void)
{
    uint8_t c, i, code = K_NONE;
    uint16_t t = ms_now();

    for (c = 0; c < 12; c++) {
        before[c] = now[c];
        now[c] = io_in(KEY_PORT + c);
    }
    for (i = 0; i < sizeof(special_pos); i++)
        if (down(now, special_pos[i]) && !down(before, special_pos[i]))
            code = special_code[i];
    for (i = 0; i < 26; i++)
        if (down(now, letter_pos[i]) && !down(before, letter_pos[i]))
            code = 'A' + i;
    for (i = 0; i < 10; i++)
        if (down(now, digit_pos[i]) && !down(before, digit_pos[i]))
            code = '0' + i;
    if (down(now, POS_DOT) && !down(before, POS_DOT))
        code = down(now, POS_SHIFT) ? ':' : '.';

    if (code != K_NONE) {
        held_code = code;
        held_since = last_repeat = t;
        return code;
    }
    /* repeat for the cursor keys while held */
    if (held_code >= K_UP && held_code <= K_PGDN &&
        down(now, special_pos[held_code - K_UP])) {
        if ((uint16_t)(t - held_since) > 400 && (uint16_t)(t - last_repeat) > 80) {
            last_repeat = t;
            return held_code;
        }
    } else {
        held_code = K_NONE;
    }
    return K_NONE;
}
