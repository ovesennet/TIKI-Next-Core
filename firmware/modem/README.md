# Modem firmware

Hayes modem emulation for the Tiki-100 core on the ZX Spectrum Next. It runs on its own small CPU (`platform/zxnext_ks3/rtl/ks3_modem.vhd`: a T80 at 10 MHz with 16 KB of block RAM). That CPU sits between the DART's serial port A and the Next's ESP Wi-Fi module. To the Tiki, serial port A looks like a modem; `ATD` opens a TCP connection (telnet) through the ESP.

Written in C, built with [SDCC](https://sdcc.sourceforge.net/) like the helper firmware:

```
src/crt0.s    start-up (stack at 4000)
src/modem.c   the modem
build.ps1     builds build/MODEM.BIN and build/modem_rom_pkg.vhd
```

`modem_rom_pkg.vhd` fills the modem CPU's RAM in the bitstream, so there is no file to copy to the SD card. `platform/zxnext_ks3/vivado/build.ps1` runs `build.ps1` before a Tiki core build, and `sim/run_tb_modem.ps1` runs it before the simulation. Memory: code from 0080 (12 KB room), data from 3000, stack below 4000.

## Using it

The modem speaks at the rate the Tiki program sets on serial port A (the monitor sets 9600 baud, 8N1). The Wi-Fi module must already know your network; NextZXOS's Wi-Fi setup stores it in the module. If it does not, join from the Tiki with `AT+CWJAP="network","password"`.

```
ATDT bbs.example.com:23
```

This dials a BBS (port 23 if none is given). `CONNECT` means you are online; `NO CARRIER` means the host was not found or the connection failed. Typing anything while it dials stops the dialling.

To get back to commands while online, wait one second, type `+++`, and wait one second again (the modem answers `OK`). Then `ATH` hangs up, and `ATO` goes back online.

## Commands

| Command | What it does |
|---|---|
| `AT` | `OK` |
| `ATD host[:port]`, `ATDT`, `ATDP` | Opens a TCP connection; `host port` works too. Default port 23. A key pressed while dialling aborts (`NO CARRIER`); an LF right after the command's CR does not, see below |
| `ATH` | Hang up |
| `ATO` | Back online after `+++` |
| `ATZ`, `AT&F` | Hang up and reset the settings |
| `ATE0` / `ATE1` | Command echo off / on (on) |
| `ATV0` / `ATV1` | Results as numbers / words (words) |
| `ATQ0` / `ATQ1` | Results on / off (on) |
| `AT&C0` / `AT&C1` | DCD always on / DCD on while connected (`&C1`) |
| `AT&D0` / `AT&D1` / `AT&D2` | When DTR drops: nothing / back to commands / hang up (`&D2`) |
| `ATNET0` / `ATNET1` | Telnet protocol off / on (on) |
| `ATSn=v`, `ATSn?` | Set / show S-register n. S2 escape character (`+`), S3 end of line (13), S4 line feed (10), S5 backspace (8), S12 escape guard time in 1/50 s (50) |
| `ATI` | The modem's name with the core version (`TIKI-100 Wi-Fi modem, core v0.9.0`), and `ESP AT` or `ESP AT, passive receive` |
| `A/` | Repeat the last command |
| `AT+...` | Passed on to the ESP; its answer is shown. For example `AT+CWJAP="network","password"`, `AT+CIFSR` (the IP address), `AT+GMR` (firmware version), `AT+CWLAP` (networks in range) |

Accepted with no effect: `B`, `C`, `L`, `M`, `P`, `T`, `W`, `X`, `Y` (so the init strings of terminal programs work). `ATA` (answer) gives `ERROR`: there are no incoming calls.

Results: `OK` (0), `CONNECT` (1), `NO CARRIER` (3), `ERROR` (4).

## How it works

- **Towards the ESP:** at start it sends `ATE0`, `AT+CIPMUX=0` and `AT+CIPMODE=0`, so the ESP runs one connection in normal mode.
  - `ATD` sends `AT+CIPSTART="TCP","host",port`.
  - Online, the modem collects what the Tiki sends, up to 128 bytes or until 20 ms pass with nothing new. It then sends it with `AT+CIPSEND=n`: wait for `>`, send the bytes, wait for `SEND OK`.
  - **Data from the other end:** at start the modem sends `AT+CIPRECVMODE=1` (passive receive, AT firmware 1.7 and later). If the ESP takes it, it holds what arrives and only says `+IPD,n`; the modem fetches it with `AT+CIPRECVDATA=256` while online and the Tiki has room, and asks again until the ESP has nothing left (AT 1.7 answers `+CIPRECVDATA,n:data`, AT 2.x `+CIPRECVDATA:n,data`; both are read). Data waits at the ESP, and TCP slows the other end down, so nothing is lost; in command mode it stays there until `ATO`. `ATI` says "passive receive" when this is in use.
  - With older firmware (`AT+CIPRECVMODE` gives `ERROR`) data comes at once as `+IPD,n:data`. At 115200 into the ESP buffer and about 960 bytes/s out to the Tiki at 9600 baud, a long burst can overflow the buffer: on the board, telehack's `starwars` lost bytes and `+IPD,1043:` showed on the screen (10 December 2026, 2 KB buffer). The Next's ESP turned out to have AT 1.2.0.0, without passive mode, so the buffer in `ks3_esp_uart` is now 32 KB (block RAM). Updating the ESP firmware with NextZXOS's `.espupdate` should give passive mode; `ATI` shows whether it is in use.
  - Sends and fetches take turns, and an AT command first waits for one under way to finish, so each `OK` belongs to the right command.
  - `CLOSED` means the other end hung up: `NO CARRIER`, and DCD goes off.
  - Normal mode, not transparent mode: in transparent mode the ESP keeps trying to reconnect, and a lost connection is never reported.
- **Telnet (`NET1`):**
  - Option requests from the other end are answered: it may echo and suppress go-ahead; every other option is refused, each once.
  - Subnegotiations are skipped.
  - `IAC IAC` becomes one FF byte, and an FF from the Tiki is sent as `IAC IAC`.
  - CR from the Tiki is sent as CR NUL.
- **Command mode while connected:** data from the other end is dropped.
- **CR LF terminals:** an LF that comes right after the CR ending a command line is dropped, whether it arrives while dialling (where any other key aborts the dial) or after `CONNECT` (where it would go to the other end). The first board test, with a SERTERM that sent CR LF, failed every `ATDT` with `NO CARRIER` because of this.
- **Flow control:** towards the Tiki the modem only takes data from the ESP when there is room, and the 32 KB buffer in `ks3_esp_uart` holds the rest (with passive receive, at most one 256-byte fetch at a time is in it). From the Tiki, CTS goes inactive when more than 192 bytes are waiting to go out.
- **Not done:** incoming calls (`ATA`, `RING`), a phone book, `AT&W` (settings are not saved), SSL.

## Simulation

`sim/run_tb_modem.ps1` runs the firmware on the modem CPU against a model of the ESP; see [sim/README.md](../../sim/README.md).
