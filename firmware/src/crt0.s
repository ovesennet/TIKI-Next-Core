; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; crt0.s - start-up code for the helper CPU. The program is loaded into RAM
; (SRAM) by the Next firmware, so the initialised data is copied from
; _INITIALIZER to _INITIALIZED and the rest of the data area is cleared.
; Stack at the top of the program area (BFFF down); C000-FFFF is the window.

        .module crt0
        .globl  _main
        .globl  l__INITIALIZER, s__INITIALIZER, s__INITIALIZED
        .globl  l__DATA, s__DATA

        .area   _HEADER (ABS)
        .org    0x0000
        di
        ld      sp, #0xC000
        call    gsinit
        call    _main
halt_here:
        halt
        jr      halt_here

        ; order of the areas in memory
        .area   _HOME
        .area   _CODE
        .area   _INITIALIZER
        .area   _GSINIT
        .area   _GSFINAL
        .area   _DATA
        .area   _INITIALIZED
        .area   _BSEG
        .area   _BSS
        .area   _HEAP

        .area   _GSINIT
gsinit::
        ; clear _DATA
        ld      bc, #l__DATA
        ld      a, b
        or      a, c
        jr      z, clear_done
        ld      hl, #s__DATA
        ld      (hl), #0
        dec     bc
        ld      a, b
        or      a, c
        jr      z, clear_done
        ld      de, #s__DATA + 1
        ldir
clear_done:
        ; copy the initial values of initialised data
        ld      bc, #l__INITIALIZER
        ld      a, b
        or      a, c
        jr      z, copy_done
        ld      de, #s__INITIALIZED
        ld      hl, #s__INITIALIZER
        ldir
copy_done:

        .area   _GSFINAL
        ret
