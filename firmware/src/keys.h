/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * keys.h - keys for the menu, read from the Tiki key matrix (Next and PS/2
 * keyboards together)
 */
#ifndef KEYS_H
#define KEYS_H

#include <stdint.h>

#define K_NONE  0
#define K_UP    1
#define K_DOWN  2
#define K_PGUP  3
#define K_PGDN  4
#define K_ENTER 5
#define K_BACK  6      /* BRYT: BREAK on the Next, Esc on PS/2 */
#define K_DEL   7      /* SLETT: DELETE on the Next, Backspace on PS/2 */
/* letters 'A'..'Z', digits '0'..'9', '.' and ':' (SHIFT + .) */

uint8_t key_get(void);     /* a new key press (with repeat for the cursor keys), or K_NONE */
uint8_t keys_any(void);    /* 1 while any key is held */

#endif
