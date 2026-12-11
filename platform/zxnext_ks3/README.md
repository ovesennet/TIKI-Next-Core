# ZX Spectrum Next KS3 (Issue 5, XC7A35T-2CSG324)

```
rtl/          KS3-specific VHDL (top levels, DDR VGA output)
constraints/  tiki100_ks3.xdc, derived from reference/zxnext_pins_issue5.xdc
vivado/       build.tcl / build.ps1: scripted non-project build. Output in vivado/build/<top>/ (ignored by git)
assets/       Source picture for the cores menu
sdcard/       Copied to the root of the SD card. machines/tiki100/ gets core3.bit + core.cfg + core.nxi
              (build.ps1 sets core.cfg's name= line to "TIKI-100 v<VERSION>"; author=ARCTIC RETRO)
```

Platform notes: [../../docs/research/zxnext-ks3.md](../../docs/research/zxnext-ks3.md)

## Files

| File | What |
|---|---|
| `rtl/ks3_vga_ddr.vhd` | VGA output. Each of the 4 pins per colour carries bits 3–0 on the rising edge and bits 7–4 on the falling edge (ODDR). `vgaclk_o` clocks the high bits into the ADV7125, `vgaclkn_o` the low bits into a 74ALVC574. The colour ODDRs run on a copy of the pixel clock delayed approx. 3 ns, for hold time at the DAC. Copied from how `zxnext_top_issue5.vhd` does it |
| `rtl/ks3_hdmi_out.vhd` | HDMI output: `hdmi_tx` (from `rtl/common/`: video, data islands with audio, InfoFrames), then either a 10-bit shift register on 5 × the pixel clock with an ODDR (`SERIALIZER => "ODDR"`, fine at 27 MHz), or the FPGA's own 10:1 serializers, two `OSERDESE2` in cascade (`"OSERDES"`, used by the Tiki core at 270 MHz, and needed for 720p at 371 MHz); then `OBUFDS` (TMDS_33). Pairs: 3 = clock, 2 = red, 1 = green, 0 = blue, as in the Next top level. Sends HDMI with audio from 7 December 2026 (before that plain DVI). The `ks3_hello_top` test picture now sends HDMI too (CEA mode 17, silent audio) |
| `rtl/tiki100_top_ks3.vhd` | **The Tiki-100 core**, see below |
| `rtl/ks3_modem.vhd` | Hayes modem emulation on serial port A: its own CPU (a T80 at 10 MHz with 16 KB of block RAM, filled from `firmware/modem` at build time) between the DART's channel A byte port and `ks3_esp_uart`. Drives DCD and CTS of the DART and watches DTR. See [firmware/modem/README.md](../../firmware/modem/README.md) |
| `rtl/ks3_esp_uart.vhd` | UART to the ESP Wi-Fi module, used by `ks3_modem` (8N1, 115200 baud; 174 clocks per bit at 20 MHz, 0.2 % slow). 64-byte buffer towards the ESP, 32 KB from it (8 block RAMs, read one address ahead; checked by `sim/run_tb_esp_uart.ps1`); `esp_cts_n_o` goes high when fewer than 256 bytes are free (only helps if the ESP's hardware flow control is on) |
| `rtl/ks3_tiki_system.vhd` | Everything on the 20 MHz clock: the Tiki core, the helper CPU, the SRAM arbiter and the ROM loader. Used by the top level and directly by `sim/tb/tb_ks3_system.vhd` |
| `rtl/ks3_sram.vhd` | Byte access to the 4 MB SRAM for three users (ROM loader, helper, floppy controller): reads in 2 clocks, writes in 3 |
| `rtl/ks3_helper.vhd` | Helper CPU (a T80) that runs `TIKIHELP.BIN` from the SRAM: SD card over SPI, disk images into the SRAM, dirty bitmap of the blocks the Tiki writes. I/O ports listed in the file and in the plan (milestone 7) |
| `rtl/ks3_membrane.vhd` | Scans the Next keyboard membrane (8 × 7, debounced) |
| `rtl/ks3_tiki_keymap.vhd` | Next keys → Tiki key matrix, see [Keyboard](#keyboard) |
| `constraints/tiki100_top_ks3.xdc` | Extra constraints for the Tiki top: SRAM, reset button, keyboard column, PS/2 and SD card pins, and the PLL and MMCM clocks declared unrelated |
| `rtl/ks3_hello_top.vhd` | "Hello world" test picture on VGA and HDMI, see below |
| `constraints/tiki100_ks3.xdc` | Only the ports our top levels use, lines copied unchanged from the reference, plus the bitstream settings (SPI x4, 40 MHz config rate). Unused pins float (`UNUSEDPIN PULLNONE`). The clock is constrained to the real 20 ns |
| `vivado/build.tcl` | Synthesis, place, route, timing check (fails on negative slack) and `core3.bit`. Shortens the first `.bit` header field afterwards, see below |
| `vivado/build.ps1` | Finds Vivado (`$env:VIVADO`, PATH, or `C:\AMDDesignTools\*`) and runs `build.tcl`. `-Generic "NAME=value"` makes a test build in `build/<top>_test` that is not copied to the SD card folder (e.g. `KEYTEST=1`: every Next key types its own position) |

## Building

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top ks3_hello_top
```

Takes approx. 2 minutes. Output in `platform/zxnext_ks3/vivado/build/ks3_hello_top/`: `core3.bit`, `build.log`, `timing_summary.rpt`, `utilization.rpt`, `drc.rpt`.

Tested with Vivado 2026.1 and the free Basic Tier licence.

**`.bit` header fix (Vivado 2026.1):** Vivado 2026.1 adds `;SW_CRC=…;SW_HDR_SHA256=…` (about 100 bytes) to the first header field of the `.bit` file. The first test on a real Next (5 December 2026) failed with exactly that file: flashing gave no error, starting the core made the screen blink and returned to the cores menu, and the slot still read as not flashed. Apart from that header field, our file was identical in layout to the working C64 and QL `core3.bit` files (built with Vivado 2023.2): same configuration commands, same data length. `build.tcl` therefore cuts the field back to `<design>;UserID=…;Version=…`, which makes the file the same size as the C64 core's. The configuration data is not touched. **Confirmed on 5 December 2026:** with the shortened header the same design flashes and starts on the Next.

## `tiki100_top_ks3`: the Tiki-100

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top tiki100_top_ks3
```

- **Clocks:** a PLL makes 20 MHz for the Tiki core (dot clock, the Z80 at 4 MHz through a clock enable), exactly as in the boot simulation. An MMCM (VCO 1081.25 MHz) makes 54.0625 MHz for 1440 × 576 (0.12 % above the standard 54 MHz, within what HDMI allows), the same delayed approx. 3 ns for the VGA colour pins, and 270.3125 MHz for the HDMI serializers. The two groups are declared unrelated in `tiki100_top_ks3.xdc`.
- **ROM from the SD card:** `core.cfg` has `resource=TIKI203W.ROM,0`, so the firmware loads the ROM into SRAM page 0 (byte address 0). While the Tiki is held in reset, a loader reads the 8 KB from SRAM (one byte per 200 ns, low/high byte from address bit 0) into the core's ROM, then releases reset. The ROM is never part of the bitstream. Copy your own `roms/tikirom-2.03w.u10` to the SD folder as `TIKI203W.ROM` (an 8.3 name like the other cores use). Copies in `sdcard/` are ignored by git.
- **Video:** `tiki_video_hd` (from `rtl/tiki/`) draws the picture from graphics RAM at 1440 × 576, 50 Hz (CEA-861 mode 29, negative sync), the same on VGA and HDMI. The Tiki picture is 1024 × 512 in the middle, with 208 black pixels on each side and 32 black lines above and below.
- **Reset button:** restarts the Tiki. The ROM stays loaded.
- **Keyboard:** the Next keyboard and a PS/2 keyboard, both at once; see [Keyboard](#keyboard) and [PS/2 keyboard](#ps2-keyboard) below.
- **Sound:** the Tiki's AY-3-8912 (mono), through a digital low-pass (two one-pole stages at 1 MHz, -3 dB at about 13 kHz, -31 dB at 125 kHz) and a one-bit delta-sigma DAC (`rtl/common/sigma_delta_dac.vhd`) on the 20 MHz clock, in return-to-zero cells of 4 clocks (5 MHz, 3/4 of full level), to both channels of the audio jack and to the internal speaker.
- **Jack audio fixes (9 December 2026):** loud AY music (the drum voice of "The Hollow") sounded distorted on the jack but fine over HDMI. Two causes: (1) the plain delta-sigma bit stream toggles most at mid-scale, and every edge on the pin adds a small error (rise and fall differ), so the error followed the signal: distortion. Halving the level and centring it made it worse, which pointed there. Return-to-zero cells make the number of edges proportional to the signal (checked in a GHDL test), so the error is only a gain change. (2) The AY's fastest noise has most of its energy far above hearing; unfiltered, it went straight into the TV's line input. HDMI never carries it. Both fixed; **on the board clearly better, a little distortion is left compared with HDMI (10 December 2026)**, probably the Next's analogue stage or the TV input. The mix is still the MiSTer core's scaling, AY x 4 + 512.
- **HDMI audio** (7 December 2026): the same sound goes to HDMI as 48 kHz stereo (the same on both channels).
  - The output is now HDMI instead of plain DVI: CEA mode 29 (1440 × 576 at 50 Hz, 4:3), full-range RGB.
  - A monitor that keeps a scaling setting per mode may need it set again for the new mode.
  - Built 7 December 2026: timing met (WNS +7.2 ns), 6,091 LUTs (29 %). Works on the board (8 December 2026).
- **Floppy drive sounds** (7 December 2026; hardware version 3, firmware version 8; work on the board, 8 December 2026):
  - MAME's 5.25" drive samples: the motor starting, running and stopping, head steps and seeks. They are mixed into the jack, the speaker and HDMI.
  - The sound file `DRIVESND.BIN` (78 KB, made by `tools/mkdrivesnd.py`) is loaded by the Next firmware into SRAM at 010000 (`resource=DRIVESND.BIN,4` in `core.cfg`). The player reads it through the SRAM arbiter's port 0, which the ROM loader uses only at start-up.
  - Without the file the core is simply silent there.
  - On or off in the menu: **Settings → Floppy drive sounds**, saved as `SND=1` / `SND=0` in `TIKI100.CFG`. Default on.
  - The samples are CC0 1.0 (MAME `samples/README.md`), so `DRIVESND.BIN` is part of this repository.
- **Wait states** (7 December 2026): the core now has the real machine's wait states, one per instruction fetch and 2–5 per graphics RAM access, so it runs at the real speed instead of a little too fast.
- **PIO and printer port sync** (8 December 2026; hardware version 4, firmware version 9):
  - The Z80 PIO at I/O 08–0B with its interrupts, after the CTC in the daisy chain.
  - **Settings → Printer port sync** (default on, saved as `SYNC=1` / `SYNC=0`): VSYNC and HSYNC on PIO port A bits 0 and 1, as the cable the Darklite demos ("Tiki Tiki Ta", "The Hollow") need on a real Tiki. The demos take a PIO interrupt on every line and change the palette.
  - The HDMI/VGA picture now uses each Tiki line's own palette, mode and scroll (line registers in `tiki_video`), so such raster bars land on the right lines.
  - **Locked video (8 December 2026):** on the board a demo showed a black band moving slowly across its spinning cube, which the real machine does not show. The HDMI/VGA picture was drawn from a copy of graphics RAM on a timing that drifted against the Tiki's beam, and the demo clears and redraws right behind the beam. Now the output doubles the Tiki's own lines from a line buffer, with 1730 pixels per line and 624 lines so its frame lasts exactly one Tiki frame and stays locked to it (see `rtl/tiki/README.md`). Built: timing met (WNS +6.9 ns), 6,509 LUTs, 28.5 of 50 block RAMs (9.5 fewer). Works on the board (9 December 2026).
  - **CTC at 4 MHz (8 December 2026):** the band on the cube and the hang halfway through "The Hollow" came from the CTC running at 2 MHz (as in MAME). The demo counts lines with CTC channel 3 at prescaler 256, which is exactly one 64 µs line only at 4 MHz. The CTC now runs on the 4 MHz CPU clock, as in the handbook and the MiSTer core. **Fixed on the board: the demo runs through (8 December 2026).**
  - **Left-edge lines in "The Hollow" (8 December 2026):** short lines flashed at the left edge, following the animation. A simulation trace of the demo (`TRACE_VID_MS`) showed its mode register writes landing 107–127 dots into the next line: its PIO interrupt is set for HSYNC low, and the core gave the PIO HSYNC active high (as the MiSTer core does), so the interrupt came at the end of HSYNC instead of the start. The video expansion port has /HSYNC (active low), so port A bit 1 is now /HSYNC: the interrupt comes 96 dots earlier. **On the board the lines were gone, but parts of the demo flashed the whole screen in wrong colours (9 December 2026).** Two simulations of the demo side by side (HSYNC active low and high, 85 s each) showed why: the demo's palette upload now wrote the entry number at dots 1267–1277 and the colour after the line end, and the palette write at dot 1280 fell between them. The board writes the palette at the end of HBLANK, 14 words after the start of HSYNC, one word earlier than the model did; moved there (dot 1264). Replaying the trace: no split pairs left beyond those the earlier (flash-free) build also had. **On the board most flashing was gone, but the tunnel part flashed its bands above and below constantly (9 December 2026)**: there the demo switches to "hold" mode right at the line start, and the write now fell sometimes in the blanking, sometimes in the picture. Together with the cube part this puts the real machine's write 20–75 dots later than the model's, so the printer-port HSYNC is now delayed 48 dots (`PR_HSYNC_DELAY`). Built: timing met (WNS +7.3 ns). **On the board "The Hollow" now looks like the original: no lines at the left edge, no colour flashes, and the tunnel bands flash only when the demo means them to (9 December 2026).**
  - `software/raster/build/raster.dsk` has a test program, `RASTER.COM`.
  - Built 8 December 2026: timing met (WNS +7.3 ns), 6,525 LUTs (31 %), 38 of 50 block RAMs (2 more for the line registers). **The printer port sync works on the board (8 December 2026).**
- **Serial port A → ESP Wi-Fi module (10 December 2026):** the DART's channel A is joined to the Next's ESP module (pins V12 TX, V14 RX, T11 CTS). The Tiki software sets its own baud rate as usual; the DART keeps that timing on the Tiki side, while the ESP line always runs at 115200 8N1 (the rate the ESP's AT firmware normally uses on the Next; the Tiki's CTC clocks cannot make 115200 themselves). CTS and DCD read as active, so programs see a modem connected. Characters from the ESP wait in a 2 KB buffer and reach the Tiki at most one per character time at its rate, and only while the DART's own three-character FIFO has room, so a slow program loses nothing until the buffer is full (more than 2 KB arriving faster than the Tiki reads it). The monitor sets port A to 9600 baud (CTC channel 0 time constant 13 on its 2 MHz input, DART at x16), about 1 KB per second. Test program: `software/serterm` (SERTERM.COM). To check the module itself first: in NextZXOS, a UART terminal (for example `.uart` or the ESP tools on the Next's SD card) should answer `AT` with `OK` at 115200. Channel B is not connected. Built: timing met (WNS +7.2 ns, WHS +0.06 ns), 7,592 LUTs (37 %), 28.5 of 50 block RAMs. **Works on the board (10 December 2026):** SERTERM sends `AT` and the ESP answers `OK`; BRYT (Esc) leaves the program.
- **Modem emulation (10 December 2026):** serial port A is now a Hayes modem (`ks3_modem`, firmware in `firmware/modem`) instead of the ESP directly: `AT` commands are answered by the modem, `ATDT host:port` dials a telnet BBS through the ESP, `+++` / `ATH` / `ATO` as on a real modem, and `AT+...` commands are passed on to the ESP (so `AT+CWJAP`, `AT+GMR` and so on still work). DCD follows the connection, and dropping DTR hangs up. `build.ps1` builds the modem firmware (needs SDCC) before a Tiki core build. Checked in simulation (`sim/run_tb_modem.ps1`). Built: timing met (WNS +6.0 ns, WHS +0.06 ns), 9,260 LUTs (45 %), 32.5 of 50 block RAMs (4 for the modem CPU).
  - **On the board (10–11 December 2026):** `AT`, `ATI`, `AT+CIFSR`, `AT+CWJAP?` worked; every `ATDT` first gave `NO CARRIER` (SERTERM's LF after the CR aborted the dial, fixed in the firmware and SERTERM); then telehack.com connected and worked. The Next's ESP has AT firmware 1.2.0.0 (2016), which has no passive receive mode, so telehack's continuous `starwars` overflowed the 2 KB buffer from the ESP. That buffer is now 32 KB of block RAM (built 11 December 2026: timing met, WNS +7.2 ns, WHS +0.04 ns, 8,758 LUTs (42 %), 40.5 of 50 block RAMs), which absorbs bursts of that size; a stream faster than the Tiki shows it for longer still overflows. A newer ESP firmware with `AT+CIPRECVMODE` would let the modem hold data back at the ESP; how to update it: [Better BBS support](../../firmware/modem/README.md#better-bbs-support-updating-the-esps-firmware).
- **Not yet connected:** the printer, a way back to the Next menu (switch off and on).
- **Build (5 December 2026):** timing met (WNS +3.8 ns, WHS +0.09 ns), 1,856 LUTs, 1,163 flip-flops, 34 of 50 block RAMs (64 KB main RAM, 2 × 32 KB graphics RAM, 8 KB ROM). **Runs on a real KS3 (5 December 2026):** the ROM loads from the SD card, the banner appears, and after a while the monitor asks for a floppy. The picture was clean and readable on HDMI, but filled only about half the screen (1024 × 512 inside 1280 × 720). The next build stretches it to the full height (1024 × 720, `PIC_LINES = 720`); on the board it looked good and stayed readable. The build after that drew a white 1-pixel outline round the picture area (`VIDEO_FRAME = true`). All four edges showed, and the outline made the real problem clear: the monitor (a Philips 1920 × 1080) showed 720p pixel for pixel in the middle of the panel, not scaled up, so 1024 × 720 covered only about half of it. The QL core on the same monitor fills the screen. So the output was changed to 1440 × 576, the Next's own 576-line timing with twice the pixels per line, which monitors scale to the whole screen. On the board (5 December 2026) the monitor showed 1440 × 576 pixel for pixel too (a box about 1024 × 512 of its 1920 × 1080 pixels, wider but even smaller). The `ks3_hello_top` test picture (720 × 576, also plain DVI) and the QL core did fill the screen. **Solved the same day:** the monitor keeps a scaling setting per detected mode. It reported the Tiki core as "SD576" with that mode set to *unscaled*; switching it to 16:9 or *Auto fill* made the picture fill the screen correctly. The QL core outputs 1024 × 768, which the monitor had on *Auto fill* (set to unscaled, it became small in the same way). So 1440 × 576 stays: with scaling on, it gives the full height with a little room above and below and borders on the sides. The outline is off again (`VIDEO_FRAME = false`).
- **Keyboard build (5 December 2026):** the Next keyboard mapped to the Tiki matrix. On the board no key had any effect, not even B at the floppy prompt. Cause: no CTC, so no interrupts, and the monitor reads the keyboard only in its 62.5 Hz CTC interrupt.
- **CTC build (6 December 2026):** the Z80 CTC and mode 2 interrupts added. Timing met (WNS +6.4 ns, WHS +0.11 ns). **The keys work on the board (6 December 2026).**
- **PS/2 build (6 December 2026):** a PS/2 keyboard as well, on both PS/2 pin pairs. Timing met (WNS +6.6 ns, WHS +0.06 ns), 2,795 LUTs, 1,838 flip-flops. **Works on the board (10 December 2026):** the Norwegian keys and F11 / F12 (key help, disk menu) included.
- **Floppy from the SD card (6 December 2026):** the helper CPU build. **Works on the board:** TIKO loads from `TIKI100/A.DSK` and runs; the user played a game. On the Next keyboard Z and '.' did nothing and SYMBOL SHIFT + Z gave 'z'. A key-test build (`build.ps1 -Generic "KEYTEST=1"`, every key position types its own character) showed that the scan sees every key in the right place. Simulating Vivado's own netlist of `ks3_tiki_keymap` (`sim/run_netlist.ps1`) then showed the cause: Vivado 2026.1 had built the keymap with Tiki Z and '.' stuck pressed, although the VHDL source passed the same test. Rewritten in a plainer style (no procedure or record variable inside the process); the netlist passes, and the PS/2 keymap's netlist passes too. **On the board (6 December 2026) all keys the user tried work, Z and '.' included.** The Tiki-only keys (F-keys, HJELP, UTVID, BRYT, CTRL, ANGRE, the cursor block) are still to be tried.
- **VGA (6 December 2026):** the Tiki core works on an LCD VGA monitor (one used with a 486 PC): it accepts 1440 × 576 at 50 Hz and shows the picture correctly.

Expected on the screen: black for approx. 2 seconds (RAM test, ROM checksum and the GRAFIKK lamp blinks, which the Next has no lamp for), then "=== TIKI 100 ===" and "Monitor - ver 2.03 W" at the top left of the picture, as in the boot simulation. With no floppy controller yet, nothing more happens.

### Keyboard

`ks3_membrane.vhd` scans the Next keyboard (8 rows × 7 columns, layout taken from the Next's own `membrane.vhd`): one row is pulled low for 18 µs at a time, then the columns are read. A key change only counts when two samples about 4.6 ms apart agree (debounce). `ks3_tiki_keymap.vhd` turns the result into the Tiki's 12 × 8 key matrix. The rule is that what is printed on the Next key is what the Tiki gets:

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

Not mapped: the numeric keypad, and Spectrum symbols the Tiki keyboard does not have (its Norwegian layout has æ ø å instead of `[ \ ] { | }`). The table is a constant in `ks3_tiki_keymap.vhd` and easy to change. Simulated with `sim/run_tb_keyboard.ps1`; works on the board (6 December 2026).

### Floppy disks and the disk menu

The helper CPU (`rtl/ks3_helper.vhd`, program `TIKIHELP.BIN` from `firmware/`) reads disk images from the SD card when the core starts:

1. Copy `core3.bit`, `core.cfg` (with `resource=TIKIHELP.BIN,1` and `resource=DRIVESND.BIN,4`), `TIKIHELP.BIN`, `DRIVESND.BIN` and your `TIKI203W.ROM` to `c:/machines/tiki100/`.
2. Put your `.dsk` images anywhere on either SD card (sizes 90K, 200K, 360K, 400K or 800K).
3. Start the core. The first time, with no settings file yet, it looks for `TIKI100/A.DSK` and `TIKI100/B.DSK`. While it copies the images (about 1 s per 400K) the Tiki is held in reset; then it boots from drive A.
4. **Disk menu:** press the DRIVE side button of the Next (or F12 on a PS/2 keyboard). The Tiki pauses and a window shows drives A and B. Cursor up/down to move, RETUR to choose, BRYT (BREAK, or Esc on PS/2) to go back or close. "Choose an image" opens a file browser over both cards (`0:` and `1:`), with folders and the `.dsk` files of the five sizes; `..` goes up. There are also eject, write protect on/off and reset the Tiki. The same entries exist for hard disks 0 and 1 (from firmware version 6). The images chosen are saved in `machines/tiki100/TIKI100.CFG` and inserted again at the next start.
5. **Key help:** press the NMI side button (or F11 on a PS/2 keyboard), also from inside the menu. A page lists where the Tiki's own keys are on the Next keyboard and on a PS/2 keyboard (the table in [The Tiki's special keys](#the-tikis-special-keys)). Any key or button goes back. **Tried on the board (6 December 2026):** the menu opened with the side button; images were chosen for both drives, ejected, the menu closed and the Tiki was reset from it.

**Writing back (firmware version 2):** what the Tiki writes to a disk is written into the `.dsk` file on the card 1 second after its last disk write. Wait a couple of seconds after the Tiki has finished writing before switching off, as with a real disk. Make the image file read-only (on the PC) to mount it write-protected. Keep copies of images you care about. **Tried on the board (6 December 2026):** files created, renamed and deleted in TIKO were still there after switching off and on.

**Hard disks (firmware version 6, hardware version 2):** the core has the Tiki's hard disk card (a WD1010 controller), with two drives of 8 MB each. Images are raw 8 MB files (`.dsk` or `.hdd`), such as `HD0.dsk` and `HD1.dsk` from TIKIEMUL. 8 MB is the most TIKO (CP/M 2.2) can use per drive and what the ROM's driver expects; see [Why 8 MB per drive](../../docs/research/hard-disk.md#why-8-mb-per-drive).

- Choose them in the disk menu under "Hard disk 0" and "Hard disk 1". They are saved in `TIKI100.CFG` as `HD0=` and `HD1=`.
- The image stays on the SD card. Every sector the Tiki reads or writes goes straight to the file, so there is no write-back delay.
- The file must be in 15 pieces or fewer; a file copied to a card in one go is normally in one piece. A more fragmented file is refused.
- **Booting:** with no floppy in drive A, the monitor tries drive A for about a second and then boots from hard disk 0.
- **Status:** TIKO 4.01 booted from `HD0.dsk` in simulation, and the hard disks work on the board (7 December 2026).
- **Build (7 December 2026):** timing met (WNS +6.7 ns, WHS +0.07 ns), 5,652 LUTs (27 %), 36 of 50 block RAMs.

`core3.bit` and `TIKIHELP.BIN` must be updated together: firmware version 6 checks for hardware version 2 and stops if it does not match.

Without `TIKIHELP.BIN` the Tiki still starts, with no disks.

### PS/2 keyboard

A PS/2 keyboard can be used together with the Next keyboard; the two key matrices are ORed. The Next can swap the keyboard and mouse between its two PS/2 pin pairs (`ps2_clk_io`/`ps2_data_io` and `ps2_pin6_io`/`ps2_pin2_io`), so each pair has its own receiver (`rtl/common/ps2_rx.vhd`) and keymap (`rtl/tiki/tiki_ps2_keymap.vhd`). The lines are only read: the core sends nothing to the keyboard, so its LEDs do not follow LOCK. A mouse on the other pair is harmless.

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
| Numeric keypad 0–9 . + - * / Enter | The Tiki's numeric keypad |

Not mapped: End, F11, F12, Num Lock, Print Screen, Scroll Lock, Pause, the Windows keys, and the key left of 1. Simulated with `sim/run_tb_ps2.ps1` (every key in the table).

### The Tiki's special keys

Where to find each Tiki key that is not a plain letter or digit, on the Next keyboard and on a PS/2 keyboard (positions on the Tiki keyboard as on the Tiki-100's own key caps):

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

**Tested on the board (6 December 2026):** letters, digits, punctuation and SYMBOL SHIFT symbols on the Next keyboard. Not yet: the special keys in this table. The PS/2 keyboard works on the board (10 December 2026).

## `ks3_hello_top`: test picture

Proves the clock, MMCM, DDR VGA output, HDMI output, pins and build flow before the Tiki-100 core goes on the board.

- 50 MHz → MMCM (VCO 675 MHz) → 27.000 MHz pixel clock, the same clock delayed 28.8° (approx. 3 ns) for the VGA colour pins, and 135 MHz (5 ×) for the HDMI serializer.
- 720 × 576 at 50 Hz (CEA-861 mode 17, 31.25 kHz, negative sync), the same signal on VGA and HDMI. This is the mode the Next uses on HDMI at 50 Hz, so TVs that work with the Next accept it. The Tiki-100 is a 50 Hz machine, and its 256 lines doubled (512) fit in 576 with a border.
- Picture, top to bottom:
  - 8 colour bars: white, yellow, cyan, green, magenta, red, blue, black
  - ramps of every red (8), green (8) and blue (4) level the Tiki palette (RRRGGGBB) can make
  - left: a 1-pixel checkerboard, which shows the output timing (it should look like an even grey, without coloured fringes or noise)
  - right: a yellow box moving across a blue field, one pixel per frame
  - a 1-pixel white frame around the whole visible area (all four edges should be visible)
- SRAM, flash and SD chip selects are held inactive. Audio is silent.

Build result (5 December 2026, with HDMI): timing met (WNS +3.6 ns, WHS +0.15 ns), 250 LUTs, 131 flip-flops. **Runs on a real KS3** (5 December 2026), started from slot 10. On HDMI (Philips monitor) all bars, ramps, the even grey checkerboard and the moving box are correct. The white 1-pixel frame was not visible: the monitor crops the edges of 576p (overscan). VGA not checked yet.

## Trying it on the Next

1. Build. For `tiki100_top_ks3`, `build.ps1` also copies `core3.bit` into `sdcard/machines/tiki100/` (test designs such as `ks3_hello_top` stay in `vivado/build/`).
2. Copy the folder `sdcard/machines/tiki100/` (`core3.bit`, `core.cfg`, `core.nxi` and your `TIKI203W.ROM`) to `c:/machines/tiki100/` on the SD card. The KS3 (Issue 5) looks for `core3.bit`. `core.bit` is the name used by the original Issue 2 board.
3. Hold **C** during a hard reset (or power-on) to open the cores menu.
4. Select a free slot (8–31) and flash the core, then start it. When updating, pick the same slot and choose update (the Next runs the copy in flash, not the file).
5. A VGA monitor or an HDMI TV/monitor should show the picture (both outputs are active at the same time). The Tiki core sends 1440 × 576 at 50 Hz, which monitors report as a 576-line ("SD576") mode. If the picture is small in the middle of the screen, the monitor shows that mode unscaled: set its picture format / aspect for this input to 16:9, *Fill* or *Auto fill*. Many monitors remember the setting per mode. The core has no way back to the Next yet: switch the Next off and on to return.

## Menu picture and description

The "Select Core" screen (firmware 26.11 and later) shows `core.nxi` and the fields from `core.cfg`:

```
name=Tiki-100
maker=Tiki Data
year=1984
licence=GPL v3
author=Tiki-100 FPGA core
```

`core.nxi` is 28,376 bytes: a 512-byte palette (256 entries of 2 bytes in nextreg 0x44 format: `RRRGGGBB`, then the lowest blue bit), then 258 × 108 pixels at 8 bits, **column by column**, each column from the top. Entries 0–15 are the menu's own colours and entry 227 is transparent, so pictures use only the other 239 entries. ⚠ The file must still **contain** those entries with the standard values (as in every official `core.nxi`: entries 0–15 = `0000 0100 2a01 ff01 9201 2501 7b01 e401 5900 0301 fd00 f000 fc01 b700 5500 1700`, entry 227 = `e301`). Our first picture had zeros there and did not show in the menu (only the blue background). `mknxi.py` now writes them, and with that the picture shows (confirmed on the KS3, 5 December 2026). Format from the AmigaNext project (GPL v3), confirmed by decoding its `core.nxi` with our own tool.

The picture follows the style of the official QL and Next pictures on the KS3 SD card: the machine on the menu's own backdrop (fixed entry 5 above row 81, entry 1 "table" below), standing slightly into the table, with a soft shadow. `mknxi.py` keeps those two backdrop colours on the fixed entries and dithers the rest (Floyd-Steinberg) onto at most 239 RGB333 colours. `make_core_picture.py` draws at 4× and box-filters down, so the edges of the machine blend into the backdrop without jaggies.

![Menu picture](assets/core_picture.png)

The source is the project author's own photo of a Tiki-100 (`img/tiki100.png`), with the background removed (`img/tiki100_cutout.png`, PNG with transparency). The photos are part of the project and share its licence. A photo on a plain blue background also works, but parts of the case that reflect the blue may be lost.

```powershell
python tools/make_core_picture.py img/tiki100_cutout.png platform/zxnext_ks3/assets/core_picture.png
```

```powershell
python tools/mknxi.py platform/zxnext_ks3/assets/core_picture.png platform/zxnext_ks3/sdcard/machines/tiki100/core.nxi
```

`python tools/mknxi.py -d core.nxi preview.png` shows any `.nxi` file as a PNG.
