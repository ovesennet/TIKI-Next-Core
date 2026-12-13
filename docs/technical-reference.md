# Tiki-100 FPGA core – technical reference

This document describes the Tiki-100 hardware as the core implements it, how the core is put together on the ZX Spectrum Next KS3, and which details have not been compared with a real machine.

## 1. The Tiki-100 hardware

Sources: the main board schematics (Noratom 29095-1…6), "Kontiki-100 Teknisk beskrivelse rev. C" and the MAME driver. Where MAME or the PROM disagree with the manual, the point is marked ⚠ and described in [research/mame-tiki100.md](research/mame-tiki100.md).

### CPU and clocks

- Z80A at 4 MHz, divided from an 8.00 MHz crystal (X1, U21 LS393 gives 4/2/1 MHz).
- One wait state on every M1 cycle (U39, sheet 1): U39A samples M1 on the CPU clock and drives WAIT; U39B follows one clock later and presets U39A.
- CPU access to graphics RAM is synchronised with SWCLK (U101 QD, sheet 4: 800 ns period, the CPU's turn while it is low). U127 holds VIWT until a falling and then a rising SWCLK edge have passed during the access; VIWT clears U39A. The result is 2–5 wait states per graphics RAM access.
- The CPU clock (8 MHz crystal X1) and the video clock (20 MHz crystal X100) are separate.
- Memory decoding through PROM U4 (53LS140). 64K RAM = 8 × 64K×1 DRAM.
- ROM: U10 plus an extra 28-pin socket (U9). ⚠ The ROM images are 8 KB (2764).

### System register, I/O 1C–1F (cleared on reset)

| Bit | Name | Active | Function |
|---|---|---|---|
| 7 | LMP1 | low | Lamp (⚠ manual: GRAFIKK, MAME: LOCK) |
| 6 | MOTON | high | Floppy motor |
| 5 | LMP0 | low | Lamp (⚠ manual: LOCK, MAME: GRAFIKK) |
| 4 | SDEN | high | Single density |
| 3 | VIRE | high | Graphics RAM enable |
| 2 | ROME | low | EPROM enable |
| 1 | DRIS1 | high | Floppy drive 1 |
| 0 | DRIS0 | high | Floppy drive 0 |

### Address map (from PROM U4)

| VIRE | ROME (bit 2) | 0000–3FFF | 4000–7FFF | 8000–BFFF | C000–FFFF |
|---|---|---|---|---|---|
| 0 | 0 | EPROM | RAM | RAM | RAM |
| 0 | 1 | RAM | RAM | RAM | RAM |
| 1 | 0 | EPROM | GFX | GFX | RAM |
| 1 | 1 | GFX | GFX | RAM | RAM |

⚠ The manual's table says VIRE=1/ROME=0 gives graphics in 0–32K and that VIRE=1/ROME=1 is reserved. The decoded PROM (above) is what the core uses.

At start-up the monitor program copies itself to the top of RAM (F000 and up) and disables the EPROM.

### I/O map

A4–A2 select the device and A1–A0 the register. A7–A5 must be 0 (U3 on sheet 1); 20–FF belong to the expansion bus, where the hard disk card is at 20–27.

| Addr | R/W | Function |
|---|---|---|
| 00–03 | read | Keyboard, one column per read (counter U21, mux 74159 U26) |
| 00–03 | write | Reset the column counter |
| 04/05 | r/w | Z80 DART (U28) channel A/B data |
| 06/07 | r/w | DART channel A/B status/control |
| 08/09 | r/w | Z80 PIO (U30) port A/B data: A = printer data, B = printer status/strobe and cassette (PB0 STRB, PB4 ACK, PB5 BUSY, PB6 no paper, PB7 tape in, PB6 out = tape out) |
| 0A/0B | r/w | PIO A/B control |
| 0C–0F | write | Graphics mode register |
| 10 | r/w | FDC FD1767 (U29) status/command |
| 11/12/13 | r/w | FDC track/sector/data |
| 14–15 | write | Graphics colour register |
| 16 | write | AY-3-8912 register select |
| 17 | r/w | AY-3-8912 data (port A = scroll register) |
| 18–1B | r/w | Z80 CTC (U27) channels 0–3 |
| 1C–1F | write | System register |
| 20–27 | r/w | Hard disk card (WD1010), see [research/hard-disk.md](research/hard-disk.md) |

### Graphics

- 32 KB graphics RAM organised as 16K × 16 bit (4 × 4416 DRAM). 128 bytes per line, 256 lines. Byte 0 is top left, byte 127 top right, byte 128 starts line 2.
- CPU address: A1–A6 is the horizontal word (64 per line), A7–A14 is the line, A0 selects the byte.
- **Mode register (0C):**
  - bit 7 = write colour
  - bit 6 unused
  - bits 5–4 = mode: 00 = hold the previous colour, 01 = 2 colours / 1024 dots, 10 = 4 colours / 512, 11 = 16 colours / 256
  - bits 3–0 = palette entry
- **Colour register (14):** RRRGGGBB (bits 7–5 red, 4–2 green, 1–0 blue), so 256 possible colours. Stored inverted in the palette.
- **Palette:** 16 × 8 bit (S189 U110/U111). Written at the end of HBLANK, repeated every line while bit 7 of the mode register is 1. This allows one colour change per line. Software clears bit 7, sets the colour, then sets the entry and bit 7.
- **Scroll:** 8-bit value from AY-3-8912 port A. It is added to the line address **for both video and CPU access**.
- **Timing:**
  - The 20 MHz crystal X100 is the dot clock.
  - A 16-bit word is read every 16th dot, and the CPU gets access every 8th.
  - A line is 64 µs = 80 words × 16 dots: 64 active and 16 blanking. HSYNC is 4.8 µs (6 words).
  - 312 lines per frame, 50 Hz.
- **Pixel shifter:** the word is shifted out LSB first. The hold register U106 takes the 4 lowest bits of the shift register as the palette address: every dot in mode 01, every 2nd dot in mode 10, every 4th dot in mode 11, never in mode 00. In 2- and 4-colour mode the high palette bits are therefore the *next* dots, and software repeats the palette to match.
- **Video output:** analogue RGB with sync on all colours, a PAL encoder (LM1886/LM1889) and a UHF modulator.

### Other circuits

- **Sound:** AY-3-8912 (U121), clocked at 2 MHz. Port A is the scroll register.
- **Floppy:** FD1767 controller at 1 MHz. Formats 90K, 200K, 400K and 800K. INTRQ and DRQ are not connected; the software polls the status register. Side select is bit 1 of the read/write sector command.
- **Serial:** Z80 DART with 75188/75189 drivers. Baud rates from the CTC: ZC/TO0 clocks channel A, ZC/TO1 channel B.
- **Parallel/cassette:** Z80 PIO, cassette interface LM393 (U41).
- **Interrupts:** mode 2, daisy chain CTC → DART → PIO.
- **Keyboard:** matrix of 8 rows × 12 columns (sheet 6). Lamps GRAFIKK and LOCK.
- **Expansion bus:** 50-pin connectors P7/P10/P12 with the full CPU bus, video addresses and sync.

### The printer port

The printer port is a Centronics port on the PIO. TIKO 4.01's printer routine (`LST:`):

- sets port B to bit mode with bits 7–4 as inputs and 3–0 as outputs (control words `CF`, `F0`), port A to output (`0F`), and writes `07` to port B;
- for each character: waits while BUSY (port B bit 5) is 1, gives up if NO PAPER (bit 6) is 1, writes the character to port A, then writes `07`, `06`, `07` to port B (STRB, bit 0, low for one write). ACK is not read.

The Darklite demos ("Tiki Tiki Ta", "The Hollow") need a modification on the real machine: a cable from the video expansion port to the printer port, with VSYNC on port A bit 0 (active high) and /HSYNC on bit 1 (active low). They put port A in bit mode and take a PIO interrupt on every line to change the palette.

## 2. The core on the ZX Spectrum Next KS3

### Overview

| Part | Where | What |
|---|---|---|
| Tiki core | `rtl/tiki/tiki100_core.vhd` | The whole machine on one 20 MHz clock with clock enables: T80, RAM, ROM, memory decoder, video, CTC, DART, PIO, AY, floppy and hard disk controllers, printer |
| Video out | `rtl/tiki/tiki_video_hd.vhd` | Doubles each Tiki line to 1440 × 576 at 50 Hz, locked to the Tiki frame |
| Helper CPU | `platform/zxnext_ks3/rtl/ks3_helper.vhd`, `firmware/` | A second T80 at 20 MHz running `TIKIHELP.BIN` from the SRAM: SD cards, disk images, disk menu, settings, printing |
| Modem CPU | `platform/zxnext_ks3/rtl/ks3_modem.vhd`, `firmware/modem/` | A third T80 at 10 MHz with 16 KB of block RAM: a Hayes modem between DART channel A and the ESP Wi-Fi module |
| SRAM arbiter | `platform/zxnext_ks3/rtl/ks3_sram.vhd` | Shares the 4 MB SRAM: ROM loader and drive sound player, helper, floppy controller |
| Drive sounds | `rtl/common/drive_sound.vhd` | Plays MAME's floppy drive samples from the SRAM |

The ROM, `TIKIHELP.BIN` and `DRIVESND.BIN` are loaded into the SRAM by the Next firmware (`resource=` lines in `core.cfg`) before the core starts. A loader copies the ROM into the core while the Tiki and the helper are held in reset.

### SRAM map

| SRAM (byte address) | Use |
|---|---|
| 000000–001FFF | Tiki ROM (`resource=TIKI203W.ROM,0`) |
| 004000–00FFFF | Helper program and data, 48K (`resource=TIKIHELP.BIN,1`): helper addresses 0000–BFFF |
| 010000–02FFFF | Floppy drive sounds (`resource=DRIVESND.BIN,4`) |
| 100000–1C7FFF | Drive A image (up to 800K) |
| 200000–2C7FFF | Drive B image (up to 800K) |

The helper sees any 16K SRAM page at C000–FFFF through a window (port 08), which it uses to copy images.

### Floppy disks

`tiki_fdc` models the FD1767 at sector level: no MFM encoding, the sector data comes straight from the disk image in the SRAM. Images are plain sector dumps, offset = ((track × sides + side) × sectors per track + sector − 1) × sector size. The geometry follows from the file size: 90K (40 × 1 × 18 × 128, single density), 200K (40 × 1 × 10 × 512), 360K (40 × 2 × 9 × 512), 400K (40 × 2 × 10 × 512), 800K (80 × 2 × 10 × 512).

Step rates and head settle follow the 1 MHz clock, index pulses come at 300 rpm while the motor runs, and data bytes come at the real rate. A missing sector gives "record not found" after 5 index pulses. Write track (formatting) fills the track's sectors with the data from the format stream; read track returns nothing.

When an image is inserted, the helper copies the whole file into the SRAM. Every byte the floppy controller writes marks its 512-byte block in a dirty bitmap. When the controller has written nothing for 1 second, and before an image is ejected or changed, the helper writes the marked blocks back into the file.

### Hard disks

`tiki_hdc` is the WD1010 card at I/O 20–27 with two 8 MB drives. The image files stay on the SD card: for each sector the controller stays busy while the helper reads or writes that block of the file. See [research/hard-disk.md](research/hard-disk.md).

### Printing to a file

`tiki_printer` plays the printer on the PIO:

- with printing off, port B reads FF (NO PAPER), so TIKO reports an error at once instead of waiting;
- with printing on, port B reads ACK 1, BUSY 0 or 1, NO PAPER 0, and each falling edge of STRB (port B bit 0 as an output) takes the byte on port A.

The bytes wait in a 256-byte buffer in the helper; while it is full, BUSY is 1 and the Tiki waits. The helper (`firmware/src/print.c`) translates them and writes them to the print file 128 at a time, and when nothing has been printed for 10 s, which ends the job. Each job replaces the file: its first write creates it anew, later writes append. The file is opened and closed each time, so it is always complete on the card. The file goes on the card the name asks for (`C:` = the card the core was started from, `D:` = the other), or on the other card if that one is missing or has no FAT16/FAT32 volume.

- **Characters:** the Tiki uses 7-bit Norwegian ASCII, so `[ \ ] { | }` are written as `Æ Ø Å æ ø å` in UTF-8. CR, LF, TAB and form feed are kept. Other control characters, bytes 7F–FF, and ESC with the byte after it (Epson commands such as `ESC E`) are dropped. Longer ESC sequences, such as graphics, are not understood.
- **File name:** as in NextZXOS, `C:` is the card the core was started from (the one with `machines/tiki100/core.cfg`) and `D:` the other card. The file is in the card's root folder. If that card is missing or has no FAT16/FAT32 volume, the other one is used.

Printing and the printer port sync both use PIO port A, so turning one on in the settings turns the other off.

### Printer port sync

With the setting on, the core gives PIO port A the demo cable's signals: VSYNC on bit 0 and /HSYNC on bit 1. The HSYNC to the PIO is delayed by 48 dots (generic `PR_HSYNC_DELAY`), so that "The Hollow" makes its mode and palette changes in the border, as on the real machine.

### Helper I/O ports

| Port | What |
|---|---|
| 00 | SPI data: write sends a byte (and receives one), read gives the last byte |
| 01 | Read: bit 0 = SPI busy. Write: bit 0 = select card 0, bit 1 = card 1 |
| 02 | SPI clock divider (SCK = 10 MHz / (div + 1)) |
| 03 | SPI streaming for `INIR` / `OTIR` |
| 08 | Window page (16K SRAM page at C000–FFFF) |
| 10–12, 13 | Drive A image size in bytes (0 = no disk); write protect |
| 14–16, 17 | Drive B, the same |
| 18 | FDC write counter |
| 20–22 | Dirty bitmap: index, then read-and-clear with auto-increment |
| 30–31 | Millisecond timer |
| 40 | Bit 0 = pause the Tiki, bit 1 = hold it in reset, bit 2 = the Tiki sees no keys |
| 41 | Bit 0 = floppy drive sounds, bit 1 = printer port sync, bit 2 = printer connected |
| 42, 43 | Printed bytes: bit 0 = a byte is waiting; the next byte |
| 50–53 | On-screen text: address, character, bit 0 = show the window |
| 60–6B | Tiki key matrix, columns 0–11 (1 = pressed), Next and PS/2 keyboards together |
| 6C | Bit 0 = menu button (DRIVE or F12), bit 1 = help button (NMI or F11) |
| 70–75 | Hard disk requests and sector buffer |
| FE | Hardware version |
| FF | Debug character (printed by the simulation) |

The full description is at the top of `ks3_helper.vhd`. The firmware checks the hardware version at start and stops if it does not match, so `core3.bit` and `TIKIHELP.BIN` must come from the same build.

### Settings file

The helper keeps its settings in `machines/tiki100/TIKI100.CFG`, a text file with one setting per line:

| Line | What |
|---|---|
| `A=`, `B=` | Floppy images in drives A and B, for example `A=0:/Disks/TIKO.DSK` |
| `HD0=`, `HD1=` | Hard disk images |
| `SND=1` / `SND=0` | Floppy drive sounds (default on) |
| `SYNC=1` / `SYNC=0` | Printer port sync (default on) |
| `PRN=1` / `PRN=0` | Printing to a file (default off) |
| `PRNFILE=` | The print file (default `D:PRINT.TXT`) |

The file is on the card the Next started the core from, else on card 0.

## 3. Not compared with a real machine

The core follows MAME, the manual and the schematics, and runs the software tried so far, but these points have not been checked against a real Tiki-100:

- The position of HSYNC and VSYNC within the blanking period. VSYNC is at lines 275–278 from dot 1024, as in the MiSTer core; the demos that time themselves to it run correctly.
- The extra 48-dot HSYNC delay to the printer port, found by making "The Hollow" look right.
- Which of system register bits 5 and 7 is the GRAFIKK lamp and which is LOCK. The core shows no lamps, so it does not matter in use.
- Mode 10 (4 colours, 512 dots) follows MAME; not checked against pages 1.30–1.31 of the manual.
- The memory map PROM `53ls140.u4` used for the table has a different CRC from MAME's dump, though it gives a sensible memory map.
- Serial: only channel A is connected (to the modem); channel B is not. The modem's passive receive mode has only been tested in simulation.

## 4. References

- Kontiki-100 main board schematics, Noratom 29095-1 to -6 (1983): CPU/memory, I/O, video RAM/address mux, video scan/pixel shifter, connectors/modulator, keyboard/power supply. See [hardware/README.md](hardware/README.md).
- "Kontiki-100 Teknisk beskrivelse rev. C" (144 pages). Key pages: 1.5–1.6 (CPU, system register, address map), 1.9 (I/O map), 1.28–1.35 (graphics).
- The MAME driver `tiki100.cpp`.
- tiki100.blogspot.com: hardware notes (scroll affects CPU access, palette per line).
- specnext.com/multicore: how extra cores are installed.
- The ZX Spectrum Next core source (gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA): KS3 pins and top level.
