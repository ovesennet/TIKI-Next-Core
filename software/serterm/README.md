# SERTERM – serial port A terminal

`SERTERM.COM` is a minimal terminal for the Tiki-100 (Z80 assembly, runs under TIKO). Everything typed goes out on serial port A (DART channel A), and everything that comes in is shown on the screen.

In the ZX Spectrum Next core, serial port A is a Hayes modem on the Next's **ESP Wi-Fi module** (see [firmware/modem](../../firmware/modem/)), so SERTERM can dial telnet BBSs.

## Building

```powershell
./software/serterm/build.ps1
```

Needs z88dk and Python 3, like `software/raster`. Output: `build/SERTERM.COM` and `build/serterm.dsk`, a 400K data disk (not bootable).

## Running it

Boot TIKO from another image or the hard disk, put `serterm.dsk` in drive B (disk menu: DRIVE side button or F12), and type:

```
b:
serterm
```

The start-up text shows `(C) 2026 ARCTIC RETRO`. `serterm -h` (also `-help` or `/?`) lists the main modem commands and returns to TIKO without starting the terminal.

Then type `AT` and RETUR; the modem answers `OK`. To call a BBS:

```
ATDT telehack.com
```

(port 23 if none is given; `ATDT host:port` for others). Many BBSs on other ports are Commodore 64 boards sending PETSCII, which looks garbled on the Tiki; telehack.com is plain ASCII.

`CONNECT` means you are online. One second's pause, `+++` and another pause bring back the modem's commands (`OK`); `ATH` hangs up. Commands starting with `AT+` go to the ESP itself, for example `AT+GMR` (firmware version), `AT+CWLAP` (networks in range), `AT+CWJAP="network","password"` (join a network) and `AT+CIFSR` (the IP address). All commands: [firmware/modem/README.md](../../firmware/modem/README.md).

BRYT (Esc on a PS/2 keyboard) or CTRL-C returns to TIKO. Tried on the board (10 December 2026, before the modem emulation, talking to the ESP directly): `AT` gives `OK`, BRYT leaves the program. With the first modem build, `AT`, `AT+CIFSR` and `AT+CWJAP?` worked but every `ATDT` gave `NO CARRIER` (the LF problem below); the fix is not yet tried on the board.

ANSI / VT100 escape sequences from the BBS (colours, cursor movement, the `ESC [6n` screen-size question) are dropped, so they no longer show up as text (`ESC [` showed as `Æ` with the Norwegian character set). They are not carried out either: a screen that redraws in place, like telehack's `starwars`, scrolls instead. SERTERM cannot send Esc (BRYT quits). Telehack worked on the board (10 December 2026) before the filter; the filter itself is not yet tried on the board.

## How it works

- RETUR sends CR, as terminals do towards a modem; the modem adds the CR LF the ESP wants on `AT+` commands. (Earlier versions sent CR LF; the LF aborted dialling, so `ATDT` always gave `NO CARRIER`. The modem now drops an LF right after a command's CR, so other terminals that send CR LF work too.) The modem echoes commands (and a BBS echoes what you type), so the program does not echo locally.
- Received CR, LF and backspace are shown; other control characters and bytes 7F–FF are not.
- The port is polled.
- The baud rate is left as the monitor set it: CTC channel 0 at time constant 13 on its 2 MHz input, DART at x16, which gives 9615 baud (9600). The program must not change CTC channel 0, because channel 2 counts its output and drives TIKO's keyboard timer. It sets the DART to 8N1 again (the monitor's own setting, from a boot trace: WR4 44, WR3 C1, WR5 EA, WR1 00).
- On the Next, the line to the ESP always runs at 115200. The modem converts between the two rates and only passes data on as fast as the Tiki reads it (with 32 KB of buffer for the ESP's replies). Online data is fetched from the ESP only as fast as the Tiki takes it, if the ESP firmware has passive receive mode (see the modem README).

## What can go wrong

- **`AT` gives `OK` but `ATDT` gives `NO CARRIER`:** the host was not found or refused the connection, or the ESP has no network. `AT+CIFSR` shows whether it has an IP address, and `AT+CIPSTART="TCP","host",port` shows the ESP's own answer (close it again with `AT+CIPCLOSE`: the modem does not use a connection opened that way).
- **`AT+...` commands give `ERROR` with nothing before it:** the ESP did not answer; it may be set to another rate than 115200. In NextZXOS, check that a UART terminal gets `OK` from `AT` at 115200.
- **A long `AT+` reply is cut short:** more than 32 KB arrived faster than the screen could show it.
