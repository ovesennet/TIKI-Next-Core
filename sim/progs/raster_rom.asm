; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; raster_rom.asm - test ROM for tb_tiki100_core: the line interrupt of
; software/raster/raster.asm without TIKO. Runs from the ROM socket at reset
; (graphics RAM is all zero in simulation, so every pixel is palette entry
; 0). The PIO interrupts at the start of each HSYNC (port A bit 1, /HSYNC
; from the printer port sync, active low); the routine writes colour = line counter + phase,
; the counter held at 0 during VSYNC (bit 0), the phase one down per frame.
; Built by sim/run_tb_raster.ps1 with z88dk-z80asm.

PORT_PIO_A      equ $08
PORT_PIO_AC     equ $0A
PORT_MODE       equ $0C
PORT_PALETTE    equ $14
PIO_VEC         equ $F8
TABLE           equ $F1         ; vector table page (RAM)
lcount            equ $E000
phase           equ $E001
frames          equ $E002

    ORG     0
    di
    ld      sp, $F000
    ld      hl, line_isr
    ld      (TABLE * 256 + PIO_VEC), hl
    ld      a, TABLE
    ld      i, a
    im      2
    ld      a, $FF              ; black
    out     (PORT_PALETTE), a
    ld      a, $B0              ; mode 3, palette write on, entry 0
    out     (PORT_MODE), a
    ld      a, PIO_VEC
    out     (PORT_PIO_AC), a
    ld      a, $CF              ; bit mode
    out     (PORT_PIO_AC), a
    ld      a, $03              ; bits 0, 1 in
    out     (PORT_PIO_AC), a
    ld      a, $97              ; on, OR, active low, mask follows
    out     (PORT_PIO_AC), a
    ld      a, $FD              ; bit 1
    out     (PORT_PIO_AC), a
    ei
idle:
    jr      idle

line_isr:
    push    af
    push    hl
    in      a, (PORT_PIO_A)
    rrca
    jr      c, li_vsync
    ld      hl, lcount
    inc     (hl)
    ld      a, (phase)
    add     a, (hl)
    cpl
    out     (PORT_PALETTE), a
    pop     hl
    pop     af
    ei
    reti
li_vsync:
    ld      a, (lcount)
    or      a
    jr      z, li_held
    xor     a
    ld      (lcount), a
    ld      hl, phase
    dec     (hl)
    ld      hl, frames
    inc     (hl)
li_held:
    pop     hl
    pop     af
    ei
    reti
