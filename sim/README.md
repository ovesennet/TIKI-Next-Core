# Simulation

Testbenches run with [GHDL](https://github.com/ghdl/ghdl) 6.x (`ghdl-mcode-*-ucrt64.zip` on Windows). All testbenches use VHDL-2008.

The whole-machine boot (`run_tb_core.ps1`) uses [NVC](https://github.com/nickg/nvc) when it is installed, because it is much faster there: 200 ms of machine time took 23 s with NVC 1.23.1 and 174 s with GHDL 6.1 (mcode), so about 2 minutes per simulated second instead of 15. Install: unpack the official `nvc-<version>.msi` per user with `msiexec /a nvc-<version>.msi /qn TARGETDIR=%LOCALAPPDATA%\Programs\nvc`; the script then finds `nvc.exe` by itself (or set `$env:NVC`). `-Sim ghdl` forces GHDL. The small self-checking testbenches gain less (about 1.4 times for `tb_tiki_fdc`) and still use GHDL.

```
tb/       Testbenches
out/      Results (.ppm/.png, GHDL libraries). Ignored by git
run_*.ps1 One script per testbench
```

## `tb_tiki100_core` – boot the whole machine

```powershell
./sim/run_tb_core.ps1 -RunMs 2500 -SnapFrames 25
```

Needs `roms/tikirom-2.03w.u10`. The testbench loads the ROM through the core's ROM port, releases reset and runs the Z80 for `RunMs` milliseconds of machine time. It writes:

- `sim/out/tiki_boot_<n>.ppm/.png`: the screen every `SnapFrames` frames (25 frames = 0.5 s)
- a trace of every system register write and the program counter (via a VHDL-2008 external name into the T80) every `TRACE_MS` ms

`-Disk0 <image.dsk>` puts a disk image in drive 0 (generic `DISK0`); FDC command writes are then reported. Extra generics go in `-Generics '-gTRACE_MS=500', ...`. Other generics: `TRACE_IO` = true reports every I/O write (`OUT (aa), dd`); `KEY` (Tiki key number col × 8 + bit, 127 = none), `KEY_AT_MS` and `KEY_MS` press one key, `KEY_COUNT` presses it that many times, `KEY_REPEAT_MS` apart; `PR_SYNC` = true turns on the printer port sync; `TRACE_VID_MS` > 0 logs, from that time and for `TRACE_VID_LEN` ms, every video register write (ports 0C-0F), AY write (16/17), scroll change and interrupt acknowledge with the beam position (`<µs> v<line> h<dot> ...`) to `sim/out/vidtrace.txt`; the number of keyboard reads is reported every `TRACE_MS` ms.

This is an exploratory testbench, not a pass/fail test. Speed: about 2 minutes per second of machine time with NVC, about 15 minutes with GHDL. T80 needs `-frelaxed -fsynopsys` in GHDL and `--relaxed` in NVC. Testbench processes should wait for events, not wake on every clock: two such processes made GHDL about twice as slow.

What the monitor does at power-on (v2.03 W):

| Time (approx.) | ROM address | What |
|---|---|---|
| 0 | 0000 | `DI`, jump to 003F, `SP` = FFFC, system register = 20 (port 7F) |
| 0–0.9 s | 004E | RAM test 4000–FFFF (write/compare/restore every byte) |
| 0.9 s | 0064 | ROM checksum 0006–1FFF |
| 0.9–1.2 s | 0081 | Blinks the GRAFIKK lamp twice (0x6000 delay loops), or more on errors |
| 1.2–1.4 s | 0096 | Copies code to C000, E000 and F000 and jumps to C000 |
| 1.4 s | C000 | IM 2, I/O init tables (OTIR), system register = B5 (ROM off), `EI` |
| 1.4–1.7 s | E1xx | Clears the screen and prints the banner. VIRE is toggled (B5/BD) around every graphics RAM access |
| 1.7 s | – | System register = F5: floppy motor on |
| 1.7–2.5 s | F2CD | Delay loop (waiting for the drive), then the floppy boot would start |

**Result (5 December 2026):** the banner appears after approx. 2 s of machine time:

![First boot in simulation](../docs/images/first-boot-simulation.png)

The next step is a minimal FDC so the monitor can report "no disk" and show the boot prompt.

**Boot from a floppy image (6 December 2026):** with `-Disk0 tiko_kjerne_v4.01.dsk` (a 400K TIKO system disk, not in the repository) the monitor reads the boot sectors at about 3 s, TIKO loads, and its menu is on screen after about 7 s of machine time (15 s run with NVC: about 30 minutes):

![TIKO booted from a disk image in simulation](../docs/images/tiko-boot-simulation.png)

## `tb_tiki_video_hd` – the picture for HDMI/VGA

```powershell
./sim/run_tb_video_hd.ps1
```

Self-checking. `tiki_video` (20 MHz, with its line buffer) draws the picture, and `tiki_video_hd` doubles its lines on its own pixel clock, 54.0625 MHz as on the KS3 (1730 pixels × 624 lines, locked to the Tiki frame). Same palette and RAM contents as `tb_tiki_video`. Whole output frames are captured in modes 11, 01, 10, 11 with scroll = 37, 00, and raster bars (mode 11 with the colour register written at every Tiki line's HSYNC, so palette entry 0 has a different colour on each line), and every pixel is compared with the MAME-based reference model (Tiki line = (y − Y0) / 2, centred, black border). It also checks that the output locks to the Tiki frame and never loses the lock. The script runs two set-ups, plain and with `FRAME = true` (the outermost picture pixels must be white). It writes `sim/out/tiki576_512[_frame]_16c.png`.

**Result (8 December 2026, locked line doubler):** 0 errors in all six frames, raster bars included, in both set-ups; locked and never lost. Earlier the same day (drawing from a graphics RAM copy): 0 errors in all six frames in three set-ups. **Result (5 December 2026):** 0 errors in all five frames in all three set-ups (1440 × 576 / 512 lines, the same with the outline, 1280 × 720 / 720 lines); earlier also 1280 × 720 / 512 lines. **The testbench itself has been tested:** removing the TEST bit gives 49,152 errors in 2-colour mode and 32,768 in 4-colour mode (twice the `tb_tiki_video` numbers, since every line is shown twice).

## `tb_z80_ctc` – the CTC

```powershell
./sim/run_tb_ctc.ps1
```

Self-checking, takes a few seconds. Wired as in the Tiki (TRG0/TRG1 every CTC clock, TRG2 = ZC0, TRG3 = ZC2). 20 checks: timer period with prescaler 16 and 256, reading the counter, counter mode chained from channel 0, interrupt vectors, an interrupt held back while its channel is in service and released by RETI, channel 0 before channel 2, disabling interrupts, software reset, timer start on a trigger.

**Result (6 December 2026):** all 20 checks pass.

## `tb_z80_pio` – the PIO

```powershell
./sim/run_tb_pio.ps1
```

Self-checking, a few seconds. Checks: input mode after reset, mode 0 (read gives the output register), mode 3 (I/O register, mixed read); the line interrupt as "The Hollow" sets it up (vector, control word 97, mask FD): no interrupt when the mask is written while the bit is already low, none when an unmonitored bit changes or on the rising edge, one on the falling edge; acknowledge (vector, `ack_mine`), in service until RETI, an edge during service is dropped; `up_req` leaves the acknowledge to the device above; RETI and requests blocked while `iei` is low; AND / active high on port B; the enable word.

**Result (8 December 2026):** all checks pass.

## `tb_ks3_modem` – the modem

```powershell
./sim/run_tb_modem.ps1
```

Self-checking, a few minutes. Builds `firmware/modem` first (needs SDCC) and runs it on the modem CPU (`ks3_modem`), against a byte-level model of the ESP's AT firmware, three times at once with the generic `ESP_MODE`: 0 is firmware without passive receive (`AT+CIPRECVMODE=1` gives `ERROR`, data comes as `+IPD,n:data`); 1 and 2 hold incoming data, say `+IPD,n` and hand it out on `AT+CIPRECVDATA=n`, answering as AT 1.7 (`+CIPRECVDATA,n:data`, an empty fetch gives n = 0) or AT 2.x (`+CIPRECVDATA:n,data`, an empty fetch gives `ERROR`). The script fails unless all three print `TEST PASSED`. The model answers (normal mode: `AT`, `ATE0`, `AT+CIPMUX=0`, `AT+CIPMODE=0`, `AT+GMR`, `AT+CIPCLOSE`, `AT+CIPSTART` to the host `bbs.test` or a DNS failure, `AT+CIPSEND=n` with `>` and `SEND OK`, and on request `+IPD` data and `CLOSED`). A firmware millisecond is 100 µs here (`MS_DIV` 2000). Checks: the ESP set-up at start; `AT` with echo; `ATI`; `AT+GMR` passed on; `ATDT` to an unknown host → `NO CARRIER`; `ATDT bbs.test` ended with CR LF (as terminals like the first SERTERM send) → `CONNECT`, DCD on, port 23, and the LF not sent on; typed data out through `CIPSEND` with CR as CR NUL; `+IPD` data in with the telnet commands taken out (`IAC WILL ECHO` answered with `IAC DO ECHO`, `IAC IAC` as one FF); `+++` → `OK` while still connected; `ATO` → `CONNECT`; `ATH` → `OK`, DCD off, `CIPCLOSE` sent; a port number (2323); the other end closing → `NO CARRIER`; DTR dropped → `NO CARRIER`; `ATI` names passive receive when it is in use; a 600-byte burst reaches the Tiki whole and in order (in passive mode fetched with `AT+CIPRECVDATA=256`).

**Result (10 December 2026):** all checks pass for all three ESP models. The CR LF dial check was added after the first board test failed every `ATDT` (the LF aborted the dial); the burst check after telehack's `starwars` overflowed the ESP buffer on the board.

## `tb_ks3_esp_uart` – the UART to the ESP

```powershell
./sim/run_tb_esp_uart.ps1
```

Self-checking, a few seconds. The ESP is a serial sender at 115200 8N1. Checks: a 3000-byte burst with nothing reading is all kept and read back in order at one pop per clock (the 32 KB block RAM is read one address ahead); with a reader that takes each byte at the first clock edge `rx_valid` shows it, every byte is right (not the RAM's old output); `esp_cts_n` stays low; bytes written with `tx_wr` go out on `esp_tx` in order.

**Result (11 December 2026):** all checks pass. **The testbench itself has been tested:** showing "data waiting" one clock early (the write pointer instead of the delayed one) fails the live-reader check.

## `tb_z80_dart` – the DART

```powershell
./sim/run_tb_dart.ps1
```

Self-checking, a few seconds. Both channels looped back (TxD → RxD), all clock pins on one strobe. Checks: state after reset; 8N1 at x16 (the character comes back, RR0 D0 until read, a 00 is 9 bit times low on TxD); 7E1 (unused bit 7 reads 1), and a parity error when channel B sends 7O1 into it, cleared by error reset; 8N2 at x64 and x1; the three-character FIFO and overrun (RR1 D5; the fourth character overwrites the newest); interrupts with "status affects vector": A receive (4C, a second waiting character interrupts again after RETI), A transmit (48, cleared by "reset Tx interrupt pending"), B ext/status on CTS (42, RR0 latched until "reset ext/status"), priority A receive over B transmit, RR2 (46 with nothing pending), interrupt on first character only; `iei` and `up_req`; the byte port (one character per character time, none taken while the FIFO is full, `ext_tx_done` for each byte sent).

**Result (10 December 2026):** all checks pass. A separate scratch test ran the DART's byte port through `ks3_esp_uart` with the ESP's TX looped to its RX: `AT` CR LF came back unchanged.

## `run_tb_raster.ps1` – printer port sync, end to end

```powershell
./sim/run_tb_raster.ps1
```

Assembles `sim/progs/raster_rom.asm` (needs z88dk), a test ROM with the line interrupt of `software/raster`: PIO port A in bit mode on HSYNC, colour register = line counter + phase on every line, counter held at 0 during VSYNC. Runs it in `tb_tiki100_core` with `PR_SYNC = true` for 200 ms and checks the pictures with `tools/check_raster.py`: every line one colour, each one step from the line above. This covers the sync signals, the PIO, the daisy chain with the CTC, the mode 2 vector and the per-line palette write.

**Result (8 December 2026):** passes; the bands move by one colour per frame.

## `tb_ay8912` – the sound chip

```powershell
./sim/run_tb_ay.ps1
```

Self-checking, about 15 seconds (the chip clock enable is on every clock). Checks: tone A with period 100 gives a whole wave every 1600 clocks, period 0 acts as 1 (16 clocks); the 16 steady levels (3 dB steps); noise on B with period 1 is high for exactly 65536 of the 131071 steps of one whole shift-register sequence; all 16 envelope shapes over three ramps, step by step against a model of the data sheet drawings; envelope period 3 gives a step every 48 clocks; register read-back masks, port A, and audio = A + B + C.

**Result (7 December 2026):** all checks pass. **The testbench itself has been tested:** a held, alternating envelope that does not flip, other noise taps, and a tone prescaler of 16 instead of 8 are each caught.

## `tb_osd_text` – the menu's text window

```powershell
./sim/run_tb_osd.ps1
```

Self-checking, under a second. A small video timing (80 × 50 pixels, a picture that differs in every pixel) and a 3 × 2 character window with 'A', 'b', an inverted '#', æ, a space and Å. Every output pixel of a frame is compared with a model built from the same font ROM: inside the window foreground/background by the font at 2×, outside the picture unchanged; hsync/de/vsync come out with the same 4-clock delay. Then the window is switched off and the whole frame must equal the picture.

**Result (6 December 2026):** all 4,000 pixels right with the window on (1,536 inside it) and off; also as Vivado's netlist (`run_netlist.ps1 -All`). **The testbench itself has been tested:** ignoring the inverse bit and dropping the 2× horizontal scaling are each reported.

## `run_netlist.ps1` – test what Vivado builds

```powershell
./sim/run_netlist.ps1 -All
./sim/run_netlist.ps1 -Entity <entity> -Source <file> -Other <files the tb needs> -Tb <testbench>
```

Synthesizes one entity on its own with Vivado, writes Vivado's netlist of it as VHDL (`write_vhdl -mode funcsim`), and runs an existing self-checking testbench against the netlist with Vivado's simulator (xsim). This catches places where Vivado builds something different from what the VHDL means.

**Result (6 December 2026):** it found a real fault. Vivado 2026.1 built the first `ks3_tiki_keymap` with Tiki Z and '.' always pressed (on the board: Z and '.' did nothing), while the source passed `tb_ks3_keyboard`. After a plainer rewrite both keyboard maps pass as netlists. `-All` runs the two keyboard maps and `osd_text` (synthesized with the testbench's small window, `-SynthGenerics`; the testbench then binds the netlist without generics, `-TbGenerics NETLIST=true`).

## `tb_ks3_system` – the whole KS3 system with an SD card

```powershell
./sim/run_tb_system.ps1 -DiskA <a.dsk> [-DiskB <b.dsk>] [-RunMs 10000] [-SnapFrames 50] [-Dump]
```

`ks3_tiki_system` (Tiki core, helper CPU, SRAM arbiter, ROM loader) with the SRAM model and the SD card model. The script builds the firmware (`firmware/build.ps1`) and an SD card image (`tools/mkfatimg.py`: MBR + FAT16, the disks as `TIKI100/A.DSK` and `B.DSK`, plus `-Extra 'PATH=HOSTFILE'` files), preloads the SRAM with the ROM and `TIKIHELP.BIN` as the Next firmware would, and runs with NVC (heap 256 MB). It prints the helper's debug text, the Tiki control register and the drive sizes, and saves the screen as `sys_<n>.png`. `-Dump` writes the card back to `card_after.img` at the end (for checking writes).

**Result (6 December 2026):** the helper starts at 4 ms, finds the card at 14 ms, copies the 400K image in 1.13 s and the 200K image in 0.57 s (about 1.4 ms per 512-byte block, with `INIR`/`OTIR` on the streaming SPI port), and starts the Tiki at 1.72 s. TIKO boots from drive A to its menu (10 s run: about 45 minutes with NVC):

![TIKO booted from an SD card image through the helper CPU](../docs/images/tiko-boot-from-sd-simulation.png)

**Write-back (6 December 2026):** `tools/mkwritetest.py` makes a 400K test disk whose boot sector is a few bytes of Z80 code: seek to track 2 and write sector 3 with 5A 5B 5C … through the FDC (polled, as the Tiki does). With that disk as `A.DSK` and `-Dump`, the helper writes the block back 1 s after the Tiki's last write (5.3 s into the run; 2 block writes on the card: the data and the directory entry). `TIKI100/A.DSK` extracted from `card_after.img` with 7-Zip is identical to the expected image (`--expect`): the sector written, every other byte unchanged.

```powershell
python tools/mkwritetest.py sim/out/wtest.dsk --expect sim/out/wtest_expect.dsk
./sim/run_tb_system.ps1 -DiskA sim/out/wtest.dsk -RunMs 7000 -SnapFrames 100000 -Dump
```

**Disk menu (6 December 2026):** `-MenuTest` presses the menu button and keys from the testbench and prints the menu's text window after every step (`>` marks a highlighted row). Script: open the menu, RETUR (browser in `0:/TIKI100`), RETUR on `..` (card root), down twice, RETUR (`Disks`), down, RETUR (`T200 test.dsk`), BRYT. Result: every screen as intended, drive A changed to the 200K image ("Loading ...", 204800 bytes), the menu closed and the Tiki resumed; `machines/tiki100/TIKI100.CFG` on the card holds `A=0:/Disks/T200 test.dsk`. `-Generics '-gMENU_DOWNS=21'` presses down that many times in the image folder (default 1). **7 December 2026:** with 25 images in `Disks` and `MENU_DOWNS=21` the list scrolls (rows from `Game 12.dsk`), only the changed rows are redrawn, and `Game 30.dsk` is chosen and loaded; a file named `Låderunner langt navn æøå.dsk` is listed and loaded under its long name (firmware version 5). `-Generics '-gHELP_TRACE_MS=100'` reports the helper's program counter (found a slow-SPI fault this way).

**Restarting from a saved card:** `-CardImage <card.img>` uses that card image instead of building one, e.g. the `card_after.img` of a `-Dump` run. 7 December 2026, firmware version 7:
1. The menu test saved `A=0:/Disks/T200 test.dsk`.
2. A restart from the dumped card inserted that image again.

**Hard disk boot (7 December 2026):**

```powershell
./sim/run_tb_system.ps1 -RunMs 7000 -Generics '-gTRACE_HD=true' -Extra 'HD0.DSK=<path to HD0.dsk>','machines/tiki100/TIKI100.CFG=<file with the line HD0=0:/HD0.DSK>'
```

- `-gTRACE_HD=true` reports every access the Tiki makes to ports 21-27, with its program counter, and counts the data port accesses in between.
- The image used is TIKIEMUL's `HD0.dsk`. With no floppy in A, the monitor tries drive A for about 0.8 s, then probes the hard disk, reads its boot sector and loads TIKO 4.01 from it.
- Each READ SECTOR keeps the controller busy 2.1 ms (firmware version 6).
- 7 s of machine time take a few minutes with NVC.

**Key help page (7 December 2026):** `-Generics '-gHELP_TEST=true','-gMENU_AT_MS=1300'` presses the help button after start-up, prints the page, then presses SPACE: the page shows the 22 keys, the Tiki is paused while it is up and runs again after the key.

```powershell
./sim/run_tb_system.ps1 -DiskA <tiko.dsk> -RunMs 8000 -SnapFrames 100000 -Dump -MenuTest `
    -Extra 'Disks/T200 test.dsk=<t200.dsk>', 'machines/tiki100/core.cfg=<core.cfg>'
```

## `tb_sd_spi` – SPI master and SD card model

```powershell
./sim/run_tb_sd.ps1
```

Self-checking, about a second. `sd_card_model.vhd` is a model of an SD card in SPI mode (start-up commands, CMD17 single-block read, CMD24 single-block write, MISO changing 14 ns after the falling SCK edge as the specification allows at most). Its contents come from an image file or a pattern, and can be written back to a file. The testbench drives `spi_master` as the helper firmware will: 80 clocks at 400 kHz with CS high, CMD0, CMD8, CMD55 + ACMD41 until ready, CMD58 to tell SDHC (block addresses) from SDSC (byte addresses, then CMD16), 10 MHz, read a block, write a block, read it back, check the blocks around it. It runs for both card types.

**Result (6 December 2026):** all checks pass for both card types. Sampling MISO on the falling edge instead (a common SPI mistake) is *not* caught: the model's card changes MISO only after the falling edge, so the old bit is still there, just as on real hardware, where it would only cost timing margin.

## `tb_tiki_fdc` – the floppy controller

```powershell
./sim/run_tb_fdc.ps1
```

Self-checking, about 20 seconds. Image memory of 1 MB with a byte pattern that differs in every sector: drive 0 holds a 400K image, drive 1 a 90K single-density image. Time runs 10 times faster than in the Tiki. Checks: not ready (no drive, motor off), restore, seek with and without verify, seek error past the last track, step / step in / step out, index pulses, read sector on both sides, multiple sectors ending in "record not found", sector out of range, wrong density, wrong track register, side 1 of a one-sided disk, read address (with CRC; the sector register gets the track number), write sector and read it back, write protect, force interrupt (busy and idle), separate head positions per drive, single-density 128-byte sectors, and write track (format) filling a track.

**Result (6 December 2026):** all checks pass. **The testbench itself has been tested:** ignoring the side bit, a side-major image layout, no density check, no write protect and a multi-sector read that does not advance are each caught.

## `tb_drive_sound` – floppy drive sounds

```powershell
./sim/run_tb_drive_sound.ps1
```

Self-checking. A memory model holds a sound file in the `DRIVESND.BIN` layout, with the real sample lengths. The values tell the samples apart: spindle samples hold id × 1000 + position, head samples (id − 4) × 6000. So the output shows which spindle and head samples play. It checks:

- the header is read;
- motor on with a disk: silence for 10 ms, then "start loaded", then "run loaded" looping; motor off: "end", then silence;
- the same without a disk, with the empty samples;
- a single step gives the step sample;
- steps 6, 12 and 20 ms apart give the matching seek sample, which goes on until 2 × the interval (at least 20 ms) after the last step, then the step sample plays on from 10 ms in;
- steps 60 ms apart stay single steps;
- with the sound turned off, there is silence.

**Result (7 December 2026):** all checks pass.

The system testbench loads `DRIVESND.BIN` into the SRAM model as the Next does. Every 500 ms it reports the drive motor changes, the number of head steps and the loudest drive-sound sample.

## `tb_hdmi_tx` – HDMI with audio

```powershell
./sim/run_tb_hdmi.ps1
```

Self-checking, a few seconds. A small video timing (200 × 60 clocks, 100 × 40 active, 8 frames) and a 5 MHz "pixel clock", so about 1.9 audio samples per line. The testbench decodes the symbols as a sink would:

- every active pixel decodes to the input pixel;
- each active line is preceded by the 8-pixel video preamble and the 2-pixel guard band;
- outside islands, blanking pixels are control symbols carrying the syncs;
- each data island has its preamble, guard bands and two 32-pixel packets;
- the BCH parity of every header and subpacket is right, and the InfoFrame checksums add up;
- the ACR packet has N = 12288, CTS = 10000;
- the AVI and audio InfoFrames come once per frame;
- the audio samples arrive in order, at 48 kHz.

**Result (7 December 2026):** all checks pass. On the way the testbench caught a video guard band one pixel short and InfoFrames sent twice per frame.

**Wait states in the core boot:** `./sim/run_tb_core.ps1 -Generics '-gTRACE_WAITS=true'` reports, per `TRACE_MS`, how many wait states each machine cycle had, split into opcode fetches (M), graphics RAM accesses (V) and the rest (O). With the monitor booting (7 December 2026), every fetch had exactly 1 wait state, and every graphics RAM access had 2–5 (mostly 3–5).

## `tb_tiki_hdc` – the hard disk controller

```powershell
./sim/run_tb_hdc.ps1
```

Self-checking, a few seconds. A host model answers the controller's requests as the helper does: a read fills the buffer with a pattern made from the block number, a write is compared with what the "Tiki" wrote. Checks: no image on the drive (every port FF, commands ignored), the ROM's probe (512 bytes to the data port, the sector number read back, RESTORE, status 50), READ SECTOR (busy, block 178 on drive 0 for cylinder 5 / head 1 / sector 3, then DRQ and the 512 bytes, DRQ off after the last), WRITE SECTOR (DRQ at once, busy after 512 bytes, block 8175, the host sees the same bytes), heads 2–3 on drive 1, sector 17 and a host error (ERROR, error register 10), an unknown command (error register 04).

**Result (7 December 2026):** all checks pass.

## `tb_ps2_keyboard` – the PS/2 keyboard

```powershell
./sim/run_tb_ps2.ps1
```

Self-checking, takes a few seconds. A PS/2 keyboard model sends real frames at about 16.7 kHz, with a short clock glitch in every frame, into `ps2_rx` and `tiki_ps2_keymap`. Every one of the 94 mapped keys (the table in the testbench, written from MAME's key table) must press exactly its Tiki key and leave nothing pressed after release. Also: unmapped keys, several keys held, a frame with bad parity (dropped, all keys released), a frame broken off after 5 bits (the timeout recovers), Pause (`E1 …`) ignored, and the power-on code `AA`.

**Result (6 December 2026):** all checks pass. **The testbench itself has been tested:** no parity check, a 1 s timeout, no clock filter, a wrong key in the table and no Pause handling are each reported as errors.

## `tb_ks3_keyboard` – the Next keyboard

```powershell
./sim/run_tb_keyboard.ps1
```

Self-checking, takes a few seconds. A model of the Next membrane answers `ks3_membrane` (a column reads low while its row is pulled low and the key is held), and the output goes through `ks3_tiki_keymap`. 53 cases: plain keys, CAPS SHIFT, every SYMBOL SHIFT symbol, æ ø å, the Next's extra keys, EXTEND as CTRL and as F-keys. Each case must give exactly the expected Tiki keys, and nothing may stay pressed after release. A press shorter than the debounce time must be ignored.

**Result (5 December 2026):** all 53 cases and the debounce check pass. **The testbench itself has been tested:** removing the SHIFT from SYMBOL SHIFT + P (`"`) is reported as an error.

## `tb_tmds_encoder` – HDMI encoder

```powershell
./sim/run_tb_tmds.ps1
```

Self-checking, takes approx. 1 second. Sends all 256 values and then 200,000 pseudo-random values in 720-pixel lines with blanking between, and checks every symbol: it decodes back to the input (as a DVI receiver does), bit 8 is the XOR/XNOR choice the specification makes, it is never a control symbol, the running disparity stays within ±10 (it reaches 8), and blanking gives the right control symbol.

**The testbench itself has been tested:** dropping the negative-disparity case from the DC balance makes the counter overflow, and the wrong XOR/XNOR choice for four ones gives 27,231 errors.

## `tb_tiki_video` – graphics subsystem

```powershell
./sim/run_tb_video.ps1
```

The testbench is self-checking:

1. Loads a 16-colour test palette through the colour and mode registers (ports 14 and 0C), one colour per line, the way the hardware does it. The colour value is written inverted.
2. Fills graphics RAM through the CPU port:
   - lines 0–127: 16 vertical colour bars and a white line every 32nd line
   - lines 128–255: pseudo-random bytes (xorshift16), so all bit combinations are tried
3. Checks one CPU read.
4. Captures one frame in each mode and compares all 1024 × 256 dots with a reference model written after `screen_update` in MAME `tiki100.cpp`:

| Mode (bits 5–4) | File | Expected |
|---|---|---|
| 11 | `tiki_frame_16c` | 16 colours / 256 dots |
| 01 | `tiki_frame_2c` | 2 colours / 1024 dots |
| 10 | `tiki_frame_4c` | 4 colours / 512 dots |
| 00 | `tiki_frame_hold` | the whole frame a single colour |

It ends with `TEST PASSED` or `TEST FAILED` (exit code 1). The run covers approx. 96 ms of machine time and takes approx. 30 seconds.

**The testbench itself has been tested:** removing the TEST bit from the shift register gives 24,576 errors in 2-colour mode and 16,384 in 4-colour mode.

**Not covered yet:** scroll, palette changes mid-frame, mode changes mid-line, and the placement of HSYNC and VSYNC.
