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
| `tiki_video.vhd` | Simulated, self-checking testbench | Graphics RAM, mode and colour registers, palette, pixel shifter and timing |

### `tiki100_core`

- **Clocks:** one system clock `clk` with two enables: `ce_pix` (20 MHz dot clock) and `ce_cpu` (4 MHz). The testbench uses a 20 MHz `clk` with `ce_pix` = 1 and `ce_cpu` every 5th clock.
- **CPU:** T80se (from `rtl/third_party/t80/`), Z80 mode. No interrupts yet (`INT_n` = 1).
- **ROM loading:** the 8 KB monitor ROM is written through `rom_wr`/`rom_addr`/`rom_data` while reset is held. On the Next this will come from SRAM (`resource=` in `core.cfg`). The ROM is never part of the bitstream.
- **Memory:** `tiki_memdec` selects ROM0 (U10), ROM1 (empty socket U9, reads FF), graphics RAM or main RAM from VIRE, ROME and A15–A13. Read data follows the address only, so it is valid whenever the T80 samples it. Writes are level-sensitive while `WR_n` is low.
- **I/O decoding:** only A4–A2 (and A1–A0 inside a device) are decoded, as on the real board. The monitor writes the system register through port `7F`, which works because A5–A7 are ignored.
- **Keyboard:** `keys(col*8 + row)` = 1 when pressed, columns 0–11 = Y1–Y12 in MAME. Reading port 00–03 returns the current column (active low) and steps the 4-bit column counter. Writing resets it.
- **Not implemented yet:** DART, PIO, FDC, CTC (reads FF), sound, interrupts, the M1 wait state and the graphics access wait states.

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
