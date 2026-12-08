# The Tiki-100 core

Platform-independent VHDL (VHDL-2008, no vendor primitives). Anything Next- or MiSTer-specific lives in `platform/`.

Conventions:
- Every file starts with `-- SPDX-License-Identifier: GPL-3.0-or-later` and a copyright line.
- Everything (comments, identifiers, report messages) is in English.
- One system clock `clk` with clock enables (`ce_*`) instead of separate clock domains.
- Registers and behaviour follow the real machine. Optional adaptations (colour filters, scanlines, turbo) live in separate modules after the core.
- Sources for behaviour: schematics 29095-1…6, "Teknisk beskrivelse rev. C" and MAME `tiki100.cpp`. See [docs/research/](../../docs/research/).

## Modules

| File | Status | Description |
|---|---|---|
| `tiki100_core.vhd` | Boots the v2.03 W monitor in simulation and shows the banner | The machine: T80, 64K RAM, 8K ROM, memory decoder, system register, I/O decoding, keyboard columns, AY register file (scroll only), video |
| `tiki_memdec.vhd` | Table generated from the PROM dump | Memory decoder: bit-exact copy of PROM U4 as a 64 × 4 table |
| `tiki_video.vhd` | Simulated, self-checking testbench | Graphics RAM, mode and colour registers, palette, pixel shifter and timing. Optional external read port for `tiki_video_hd` |
| `tiki_fdc.vhd` | Self-checking testbench passes (`sim/run_tb_fdc.ps1`) | FD1767 floppy controller and two drives at sector level: all commands, data from disk images (plain sector dumps, 90K–800K) in an external memory through a byte port. See the plan, milestone 7 |
| `tiki_ps2_keymap.vhd` | Self-checking testbench passes (`sim/run_tb_ps2.ps1`) | PS/2 scan codes (set 2, with `E0`/`F0`) → the Tiki key matrix, positional as in MAME; F7–F10 give HJELP, VTAB, keypad % and = |
| `tiki_hdc.vhd` | Self-checking testbench passes (`sim/run_tb_hdc.ps1`) | Hard disk card: WD1010 task file and a 512-byte sector buffer at I/O 20–27, two 8 MB drives. A host (the helper CPU on the Next) moves each sector between the buffer and the image file while the controller is busy. See [docs/research/hard-disk.md](../../docs/research/hard-disk.md) |
| `tiki_video_hd.vhd` | Simulated, self-checking testbench (`sim/run_tb_video_hd.ps1`) | The Tiki picture for HDMI/VGA (1440 × 576 or 1280 × 720, 50 Hz), drawn straight from graphics RAM |

### `tiki100_core`

- **Clocks:** one system clock `clk` with two enables: `ce_pix` (20 MHz dot clock) and `ce_cpu` (4 MHz). The testbench uses a 20 MHz `clk` with `ce_pix` = 1 and `ce_cpu` every 5th clock.
- **CPU:** T80se (from `rtl/third_party/t80/`), Z80 mode. No interrupts yet (`INT_n` = 1).
- **ROM loading:** the 8 KB monitor ROM is written through `rom_wr`/`rom_addr`/`rom_data` while reset is held. On the Next this will come from SRAM (`resource=` in `core.cfg`). The ROM is never part of the bitstream.
- **Memory:** `tiki_memdec` selects ROM0 (U10), ROM1 (empty socket U9, reads FF), graphics RAM or main RAM from VIRE, ROME and A15–A13. Read data follows the address only, so it is valid whenever the T80 samples it. Writes are level-sensitive while `WR_n` is low.
- **I/O decoding:** the main board's devices are at 00–1F: A7–A5 must be 0, A4–A2 pick the device and A1–A0 the register, as in MAME (which switches on the whole low byte). 20–FF belong to the expansion bus; the hard disk card is at 20–27. (Until 7 December 2026 only A4–A2 were decoded, so 20–3F were copies of 00–1F. The monitor's one `OUT (7F),20h` at reset then reached the system register; it only sets the GRAFIKK lamp bit, and the monitor writes port 1C right after.)
- **Keyboard:** `keys(col*8 + row)` = 1 when pressed, columns 0–11 = Y1–Y12 in MAME. Reading port 00–03 returns the current column (active low) and steps the 4-bit column counter. Writing resets it.
- **External video (`EXT_VIDEO = true`):** passes the external graphics read port and the line registers (palette, mode register and scroll for each of the 256 lines) out for `tiki_video_hd`.
- **CTC and interrupts:** `rtl/common/z80_ctc.vhd` at I/O 18–1B, clocked at 2 MHz (every other CPU clock), wired as in MAME: TRG0/TRG1 = 2 MHz, TRG2 = ZC/TO0, TRG3 = ZC/TO2. Its INT goes to the T80, which runs in IM 2; during the acknowledge cycle (M1 + IORQ) the CTC's vector is on the bus. The monitor sets channel 3 to a 62.5 Hz timer interrupt and **reads the keyboard in that interrupt routine**, so without the CTC no key is ever seen. The PIO comes after it in the daisy chain (`ieo` → `iei`); the DART, which sits between them on the real board, is still missing.
- **Floppy:** `tiki_fdc` at I/O 10–13, drive select / density / motor from the system register. The core's `fd_*` ports carry the image sizes and start addresses and the byte port to the image memory; `fd_size* = 0` means no disk.
- **Sound:** `ay8912` at I/O 16 (address) and 17 (data), clocked at 2 MHz as in MAME (8 MHz / 4); port A (register 14) is the vertical scroll. The core's `audio` output is the sum of the three channels (0–765). The monitor sets register 7 to FF (all sound off, port A output) and the scroll to 0 at start-up.
- **Hard disk:** `tiki_hdc` at I/O 20–27. The core's `hd_*` ports say which drives have an image and carry the sector requests and the buffer port to the host.
- **Wait states** (7 December 2026), modelled gate by gate from schematic sheets 1 and 4:
  - U39 gives every M1 cycle one wait state.
  - U127 holds VIWT on a graphics RAM access until the CPU's turn in SWCLK's 800 ns period has passed: 2–5 wait states.
  - SWCLK is bit 3 of `tiki_video`'s dot counter.
  - The T80 checks WAIT_n at the clock enable that ends T2, but a real Z80 samples WAIT half a clock earlier, at the falling edge. So the core samples the WAIT level two system clocks after `ce_cpu` and passes that on.
  - The `waits` port (default 1) turns them off.
  - `sim/run_tb_core.ps1 -Generics '-gTRACE_WAITS=true'` counts wait states per machine cycle.
- **PIO** (8 December 2026): `rtl/common/z80_pio.vhd` at I/O 08–0B (A0 = port B, A1 = control), after the CTC in the interrupt daisy chain. During an interrupt acknowledge the CTC answers if it has a request (its INT low), else the PIO; `cpu_di` takes the vector of the one that answered. On the board port A is the printer port's data lines and port B the printer status and cassette lines (MAME: PB0 strobe, PB4 ACK, PB5 BUSY, PB6 no paper, PB7 tape in). Nothing is connected to them in the core: unconnected lines read 1.
- **Printer port sync** (`pr_sync = '1'`): the cable the Darklite demos need (on the real machine from the video expansion port to the printer port): VSYNC on port A bit 0 and HSYNC on bit 1, both active high, taken from `tiki_video`'s sync outputs. The demos set port A to bit mode and take a PIO interrupt on every line to change the palette. Without it port A reads FF. Same as the MiSTer core's "Printer port sync" option (github.com/knutel/Tiki100_MiSTer).
- **Not implemented yet:** DART.

### `tiki_video`

- **Graphics RAM:** 32 KB as two 16K × 8 block RAMs (low/high byte). Port A is the CPU (read/write, with scroll added to the line address), port B is video.
- **CPU port:** `cpu_addr(14:0)`, `cpu_din`, `cpu_we` (one clock pulse) and `cpu_dout` (one clock delay). Decoding (VIRE, ROME, MREQ) is done outside the module.
- **I/O:** `io_addr(4:0)`, `io_din`, `io_wr`.
  - 0C–0F: mode register (bit 7 write palette, bits 5–4 mode, bits 3–0 palette entry)
  - 14–15: colour register (RRRGGGBB, stored inverted)
- **Scroll:** separate input `scroll(7:0)`, from port A of the AY-3-8912.
- **Pixel shifter:** 16-bit word, byte A0=0 on the left, shifted out LSB first one dot per dot clock. The TEST bit (bit 1 of the word number) is shifted in at bit 15.
- **Hold register:** U106 latches the 4 lowest bits of the shift register as the palette address:
  - mode 01 (2 colours): every dot
  - mode 10 (4 colours): every 2nd dot
  - mode 11 (16 colours): every 4th dot
  - mode 00: never, the previous colour is held
- **Palette:** 16 × 8 bit. Written at the end of every line while bit 7 of the mode register is 1.
- **Outputs:** `rgb` (RRRGGGBB), `de`, `hsync_n`, `vsync_n` with native timing. That is a 20 MHz dot clock (`ce_pix`), 1280 × 312 in total and 1024 × 256 visible, i.e. 15.625 kHz / 50 Hz.
- **Generics:** `H_SYNC_START`, `H_SYNC_LEN`, `V_TOTAL`, `V_SYNC_START`, `V_SYNC_LEN`. The sync placement is still an assumption.

### `tiki_video_hd`

The Tiki-100's own video is 15.6 kHz with 1024 dots per line, which HDMI screens do not accept. Instead of converting that signal, this module draws the picture again from graphics RAM at a standard timing. Graphics RAM is the frame buffer.

- **Output (timing generics `H_*`, `V_*`, `X0`):**
  - Default, used on the KS3 since 5 December 2026: 1440 × 576 at 50 Hz (CEA-861 mode 29, 54 MHz). This is the 576-line timing the Next and its other cores use on HDMI, with twice the pixels per line. The Tiki picture is 1024 × 512 (every line exactly twice), centred: X0 = 208 (208 black pixels left and right), Y0 = 32 (32 black lines above and below). `hsync`/`vsync` are '1' during sync; this mode wants negative sync, so the top level inverts them.
  - 1280 × 720 at 50 Hz (CEA-861 mode 19, 74.25 MHz, positive sync), X0 = 128. Tried first on the Next: the user's Philips monitor showed 720p pixel for pixel in the middle of its 1920 × 1080 panel instead of scaling it, so the picture filled only about half the screen (the white outline made this clear). Monitors scale 576-line modes to the full screen, as with the Next's own modes and the QL core.
- **Vertical scaling (generic `PIC_LINES`):** Tiki line = floor((y − Y0) × 256 / `PIC_LINES`), kept as a counter with a remainder, so any number of lines works with no drift. 512 (default) = every line twice. 720 fills a 720p frame with 2 or 3 lines per Tiki line.
- **Outline (generic `FRAME`, default off):** a white 1-pixel line over the outermost pixels of the picture area, to check its size and position on a real monitor. `tiki100_top_ks3` turns it on for now (`VIDEO_FRAME = true`). A monitor that overscans cuts the outline off at the edges it crops.
- **Same dots as `tiki_video`:** the same shift register, TEST bit, hold register rates and palette lookup. The testbench compares every pixel of whole output frames with the MAME-based reference model in all modes, with scroll, and checks the border.
- **Inputs:** the external read port of `tiki_video` (`EXT_PORT = true`, a second copy of graphics RAM readable on the pixel clock) and its line registers: for each of the 256 Tiki lines the palette, mode register and scroll it was drawn with, taken at the start of the line just after the palette write (8 December 2026; before, the current values were taken over through two registers, so raster bars came out on the wrong lines or flickered).
- **Limit:** the output frame is not locked to the Tiki frame. Palette, mode and scroll changes from line to line show on the right lines; a change in the middle of a line shows from the next line. Where the output passes the Tiki's drawing position, the lines below come from the previous Tiki frame, as with the graphics RAM itself, so an effect that changes from frame to frame can tear there.
