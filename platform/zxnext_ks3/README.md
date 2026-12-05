# ZX Spectrum Next KS3 (Issue 5, XC7A35T-2CSG324)

```
rtl/          KS3-specific VHDL (top levels, DDR VGA output)
constraints/  tiki100_ks3.xdc, derived from reference/zxnext_pins_issue5.xdc
vivado/       build.tcl / build.ps1: scripted non-project build. Output in vivado/build/<top>/ (ignored by git)
assets/       Source picture for the cores menu
sdcard/       Copied to the root of the SD card. machines/tiki100/ gets core3.bit + core.cfg + core.nxi
```

Platform notes: [../../docs/research/zxnext-ks3.md](../../docs/research/zxnext-ks3.md)

## Files

| File | What |
|---|---|
| `rtl/ks3_vga_ddr.vhd` | VGA output. Each of the 4 pins per colour carries bits 3–0 on the rising edge and bits 7–4 on the falling edge (ODDR). `vgaclk_o` clocks the high bits into the ADV7125, `vgaclkn_o` the low bits into a 74ALVC574. The colour ODDRs run on a copy of the pixel clock delayed approx. 3 ns, for hold time at the DAC. Copied from how `zxnext_top_issue5.vhd` does it |
| `rtl/ks3_hdmi_out.vhd` | HDMI output: three `tmds_encoder`s (from `rtl/common/`), a 10-bit shift register per channel on 5 × the pixel clock, ODDR (2 bits per clock, LSB first) and `OBUFDS` (TMDS_33). Pairs: 3 = clock, 2 = red, 1 = green, 0 = blue, as in the Next top level. Sends plain DVI (no data islands, so no HDMI audio yet) |
| `rtl/ks3_hello_top.vhd` | "Hello world" test picture on VGA and HDMI, see below |
| `constraints/tiki100_ks3.xdc` | Only the ports our top levels use, lines copied unchanged from the reference, plus the bitstream settings (SPI x4, 40 MHz config rate). Unused pins float (`UNUSEDPIN PULLNONE`). The clock is constrained to the real 20 ns |
| `vivado/build.tcl` | Synthesis, place, route, timing check (fails on negative slack) and `core3.bit` |
| `vivado/build.ps1` | Finds Vivado (`$env:VIVADO`, PATH, or `C:\AMDDesignTools\*`) and runs `build.tcl` |

## Building

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top ks3_hello_top
```

Takes approx. 2 minutes. Output in `platform/zxnext_ks3/vivado/build/ks3_hello_top/`: `core3.bit`, `build.log`, `timing_summary.rpt`, `utilization.rpt`, `drc.rpt`.

Tested with Vivado 2026.1 and the free Basic Tier licence.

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

Build result (5 December 2026, with HDMI): timing met (WNS +3.6 ns, WHS +0.15 ns), 250 LUTs, 131 flip-flops. **Not yet tested on a real Next.**

## Trying it on the Next

1. Build. `build.ps1` also copies `core3.bit` into `sdcard/machines/tiki100/`.
2. Copy the folder `sdcard/machines/tiki100/` (`core3.bit`, `core.cfg`, `core.nxi`) to `c:/machines/tiki100/` on the SD card. The KS3 (Issue 5) looks for `core3.bit`. `core.bit` is the name used by the original Issue 2 board.
3. Hold **C** during a hard reset (or power-on) to open the cores menu.
4. Select a free slot (8–31) and flash the core, then start it. When updating, pick the same slot and choose update (the Next runs the copy in flash, not the file).
5. A VGA monitor or an HDMI TV/monitor should show the test picture (both outputs are active at the same time). The core has no way back to the Next yet: switch the Next off and on to return.

## Menu picture and description

The "Select Core" screen (firmware 26.11 and later) shows `core.nxi` and the fields from `core.cfg`:

```
name=Tiki-100
maker=Tiki Data
year=1984
licence=GPL v3
author=Tiki-100 FPGA core
```

`core.nxi` is 28,376 bytes: a 512-byte palette (256 entries of 2 bytes in nextreg 0x44 format: `RRRGGGBB`, then the lowest blue bit), then 258 × 108 pixels at 8 bits, **column by column**, each column from the top. Entries 0–15 are the menu's own colours and entry 227 is transparent, so pictures use only the other 239 entries. Format from the AmigaNext project (GPL v3), confirmed by decoding its `core.nxi` with our own tool.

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
