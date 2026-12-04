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
| `tiki_video.vhd` | Simulated, self-checking testbench | Graphics RAM, mode and colour registers, palette, pixel shifter and timing |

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
