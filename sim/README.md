# Simulation

Testbenches run with [GHDL](https://github.com/ghdl/ghdl) 6.x (`ghdl-mcode-*-ucrt64.zip` on Windows). All testbenches use VHDL-2008.

The whole-machine simulations use [NVC](https://github.com/nickg/nvc), because it is much faster there: about 2 minutes per simulated second instead of 15 with GHDL. `run_tb_core.ps1` uses NVC when it is installed (`-Sim ghdl` forces GHDL); `run_tb_system.ps1` needs it. Install: unpack the official `nvc-<version>.msi` per user with `msiexec /a nvc-<version>.msi /qn TARGETDIR=%LOCALAPPDATA%\Programs\nvc`; the scripts then find `nvc.exe` by themselves (or set `$env:NVC`).

```
tb/       Testbenches, the SRAM model and the SD card model
progs/    Test programs for the core (assembled with z88dk)
out/      Results (.ppm/.png, card images, libraries). Ignored by git
run_*.ps1 One script per testbench
```

Most testbenches are self-checking: they end with `TEST PASSED` or `TEST FAILED`, and the scripts fail on `TEST FAILED`. Several of them have been checked by breaking the design on purpose (a mutation) and seeing the testbench report it; those are noted below.

## Self-checking testbenches

| Script | Time | What it checks |
|---|---|---|
| `run_tb_video.ps1` | 30 s | `tiki_video`: all four modes, dot for dot, against a reference model after MAME |
| `run_tb_video_hd.ps1` | 15 min | `tiki_video_hd`: the 1440 × 576 picture pixel for pixel, scroll, raster bars, and the lock to the Tiki frame |
| `run_tb_ctc.ps1` | seconds | Z80 CTC |
| `run_tb_dart.ps1` | seconds | Z80 DART |
| `run_tb_pio.ps1` | seconds | Z80 PIO |
| `run_tb_printer.ps1` | seconds | `tiki_printer` on the PIO, driven as TIKO prints |
| `run_tb_ay.ps1` | 15 s | AY-3-8912 |
| `run_tb_fdc.ps1` | 20 s | FD1767 floppy controller |
| `run_tb_hdc.ps1` | seconds | Hard disk controller |
| `run_tb_drive_sound.ps1` | seconds | Floppy drive sound player |
| `run_tb_hdmi.ps1` | seconds | HDMI with audio |
| `run_tb_tmds.ps1` | 1 s | TMDS encoder |
| `run_tb_osd.ps1` | 1 s | The menu's text window |
| `run_tb_sd.ps1` | 1 s | SPI master and SD card model |
| `run_tb_ps2.ps1` | seconds | PS/2 receiver and keymap |
| `run_tb_keyboard.ps1` | seconds | Next keyboard scan and keymap |
| `run_tb_esp_uart.ps1` | seconds | UART to the ESP |
| `run_tb_modem.ps1` | minutes | The modem firmware on its CPU, against a model of the ESP |
| `run_tb_raster.ps1` | minutes | Printer port sync, end to end |

### `tb_tiki_video` – graphics

1. Loads a 16-colour test palette through the colour and mode registers (ports 14 and 0C), one colour per line, the way the hardware does it. The colour value is written inverted.
2. Fills graphics RAM through the CPU port: lines 0–127 with 16 vertical colour bars and a white line every 32nd line, lines 128–255 with pseudo-random bytes, so all bit combinations are tried.
3. Checks a CPU read.
4. Captures one frame in each mode and compares all 1024 × 256 dots with a reference model written after `screen_update` in MAME `tiki100.cpp`:

| Mode (bits 5–4) | File | Expected |
|---|---|---|
| 11 | `tiki_frame_16c` | 16 colours / 256 dots |
| 01 | `tiki_frame_2c` | 2 colours / 1024 dots |
| 10 | `tiki_frame_4c` | 4 colours / 512 dots |
| 00 | `tiki_frame_hold` | the whole frame a single colour |

Mutation check: removing the TEST bit from the shift register gives 24,576 errors in 2-colour mode and 16,384 in 4-colour mode.

### `tb_tiki_video_hd` – the picture for HDMI/VGA

`tiki_video` (20 MHz, with its line buffer) draws the picture, and `tiki_video_hd` doubles its lines on its own pixel clock, 54.0625 MHz as on the KS3. Whole output frames are captured in modes 11, 01, 10, 11 with scroll 37 and 00, and with raster bars (the colour register written at every Tiki line's HSYNC). Every pixel is compared with the reference model (Tiki line = (y − Y0) / 2, centred, black border). It also checks that the output locks to the Tiki frame and never loses the lock. The script runs two set-ups, plain and with `FRAME = true` (the outermost picture pixels must be white), and writes `sim/out/tiki576_512[_frame]_16c.png`.

### `tb_z80_ctc` – the CTC

Wired as in the Tiki (TRG0/TRG1 every CTC clock, TRG2 = ZC0, TRG3 = ZC2). Checks: timer period with prescaler 16 and 256, reading the counter, counter mode chained from channel 0, interrupt vectors, an interrupt held back while its channel is in service and released by RETI, channel 0 before channel 2, disabling interrupts, software reset, timer start on a trigger.

### `tb_z80_dart` – the DART

Both channels looped back (TxD → RxD). Checks: state after reset; 8N1 at x16; 7E1, and a parity error when channel B sends 7O1 into it, cleared by error reset; 8N2 at x64 and x1; the three-character FIFO and overrun; interrupts with "status affects vector" (A receive, A transmit, B ext/status on CTS), priorities, RR2, interrupt on first character only; `iei` and `up_req`; the byte port used for the ESP (one character per character time, none taken while the FIFO is full).

### `tb_z80_pio` – the PIO

Checks: input mode after reset, mode 0, mode 3 (I/O register, mixed read); the line interrupt as "The Hollow" sets it up (vector, control word 97, mask FD): no interrupt when the mask is written while the bit is already low, none when an unmonitored bit changes or on the rising edge, one on the falling edge; acknowledge, in service until RETI, an edge during service dropped; `up_req`; RETI and requests blocked while `iei` is low; AND / active high on port B; the enable word.

### `tb_tiki_printer` – the printer on the printer port

`tiki_printer` on the real `z80_pio`, driven as TIKO 4.01's printer routine does (port B bit mode `CF` / `F0`, port A output `0F`; per character `OUT (08),c` and STRB low with `OUT (09)` 07 / 06 / 07). Checks: with no printer, port B reads NO PAPER and BUSY and a strobe gives no byte; with a printer, port B reads ACK 1, BUSY 0, NO PAPER 0 and the output bits; three characters come out in order, one strobe each; port A writes without a strobe and setting the ports up again give no byte; BUSY shows on bit 5.

### `tb_ay8912` – the sound chip

Checks: tone period (period 100 gives a whole wave every 1600 clocks, period 0 acts as 1); the 16 steady levels; noise on B with period 1 is high for exactly 65536 of the 131071 steps of one whole shift-register sequence; all 16 envelope shapes over three ramps, step by step against a model of the data sheet drawings; the envelope period; register read-back masks, port A, and audio = A + B + C.

Mutation check: a held, alternating envelope that does not flip, other noise taps, and a wrong tone prescaler are each caught.

### `tb_tiki_fdc` – the floppy controller

Image memory with a byte pattern that differs in every sector: drive 0 holds a 400K image, drive 1 a 90K single-density image. Time runs 10 times faster than in the Tiki. Checks: not ready (no drive, motor off), restore, seek with and without verify, seek error past the last track, step / step in / step out, index pulses, read sector on both sides, multiple sectors ending in "record not found", sector out of range, wrong density, wrong track register, side 1 of a one-sided disk, read address, write sector and read it back, write protect, force interrupt, separate head positions per drive, single-density 128-byte sectors, write track (format), and the step pulses for the drive sounds (a seek over 5 tracks gives 5 pulses 6 ms apart).

Mutation check: ignoring the side bit, a side-major image layout, no density check, no write protect and a multi-sector read that does not advance are each caught.

### `tb_tiki_hdc` – the hard disk controller

A host model answers the controller's requests as the helper does: a read fills the buffer with a pattern made from the block number, a write is compared with what the "Tiki" wrote. Checks: no image on the drive (every port FF, commands ignored), the ROM's probe, READ SECTOR (busy, the right block for cylinder / head / sector, then DRQ and the 512 bytes), WRITE SECTOR (DRQ at once, busy after 512 bytes, the host sees the same bytes), heads 2–3 on drive 1, a host error (error register 10), an unknown command (error register 04).

### `tb_drive_sound` – floppy drive sounds

A memory model holds a sound file in the `DRIVESND.BIN` layout with the real sample lengths, and values that tell the samples apart. Checks: the header is read; motor on with a disk gives silence for 10 ms, then "start loaded", then "run loaded" looping, and motor off gives "end" and then silence; the same without a disk; a single step gives the step sample; steps 6, 12 and 20 ms apart give the matching seek sample, which goes on until 2 × the interval after the last step and is followed by the tail of the step sample; steps 60 ms apart stay single steps; with the sound turned off, there is silence.

### `tb_hdmi_tx` – HDMI with audio

A small video timing and a 5 MHz pixel clock, so about 1.9 audio samples per line. The testbench decodes the symbols as a sink would: every active pixel decodes to the input pixel; each active line has its video preamble and guard band; blanking pixels carry the syncs; each data island has its preamble, guard bands and two packets; the BCH parity of every header and subpacket and the InfoFrame checksums are right; the ACR packet has N = 12288, CTS = 10000; the AVI and audio InfoFrames come once per frame; the audio samples arrive in order at 48 kHz.

### `tb_tmds_encoder` – TMDS encoder

All 256 values and then 200,000 pseudo-random values in 720-pixel lines with blanking between. Every symbol must decode back to the input, bit 8 must be the XOR/XNOR choice the specification makes, it must never be a control symbol, the running disparity must stay within ±10, and blanking must give the right control symbol.

Mutation check: dropping the negative-disparity case from the DC balance makes the counter overflow, and the wrong XOR/XNOR choice for four ones gives 27,231 errors.

### `tb_osd_text` – the menu's text window

A small video timing (80 × 50 pixels, a picture that differs in every pixel) and a 3 × 2 character window with 'A', 'b', an inverted '#', æ, a space and Å. Every output pixel of a frame is compared with a model built from the same font ROM: inside the window foreground/background by the font at 2×, outside the picture unchanged; the syncs come out with the same 4-clock delay. Then the window is switched off and the whole frame must equal the picture.

Mutation check: ignoring the inverse bit and dropping the 2× horizontal scaling are each reported.

### `tb_sd_spi` – SPI master and SD card model

`sd_card_model.vhd` models an SD card in SPI mode (start-up commands, CMD17 single-block read, CMD24 single-block write, MISO changing 14 ns after the falling SCK edge). Its contents come from an image file or a pattern, and can be written back to a file. The testbench drives `spi_master` as the helper firmware does: 80 clocks at 400 kHz with CS high, CMD0, CMD8, CMD55 + ACMD41 until ready, CMD58 to tell SDHC from SDSC (then CMD16), 10 MHz, read a block, write a block, read it back, check the blocks around it. It runs for both card types.

### `tb_ps2_keyboard` – the PS/2 keyboard

A PS/2 keyboard model sends real frames at about 16.7 kHz, with a short clock glitch in every frame, into `ps2_rx` and `tiki_ps2_keymap`. Every one of the 94 mapped keys (the table in the testbench, written from MAME's key table) must press exactly its Tiki key and leave nothing pressed after release. Also: unmapped keys, several keys held, a frame with bad parity (dropped, all keys released), a frame broken off after 5 bits (the timeout recovers), Pause (`E1 …`) ignored, and the power-on code `AA`.

Mutation check: no parity check, a 1 s timeout, no clock filter, a wrong key in the table and no Pause handling are each reported.

### `tb_ks3_keyboard` – the Next keyboard

A model of the Next membrane answers `ks3_membrane`, and the output goes through `ks3_tiki_keymap`. 53 cases: plain keys, CAPS SHIFT, every SYMBOL SHIFT symbol, æ ø å, the Next's extra keys, EXTEND as CTRL and as F-keys. Each case must give exactly the expected Tiki keys, and nothing may stay pressed after release. A press shorter than the debounce time must be ignored.

### `tb_ks3_esp_uart` – the UART to the ESP

The ESP is a serial sender at 115200 8N1. Checks: a 3000-byte burst with nothing reading is all kept and read back in order at one read per clock; with a reader that takes each byte at the first clock edge `rx_valid` shows it, every byte is right; `esp_cts_n` stays low; bytes written with `tx_wr` go out on `esp_tx` in order.

Mutation check: showing "data waiting" one clock early fails the live-reader check.

### `tb_ks3_modem` – the modem

Builds `firmware/modem` first (needs SDCC) and runs it on the modem CPU (`ks3_modem`), against a byte-level model of the ESP's AT firmware, three times at once with the generic `ESP_MODE`:

- 0: firmware without passive receive (`AT+CIPRECVMODE=1` gives `ERROR`, data comes as `+IPD,n:data`);
- 1: passive receive answering as AT 1.7 (`+CIPRECVDATA,n:data`);
- 2: passive receive answering as AT 2.x (`+CIPRECVDATA:n,data`).

The script fails unless all three print `TEST PASSED`. A firmware millisecond is 100 µs here. Checks: the ESP set-up at start; `AT` with echo; `ATI`; `AT+GMR` passed on; `ATDT` to an unknown host gives `NO CARRIER`; `ATDT bbs.test` ended with CR LF gives `CONNECT`, DCD on, port 23, and the LF is not sent on; typed data goes out through `CIPSEND` with CR as CR NUL; data comes in with the telnet commands taken out (`IAC WILL ECHO` answered with `IAC DO ECHO`, `IAC IAC` as one FF); `+++` gives `OK` while still connected; `ATO` gives `CONNECT`; `ATH` gives `OK`, DCD off, `CIPCLOSE` sent; a port number; the other end closing gives `NO CARRIER`; DTR dropped gives `NO CARRIER`; `ATI` names passive receive when it is in use; a 600-byte burst reaches the Tiki whole and in order.

### `run_tb_raster.ps1` – printer port sync, end to end

Assembles `sim/progs/raster_rom.asm` (needs z88dk), a test ROM with the line interrupt of `software/raster`: PIO port A in bit mode on HSYNC, colour register = line counter + phase on every line, counter held at 0 during VSYNC. It runs it in `tb_tiki100_core` with `PR_SYNC = true` for 200 ms and checks the pictures with `tools/check_raster.py`: every line one colour, each one step from the line above. This covers the sync signals, the PIO, the daisy chain with the CTC, the mode 2 vector and the per-line palette write.

## Whole-machine simulations

These are exploratory: they print what happens and save screenshots, and are checked by looking at the output.

### `tb_tiki100_core` – boot the core

```powershell
./sim/run_tb_core.ps1 -RunMs 2500 -SnapFrames 25
```

Needs `roms/tikirom-2.03w.u10`. The testbench loads the ROM through the core's ROM port, releases reset and runs for `RunMs` milliseconds of machine time. It writes:

- `sim/out/tiki_boot_<n>.ppm/.png`: the screen every `SnapFrames` frames (25 frames = 0.5 s);
- a trace of every system register write and the program counter (through a VHDL-2008 external name into the T80) every `TRACE_MS` ms.

`-Disk0 <image.dsk>` puts a disk image in drive 0; FDC command writes are then reported. Extra generics go in `-Generics '-gTRACE_MS=500', ...`:

| Generic | What |
|---|---|
| `TRACE_IO` | `true` reports every I/O write (`OUT (aa), dd`) |
| `TRACE_WAITS` | `true` reports how many wait states each machine cycle had, split into opcode fetches, graphics RAM accesses and the rest |
| `KEY`, `KEY_AT_MS`, `KEY_MS`, `KEY_COUNT`, `KEY_REPEAT_MS` | Press one key (Tiki key number col × 8 + bit) |
| `PR_SYNC` | `true` turns on the printer port sync |
| `TRACE_VID_MS`, `TRACE_VID_LEN` | Log every video register write, AY write, scroll change and interrupt acknowledge with the beam position to `sim/out/vidtrace.txt` |

T80 needs `-frelaxed -fsynopsys` in GHDL and `--relaxed` in NVC.

What the monitor does at power-on (v2.03 W):

| Time (approx.) | ROM address | What |
|---|---|---|
| 0 | 0000 | `DI`, jump to 003F, `SP` = FFFC, `OUT (7F),20h` |
| 0–0.9 s | 004E | RAM test 4000–FFFF (write/compare/restore every byte) |
| 0.9 s | 0064 | ROM checksum 0006–1FFF |
| 0.9–1.2 s | 0081 | Blinks the GRAFIKK lamp twice, or more on errors |
| 1.2–1.4 s | 0096 | Copies code to C000, E000 and F000 and jumps to C000 |
| 1.4 s | C000 | IM 2, I/O init tables (OTIR), system register = B5 (ROM off), `EI` |
| 1.4–1.7 s | E1xx | Clears the screen and prints the banner. VIRE is toggled (B5/BD) around every graphics RAM access |
| 1.7 s | – | System register = F5: floppy motor on |
| 1.7 s – | F2CD | Waits for the drive, then boots from the floppy |

With a TIKO system disk in drive 0, TIKO's menu is on the screen after about 7 s of machine time:

![TIKO booted from a disk image in simulation](../docs/images/tiko-boot-simulation.png)

### `tb_ks3_system` – the whole KS3 system with an SD card

```powershell
./sim/run_tb_system.ps1 -DiskA <a.dsk> [-DiskB <b.dsk>] [-RunMs 10000] [-SnapFrames 50] [-Dump]
```

`ks3_tiki_system` (Tiki core, helper CPU, SRAM arbiter, ROM loader, drive sounds) with the SRAM model and the SD card model. The script builds the firmware (`firmware/build.ps1`) and an SD card image (`tools/mkfatimg.py`: MBR + FAT16, the disks as `TIKI100/A.DSK` and `B.DSK`, plus `-Extra 'PATH=HOSTFILE'` files), preloads the SRAM with the ROM, `TIKIHELP.BIN` and `DRIVESND.BIN` as the Next firmware would, and runs with NVC. It prints the helper's debug text, the Tiki control register, the drive sizes and the drive sound activity, and saves the screen as `sys_<n>.png`. `-Dump` writes the card back to `sim/out/card_after.img` at the end, so files written by the helper can be extracted (for example with 7-Zip). `-CardImage <card.img>` starts from a saved card image instead of building one.

The helper copies a 400K image in about 1.1 s and starts the Tiki, which boots TIKO from drive A:

![TIKO booted from an SD card image through the helper CPU](../docs/images/tiko-boot-from-sd-simulation.png)

Test set-ups:

- **Write-back:** `tools/mkwritetest.py` makes a test disk whose boot sector writes a sector through the floppy controller. The helper writes the block back 1 s after the Tiki's last write, and `TIKI100/A.DSK` in `card_after.img` must equal the expected image.

  ```powershell
  python tools/mkwritetest.py sim/out/wtest.dsk --expect sim/out/wtest_expect.dsk
  ./sim/run_tb_system.ps1 -DiskA sim/out/wtest.dsk -RunMs 7000 -SnapFrames 100000 -Dump
  ```

- **Printing:** `tools/mkprinttest.py` makes a test disk whose boot sector prints `ESC E`, `Hei [\]{|}!` and CR LF through the printer port as TIKO does. With `PRN=1` in the settings file, the helper writes the job 10 s after the last character, and `PRINT.TXT` in the root of the card must equal the expected file (`ESC E` dropped, the Norwegian letters as UTF-8). Putting an older, longer `PRINT.TXT` on the card first (one more `-Extra`) checks that the job replaces it. The simulated card is card 0 and there is no card 1, so `D:PRINT.TXT` goes to card 0.

  ```powershell
  python tools/mkprinttest.py sim/out/ptest.dsk --expect sim/out/ptest_expect.txt
  ./sim/run_tb_system.ps1 -DiskA sim/out/ptest.dsk -RunMs 16000 -SnapFrames 100000 -Dump -Extra 'machines/tiki100/TIKI100.CFG=<file with the lines A=0:/TIKI100/A.DSK and PRN=1>','PRINT.TXT=<an older text file>'
  ```

- **Disk menu:** `-MenuTest` presses the menu button and keys from the testbench and prints the menu's text window after every step (`>` marks a highlighted row): open the menu, browse to `Disks`, choose an image, close. `-Generics '-gMENU_DOWNS=21'` presses down that many times in the image folder.

  ```powershell
  ./sim/run_tb_system.ps1 -DiskA <tiko.dsk> -RunMs 8000 -SnapFrames 100000 -Dump -MenuTest `
      -Extra 'Disks/T200 test.dsk=<t200.dsk>', 'machines/tiki100/core.cfg=<core.cfg>'
  ```

- **Key help page:** `-Generics '-gHELP_TEST=true','-gMENU_AT_MS=1300'` presses the help button after start-up, prints the page, then presses SPACE.
- **Hard disk boot:** with a hard disk image and no floppy, the monitor tries drive A for about 0.8 s, then boots TIKO from the hard disk. `-gTRACE_HD=true` reports every access the Tiki makes to ports 21–27.

  ```powershell
  ./sim/run_tb_system.ps1 -RunMs 7000 -Generics '-gTRACE_HD=true' -Extra 'HD0.DSK=<path to HD0.dsk>','machines/tiki100/TIKI100.CFG=<file with the line HD0=0:/HD0.DSK>'
  ```

- `-Generics '-gHELP_TRACE_MS=100'` reports the helper's program counter every 100 ms, to see where its time goes.

## `run_netlist.ps1` – test what Vivado builds

```powershell
./sim/run_netlist.ps1 -All
./sim/run_netlist.ps1 -Entity <entity> -Source <file> -Other <files the tb needs> -Tb <testbench>
```

Synthesizes one entity on its own with Vivado, writes Vivado's netlist of it as VHDL (`write_vhdl -mode funcsim`), and runs an existing self-checking testbench against the netlist with Vivado's simulator (xsim). This catches places where Vivado builds something different from what the VHDL means: it once showed a keymap built with two keys stuck pressed although the source passed its testbench. `-All` runs the two keyboard maps and `osd_text`.
