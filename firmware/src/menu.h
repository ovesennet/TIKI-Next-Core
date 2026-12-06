/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 Tommy Ovesen
 *
 * menu.h - the on-screen disk menu
 */
#ifndef MENU_H
#define MENU_H

/* show the menu until it is closed; the Tiki is paused meanwhile */
void menu_run(void);

/* show the key help page until a key or button is pressed; the Tiki is
   paused meanwhile */
void help_open(void);

#endif
