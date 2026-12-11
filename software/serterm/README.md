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

Then type `AT` and RETUR; the modem answers `OK`. To call a BBS, `ATDT host:port` (port 23 if none is given), for example `ATDT telehack.com`; see [Calling a BBS](#calling-a-bbs-telehackcom-step-by-step) below.

`CONNECT` means you are online. One second's pause, `+++` and another pause bring back the modem's commands (`OK`); `ATH` hangs up. Commands starting with `AT+` go to the ESP itself, for example `AT+GMR` (firmware version), `AT+CWLAP` (networks in range), `AT+CWJAP="network","password"` (join a network) and `AT+CIFSR` (the IP address). All commands: [firmware/modem/README.md](../../firmware/modem/README.md).

BRYT (Esc on a PS/2 keyboard) or CTRL-C returns to TIKO. Tried on the board: before the modem emulation (10 December 2026) `AT` gave `OK` from the ESP directly and BRYT left the program. With the first modem build, `AT`, `AT+CIFSR` and `AT+CWJAP?` worked but every `ATDT` gave `NO CARRIER` (the LF problem below). With the fix, telehack.com connects and works (10–11 December 2026).

ANSI / VT100 escape sequences from the BBS (colours, cursor movement, the `ESC [6n` screen-size question) are dropped, so they no longer show up as text (`ESC [` showed as `Æ` with the Norwegian character set). They are not carried out either: a screen that redraws in place, like telehack's `starwars`, scrolls instead. SERTERM cannot send Esc (BRYT quits). If text from a BBS goes missing during long animations or listings, the ESP's old firmware is the cause; see [Better BBS support](../../firmware/modem/README.md#better-bbs-support-updating-the-esps-firmware) for updating it. On the board (11 December 2026) the filter removed the stray codes from Telehack's prompt.

## Calling a BBS: telehack.com, step by step

[Telehack](https://telehack.com) is a good first call: it is plain ASCII (no Commodore PETSCII), answers on the standard telnet port 23, and has worked from the Tiki core on the board (11 December 2026, version 0.9.0).

1. **Start SERTERM.** Boot TIKO, put `serterm.dsk` in drive B (disk menu: DRIVE side button or F12) and type `b:` and `serterm`.
2. **Check the modem.** Type `AT` and RETUR; the answer is `OK`. `ATI` shows the modem's name and the core version.
3. **Check the network.** `AT+CIFSR` shows the Wi-Fi module's IP address, for example `+CIFSR:STAIP,"10.0.0.50"`. If it shows `0.0.0.0`, join your network first with `AT+CWJAP="network","password"` (or use the Next's own Wi-Fi setup in NextZXOS); the module remembers it.
4. **Dial.** Type:

   ```
   ATDT telehack.com
   ```

   After a second or two the modem answers `CONNECT`, and Telehack shows its welcome text and a list of commands, ending in a `.` prompt. Without a port the modem uses 23; for other BBSs give it as `ATDT host:port`.
5. **Use it.** Everything you type now goes to Telehack. Try `help`, `cal`, `eliza`, `figlet hello` or `starwars`. `newuser` creates an account; `login` logs in.
6. **Leave.** Type `exit` (Telehack's own command), or hang up yourself: wait one second, type `+++`, wait one second (the modem answers `OK`), then `ATH`. When the other end hangs up, the modem says `NO CARRIER`. `ATO` instead of `ATH` goes back online.
7. **Quit SERTERM** with BRYT (Esc on a PS/2 keyboard) or CTRL-C.

What to expect:

- **CTRL-C quits SERTERM**, so it cannot be sent to Telehack to stop a command (Telehack suggests control-C). Let the command finish, or hang up with `+++` and `ATH`.
- Colour and cursor codes are dropped, so animations such as `starwars` scroll instead of redrawing in place.
- With the Next's original ESP firmware (AT 1.2.0.0), a long continuous stream such as `starwars` can still lose text after a while; see [Better BBS support](../../firmware/modem/README.md#better-bbs-support-updating-the-esps-firmware).
- `NO CARRIER` straight after dialling: the host was not found, is down, or refused the connection (see [What can go wrong](#what-can-go-wrong)).
- Many BBSs on ports such as 6400 or 6510 are Commodore 64 boards. They connect, but their PETSCII graphics look garbled on the Tiki.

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
