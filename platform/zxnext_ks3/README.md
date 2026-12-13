# ZX Spectrum Next KS3 (Issue 5, XC7A35T-2CSG324)

```
rtl/          KS3-specific VHDL (top levels, system, helper and modem CPUs, I/O)
constraints/  tiki100_ks3.xdc (pins, derived from reference/zxnext_pins_issue5.xdc) and
              tiki100_top_ks3.xdc (extra constraints for the Tiki top level)
vivado/       build.tcl / build.ps1: scripted non-project build. Output in vivado/build/<top>/
assets/       Source picture for the cores menu
sdcard/       Copied to the root of the SD card. machines/tiki100/ holds the core's files
```

Platform notes: [../../docs/research/zxnext-ks3.md](../../docs/research/zxnext-ks3.md)

## Using the core

### Installing

1. Build the core (see [Building](#building)), or use the files already in `sdcard/machines/tiki100/`.
2. Copy `sdcard/machines/tiki100/` to `c:/machines/tiki100/` on the Next's SD card: `core3.bit`, `core.cfg`, `core.nxi`, `TIKIHELP.BIN` and `DRIVESND.BIN`, plus your own ROM as `TIKI203W.ROM` (see [roms/README.md](../../roms/README.md)).
3. Hold **C** during a hard reset (or power-on) to open the cores menu.
4. Select a free slot (8–31) and flash the core, then start it. When updating, pick the same slot and choose update: the Next runs the copy in flash, not the file.

`core3.bit` and `TIKIHELP.BIN` must come from the same build: the helper program checks the hardware version at start and stops if it does not match. Without `TIKIHELP.BIN` the Tiki still starts, with no disks.

### The picture

The core sends 1440 × 576 at 50 Hz on HDMI and VGA at the same time. The Tiki picture is 1024 × 512 in the middle (every line twice), with a black border. Monitors report it as a 576-line ("SD576") mode. If the picture is small in the middle of the screen, the monitor shows that mode unscaled: set its picture format for this input to 16:9, *Fill* or *Auto fill*. Many monitors remember the setting per mode.

At power-on the screen stays black for about 2 seconds (the monitor's RAM test and ROM checksum), then the monitor shows `=== TIKI 100 ===` and boots from floppy drive A, or from hard disk 0 if there is no floppy.

The reset button restarts the Tiki. There is no way back to the Next from the core: switch the Next off and on.

### Floppy disks and the disk menu

1. Put your `.dsk` images anywhere on either SD card (sizes 90K, 200K, 360K, 400K or 800K).
2. Start the core. The first time, with no settings file yet, it looks for `TIKI100/A.DSK` and `TIKI100/B.DSK`. While it copies the images (about 1 s per 400K) the Tiki is held in reset; then it boots from drive A.
3. **Disk menu:** press the DRIVE side button of the Next (or F12 on a PS/2 keyboard). The Tiki pauses and a window shows drives A and B and hard disks 0 and 1. Cursor up/down to move, RETUR to choose, BRYT (BREAK, or Esc on PS/2) to go back or close.
   - *Choose an image* opens a file browser over both cards (`0:` and `1:`, the two card slots, each shown with its NextZXOS letter: `C:` for the card the core was started from, `D:` for the other), with folders and the image files of the valid sizes; `..` goes up. Long file names with æ ø å are shown as they are.
   - Each drive also has eject and write protect on/off.
   - *Reset* restarts the Tiki, *Settings* opens the settings page.
   - The images chosen are saved in `machines/tiki100/TIKI100.CFG` and inserted again at the next start.
4. **Key help:** press the NMI side button (or F11 on a PS/2 keyboard), also from inside the menu. A page lists where the Tiki's own keys are on the Next keyboard and on a PS/2 keyboard. Any key or button goes back.

**Writing back:** what the Tiki writes to a floppy is written into the `.dsk` file on the card 1 second after its last disk write. Wait a couple of seconds after the Tiki has finished writing before switching off, as with a real disk. Make the image file read-only (on the PC) to mount it write-protected. Keep copies of images you care about.

**Hard disks:** the core has the Tiki's hard disk card (a WD1010 controller) with two drives of 8 MB each. Images are raw 8 MB files (`.dsk` or `.hdd`), such as `HD0.dsk` and `HD1.dsk` from the TIKI-100 emulator. 8 MB is the most TIKO (CP/M 2.2) can use per drive and what the ROM's driver expects; see [Why 8 MB per drive](../../docs/research/hard-disk.md#why-8-mb-per-drive).

- Choose them in the disk menu under *Hard disk 0* and *Hard disk 1*.
- The image stays on the SD card. Every sector the Tiki reads or writes goes straight to the file, so there is no write-back delay.
- The file must be in 15 pieces or fewer; a file copied to a card in one go is normally in one piece. A more fragmented file is refused.
- With no floppy in drive A, the monitor tries drive A for about a second and then boots from hard disk 0.

### Settings

*Settings* in the disk menu. The settings are saved in `TIKI100.CFG` when the page is left.

| Setting | Default | What |
|---|---|---|
| Floppy drive sounds | on | The motor and head sounds of a 5.25" drive, mixed into the sound |
| Printer port sync | on | VSYNC and HSYNC on the printer port, the cable the Darklite demos ("Tiki Tiki Ta", "The Hollow") need on a real Tiki |
| Enable printing to file | off | What the Tiki prints goes into a text file on the SD card |
| Filename | `D:PRINT.TXT` | The print file. Type the name on its line: letters, digits, `.` and `:` (SHIFT + `.`); SLETT deletes, RETUR keeps, BRYT cancels |

Printing and the printer port sync both use the printer port, so turning one on turns the other off.

### Printing

With **Enable printing to file** on, print in TIKO as usual, for example `PIP LST:=FILE.TXT` or CTRL-P. Each print job replaces the print file.

- As in NextZXOS, `C:` is the card the core was started from and `D:` the other card. The disk menu's card list shows which is which (`0:` and `1:` are the card slots). The file goes in the card's root folder. If that card is missing, or is not FAT16/FAT32 (cards of 64 GB and more usually come as exFAT), the file goes on the other card. The settings page shows which card is used and why.
- A job ends when nothing has been printed for 10 seconds; the next print starts a new job, which replaces the file. Copy a print you want to keep before printing again.
- The Norwegian letters are written as UTF-8 (`Æ Ø Å æ ø å`), so the file opens correctly on a PC. Epson ESC printer commands are dropped, and printer graphics are not supported.
- With printing off, the Tiki sees no printer, and TIKO reports an error at once instead of waiting.

### Sound

The Tiki's AY-3-8912 goes to both channels of the audio jack, to the internal speaker and to HDMI (48 kHz). The floppy drive sounds are mixed in when they are on.

### Serial port A: the Wi-Fi modem

Serial port A is a Hayes modem on the Next's ESP Wi-Fi module, for calling telnet BBSs: `ATDT host:port` connects, `+++` and `ATH` hang up. Commands: [firmware/modem/README.md](../../firmware/modem/README.md). A first call step by step: [Calling a BBS](../../software/serterm/README.md#calling-a-bbs-telehackcom-step-by-step). Serial port B is not connected.

## Keyboard

`ks3_membrane.vhd` scans the Next keyboard (8 rows × 7 columns): one row is pulled low for 18 µs at a time, then the columns are read. A key change only counts when two samples about 4.6 ms apart agree (debounce). `ks3_tiki_keymap.vhd` turns the result into the Tiki's 12 × 8 key matrix. What is printed on the Next key is what the Tiki gets:

| Next | Tiki |
|---|---|
| Letters, digits, ENTER, SPACE | The same keys |
| CAPS SHIFT | SHIFT (capitals; ! " # $ % & / ( ) = on the digits, as on the Tiki) |
| SYMBOL SHIFT + key | The symbol printed on the Spectrum key: 1 `!` 2 `@` 3 `#` 4 `$` 5 `%` 6 `&` 7 `'` 8 `(` 9 `)` 0 `_`, R `<` T `>` O `;` P `"` H `^` J `-` K `+` L `=`, Z `:` C `?` V `/` B `*` N `,` M `.` |
| SYMBOL SHIFT + A / S / D | æ / ø / å (with CAPS SHIFT too: Æ / Ø / Å) |
| `;` `"` `,` `.` keys | The same characters |
| Cursor keys | Cursor keys |
| DELETE | SLETT (delete left) |
| BREAK | BRYT |
| EDIT | ANGRE |
| GRAPH | GRAFIKK |
| CAPS LOCK | LOCK |
| TRUE VIDEO | HTAB (tab right, →\| in the Tiki's cursor block) |
| INV VIDEO | UTVID |
| EXTEND + key (held) | CTRL + key (e.g. EXTEND + C = CTRL-C) |
| EXTEND + 1 … 6 | F1 … F6 |
| EXTEND + 7 / 8 / 9 | HJELP / HJEM (↖) / VTAB (tab left, \|← in the Tiki's cursor block) |
| EXTEND + UP / DOWN | SIDEOPP / SIDENED (page up / down) |

Not mapped: the numeric keypad, and Spectrum symbols the Tiki keyboard does not have (its Norwegian layout has æ ø å instead of `[ \ ] { | }`). The table is a constant in `ks3_tiki_keymap.vhd`.

### PS/2 keyboard

A PS/2 keyboard can be used together with the Next keyboard. The Next can swap the keyboard and mouse between its two PS/2 pin pairs, so each pair has its own receiver (`rtl/common/ps2_rx.vhd`) and keymap (`rtl/tiki/tiki_ps2_keymap.vhd`). The lines are only read: the core sends nothing to the keyboard, so its LEDs do not follow LOCK. A mouse on the other pair is harmless.

The mapping is positional, as in MAME: each PC key gives the Tiki key in the same place. The Tiki keyboard has the Norwegian layout, so on a **Norwegian PC keyboard** the legends match almost everywhere (digits and their shifted symbols, + ?, @ `, å, ^, æ, ø, ' *, < >, , ; . : - _).

| PC | Tiki |
|---|---|
| Ctrl (left/right) | CTRL |
| Shift (left/right) | SHIFT |
| Alt, AltGr | GRAFIKK |
| Caps Lock | LOCK |
| Esc | BRYT |
| Backspace | SLETT |
| Delete | ANGRE |
| Insert | UTVID |
| Tab | HTAB (tab right) |
| Home | HJEM |
| Page Up / Page Down | SIDEOPP / SIDENED |
| Arrows | Cursor keys |
| F1 … F6 | F1 … F6 |
| F7 / F8 | HJELP / VTAB (tab left) |
| F9 / F10 | Keypad % / keypad = |
| F11 / F12 | Key help page / disk menu |
| Numeric keypad 0–9 . + - * / Enter | The Tiki's numeric keypad |

Not mapped: End, Num Lock, Print Screen, Scroll Lock, Pause, the Windows keys, and the key left of 1.

### The Tiki's special keys

Where to find each Tiki key that is not a plain letter or digit:

| Tiki key | On the Tiki keyboard | Next keyboard | PS/2 keyboard |
|---|---|---|---|
| CTRL | Left of Q | EXTEND held + the key (EXTEND + C = CTRL-C) | Ctrl |
| SHIFT | Both sides of the bottom row | CAPS SHIFT | Shift |
| LOCK | Left of A | CAPS LOCK | Caps Lock |
| GRAFIKK | Top row, far left | GRAPH | Alt, AltGr |
| BRYT | Far left of the Q row | BREAK | Esc |
| ANGRE | Far left of the A row | EDIT | Delete |
| SLETT | Top row, far right | DELETE | Backspace |
| UTVID | Top row, left of SLETT | INV VIDEO | Insert |
| HJELP | Right end of the Q row | EXTEND + 7 | F7 |
| RETUR | Right edge | ENTER | Enter |
| F1–F6 | Block above the cursor keys | EXTEND + 1 … 6 | F1–F6 |
| ↑ ↓ ← → | Cursor block | Cursor keys | Arrow keys |
| HJEM (↖) | Middle of the cursor block | EXTEND + 8 | Home |
| SIDEOPP / SIDENED (⇑ ⇓) | Top row of the cursor block | EXTEND + UP / DOWN | Page Up / Page Down |
| VTAB (tab left, \|←) | Bottom row of the cursor block | EXTEND + 9 | F8 |
| HTAB (tab right, →\|) | Bottom row of the cursor block | TRUE VIDEO | Tab |
| < > | Left of Z | SYMBOL SHIFT + R / T | The key left of Z (ISO keyboards) |
| Æ Ø Å | Right of L (Ø, Æ) and P (Å) | SYMBOL SHIFT + A / S / D (with CAPS SHIFT: capitals) | Æ Ø Å (Norwegian layout) |
| @ \` | Right of + | SYMBOL SHIFT + 2 (@) | The key left of Backspace |
| ^ \| | Right of Å | SYMBOL SHIFT + H (^) | The key right of Å |
| ' * | Right of Æ | SYMBOL SHIFT + 7 (') / B (*) | The key right of Æ |
| Numeric keypad 0–9 . + − * / ENTER | Right block | Not available | Numeric keypad |
| Keypad % and = | Right block | Not available | F9 / F10 |
| (disk menu) | – | DRIVE side button | F12 |
| (key help page) | – | NMI side button | F11 |

## How it is built

### Files

| File | What |
|---|---|
| `rtl/tiki100_top_ks3.vhd` | **The Tiki-100 top level**: clocks, video out, audio, keyboards, SD card, ESP and buttons around `ks3_tiki_system` |
| `rtl/ks3_tiki_system.vhd` | Everything on the 20 MHz clock: the Tiki core, the helper CPU, the SRAM arbiter, the ROM loader and the drive sound player. Also used directly by `sim/tb/tb_ks3_system.vhd` |
| `rtl/ks3_sram.vhd` | Byte access to the 4 MB SRAM for three users (ROM loader and drive sounds, helper, floppy controller): reads in 2 clocks, writes in 3 |
| `rtl/ks3_helper.vhd` | Helper CPU (a T80) that runs `TIKIHELP.BIN` from the SRAM: SD cards over SPI, disk images, the dirty bitmap, the on-screen text, the printer buffer. Its I/O ports are listed at the top of the file and in the [technical reference](../../docs/technical-reference.md#helper-io-ports) |
| `rtl/ks3_modem.vhd` | Hayes modem on serial port A: its own CPU (a T80 at 10 MHz with 16 KB of block RAM, filled from `firmware/modem` at build time) between the DART's channel A and `ks3_esp_uart`. Drives DCD and CTS of the DART and watches DTR |
| `rtl/ks3_esp_uart.vhd` | UART to the ESP Wi-Fi module (8N1, 115200 baud). 64-byte buffer towards the ESP, 32 KB of block RAM from it. `esp_cts_n_o` goes high when fewer than 256 bytes are free |
| `rtl/ks3_membrane.vhd` | Scans the Next keyboard membrane (8 × 7, debounced) |
| `rtl/ks3_tiki_keymap.vhd` | Next keys → Tiki key matrix, see [Keyboard](#keyboard) |
| `rtl/ks3_vga_ddr.vhd` | VGA output. Each of the 4 pins per colour carries bits 3–0 on the rising edge and bits 7–4 on the falling edge (ODDR). `vgaclk_o` clocks the high bits into the ADV7125, `vgaclkn_o` the low bits into a 74ALVC574. The colour ODDRs run on a copy of the pixel clock delayed about 3 ns, for hold time at the DAC. As in the Next's own top level |
| `rtl/ks3_hdmi_out.vhd` | HDMI output: `hdmi_tx` (video, data islands with audio, InfoFrames), then either a 10-bit shift register on 5 × the pixel clock with an ODDR (`SERIALIZER => "ODDR"`), or two cascaded `OSERDESE2` (`"OSERDES"`, used by the Tiki core at 270 MHz); then `OBUFDS`. Pairs: 3 = clock, 2 = red, 1 = green, 0 = blue |
| `rtl/ks3_hello_top.vhd` | Test picture on VGA and HDMI, see [below](#ks3_hello_top-test-picture) |
| `constraints/tiki100_ks3.xdc` | Only the ports the top levels use, lines copied unchanged from the reference, plus the bitstream settings (SPI x4, 40 MHz configuration rate). Unused pins float |
| `constraints/tiki100_top_ks3.xdc` | Extra constraints for the Tiki top level: SRAM, buttons, keyboard, PS/2, SD card and ESP pins, and the clock groups |
| `vivado/build.tcl` | Synthesis, place, route, timing check (fails on negative slack) and `core3.bit`. Shortens the first `.bit` header field afterwards, see below |
| `vivado/build.ps1` | Finds Vivado (`$env:VIVADO`, PATH, or `C:\AMDDesignTools\*`) and runs `build.tcl` |

### Clocks, ROM, video and audio

- **Clocks:** a PLL makes 20 MHz for the Tiki core (dot clock, with the Z80 at 4 MHz through a clock enable). An MMCM (VCO 1081.25 MHz) makes 54.0625 MHz for 1440 × 576 (0.12 % above the standard 54 MHz), the same delayed about 3 ns for the VGA colour pins, and 270.3125 MHz for the HDMI serializers. The two groups are declared unrelated in `tiki100_top_ks3.xdc`.
- **ROM:** `core.cfg` has `resource=TIKI203W.ROM,0`, so the Next firmware loads the ROM into SRAM page 0. While the Tiki is held in reset, a loader copies the 8 KB from the SRAM into the core's ROM, then releases reset. The ROM is never part of the bitstream.
- **Video:** `tiki_video_hd` (from `rtl/tiki/`) shows each Tiki line twice at 1440 × 576, 50 Hz (CEA-861 mode 29 picture, 1730 × 624 total so that each output frame lasts exactly one Tiki frame). The output is HDMI with audio and the AVI InfoFrame (full-range RGB), and the same picture on VGA.
- **Audio:** the AY (mono) and the drive sounds go through a digital low-pass (two one-pole stages at 1 MHz, −3 dB at about 13 kHz) and a one-bit delta-sigma DAC (`rtl/common/sigma_delta_dac.vhd`) on the 20 MHz clock, in return-to-zero cells of 4 clocks, to both channels of the audio jack and to the internal speaker. Return-to-zero makes the number of pin edges proportional to the signal, so the small difference between rising and falling edges only changes the gain instead of adding distortion. HDMI gets the same sound as 48 kHz stereo.
- **Floppy drive sounds:** `DRIVESND.BIN` (78 KB, made by `tools/mkdrivesnd.py` from MAME's 5.25" drive samples, CC0 1.0) is loaded by the Next firmware into SRAM at 010000 (`resource=DRIVESND.BIN,4`). The player reads it through the SRAM arbiter's port 0, which the ROM loader uses only at start-up. Without the file the drive sounds are silent. See [docs/research/floppy-sound.md](../../docs/research/floppy-sound.md).
- **Serial port A:** the DART keeps the baud rate the Tiki software sets on its side, while the line to the ESP always runs at 115200 8N1. Characters from the ESP reach the Tiki at most one per character time at the Tiki's rate, and only while the DART's three-character FIFO has room. ESP pins: V12 TX, V14 RX, T11 CTS.

## Building

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top tiki100_top_ks3
```

Takes 5–10 minutes. Before the Vivado run, `build.ps1` builds the modem firmware (needs SDCC); build the helper firmware with `firmware/build.ps1`. Output in `platform/zxnext_ks3/vivado/build/tiki100_top_ks3/`: `core3.bit`, `build.log`, `timing_summary.rpt`, `utilization.rpt`, `drc.rpt`. `core3.bit` is also copied to `sdcard/machines/tiki100/`, and `core.cfg`'s `name=` line is set to `TIKI-100 v<version>` from the `VERSION` file.

Without `-Top`, the script builds the test picture `ks3_hello_top`. `-Generic "NAME=value"` makes a test build in `build/<top>_test` that is not copied to the SD card folder; for example `-Generic "KEYTEST=1"` makes every Next key type its own matrix position, to check the keyboard scan.

Tested with Vivado 2026.1 and its free licence.

**`.bit` header:** Vivado 2026.1 adds `;SW_CRC=…;SW_HDR_SHA256=…` (about 100 bytes) to the first header field of the `.bit` file. The Next flashes such a file without error but does not start it. `build.tcl` therefore cuts the field back to `<design>;UserID=…;Version=…`, as in files from older Vivado versions. The configuration data is not touched.

## `ks3_hello_top`: test picture

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top ks3_hello_top
```

Checks the clock, the MMCM, the VGA and HDMI outputs, the pins and the build flow on a board, without the Tiki core.

- 50 MHz → MMCM (VCO 675 MHz) → 27.000 MHz pixel clock, the same clock delayed about 3 ns for the VGA colour pins, and 135 MHz (5 ×) for the HDMI serializer.
- 720 × 576 at 50 Hz (CEA-861 mode 17), the same signal on VGA and HDMI.
- Picture, top to bottom:
  - 8 colour bars: white, yellow, cyan, green, magenta, red, blue, black
  - ramps of every red (8), green (8) and blue (4) level the Tiki palette (RRRGGGBB) can make
  - left: a 1-pixel checkerboard, which shows the output timing (it should look like an even grey, without coloured fringes or noise)
  - right: a yellow box moving across a blue field, one pixel per frame
  - a 1-pixel white frame around the whole visible area (a monitor that overscans cuts it off)
- The output stays in `vivado/build/ks3_hello_top/` and is not copied to the SD card folder.

## Menu picture and description

The "Select Core" screen (firmware 26.11 and later) shows `core.nxi` and the fields from `core.cfg`:

```
name=TIKI-100 v<version>
maker=Tiki Data
year=1984
licence=GPL v3
author=ARCTIC RETRO
```

`core.nxi` is 28,376 bytes: a 512-byte palette (256 entries of 2 bytes in nextreg 0x44 format: `RRRGGGBB`, then the lowest blue bit), then 258 × 108 pixels at 8 bits, **column by column**, each column from the top. Entries 0–15 are the menu's own colours and entry 227 is transparent, so pictures use only the other 239 entries. ⚠ The file must still **contain** those entries with the standard values, or the picture is not shown (entries 0–15 = `0000 0100 2a01 ff01 9201 2501 7b01 e401 5900 0301 fd00 f000 fc01 b700 5500 1700`, entry 227 = `e301`). `tools/mknxi.py` writes them.

The picture follows the style of the official pictures on the KS3 SD card: the machine on the menu's own backdrop (fixed entry 5 above row 81, entry 1 "table" below), standing slightly into the table, with a soft shadow. `mknxi.py` keeps those two backdrop colours on the fixed entries and dithers the rest (Floyd-Steinberg) onto at most 239 RGB333 colours. `make_core_picture.py` draws at 4× and box-filters down, so the edges of the machine blend into the backdrop.

![Menu picture](assets/core_picture.png)

The source is a photo of a real Tiki-100 (`img/tiki100.png`), with the background removed (`img/tiki100_cutout.png`). The photos are part of the project and share its licence.

```powershell
python tools/make_core_picture.py img/tiki100_cutout.png platform/zxnext_ks3/assets/core_picture.png
```

```powershell
python tools/mknxi.py platform/zxnext_ks3/assets/core_picture.png platform/zxnext_ks3/sdcard/machines/tiki100/core.nxi
```

`python tools/mknxi.py -d core.nxi preview.png` shows any `.nxi` file as a PNG.
