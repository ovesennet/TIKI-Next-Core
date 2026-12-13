; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; GFXTEST.COM - graphics mode test for the Tiki-100 (runs under TIKO)
;
; Shows one test screen per graphics mode:
;   mode 1: 1024 x 256, 2 colours   (8 pixels per byte, 1 bit each)
;   mode 2:  512 x 256, 4 colours   (4 pixels per byte, 2 bits each)
;   mode 3:  256 x 256, 16 colours  (2 pixels per byte, 4 bits each)
; and steps through them on a key press: SPACE (or any other key) goes to
; the next mode, 1/2/3 pick a mode, BRYT (ESC) or Q returns to TIKO in text
; mode. What each screen should look like is in README.md.
;
; Hardware (docs/technical-reference.md section 1, rtl/tiki/tiki_video.vhd):
;   * Graphics RAM is 32 KB, 128 bytes per line in every mode, 256 lines.
;     The leftmost pixel of a byte is in its lowest bits; byte n+1 is to the
;     right of byte n.
;   * The palette index is always the 4 lowest bits of the pixel shift
;     register, so in modes 1 and 2 the upper index bits are the NEXT
;     pixels. The palettes below therefore repeat every 2 (mode 1) or 4
;     (mode 2) entries.
;   * Mode register I/O 0C: bits 5-4 mode, bit 7 palette write, bits 3-0
;     palette entry. Colour register I/O 14: RRRGGGBB, written inverted.
;   * Vertical scroll: AY-3-8912 register 14 (port A) via I/O 16/17. It is
;     added to the line address for CPU accesses too, so it is set to 0.
;   * System register I/O 1C bit 3 (VIRE) maps the graphics RAM over
;     0000-7FFF. All code and data here therefore live at 8000 and up: a small
;     loader at 0100 copies the program there first.
;
; The way the firmware is handled (its shadow copies of the mode and system
; registers, parking the cursor-blink hook, saving the scroll register) and
; the palette write sequence follow the Tiki-Elite port (src/plat/video.asm,
; same author), which ran on TIKO in MAME and tikiemul. The firmware addresses
; are those of TIKO; see README.md.

; --- I/O ports ---------------------------------------------------------------
PORT_MODE       equ $0C         ; graphics mode and palette index/strobe
PORT_PALETTE    equ $14         ; palette colour latch (inverted RRRGGGBB)
PORT_PSG_REG    equ $16         ; AY-3-8912 register select
PORT_PSG_DATA   equ $17         ; AY-3-8912 data
PORT_SYSTEM     equ $1C         ; system register: bit 3 = VIRE
PSG_SCROLL      equ 14          ; AY port A = vertical scroll

; --- TIKO firmware variables (above 8000, so visible while VIRE is on) ------
SYS_COPY        equ $FFC8       ; shadow of the system register
MODE_COPY       equ $F04D       ; shadow of the mode register
BLINK_HOOK      equ $F057       ; cursor-blink callback (3 bytes)

BDOS            equ $0005
BODY_ORG        equ $8000

; --- Screen layout (lines) ---------------------------------------------------
TITLE_Y         equ 4           ; mode name, 8 lines
STRIPE_Y        equ 16          ; stripes and fine checkerboard, 32 lines
STRIPE_H        equ 32
CHECK_Y         equ 52          ; coarse checkerboard, 4 rows of 8 lines
BAR_Y           equ 88          ; colour bars, 60 lines
BAR_H           equ 60
LABEL_Y         equ 151         ; palette entry number under each bar
BOX_Y0          equ 164         ; diagonals (left) and nested rectangles (right)
BOX_Y1          equ 237
FOOT_Y          equ 243         ; key help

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
    ld      a, 1
    ld      (cur_mode), a

show:
    call    draw_screen
wait_key:
    call    get_key
    cp      $1B                 ; BRYT / ESC
    jr      z, quit
    cp      $03                 ; CTRL-C
    jr      z, quit
    and     $DF                 ; upper case (digits become 10-19)
    cp      'Q'
    jr      z, quit
    sub     '1' & $DF
    cp      3
    jr      c, pick             ; 1, 2 or 3
    ld      a, (cur_mode)       ; any other key: next mode
    inc     a
    cp      4
    jr      c, set_cur
    ld      a, 1
    jr      set_cur
pick:
    inc     a
set_cur:
    ld      (cur_mode), a
    jr      show

quit:
    call    gfx_exit
    ld      c, 9
    ld      de, msg_bye
    call    BDOS
    jp      0                   ; warm boot back to the TIKO prompt

; A = next key from the console (waits). BDOS direct console I/O.
get_key:
    ld      c, 6
    ld      e, $FF
    call    BDOS
    or      a
    jr      z, get_key
    ret

; Throw away keys already typed.
kbd_flush:
    ld      c, 6
    ld      e, $FF
    call    BDOS
    or      a
    jr      nz, kbd_flush
    ret

; -----------------------------------------------------------------------------
; Entering and leaving graphics
; -----------------------------------------------------------------------------

gfx_init:
    ld      a, (MODE_COPY)
    ld      (saved_mode), a
    ; The firmware's cursor blink would draw into the picture: park its hook
    ; on a RET while we own the screen.
    di
    ld      hl, BLINK_HOOK
    ld      de, saved_hook
    ld      bc, 3
    ldir
    ld      a, $C9
    ld      (BLINK_HOOK), a
    ; TIKO scrolls its console with the hardware scroll: remember it, set 0.
    ld      a, PSG_SCROLL
    out     (PORT_PSG_REG), a
    in      a, (PORT_PSG_DATA)
    ld      (saved_scroll), a
    ld      a, PSG_SCROLL
    out     (PORT_PSG_REG), a
    xor     a
    out     (PORT_PSG_DATA), a
    ei
    ret

gfx_exit:
    call    vram_clear
    ld      hl, pal_text
    call    set_palette
    ld      a, (saved_mode)
    rrca
    rrca
    rrca
    rrca
    call    set_mode_hw
    di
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

; Map the graphics RAM over 0000-7FFF / map it out. Interrupts must be off.
vram_on:
    ld      a, (SYS_COPY)
    or      $08
    out     (PORT_SYSTEM), a
    ret
vram_off:
    ld      a, (SYS_COPY)
    out     (PORT_SYSTEM), a
    ret

; Zero all 32 KB of graphics RAM, two bytes per PUSH (SP walks down through
; the graphics RAM, so interrupts stay off).
vram_clear:
    di
    call    vram_on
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
    call    vram_off
    ei
    ret

; Select graphics mode A (1, 2 or 3) in the mode register.
set_mode_hw:
    and     3
    add     a, a
    add     a, a
    add     a, a
    add     a, a
    ld      b, a
    ld      hl, MODE_COPY
    di
    ld      a, (hl)
    and     $4F
    or      b
    ld      (hl), a
    out     (PORT_MODE), a
    ei
    ret

; Load the 16 palette entries from HL (plain RRRGGGBB).
set_palette:
    ld      b, 0
sp_loop:
    ld      a, (hl)
    inc     hl
    push    hl
    call    pal_write
    pop     hl
    inc     b
    ld      a, b
    cp      16
    jr      c, sp_loop
    ret

; Palette entry B = colour A (plain RRRGGGBB). Keeps B. The colour goes to
; the latch with the write bit low, then the entry is selected and the write
; bit held high for more than one line (the core writes the palette at the
; end of each line while bit 7 is set).
pal_write:
    cpl                         ; the hardware stores the colour inverted
    ld      e, a
    ld      hl, MODE_COPY
    di
    ld      a, (hl)
    and     $7F
    out     (PORT_MODE), a
    ld      a, e
    out     (PORT_PALETTE), a
    ld      a, (hl)
    and     $70
    or      b
    out     (PORT_MODE), a
    or      $80
    out     (PORT_MODE), a
    ld      c, 18               ; about 72 us at 4 MHz
pw_wait:
    dec     c
    jp      nz, pw_wait
    and     $7F
    out     (PORT_MODE), a
    ld      (hl), a
    ei
    ret

; -----------------------------------------------------------------------------
; One test screen for cur_mode
; -----------------------------------------------------------------------------

draw_screen:
    ; copy this mode's parameters into the v_ variables
    ld      a, (cur_mode)
    dec     a
    ld      hl, mode_tab
    ld      de, MODE_ENTRY
    jr      z, ds_found
ds_mul:
    add     hl, de
    dec     a
    jr      nz, ds_mul
ds_found:
    ld      de, v_first
    ld      bc, MODE_ENTRY
    ldir

    call    vram_clear
    ld      hl, (v_pal)
    call    set_palette
    ld      a, (cur_mode)
    call    set_mode_hw

    di
    call    vram_on
    call    draw_all
    call    vram_off
    ei
    ret

; Everything below runs with the graphics RAM mapped in and interrupts off.
draw_all:
    ; --- 1-pixel frame round the outermost pixels -------------------------
    ld      hl, (v_width)
    dec     hl
    ld      (r_x1), hl          ; x1 = width - 1
    ld      hl, 0
    ld      (r_x0), hl
    ld      (r_y0), hl
    ld      hl, 255
    ld      (r_y1), hl
    ld      a, 1
    call    draw_rect

    ; --- text ---------------------------------------------------------------
    ld      hl, (v_title)
    ld      de, 8
    ld      b, TITLE_Y
    call    text_at
    ld      hl, msg_keys
    ld      de, 8
    ld      b, FOOT_Y
    call    text_at

    ; --- stripes ------------------------------------------------------------
    ld      a, STRIPE_Y
    ld      (fb_y), a
    ld      a, STRIPE_H
    ld      (fb_h), a
    ld      a, 40
    ld      (fb_w), a
    ; vertical stripes, 1 pixel wide: colour 1, 0, 1, 0, ...
    ld      a, 2
    ld      (fb_col), a
    ld      a, 1
    ld      b, 0
    call    make_pat
    ld      (fb_p0), a
    ld      (fb_p1), a
    call    fill_bytes
    ; checkerboard of single pixels
    ld      a, 44
    ld      (fb_col), a
    ld      a, 1
    ld      b, 0
    call    make_pat
    ld      (fb_p0), a
    xor     a
    ld      b, 1
    call    make_pat
    ld      (fb_p1), a
    call    fill_bytes
    ; horizontal lines, 1 line high (even lines colour 1, odd lines 0)
    ld      a, 86
    ld      (fb_col), a
    ld      a, 1
    ld      b, 1
    call    make_pat
    ld      (fb_p0), a
    xor     a
    ld      (fb_p1), a
    call    fill_bytes

    ; --- coarse checkerboard: 31 x 4 cells of 4 bytes x 8 lines -----------
    ld      a, 4
    ld      (fb_w), a
    ld      a, 8
    ld      (fb_h), a
    ld      a, 1
    ld      b, 1
    call    make_pat
    ld      (fb_p0), a
    ld      (fb_p1), a
    xor     a
    ld      (cb_row), a
cb_rows:
    ld      a, (cb_row)
    add     a, a
    add     a, a
    add     a, a
    add     a, CHECK_Y
    ld      (fb_y), a
    ld      a, (cb_row)
    and     1                   ; odd rows start one cell in
    ld      c, a
    add     a, a
    add     a, a
    add     a, 2
    ld      (fb_col), a
cb_cells:
    call    fill_bytes
    ld      a, (fb_col)
    add     a, 8                ; every second cell
    ld      (fb_col), a
    cp      126
    jr      c, cb_cells
    ld      a, (cb_row)
    inc     a
    ld      (cb_row), a
    cp      4
    jr      c, cb_rows

    ; --- colour bars: every palette entry ---------------------------------
    call    draw_bars

    ; --- diagonals in a box on the left half -------------------------------
    ld      hl, 8
    ld      (r_x0), hl
    ld      hl, (v_width)
    srl     h
    rr      l
    ld      de, -9
    add     hl, de
    ld      (r_x1), hl          ; width / 2 - 9
    ld      hl, BOX_Y0
    ld      (r_y0), hl
    ld      hl, BOX_Y1
    ld      (r_y1), hl
    ld      a, 1
    call    draw_rect
    ; the two corner-to-corner diagonals
    call    colour_a2
    ld      (ln_c), a
    ld      hl, (r_x0)
    ld      (ln_x0), hl
    ld      hl, (r_x1)
    ld      (ln_x1), hl
    ld      hl, BOX_Y0
    ld      (ln_y0), hl
    ld      hl, BOX_Y1
    ld      (ln_y1), hl
    call    draw_line
    ld      hl, (r_x0)
    ld      (ln_x0), hl
    ld      hl, (r_x1)
    ld      (ln_x1), hl
    ld      hl, BOX_Y1
    ld      (ln_y0), hl
    ld      hl, BOX_Y0
    ld      (ln_y1), hl
    call    draw_line
    ; 45 degree lines (one pixel right per line) every width/16 pixels
    ld      hl, (v_width)
    srl     h
    rr      l
    srl     h
    rr      l
    srl     h
    rr      l
    srl     h
    rr      l
    ld      (dg_step), hl
    ld      de, (r_x0)
    add     hl, de
    ld      (dg_x), hl
dg_loop:
    ld      hl, (dg_x)
    ld      de, BOX_Y1 - BOX_Y0
    add     hl, de              ; HL = end x
    ld      de, (r_x1)
    ex      de, hl
    or      a
    sbc     hl, de              ; r_x1 - end x
    jr      c, dg_done
    jr      z, dg_done
    ld      (ln_x1), de
    ld      hl, (dg_x)
    ld      (ln_x0), hl
    ld      hl, BOX_Y0
    ld      (ln_y0), hl
    ld      hl, BOX_Y1
    ld      (ln_y1), hl
    call    colour_a3
    ld      (ln_c), a
    call    draw_line
    ld      hl, (dg_x)
    ld      de, (dg_step)
    add     hl, de
    ld      (dg_x), hl
    jr      dg_loop
dg_done:

    ; --- nested filled rectangles on the right half ------------------------
    ld      a, 66
    ld      (fb_col), a
    ld      a, 58
    ld      (fb_w), a
    ld      a, BOX_Y0
    ld      (fb_y), a
    ld      a, BOX_Y1 - BOX_Y0 + 1
    ld      (fb_h), a
    ld      a, 1
    ld      (nr_c), a
nr_loop:
    ld      a, (nr_c)
    ld      b, a
    call    make_pat
    ld      (fb_p0), a
    ld      (fb_p1), a
    call    fill_bytes
    ld      a, (nr_c)           ; next colour: 1, 2, ... N-1, 0, 1, ...
    inc     a
    ld      hl, v_ncol
    cp      (hl)
    jr      c, nr_col
    xor     a
nr_col:
    ld      (nr_c), a
    ld      a, (fb_col)
    add     a, 2
    ld      (fb_col), a
    ld      a, (fb_w)
    sub     4
    ld      (fb_w), a
    ld      a, (fb_y)
    add     a, 4
    ld      (fb_y), a
    ld      a, (fb_h)
    sub     8
    ld      (fb_h), a
    cp      9
    jr      nc, nr_loop
    ret

; A = a second line colour: 2 if the mode has it, else 1. colour_a3: 3 or 1.
colour_a2:
    ld      a, (v_ncol)
    cp      3
    ld      a, 1
    ret     c
    inc     a
    ret
colour_a3:
    ld      a, (v_ncol)
    cp      3
    ld      a, 1
    ret     c
    ld      a, 3
    ret

; Colour bars across byte columns v_barcol0 .. v_barcol0 + ncol * v_barw,
; each labelled with its palette entry (hex) and framed by a 1-pixel box.
draw_bars:
    ld      a, BAR_Y
    ld      (fb_y), a
    ld      a, BAR_H
    ld      (fb_h), a
    ld      a, (v_barw)
    ld      (fb_w), a
    ld      a, (v_barcol0)
    ld      (fb_col), a
    xor     a
    ld      (bar_i), a
bar_loop:
    ld      a, (bar_i)
    ld      b, a
    call    make_pat
    ld      (fb_p0), a
    ld      (fb_p1), a
    call    fill_bytes
    ; label x = bar start + half the bar width - 4
    ld      a, (fb_col)
    call    col_to_x
    push    hl
    ld      a, (v_barw)
    call    col_to_x
    srl     h
    rr      l
    pop     de
    add     hl, de
    ld      de, -4
    add     hl, de
    ex      de, hl
    ld      a, (bar_i)
    add     a, '0'
    cp      '9' + 1
    jr      c, bar_dig
    add     a, 'A' - '9' - 1
bar_dig:
    ld      (one_char), a
    ld      hl, one_char
    ld      b, LABEL_Y
    call    text_at
    ld      a, (fb_col)
    ld      hl, v_barw
    add     a, (hl)
    ld      (fb_col), a
    ld      a, (bar_i)
    inc     a
    ld      (bar_i), a
    ld      hl, v_ncol
    cp      (hl)
    jr      c, bar_loop
    ; frame one pixel outside the bars (fb_col is now the end column)
    ld      a, (fb_col)
    call    col_to_x
    ld      (r_x1), hl
    ld      a, (v_barcol0)
    call    col_to_x
    dec     hl
    ld      (r_x0), hl
    ld      hl, BAR_Y - 1
    ld      (r_y0), hl
    ld      hl, BAR_Y + BAR_H
    ld      (r_y1), hl
    ld      a, 1
    jp      draw_rect

; HL = byte column A converted to a pixel x (A << xshift).
col_to_x:
    ld      l, a
    ld      h, 0
    ld      a, (v_xshift)
ctx_loop:
    add     hl, hl
    dec     a
    jr      nz, ctx_loop
    ret

; -----------------------------------------------------------------------------
; Drawing primitives
; -----------------------------------------------------------------------------

; A = a byte whose even pixels have colour A and odd pixels colour B.
make_pat:
    push    bc
    push    de
    push    hl
    ld      d, a                ; even
    ld      e, b                ; odd
    ld      a, (v_ppb)
    srl     a
    ld      b, a                ; pixel pairs per byte
    ld      c, 0
mp_loop:
    ld      a, e                ; build from the rightmost (highest) pixel
    call    mp_push
    ld      a, d
    call    mp_push
    djnz    mp_loop
    ld      a, c
    pop     hl
    pop     de
    pop     bc
    ret
mp_push:                        ; C = (C << bpp) | (A & pixmask)
    ld      hl, v_pixmask
    and     (hl)
    ld      l, a
    ld      a, (v_bpp)
mp_sh:
    sla     c
    dec     a
    jr      nz, mp_sh
    ld      a, l
    or      c
    ld      c, a
    ret

; Fill fb_h lines from line fb_y, fb_w bytes from byte column fb_col: even
; lines with fb_p0, odd lines with fb_p1.
fill_bytes:
    ld      a, (fb_y)
    ld      e, a
    ld      a, (fb_h)
    ld      b, a
fb_row:
    push    bc
    ld      a, e
    srl     a                   ; line * 128: high byte = line / 2 ...
    ld      h, a
    ld      a, (fb_col)
    jr      nc, fb_even
    or      $80                 ; ... low byte bit 7 = line bit 0
fb_even:
    ld      l, a
    ld      a, e
    and     1
    ld      a, (fb_p0)
    jr      z, fb_pat
    ld      a, (fb_p1)
fb_pat:
    ld      c, a
    ld      a, (fb_w)
    ld      b, a
fb_byte:
    ld      (hl), c
    inc     hl
    djnz    fb_byte
    pop     bc
    inc     e
    djnz    fb_row
    ret

; Set pixel (HL = x, E = y) to colour C. Keeps BC, DE, HL.
pset:
    push    bc
    push    de
    push    hl
    ld      a, (v_submask)
    and     l
    ld      b, a                ; pixel number within the byte
    ld      a, (v_xshift)
ps_sh:
    srl     h
    rr      l
    dec     a
    jr      nz, ps_sh           ; L = byte column
    ld      a, e
    srl     a
    ld      h, a
    ld      a, l
    jr      nc, ps_even
    or      $80
ps_even:
    ld      l, a                ; HL = address
    ld      a, (v_bpplog)
    or      a
    jr      z, ps_pos
ps_pl:
    sla     b
    dec     a
    jr      nz, ps_pl           ; B = bit position
ps_pos:
    ld      a, (v_pixmask)
    ld      d, a
    and     c
    ld      c, a
    ld      a, b
    or      a
    jr      z, ps_write
ps_rot:
    sla     d
    sla     c
    djnz    ps_rot
ps_write:
    ld      a, d
    cpl
    and     (hl)
    or      c
    ld      (hl), a
    pop     hl
    pop     de
    pop     bc
    ret

; Outline of the rectangle (r_x0, r_y0) - (r_x1, r_y1) in colour A.
draw_rect:
    ld      (ln_c), a
    ld      hl, (r_y0)          ; top
    ld      (ln_y0), hl
    ld      (ln_y1), hl
    ld      hl, (r_x0)
    ld      (ln_x0), hl
    ld      hl, (r_x1)
    ld      (ln_x1), hl
    call    draw_line
    ld      hl, (r_y1)          ; bottom
    ld      (ln_y0), hl
    ld      (ln_y1), hl
    ld      hl, (r_x0)
    ld      (ln_x0), hl
    ld      hl, (r_x1)
    ld      (ln_x1), hl
    call    draw_line
    ld      hl, (r_y0)          ; left
    ld      (ln_y0), hl
    ld      hl, (r_y1)
    ld      (ln_y1), hl
    ld      hl, (r_x0)
    ld      (ln_x0), hl
    ld      (ln_x1), hl
    call    draw_line
    ld      hl, (r_y0)          ; right
    ld      (ln_y0), hl
    ld      hl, (r_y1)
    ld      (ln_y1), hl
    ld      hl, (r_x1)
    ld      (ln_x0), hl
    ld      (ln_x1), hl
    jp      draw_line

; Bresenham line from (ln_x0, ln_y0) to (ln_x1, ln_y1) in colour ln_c.
; Changes ln_x0 and ln_y0.
draw_line:
    ld      hl, (ln_x1)
    ld      de, (ln_x0)
    or      a
    sbc     hl, de
    ld      bc, 1
    jr      nc, dl_xpos
    call    neg_hl
    ld      bc, -1
dl_xpos:
    ld      (ln_dx), hl
    ld      (ln_sx), bc
    ld      hl, (ln_y1)
    ld      de, (ln_y0)
    or      a
    sbc     hl, de
    ld      bc, 1
    jr      nc, dl_ypos
    call    neg_hl
    ld      bc, -1
dl_ypos:
    ld      (ln_dy), hl
    ld      (ln_sy), bc
    ex      de, hl
    ld      hl, (ln_dx)
    or      a
    sbc     hl, de
    ld      (ln_err), hl        ; err = dx - dy
dl_loop:
    ld      hl, (ln_x0)
    ld      a, (ln_y0)
    ld      e, a
    ld      a, (ln_c)
    ld      c, a
    call    pset
    ld      de, (ln_x1)
    or      a
    sbc     hl, de
    jr      nz, dl_step
    ld      hl, (ln_y0)
    ld      de, (ln_y1)
    or      a
    sbc     hl, de
    ret     z
dl_step:
    ld      hl, (ln_err)
    add     hl, hl              ; e2 = 2 * err
    push    hl
    ld      de, (ln_dy)
    add     hl, de              ; e2 > -dy ?
    bit     7, h
    jr      nz, dl_nox
    ld      a, h
    or      l
    jr      z, dl_nox
    ld      hl, (ln_err)
    or      a
    sbc     hl, de
    ld      (ln_err), hl
    ld      hl, (ln_x0)
    ld      de, (ln_sx)
    add     hl, de
    ld      (ln_x0), hl
dl_nox:
    pop     hl
    ld      de, (ln_dx)
    or      a
    sbc     hl, de              ; e2 < dx ?
    bit     7, h
    jr      z, dl_loop
    ld      hl, (ln_err)
    add     hl, de
    ld      (ln_err), hl
    ld      hl, (ln_y0)
    ld      de, (ln_sy)
    add     hl, de
    ld      (ln_y0), hl
    jr      dl_loop

neg_hl:
    xor     a
    sub     l
    ld      l, a
    sbc     a, a
    sub     h
    ld      h, a
    ret

; Text: HL -> zero-terminated string, DE = pixel x, B = top line. Colour 1.
; One font pixel per screen pixel in every mode.
text_at:
    ld      (tx_x), de
    ld      a, b
    ld      (tx_y), a
tx_loop:
    ld      a, (hl)
    or      a
    ret     z
    inc     hl
    push    hl
    call    draw_char
    ld      hl, (tx_x)
    ld      de, 8
    add     hl, de
    ld      (tx_x), hl
    pop     hl
    jr      tx_loop

draw_char:
    sub     $20
    cp      $7F - $20
    jr      c, dc_ok
    xor     a                   ; unknown: a space
dc_ok:
    ld      l, a
    ld      h, 0
    add     hl, hl
    add     hl, hl
    add     hl, hl
    ld      de, font
    add     hl, de
    ld      a, (tx_y)
    ld      e, a
    ld      b, 8
dc_row:
    ld      a, (hl)
    inc     hl
    push    hl
    push    bc
    ld      d, a
    ld      hl, (tx_x)
    ld      c, 1
    ld      b, 8
dc_px:
    srl     d                   ; bit 0 = leftmost pixel
    call    c, pset
    inc     hl
    djnz    dc_px
    pop     bc
    pop     hl
    inc     e
    djnz    dc_row
    ret

; -----------------------------------------------------------------------------
; Data
; -----------------------------------------------------------------------------

; Per mode: copied to v_first.. by draw_screen.
MODE_ENTRY      equ 15
mode_tab:
    ;       xshift submask bpplog bpp pixmask ppb ncol width  palette title     barw barcol0
    defb    3, 7, 0, 1, $01, 8, 2
    defw    1024, pal_m1, title_m1
    defb    62, 2
    defb    2, 3, 1, 2, $03, 4, 4
    defw    512, pal_m2, title_m2
    defb    31, 2
    defb    1, 1, 2, 4, $0F, 2, 16
    defw    256, pal_m3, title_m3
    defb    7, 8

; Mode 1: 2 colours. The index's bit 0 is the pixel, bits 1-3 are the next
; pixels, so even entries are colour 0 and odd entries colour 1.
pal_m1:
    defb    $00, $FF, $00, $FF, $00, $FF, $00, $FF
    defb    $00, $FF, $00, $FF, $00, $FF, $00, $FF
; Mode 2: 4 colours, repeating every 4 entries: black, white, red, green.
pal_m2:
    defb    $00, $FF, $E0, $1C, $00, $FF, $E0, $1C
    defb    $00, $FF, $E0, $1C, $00, $FF, $E0, $1C
; Mode 3: 16 colours (RRRGGGBB).
pal_m3:
    defb    $00                 ;  0 black
    defb    $FF                 ;  1 white
    defb    $E0                 ;  2 red
    defb    $1C                 ;  3 green
    defb    $03                 ;  4 blue
    defb    $FC                 ;  5 yellow
    defb    $1F                 ;  6 cyan
    defb    $E3                 ;  7 magenta
    defb    $60                 ;  8 dark red
    defb    $0C                 ;  9 dark green
    defb    $02                 ; 10 dark blue
    defb    $F0                 ; 11 orange
    defb    $49                 ; 12 dark grey
    defb    $B6                 ; 13 light grey
    defb    $6C                 ; 14 olive
    defb    $9B                 ; 15 light blue
; Restored for the TIKO console on exit (as Tiki-Elite does).
pal_text:
    defb    $00, $FF, $00, $FF, $00, $FF, $00, $FF
    defb    $00, $FF, $00, $FF, $00, $FF, $00, $FF

title_m1:
    defm    "MODE 1: 1024 X 256, 2 COLOURS"
    defb    0
title_m2:
    defm    "MODE 2: 512 X 256, 4 COLOURS"
    defb    0
title_m3:
    defm    "MODE 3: 256 X 256, 16 COLOURS"
    defb    0
msg_keys:
    defm    "SPACE:NEXT 1-3:MODE BRYT:EXIT"
    defb    0
msg_bye:
    defm    "GFXTEST: back to text mode", 13, 10, "$"

font:
    INCLUDE "font.inc"

; --- Variables ---------------------------------------------------------------
v_first:
v_xshift:   defb 0
v_submask:  defb 0
v_bpplog:   defb 0
v_bpp:      defb 0
v_pixmask:  defb 0
v_ppb:      defb 0
v_ncol:     defb 0
v_width:    defw 0
v_pal:      defw 0
v_title:    defw 0
v_barw:     defb 0
v_barcol0:  defb 0

cur_mode:   defb 1
saved_mode: defb 0
saved_scroll: defb 0
saved_hook: defs 3
cpm_sp:     defw 0
clr_sp:     defw 0

fb_col:     defb 0
fb_w:       defb 0
fb_y:       defb 0
fb_h:       defb 0
fb_p0:      defb 0
fb_p1:      defb 0
cb_row:     defb 0
bar_i:      defb 0
nr_c:       defb 0
one_char:   defb 0, 0

r_x0:       defw 0
r_y0:       defw 0
r_x1:       defw 0
r_y1:       defw 0
ln_x0:      defw 0
ln_y0:      defw 0
ln_x1:      defw 0
ln_y1:      defw 0
ln_c:       defb 0
ln_dx:      defw 0
ln_dy:      defw 0
ln_sx:      defw 0
ln_sy:      defw 0
ln_err:     defw 0
dg_x:       defw 0
dg_step:    defw 0
tx_x:       defw 0
tx_y:       defb 0

            defs 256
stack_top:
