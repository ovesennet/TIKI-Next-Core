; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; RASTER.COM - printer port sync test for the Tiki-100 (runs under TIKO)
;
; Tests the Z80 PIO and the "printer port sync" cable (on the real machine a
; cable from the video expansion port to the printer port; in the core the
; setting "Printer port sync" in the disk menu's Settings page): VSYNC on
; PIO port A bit 0 (active high) and /HSYNC on bit 1 (active low), as the
; video expansion port gives them (sheet 5: pin 27 VSYNC, pin 16 /HSYNC).
; This is how the
; Darklite demos make their raster effects.
;
; The graphics RAM is cleared and mode 3 (16 colours) selected, so every
; pixel uses palette entry 0. The PIO interrupts at the start of each HSYNC
; (bit mode, monitoring bit 1, OR, active low: interrupt control word 97,
; mask FD, as in "The Hollow"); the interrupt routine counts lines from
; VSYNC and writes the colour register, and the palette entry 0 is
; rewritten from it at the end of every line (mode register bit 7 held set).
; So each line gets its own colour: the screen shows 256 thin colour bands,
; colour = line counter + a phase that moves one step per frame, so the
; bands roll slowly upwards.
;
; Without the sync (setting off, or no PIO) port A reads FF: no interrupt
; comes, and after a second the program gives up and says so.
;
; Any key returns to TIKO.
;
; The interrupt vector: TIKO's mode 2 vector table (page I) is copied to
; IM2_PAGE and the PIO's entry (PIO_VEC) set there, so TIKO's own CTC
; interrupts (keyboard, clock) go on working. I is put back on exit.
;
; The handling of the firmware (shadow registers, the cursor-blink hook,
; the scroll register) follows software/gfxtest/gfxtest.asm.

; --- I/O ports ---------------------------------------------------------------
PORT_PIO_A      equ $08         ; PIO port A data
PORT_PIO_AC     equ $0A         ; PIO port A control
PORT_MODE       equ $0C         ; graphics mode and palette index/strobe
PORT_PALETTE    equ $14         ; palette colour latch (inverted RRRGGGBB)
PORT_PSG_REG    equ $16         ; AY-3-8912 register select
PORT_PSG_DATA   equ $17         ; AY-3-8912 data
PORT_SYSTEM     equ $1C         ; system register: bit 3 = VIRE
PSG_SCROLL      equ 14          ; AY port A = vertical scroll

; --- TIKO firmware variables -------------------------------------------------
SYS_COPY        equ $FFC8       ; shadow of the system register
MODE_COPY       equ $F04D       ; shadow of the mode register
BLINK_HOOK      equ $F057       ; cursor-blink callback (3 bytes)

BDOS            equ $0005
BODY_ORG        equ $8000
IM2_PAGE        equ $BE         ; our copy of the vector table: BE00-BEFF
PIO_VEC         equ $F8         ; the PIO's vector (an entry TIKO leaves free)

    EXTERN  __body_head, __body_tail

; =============================================================================
    SECTION loader
    ORG     $0100
; =============================================================================

; CP/M loads the whole file at 0100. Copy the body up to 8000 and run it.
loader:
    ld      hl, loader_end
    ld      de, BODY_ORG
    ld      bc, __body_tail - __body_head
    ldir
    jp      main
loader_end:

; =============================================================================
    SECTION body
    ORG     BODY_ORG
; =============================================================================

main:
    ld      (cpm_sp), sp
    ld      sp, stack_top
    call    kbd_flush
    call    gfx_init
    call    pio_init

    ; wait up to about a second (50 frames) for the first interrupts
    ld      b, 0
    ld      c, 8
wait_sync:
    ld      a, (frames)
    or      a
    jr      nz, running
    call    delay_ms
    djnz    wait_sync
    dec     c
    jr      nz, wait_sync
    call    quit_hw
    ld      de, msg_nosync
    jr      leave

running:
    call    get_key_nowait
    jr      z, running
    call    quit_hw
    ld      de, msg_bye
leave:
    ld      c, 9
    call    BDOS
    jp      0                   ; warm boot back to the TIKO prompt

; Z = no key, else A = key. BDOS direct console I/O.
get_key_nowait:
    ld      c, 6
    ld      e, $FF
    call    BDOS
    or      a
    ret

; Throw away keys already typed.
kbd_flush:
    call    get_key_nowait
    jr      nz, kbd_flush
    ret

; About 0.5 ms at 4 MHz (keeps BC).
delay_ms:
    push    bc
    ld      b, 150
dm_loop:
    djnz    dm_loop
    pop     bc
    ret

; -----------------------------------------------------------------------------
; Graphics: clear, mode 3, palette entry 0 written every line
; -----------------------------------------------------------------------------

gfx_init:
    ld      a, (MODE_COPY)
    ld      (saved_mode), a
    di
    ld      hl, BLINK_HOOK
    ld      de, saved_hook
    ld      bc, 3
    ldir
    ld      a, $C9
    ld      (BLINK_HOOK), a
    ld      a, PSG_SCROLL
    out     (PORT_PSG_REG), a
    in      a, (PORT_PSG_DATA)
    ld      (saved_scroll), a
    ld      a, PSG_SCROLL
    out     (PORT_PSG_REG), a
    xor     a
    out     (PORT_PSG_DATA), a
    call    vram_clear          ; (leaves interrupts off)
    ; mode 3, palette write on, entry 0; the colour register is black
    ld      a, $FF
    out     (PORT_PALETTE), a
    ld      a, $B0
    ld      (MODE_COPY), a
    out     (PORT_MODE), a
    ei
    ret

; Zero all 32 KB of graphics RAM, two bytes per PUSH. Interrupts stay off.
vram_clear:
    di
    ld      a, (SYS_COPY)
    or      $08
    out     (PORT_SYSTEM), a
    ld      (clr_sp), sp
    ld      sp, $8000
    ld      hl, 0
    ld      b, 0                ; 256 x 64 pushes = 32 KB
vc_loop:
    REPT    64
    push    hl
    ENDR
    djnz    vc_loop
    ld      sp, (clr_sp)
    ld      a, (SYS_COPY)
    out     (PORT_SYSTEM), a
    ret

; -----------------------------------------------------------------------------
; PIO and the interrupt
; -----------------------------------------------------------------------------

pio_init:
    di
    ld      a, i
    ld      (saved_i), a
    ld      h, a                ; copy TIKO's vector table
    ld      l, 0
    ld      de, IM2_PAGE * 256
    ld      bc, 256
    ldir
    ld      hl, line_isr
    ld      (IM2_PAGE * 256 + PIO_VEC), hl
    ld      a, IM2_PAGE
    ld      i, a
    ld      a, PIO_VEC          ; vector
    out     (PORT_PIO_AC), a
    ld      a, $CF              ; mode 3 (bit mode)
    out     (PORT_PIO_AC), a
    ld      a, $03              ; bits 0 and 1 are inputs
    out     (PORT_PIO_AC), a
    ld      a, $97              ; interrupt on, OR, active low, mask follows
    out     (PORT_PIO_AC), a
    ld      a, $FD              ; watch bit 1 (HSYNC) only
    out     (PORT_PIO_AC), a
    ei
    ret

; Everything back as TIKO had it.
quit_hw:
    di
    ld      a, $07              ; PIO interrupt off
    out     (PORT_PIO_AC), a
    ld      a, $4F              ; port A back to input
    out     (PORT_PIO_AC), a
    ld      a, (saved_i)
    ld      i, a
    call    vram_clear
    ; text palette: even entries black, odd white (as gfxtest)
    ld      b, 0
qh_pal:
    ld      a, b
    and     1
    jr      z, qh_black
    xor     a                   ; white, stored inverted
    jr      qh_set
qh_black:
    ld      a, $FF
qh_set:
    out     (PORT_PALETTE), a
    ld      a, b
    or      $80
    out     (PORT_MODE), a
    ld      c, 20               ; more than one line
qh_wait:
    dec     c
    jr      nz, qh_wait
    inc     b
    ld      a, b
    cp      16
    jr      c, qh_pal
    ld      a, (saved_mode)
    and     $7F
    ld      (MODE_COPY), a
    out     (PORT_MODE), a
    ld      a, PSG_SCROLL
    out     (PORT_PSG_REG), a
    ld      a, (saved_scroll)
    out     (PORT_PSG_DATA), a
    ld      hl, saved_hook
    ld      de, BLINK_HOOK
    ld      bc, 3
    ldir
    ei
    jp      kbd_flush

; The start of each HSYNC. During VSYNC (port A bit 0 high) the line counter
; is held at 0 and the phase moves on once per frame; on the other lines
; the colour for the next line goes to the colour register.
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
    cpl                         ; stored inverted
    out     (PORT_PALETTE), a
    pop     hl
    pop     af
    ei
    reti
li_vsync:
    ld      a, (lcount)
    or      a
    jr      z, li_held          ; still in the same VSYNC
    xor     a
    ld      (lcount), a
    ld      hl, phase
    dec     (hl)
    ld      hl, frames
    inc     (hl)
    jr      nz, li_held
    dec     (hl)                ; stays at FF
li_held:
    pop     hl
    pop     af
    ei
    reti

; -----------------------------------------------------------------------------
; Data
; -----------------------------------------------------------------------------

msg_bye:
    defm    "RASTER: back to text mode", 13, 10, "$"
msg_nosync:
    defm    "RASTER: no line interrupts from the PIO.", 13, 10
    defm    "Turn on Printer port sync in the disk menu (Settings).", 13, 10, "$"

lcount:     defb 0
phase:      defb 0
frames:     defb 0
saved_i:    defb 0
saved_mode: defb 0
saved_scroll: defb 0
saved_hook: defs 3
cpm_sp:     defw 0
clr_sp:     defw 0
            defs 128
stack_top:
