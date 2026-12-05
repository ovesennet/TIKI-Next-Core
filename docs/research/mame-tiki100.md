# Findings from the MAME driver `tiki100.cpp`

Source: `src/mame/tiki/tiki100.cpp` and `tiki100.h` in github.com/mamedev/mame (master, read 4 December 2026). The driver was written by Curt Coder. Frode van der Meeren rewrote the screen drawing in 2020 to match real demos. Licence: BSD-3-Clause.

Several points **differ from the original assumptions** in `tiki_video.vhd` and the plan. They are marked ⚠. The video points (mode bits, palette address, TEST bit and inverted palette) were fixed in `tiki_video.vhd` on 4 December 2026. The lamp bits in the system register belong to a module that has not been written yet.

## Video

### ⚠ Mode bits (mode register bits 5–4)
MAME uses `mode = (m_mode >> 4) & 3` and latches a new pixel into the hold register at this rate:

| Bits 5–4 | MAME | Original assumption |
|---|---|---|
| 00 | **no new pixel**, the previous colour is held | 2 colours / 1024 |
| 01 | new pixel every dot = 2 colours / 1024 | 4 colours / 512 |
| 10 | new pixel every 2nd dot = 4 colours / 512 | undocumented |
| 11 | new pixel every 4th dot = 16 colours / 256 | 16 colours / 256 |

Should be checked against pages 1.30–1.31 of the manual. The MAME version is probably right, since it has been tested against demos.

### ⚠ Palette address (hold register U106)
MAME takes **the 4 lowest bits of the shift register**: `m_current_pixel = data & 0x0F`. This means:
- In 16-colour mode the 4 bits belong to one pixel, as expected.
- In 2- and 4-colour mode the high palette bits are the **next** dots in the shift register, not the previous ones. Software fills the palette so this does not matter ("the whole palette is used"), but for accuracy we do it the MAME way.

### ⚠ TEST pattern in the shift register
When the word is shifted, MAME shifts `(haddr & 2) << 14` into bit 15, i.e. a "TEST" pattern that toggles every 2nd word. It is normally hidden by the palette, but can show in 2- and 4-colour mode towards the end of a word.

### ⚠ The palette is stored inverted
`colordata = ~m_palette_val`, then RRRGGGBB. The value written to port 14/15 is **inverted** before it reaches the DAC (the S189 is an inverting RAM).

### Confirmed
- Pixel order: `data = ram[addr+1] << 8 | ram[addr]`. The word is shifted out LSB first (`data >>= 1`). So the byte with A0=0 is the left half, and bit 0 is the leftmost dot.
- Video address: `((line + scroll) << 7) | (word << 1)`, masked to 0x7FFF.
- CPU access: `(offset + (scroll << 7)) & 0x7FFF`. Scroll applies to the CPU as well.
- The palette is written at the end of every line while bit 7 of the mode register is 1.
- Screen: 20 MHz, 1280 × 312 in total, 1024 × 256 visible. Same as `tiki_video.vhd`.
- Mode changes take effect from the next dot. Scroll and RAM changes take effect from the next 16-dot word.
- MAME says nothing about sync placement. Open question 3 in the plan still stands.

## System register (ports 1C–1F)

| Bit | MAME | Manual (as read for the plan) |
|---|---|---|
| 0 | DRIS0 | DRIS0 |
| 1 | DRIS1 | DRIS1 |
| 2 | _ROME (0 = ROM on) | ROME, active low |
| 3 | VIRE | VIRE |
| 4 | SDEN | SDEN |
| 5 | ⚠ _LMP0 = **GRAFIKK** lamp | LMP0 = LOCK |
| 6 | MOTON (MAME inverts it towards the drive) | MOTON |
| 7 | ⚠ _LMP1 = **LOCK** lamp | LMP1 = GRAFIKK |

The lamp names are swapped. It only affects the lamps, but should be checked against sheet 1 of the schematics.

Reset writes 0 to the register, so the ROM is on and graphics RAM is off.

## Memory map

MAME uses the real PROM **U4 (53LS140, 256 bytes)** as a lookup table:

```
prom_addr = MDIS<<5 | VIRE<<4 | ROME<<3 | A15..A13
prom      = PROM[prom_addr] xor FF
bit 0 ROM0 -> rom[offset & 3FFF]
bit 1 ROM1 -> rom[2000 | (offset & 3FFF)]
bit 2 VIR  -> graphics RAM
bit 3 RAM0 -> main RAM
```

- `MDIS` comes from the expansion bus and is 1 when no card takes over memory.

### ✅ Decoded PROM (`roms/53ls140.u4`, decoded 4 December 2026)

`python tools/decode_prom.py` gives:

| VIRE | ROME (bit 2) | 0000 | 2000 | 4000–BFFF | C000–FFFF |
|---|---|---|---|---|---|
| 0 | 0 | ROM0 (U10) | ROM1 (U9) | RAM | RAM |
| 0 | 1 | RAM | RAM | RAM | RAM |
| 1 | 0 | ROM0 | ROM1 | ⚠ **GFX** | RAM |
| 1 | 1 | ⚠ **GFX 0000–7FFF** | GFX | 4000–7FFF GFX, 8000–BFFF RAM | RAM |

With MDIS=0 nothing is selected, and an expansion card takes over the whole memory.

- ⚠ **Differs from the manual's table.** The manual says VIRE=1/ROME=0 puts graphics in 0–32K and that VIRE=1/ROME=1 is reserved. The PROM says:
  - ROM on and VIRE=1: ROM in 0–16K and graphics in **4000–BFFF**.
  - ROM off and VIRE=1: graphics in **0000–7FFF**.

  This matches the MAME comment "0000-7fff or 4000-bfff". **The PROM is authoritative.**
- The graphics RAM address is always A14–A0 (plus scroll). In the 4000–BFFF window, 4000–7FFF hits graphics address 4000–7FFF, while 8000–BFFF wraps to 0000–3FFF.
- ROM1 is the extra socket U9. If it is empty, reads return FF.
- Only the lowest 64 bytes are used. 40–FF are copies (A6/A7 not connected), and only bits 0–3 are used.
- In VHDL this becomes a 64 × 4 table. `python tools/decode_prom.py --vhdl` prints the constant. The PROM contents are only 4 bits per address and describe logic, not software, so the table can live in the source code.

## ROM

| Set | File | Size | CRC32 |
|---|---|---|---|
| kontiki | tikirom-1.30.u10 | 8 KB | c482dcaf |
| tiki100 | tikirom-1.35.u10 | 8 KB | 7dac5ee7 |
| tiki100 (default) | tikirom-2.03w.u10 | 8 KB | 79662476 |
| both | 53ls140.u4 (PROM) | 256 B | 894b756f |

The ROMs are 8 KB (2764), not 4 KB (2732A) as the plan originally said about U10. Check the chip on the main board.

## I/O

`(port & FF) >> 2` selects the device. Only ports 00–1F are used internally. Higher ports go to the expansion bus.

⚠ **The real board only decodes A0–A4**, so ports 20–FF mirror 00–1F (unless an expansion card responds). The v2.03 W monitor relies on this: its very first I/O write is `OUT (7F),A` with A = 20 to the system register. MAME's `switch` ignores port 7F, which is harmless there because 20 only turns off the GRAFIKK lamp. Our core decodes A4–A2 like the hardware.

| Port | Read | Write |
|---|---|---|
| 00–03 | Keyboard: next column | Reset the column counter |
| 04–07 | DART (C/D B/A) | DART |
| 08–0B | PIO | PIO |
| 0C–0F | – | Mode register |
| 10–13 | FDC | FDC |
| 14–15 | – | Colour register |
| 16 | – | AY address |
| 17 | AY data | AY data |
| 18–1B | CTC | CTC |
| 1C–1F | – | System register |

## Keyboard

- Each read returns one column (8 bits, active low), and a 4-bit counter steps forward. The counter runs 0–15 and wraps to 0.
- Columns 0–11 are used (12 columns). Column 12 and above return FF.
- The full key table (Y1–Y12 × bits 0–7) is in `INPUT_PORTS_START(tiki100)` in the driver. It will be used directly as the mapping table for the Next keyboard / PS/2 later.

## Clocks and devices

| Device | MAME clock | Connection |
|---|---|---|
| Z80 | 4 MHz (8 MHz / 2) | |
| CTC, DART, PIO | 2 MHz (8 MHz / 4) | Daisy chain: CTC → DART → PIO → expansion slots |
| AY-3-8912 | 2 MHz | Port A (output) = scroll register |
| FDC | 1 MHz (8 MHz / 8), FD1797 compatible | FD1767PL-02 or FD1797-PL |
| CTC TRG0, TRG1 | 2 MHz | |
| CTC ZC0 = BAR0 | → TRG2, DART RxCA, TxCA (switch ST) | |
| CTC ZC1 | → DART RxTxCB | |
| CTC ZC2 = BAR2 | → TRG3, TxCA (switch ST) | |

- PIO port A = Centronics data. PIO port B: bit 0 STRB, bit 4 ACK, bit 5 BUSY, bit 6 NO PAPER / cassette out, bit 7 cassette in.
- Floppy drives: MAME uses 5.25" QD (80 tracks, double-sided) by default. The disk format is in `src/lib/formats/tiki100_dsk.cpp`, and there is a software list in `hash/tiki100_flop.xml`.
- MAME TODO: light pen, analogue/digital I/O, and VSYNC on a PIO pin used by some demos.
