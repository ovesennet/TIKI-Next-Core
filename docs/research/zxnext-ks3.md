# ZX Spectrum Next KS3 – platform notes

Read on 4 December 2026 from the official source code: gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA (licence **GPL v3**).

## Board versions

| Kickstarter | Board | FPGA | Vivado project |
|---|---|---|---|
| KS1 | Issue 2 | Spartan-6 XC6SLX16 | ISE 14.7 (`zxnext_pins_issue2.ucf`) |
| KS2 | Issue 4 | Artix-7 XC7A15T-1 | `synth-zxnext/zxnext-issue4/` |
| **KS3** | **Issue 5** | **Artix-7 XC7A35T-2 CSG324** | `synth-zxnext/zxnext-issue5/` |

The official project uses **Vivado 2022.2**. Newer free editions of Vivado (ML Standard) also support the XC7A35T. Our build is tested with **Vivado 2026.1** and its free Basic Tier licence (a licence file is required from 2026.1).

## Useful files in the Next repository

| Path (from `cores/zxnext/`) | What |
|---|---|
| `src/zxnext_pins_issue5.xdc` | KS3 pins. Copy in `platform/zxnext_ks3/constraints/reference/` |
| `src/zxnext_top_issue5.vhd` | KS3 top level: clocks (MMCM), VGA, HDMI, SRAM, keyboard |
| `src/cpu/t80n*.vhd` | T80 with Z80N extensions. **The Tiki needs a plain T80**, see `rtl/third_party/README.md` |
| `src/audio/ym2149.vhd` | AY/YM sound chip |
| `src/video/` | Next video, HDMI encoder etc. |
| `src/video/hdmi/xilinx/hdmi_out_xilinx_a7.vhd` | HDMI serializer: mod-5 counter, 2 bits per 135 MHz clock through ODDR, `OBUFDS`. Pairs 3 = clock, 2 = red, 1 = green, 0 = blue. BSD-2 (Davor Jadrijevic). We use the same scheme in our own `ks3_hdmi_out.vhd` |
| `src/video/hdmi/encoder.vhd` | ⚠ TMDS encoder by Alexey Spirkov, **non-commercial licence, not GPL compatible**. Not used: we wrote `rtl/common/tmds_encoder.vhd` from the DVI spec |
| `src/video/hdmi/hdmi.vhd` | HDMI with audio data islands. HDMI uses 720×576p50 (27 MHz) or 720×480p60 |

## The KS3 top level (`zxnext_top_issue5`)

- **Clock:** `clock_50_i`, pin T5, 50 MHz. (Over-constrained to 16.9 ns in the `.xdc`.)
- **SRAM:** `ram_addr_o(20:0)`, `ram_data_io(15:0)`, `ram_lb_n_o`, `ram_ub_n_o`, `ram_oe_n_o`, `ram_we_n_o`, `ram_cs_n_o`. 16 bits wide.
- **VGA:** `rgb_r_o/g_o/b_o(3:0)` using **DDR**. Each pin carries bits N and N+4. `vgaclk_o` clocks the high 4 bits into an ADV7125 DAC, and `vgaclkn_o` clocks the low bits into a 74ALVC574. Plus `hsync_o` and `vsync_o`. We must copy how the Next top level does this (ODDR primitives).
- **HDMI:** `hdmi_p_o/n_o(3:0)`, TMDS straight from the FPGA.
- **Keyboard:** the Next membrane is a matrix scanned by the FPGA: `keyb_row_o(7:0)`, `keyb_col_i(6:0)`. There is also PS/2 (`ps2_clk_io`, `ps2_data_io`) and mouse pins.
- **Sound:** `audioext_l_o`, `audioext_r_o`, `audioint_o` (PWM/sigma-delta).
- **Other:** SD card (`sd_*`), flash (`flash_*`), joystick (`joyp*`), buttons (`btn_reset_n_i`, `btn_divmmc_n_i`, `btn_multiface_n_i`), ESP WiFi (`esp_*`), EAR/MIC, expansion bus (`bus_*`), I²C (RTC).

## Extra cores (specnext.com/multicore)

- Requires firmware v1.26 or later. Cores live in flash slots 8–31. Slots 0–7 are reserved.
- SD card: `c:/machines/<name>/` with the bitstream, an optional `core.cfg` and an optional `core.nxi` picture.
- ⚠ **File name:** the multicore page says `core.bit`, but that is for the original Issue 2 (Spartan-6) board. **The KS3 (Issue 5) loads `core3.bit`** (confirmed by the SemaTor KS3 releases and AmigaNext, December 2026). Cores that support several boards ship both files in the same folder; the C64 core on the user's KS3 has both `core.bit` and `core3.bit`. We only ship `core3.bit`: our bitstream is for the XC7A35T and cannot run on the Spartan-6 Issue 2 board.
- `core.cfg`:
  - `name=…` sets the name in the menu.
  - `resource=FILE,PAGE` loads a file into SRAM at a 16K page.
  - `userfile=SUBDIR,DESCRIPTION,PAGE,FLAGS,OFFSET` lets the user pick a file.
  - `config=PAGE,OFFSET` writes the configuration into SRAM.
- **Menu picture (firmware 26.11):** the "Select Core" screen also shows `core.nxi` and the `core.cfg` fields `maker=`, `year=`, `copyright=`, `licence=` and `author=` (seen in AmigaNext's `core.cfg`). `core.nxi` = 512-byte palette (nextreg 0x44 format) + 258 × 108 pixels, 8 bits, column by column. Entries 0–15 are fixed and 227 is transparent. Details and our tool: [platform/zxnext_ks3/README.md](../../platform/zxnext_ks3/README.md#menu-picture-and-description).
- ⚠ **`.bit` header:** a `core3.bit` from Vivado 2026.1, with the long `SW_CRC=…;SW_HDR_SHA256=…` text in header field `a`, flashed without error but did not start (blink, back to the menu, slot still "not flashed"). The working cores (Vivado 2023.2) have only `<design>;UserID=…;Version=…`. Our build now shortens the field, and with that the core starts (confirmed on a KS3, 5 December 2026). The configuration packets (COR0 02163fe5, BSPI 0000026c, SPI x4, 40 MHz, …) are identical to the C64 and QL cores.
- SRAM pages 0–31 can be used, but not 16, 18 and 21.
- Flashing: hold **C** during a hard reset, choose a slot with SPACE and flash with ENTER. Start with `.CORE` (8.3 name).
- SpecNext does not distribute ROM-based cores without permission. We therefore never put the ROM in the bitstream. It is loaded with `resource=` from the user's own SD card.

## Consequences for this project

1. **Licence:** ✅ Decided 4 December 2026: the project is GPL-3.0-or-later. Code from the Next repository (top level, HDMI, `.xdc`) can therefore be used directly, keeping its copyright notice.
2. **First "hello world":** start from `zxnext_top_issue5.vhd` and remove everything except the clock, VGA (the DDR output) and a test picture. Use the `.xdc` as is, possibly with unused ports removed. ✅ Done 5 December 2026 as `platform/zxnext_ks3/rtl/ks3_hello_top.vhd` with a shared `ks3_vga_ddr.vhd` and a reduced `tiki100_ks3.xdc`. Not tested on the board yet.
3. **Clocks:** the Tiki needs a 20 MHz dot clock and the 8 MHz domain (Z80 at 4 MHz). Simplest is one MMCM, e.g. a 40 MHz system clock with clock enables for 20 / 4 / 2 MHz. VGA/HDMI after line doubling also need an output pixel clock.
