# SERTERM – serial port A terminal

`SERTERM.COM` is a minimal terminal for the Tiki-100 (Z80 assembly, runs under TIKO). Everything typed goes out on serial port A (DART channel A), and everything that comes in is shown on the screen.

In the ZX Spectrum Next core, serial port A is the Next's **ESP Wi-Fi module**, so this is the first test of the DART on the board.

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

Then type `AT` and RETUR. The ESP echoes `AT` and answers `OK`. Other commands to try:

| Command | What it does |
|---|---|
| `AT+GMR` | firmware version |
| `AT+CWMODE=1` | station mode (needed before the next two) |
| `AT+CWLAP` | list the Wi-Fi networks in range (a long reply) |
| `AT+CWJAP="network","password"` | join a network |
| `AT+CIPSTART="TCP","host",23` | open a telnet connection; then `AT+CIPSEND=n` sends n bytes |

BRYT (Esc on a PS/2 keyboard) or CTRL-C returns to TIKO. Tried on the board (10 December 2026): `AT` gives `OK`, BRYT leaves the program.

To call a telnet BBS, use the ESP's transparent mode: `AT+CIPMODE=1`, `AT+CIPSTART="TCP","host",23`, then `AT+CIPSEND` (answers `>`; from then on everything goes to the BBS). `+++` on its own goes back to commands, then `AT+CIPCLOSE`. SERTERM shows no ANSI colours (the escape codes show up as text) and cannot send Esc.

## How it works

- RETUR sends CR LF, which the AT commands need. The ESP echoes what it gets, so the program does not echo locally.
- Received CR, LF and backspace are shown; other control characters and bytes 7F–FF are not.
- The port is polled.
- The baud rate is left as the monitor set it: CTC channel 0 at time constant 13 on its 2 MHz input, DART at x16, which gives 9615 baud (9600). The program must not change CTC channel 0, because channel 2 counts its output and drives TIKO's keyboard timer. It sets the DART to 8N1 again (the monitor's own setting, from a boot trace: WR4 44, WR3 C1, WR5 EA, WR1 00).
- On the Next, the line to the ESP always runs at 115200. The core converts between the two rates and buffers up to 2 KB from the ESP, so a slow screen loses nothing as long as a reply fits.

## What can go wrong

- **Nothing comes back:** the ESP may be set to another rate than 115200. In NextZXOS, check that a UART terminal gets `OK` from `AT` at 115200.
- **A long reply is cut short:** more than 2 KB arrived faster than the screen could show it.
