/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * print.h - printing to a file on the SD card
 */
#ifndef PRINT_H
#define PRINT_H

#include <stdint.h>

#define PRN_NAME_LEN     16             /* "D:PRINT.TXT", with its 0 */
#define PRN_NAME_DEFAULT "D:PRINT.TXT"

extern char prn_name[PRN_NAME_LEN];     /* the print file, "C:NAME.EXT" / "D:..." */

void print_service(void);               /* call often: takes the printed bytes */
void print_flush(void);                 /* write what is collected, end the job */
uint8_t print_card(uint8_t *wanted);    /* card the file goes to (0/1, 0xFF = none);
                                           *wanted = the card the name asks for */

#endif
