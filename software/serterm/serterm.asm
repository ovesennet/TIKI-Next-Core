; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (C) 2026 Tommy Ovesen
;
; SERTERM.COM - a minimal terminal on serial port A (runs under TIKO)
;
; Everything typed goes out on DART channel A, and everything that comes in
; is shown on the screen. In the ZX Spectrum Next core, port A is the
; Next's ESP Wi-Fi module, so typing AT and RETUR should give OK.
;
;   * RETUR sends CR LF (the ESP's AT commands end with CR LF).
;   * The ESP echoes what it gets, so there is no local echo.
;   * Received CR, LF and backspace are passed on; other control characters
;     and bytes 7F-FF are not shown.
;   * BRYT (Esc) or CTRL-C returns to TIKO.
;
; The port is polled. The baud rate is left as the monitor set it (CTC
; channel 0, normally 9600): CTC channel 2 counts channel 0's output and
; drives TIKO's keyboard timer, so channel 0 must not be changed. The DART
; is set to 8N1 at x16, the monitor's own setting, in case something
; changed it.

PORT_DATA_A     equ $04         ; DART channel A data
PORT_CTRL_A     equ $06         ; DART channel A control
BDOS            equ $0005

    ORG     $0100

start:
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
    cp      $0D
    jr      nz, send_key
    call    send                ; RETUR: CR, then LF
    ld      a, $0A
send_key:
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

; show the received character A
show:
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

dart_init:
    defb    $04, $44            ; WR4: x16, 1 stop bit, no parity
    defb    $03, $C1            ; WR3: Rx 8 bits, enable
    defb    $05, $EA            ; WR5: DTR, Tx 8 bits, Tx enable, RTS
    defb    $01, $00            ; WR1: no interrupts
dart_init_end:

banner:
    defm    "SERTERM - terminal on serial port A", 13, 10
    defm    "On the Next this is the ESP Wi-Fi module: type AT and RETUR,", 13, 10
    defm    "it should answer OK. BRYT or CTRL-C returns to TIKO.", 13, 10, 10, "$"
bye:
    defb    13, 10
    defm    "SERTERM done.", 13, 10, "$"
