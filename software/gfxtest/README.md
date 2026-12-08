# GFXTEST – graphics mode test

`GFXTEST.COM` is a small Tiki-100 program (Z80 assembly, runs under TIKO) that draws one test screen for each of the three graphics modes, so the core's video output can be judged on a real monitor: the edges of the picture, the pixel width in each mode, and the palette.

| Mode | Resolution | Colours | Pixels per byte |
|---|---|---|---|
| 1 | 1024 × 256 | 2 | 8 |
| 2 | 512 × 256 | 4 | 4 |
| 3 | 256 × 256 | 16 | 2 |

## Running it

The disk image `build/gfxtest.dsk` is a 400K **data disk**: it holds only `GFXTEST.COM` and has no system tracks, so it **cannot boot**. Boot TIKO from another floppy image or from the hard disk, put `gfxtest.dsk` in drive B (with the disk menu: DRIVE side button or F12), and type:

```
b:
gfxtest
```

(Or copy `GFXTEST.COM` to your TIKO disk and run it from there.)

The program starts in mode 1 and waits for a key on every screen (it does not step on by itself):

| Key | What |
|---|---|
| SPACE (or any other key) | next mode: 1 → 2 → 3 → 1 … |
| `1`, `2`, `3` | go to that mode |
| BRYT (ESC on a PC keyboard), `Q` or CTRL-C | back to TIKO |

On exit the screen is cleared, the text palette, the text mode and the scroll register are put back, and TIKO prints `GFXTEST: back to text mode` and its prompt. A short underline may be left under the first letter where TIKO's cursor was; that is TIKO's cursor blink, not a fault.

## What each screen should look like

All three screens have the same layout; only the pixel size and the colours differ. The pictures below were taken in MAME (`tiki100` driver), with every Tiki pixel stretched to the full 1024-dot width, which is how the core shows them too.

![Mode 1](img/mode1.png)

![Mode 2](img/mode2.png)

![Mode 3](img/mode3.png)

From top to bottom:

1. **Frame.** A white line exactly 1 pixel thick on the outermost pixels of the whole 256-line picture: line 0, line 255, the leftmost and the rightmost pixel of every line. All four sides must be visible and must touch the edge of the picture, with no black gap between the line and the border and no part cut off. The second line, second column etc. are black. If a side is missing, the picture is cut off on that side; if there is a gap, it is shifted.
2. **Title** (line 4): `MODE n: W X 256, C COLOURS`, 8 × 8 pixel characters starting 8 pixels in. In mode 1 the letters are narrow, in mode 3 four times as wide.
3. **Fine patterns** (lines 16–47), three blocks side by side:
   - left: vertical stripes 1 pixel wide, white and black. Each stripe must be equally wide and sharp; uneven stripes or grey mush mean pixels are lost or doubled (scaling) or the pixel clock is off;
   - middle: a checkerboard of single pixels (white/black alternating on every line and every pixel);
   - right: horizontal lines 1 line high, white on even lines and black on odd lines. If the output doubles or drops lines unevenly, this block shows it.
4. **Coarse checkerboard** (lines 52–83): 4 rows of white and black squares, 4 bytes wide (32, 16 and 8 pixels in modes 1, 2, 3) and 8 lines high. The squares must have straight vertical edges that line up from row to row.
5. **Colour bars** (lines 88–147): one bar for every colour the mode has, numbered underneath with its palette entry (hex), in a white 1-pixel box. Bar 0 is black, so only its box shows.
6. **Lines** (lines 164–237, left half): a white box, its two corner-to-corner diagonals (colour 2 where the mode has it), and 45° lines (one pixel to the right per line, colour 3) every 1/16 of the screen width. Lines must be unbroken; in mode 1 the 45° lines look steep because the pixels are narrow.
7. **Nested rectangles** (right half): filled rectangles inside each other, colours 1, 2, … and back to 0, each 2 bytes and 4 lines smaller on every side. In mode 1 they are white/black rings.
8. **Key help** (line 243): `SPACE:NEXT 1-3:MODE BRYT:EXIT`.

### Palettes

The colours are RRRGGGBB values (3 bits red, 3 green, 2 blue) as written to the colour register.

Mode 1: 0 = black, 1 = white.

Mode 2: 0 = black, 1 = white, 2 = red (`E0`), 3 = green (`1C`).

Mode 3:

| Entry | Colour | Value | | Entry | Colour | Value |
|---|---|---|---|---|---|---|
| 0 | black | `00` | | 8 | dark red | `60` |
| 1 | white | `FF` | | 9 | dark green | `0C` |
| 2 | red | `E0` | | A | dark blue | `02` |
| 3 | green | `1C` | | B | orange | `F0` |
| 4 | blue | `03` | | C | dark grey | `49` |
| 5 | yellow | `FC` | | D | light grey | `B6` |
| 6 | cyan | `1F` | | E | olive | `6C` |
| 7 | magenta | `E3` | | F | light blue | `9B` |

A colour that is wrong in one bar only points at one bit of the colour DAC (for example blue `03` against dark blue `02`); all colours wrong at once usually means the palette is not being written (bit 7 of the mode register) or is read back with the wrong inversion.

In modes 1 and 2 the hardware takes the palette index from the 4 lowest bits of the pixel shift register, so the upper index bits are the *next* pixels. The program therefore repeats the mode 1 palette every 2 entries and the mode 2 palette every 4 entries (as TIKO does). A core that used the wrong bits would show stray colours at the edges of the stripes.

## How it works

- CP/M loads the file at 0100. A 14-byte loader copies the program up to 8000 and jumps there, because while the graphics RAM is mapped in (system register I/O 1C bit 3, VIRE) it covers 0000–7FFF.
- Each screen: clear the graphics RAM, load the palette, set the mode (I/O 0C bits 5–4), then draw with the graphics RAM mapped in and interrupts off. The graphics RAM has 128 bytes per line in every mode; the leftmost pixel of a byte is in its lowest bits.
- Big areas are filled a byte at a time; the frame, the lines and the text go through one pixel routine and a Bresenham line routine that work in all three modes.
- The vertical scroll register (AY-3-8912 register 14, which TIKO uses to scroll its console) is set to 0 while the program runs and restored on exit. TIKO's cursor blink hook (F057) is parked on a `RET`, and TIKO's copies of the mode and system registers (F04D, FFC8) are used. These addresses are TIKO's (checked with TIKO 4.01); the program has not been tried with other TIKO or KP/M versions.
- The firmware handling and the palette write sequence follow the Tiki-Elite port by the same author (`src/plat/video.asm`), which ran on TIKO in MAME and TIKIEMUL. The font is font8x8 by Daniel Hepper (public domain), from [rtl/third_party/font8x8](../../rtl/third_party/font8x8/).

## Building

```powershell
./software/gfxtest/build.ps1
```

Needs z88dk (`z88dk-z80asm`, on PATH or in `C:\z88dk\bin`) and Python 3. Output in `software/gfxtest/build/` (ignored by git): `GFXTEST.COM`, `gfxtest.dsk` and the assembler's map file. `-Size 800` makes an 800K disk instead.

The disk is made by [`tools/tikidsk.py`](../../tools/tikidsk.py), which writes a blank Tiki disk image and CP/M files on it:

```powershell
python tools/tikidsk.py new my.dsk --size 400
python tools/tikidsk.py add my.dsk software/gfxtest/build/GFXTEST.COM
python tools/tikidsk.py list my.dsk
```

## Testing

Tested in MAME 0.287 (`tiki100`, monitor 2.03 W, TIKO 4.01 booted from a floppy in drive A, `gfxtest.dsk` in drive B), 7 December 2026:

- `b:` then `gfxtest` runs the program from the blank data disk;
- SPACE steps through modes 1, 2, 3; `2` jumps to mode 2; BRYT and `Q` both return to the TIKO prompt in text mode;
- the screenshots were checked pixel by pixel in all three modes: the frame is set on every pixel of lines 0 and 255 and of the first and last column and nowhere next to it, the 1-pixel stripes alternate on every pixel, and the single-pixel checkerboard is exact.

Not yet run on the core itself (in the system simulation or on the board).
