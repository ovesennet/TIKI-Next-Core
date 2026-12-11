; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; SERTERM.COM - a minimal terminal on serial port A (runs under TIKO)
;
; Everything typed goes out on DART channel A, and everything that comes in
; is shown on the screen. In the ZX Spectrum Next core, port A is the
; Hayes modem in front of the Next's ESP Wi-Fi module, so typing AT and
; RETUR should give OK.
;
;   * RETUR sends CR, as terminals do towards a modem (the modem adds the
;     CR LF the ESP wants on AT+ commands).
;   * The modem echoes what it gets, so there is no local echo.
;   * Received CR, LF and backspace are passed on; other control characters
;     and bytes 7F-FF are not shown.
;   * ANSI / VT100 escape sequences (ESC [ ... letter, and ESC with one more
;     character such as ESC 7, ESC 8, ESC ( B) are dropped whole, so BBS
;     colour and cursor codes do not show up as text.
;   * BRYT (Esc) or CTRL-C returns to TIKO.
;   * SERTERM -H (or -HELP, /?) shows the main modem commands and returns.
;
; The port is polled. The baud rate is left as the monitor set it (CTC
; channel 0, normally 9600): CTC channel 2 counts channel 0's output and
; drives TIKO's keyboard timer, so channel 0 must not be changed. The DART
; is set to 8N1 at x16, the monitor's own setting, in case something
; changed it.

PORT_DATA_A     equ $04         ; DART channel A data
PORT_CTRL_A     equ $06         ; DART channel A control
BDOS            equ $0005
CMDTAIL         equ $0080       ; command line: length, then the text

    ORG     $0100

start:
    ; SERTERM -H / -HELP / /? : show the help and return
    ld      hl, CMDTAIL
    ld      b, (hl)             ; length of the command line
    inc     b
skip_space:
    inc     hl
    dec     b
    jr      z, terminal         ; nothing but spaces
    ld      a, (hl)
    cp      ' '
    jr      z, skip_space
    cp      '-'
    jr      z, option
    cp      '/'
    jr      nz, terminal
option:
    dec     b
    jr      z, terminal
    inc     hl
    ld      a, (hl)             ; CCP has made it upper case
    cp      'H'
    jr      z, help
    cp      '?'
    jr      nz, terminal
help:
    ld      de, help_text
    ld      c, 9
    jp      BDOS                ; returns to the CCP

terminal:
    ; DART channel A: WR4 x16 8N1, WR3 Rx 8 bits on, WR5 DTR RTS Tx 8 bits
    ; on, WR1 no interrupts
    ld      hl, dart_init
    ld      b, dart_init_end - dart_init
    ld      c, PORT_CTRL_A
    otir

    ld      de, banner
    ld      c, 9
    call    BDOS

main:
    ; empty the receiver first (it holds only three characters)
    in      a, (PORT_CTRL_A)
    and     $01
    jr      z, keyboard
    in      a, (PORT_DATA_A)
    call    show
    jr      main

keyboard:
    ld      c, 6                ; direct console I/O: E = FF reads a key,
    ld      e, $FF              ; 0 if none (no echo)
    call    BDOS
    or      a
    jr      z, main
    cp      $1B                 ; BRYT / Esc
    jr      z, quit
    cp      $03                 ; CTRL-C
    jr      z, quit
    call    send
    jr      main

quit:
    ld      de, bye
    ld      c, 9
    call    BDOS
    rst     0                   ; warm boot: back to TIKO

; send A on channel A when the transmit buffer is empty
send:
    push    af
send_wait:
    in      a, (PORT_CTRL_A)
    and     $04
    jr      z, send_wait
    pop     af
    out     (PORT_DATA_A), a
    ret

; show the received character A, unless it is part of an escape sequence
show:
    ld      b, a
    ld      a, (esc_state)
    or      a
    jr      nz, in_escape
    ld      a, b
    cp      $1B                 ; ESC starts a sequence
    jr      nz, show_plain
    ld      a, 1
    ld      (esc_state), a
    ret

in_escape:
    dec     a
    ld      a, b
    jr      nz, in_csi
    ; right after ESC
    cp      '['
    jr      nz, esc_short
    ld      a, 2                ; ESC [ : a control sequence
    ld      (esc_state), a
    ret
esc_short:
    cp      $20                 ; a control character ends it
    jr      c, esc_end
    cp      $30                 ; 20-2F: intermediate (as in ESC ( B), wait
    ret     c                   ; for the final character
    jr      esc_end             ; 30-7E: the final character
in_csi:
    cp      $40                 ; 00-3F: parameters (digits ; ?) and
    ret     c                   ; intermediates; 40-7E: the final letter
esc_end:
    xor     a
    ld      (esc_state), a
    ret

show_plain:
    cp      $0D
    jr      z, show_it
    cp      $0A
    jr      z, show_it
    cp      $08
    jr      z, show_it
    cp      $20
    ret     c
    cp      $7F
    ret     nc
show_it:
    ld      e, a
    ld      c, 2
    jp      BDOS

esc_state:
    defb    0                   ; 0 text, 1 after ESC, 2 in ESC [ ... sequence

dart_init:
    defb    $04, $44            ; WR4: x16, 1 stop bit, no parity
    defb    $03, $C1            ; WR3: Rx 8 bits, enable
    defb    $05, $EA            ; WR5: DTR, Tx 8 bits, Tx enable, RTS
    defb    $01, $00            ; WR1: no interrupts
dart_init_end:

banner:
    defm    "SERTERM - terminal on serial port A", 13, 10
    defm    "(C) 2026 ARCTIC RETRO", 13, 10, 10
    defm    "Type AT and RETUR: the modem should answer OK.", 13, 10
    defm    "SERTERM -H lists the commands. BRYT or CTRL-C quits.", 13, 10, 10, "$"

; no dollar signs in here: BDOS function 9 stops at the first one
help_text:
    defm    "SERTERM - terminal on serial port A", 13, 10
    defm    "(C) 2026 ARCTIC RETRO", 13, 10, 10
    defm    "Usage: SERTERM       start the terminal", 13, 10
    defm    "       SERTERM -H    this help", 13, 10, 10
    defm    "Check the modem and the network:", 13, 10
    defm    "  AT                 the modem answers OK", 13, 10
    defm    "  ATI                the modem's name", 13, 10
    defm    "  AT+CIFSR           the Wi-Fi module's IP address", 13, 10
    defm    "  AT+CWJAP?          the Wi-Fi network in use", 13, 10
    defm    "  AT+CWJAP=", 34, "net", 34, ",", 34, "password", 34, 13, 10
    defm    "                     join a Wi-Fi network", 13, 10, 10
    defm    "Call a BBS:", 13, 10
    defm    "  ATDT host:port     e.g. ATDT telehack.com (port 23", 13, 10
    defm    "                     if left out). CONNECT: online,", 13, 10
    defm    "                     what you type goes to the BBS", 13, 10, 10
    defm    "Hang up:", 13, 10
    defm    "  wait 1 s, +++, wait 1 s   back to commands (OK)", 13, 10
    defm    "  ATH                hang up", 13, 10
    defm    "  ATO                back online instead", 13, 10, 10
    defm    "BRYT or CTRL-C quits SERTERM.", 13, 10, "$"
bye:
    defb    13, 10
    defm    "SERTERM done.", 13, 10, "$"
