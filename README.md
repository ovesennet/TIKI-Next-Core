# Tiki-100 FPGA core

An FPGA recreation of the **Tiki-100** (originally Kontiki-100), the Norwegian Z80 computer from Tiki Data / Noratom (1984) that was used in many Norwegian schools in the 1980s.

The goal is a core that is faithful to the original and runs on the **ZX Spectrum Next** (KS3 / Issue 5), with a MiSTer port possible later. As far as we know there is no earlier FPGA implementation of the Tiki-100. The only emulation so far is software (MAME and Djupdal's emulator).

> **Status: early development.** On the Next KS3 the core boots the original monitor ROM and asks for a floppy, on HDMI and VGA. The Next keyboard works as the Tiki keyboard; a PS/2 keyboard works too. Sound works through the audio jack and speaker. Floppy disk images load from the SD card, with an on-screen disk menu. See [Progress](#progress).

![The Tiki-100 monitor booting in simulation](docs/images/first-boot-simulation.png)

*The original v2.03 W monitor ROM running on the core in GHDL, 2 seconds after power-on.*

## Version

The current version is in [`VERSION`](VERSION) (**0.9.0**). Each new version of the core raises it (0.9.1, 0.9.2 …); 1.0.0 will be the first release. The builds take it from there and show it in three places:

- the Next's cores menu: `core.cfg` gets `name=TIKI-100 v0.9.0` (set by `platform/zxnext_ks3/vivado/build.ps1`). The Next's `core.cfg` has no version field of its own;
- the title of the disk menu (DRIVE button or F12): `TIKI-100 disk menu  v0.9.0`;
- the modem's `ATI` answer on serial port A.

## The Tiki-100 at a glance

| | |
|---|---|
| CPU | Z80A, 4 MHz |
| Memory | 64 KB RAM, 32 KB graphics RAM, 8 KB monitor ROM |
| Graphics | 1024×256 (2 colours), 512×256 (4 colours), 256×256 (16 colours). Palette of 256 colours, hardware scrolling |
| Sound | AY-3-8912 |
| I/O | Z80 CTC, DART (2 × serial), PIO (parallel/cassette), FD1767 floppy controller |
| OS | TIKO (CP/M compatible), booted from floppy |

## Progress

| | Part | Status |
|---|---|---|
| ✅ | Graphics: RAM, modes, palette, pixel shifter | Simulated. Matches MAME dot for dot in all modes |
| ✅ | Memory map from PROM U4 | Decoded and implemented as a lookup table |
| ✅ | Z80 + ROM + RAM + system register → monitor boots | In simulation: the v2.03 W monitor runs its RAM/ROM tests and prints its banner |
| ✅ | "Hello world" on the Next KS3 (test picture on VGA and HDMI, 720×576 50 Hz) | Runs on a real Next KS3 |
| ✅ | 1440×576 50 Hz output (VGA/HDMI) | Draws from graphics RAM; matches MAME pixel for pixel in simulation. Fills the height on a real monitor. If the picture is small, set the monitor's picture format for this mode to fill/16:9 |
| ✅ | The Tiki-100 core on the Next | Boots the monitor ROM (loaded from the SD card) and asks for a floppy, on a real KS3 |
| ✅ | Keyboard | The Next keyboard mapped to the Tiki matrix; [key table](platform/zxnext_ks3/README.md#keyboard). Works on the board |
| ✅ | PS/2 keyboard | Positional mapping as in MAME, numeric keypad included; [key table](platform/zxnext_ks3/README.md#ps2-keyboard). Works on the board (10 December 2026), Norwegian keys and F11 / F12 included |
| ✅ | CTC and interrupts | Z80 CTC with mode 2 interrupts; the monitor's 62.5 Hz keyboard interrupt works on the board |
| 🔶 | Sound (AY) | AY-3-8912 written from the data sheet, checked in simulation; on the Next through a delta-sigma DAC to the audio jack (both channels) and the internal speaker. Beeps, game sound effects and music work on the board, also over HDMI audio (48 kHz); the jack has a low-pass and a return-to-zero DAC against distortion |
| 🔶 | Floppy | FD1767 controller at sector level with disk images; boots TIKO in simulation |
| 🔶 | Floppy (disk images from SD card) | Helper CPU reads FAT from the SD card and mounts `TIKI100/A.DSK` / `B.DSK`; TIKO boots and runs on the board. Writes go back into the `.dsk` file 1 s after the last write; works on the board (files created, renamed and deleted in TIKO). On-screen disk menu (DRIVE side button or F12) to choose images from either card, eject, write protect, reset; works on the board. Key help page (NMI side button or F11); works on the board |
| 🔶 | Hard disk | WD1010 hard disk card on ports 20-27, two 8 MB images served sector by sector from the SD card by the helper; disk menu entries for hard disks 0 and 1. TIKO boots from a hard disk image; works on the board (7 December 2026) |
| ✅ | Serial | Z80 DART; on the Next, serial port A is a Hayes modem on the ESP Wi-Fi module: `ATDT host:port` calls telnet BBSs, tried on the board with telehack.com (11 December 2026). Terminal program `software/serterm`; first call step by step: [Calling a BBS](software/serterm/README.md#calling-a-bbs-telehackcom-step-by-step). With the Next's original ESP firmware, long continuous streams can lose data; updating the ESP should fix that, see [Better BBS support](firmware/modem/README.md#better-bbs-support-updating-the-esps-firmware) |
| ⬜ | Display options, MiSTer port | |

Detailed plan: [docs/tiki100-fpga-plan.md](docs/tiki100-fpga-plan.md)

## Using it on the ZX Spectrum Next

*The core boots to the monitor's floppy prompt. Floppy images on the board are not done yet.*

1. Copy `core3.bit`, `core.cfg` and `core.nxi` (the picture in the cores menu) to `c:/machines/tiki100/` on the Next's SD card. The KS3 looks for the name `core3.bit`.
2. Put the ROM file `tikirom-2.03w.u10` in the same folder, **renamed to `TIKI203W.ROM`**. The ROM is **not** included with the project. You must dump it from your own machine. See [roms/README.md](roms/README.md) for checksums.
3. Hold **C** during a hard reset to open the cores menu, and flash the core to a free slot (8–31).
4. Start the core from the menu, or with `.CORE TIKI100` in NextBASIC.

Requires Next firmware 1.26 or later. The picture and description in the cores menu need firmware 26.11 or later.

## Building from source

You need:

- **[GHDL](https://github.com/ghdl/ghdl/releases)** 6.x for simulation
- **Python 3** for the helper scripts in `tools/`
- **AMD Vivado** (the free edition is enough) to build for the Next KS3 (Artix-7 XC7A35T)

Run the video test and the boot simulation (the boot needs your own ROM in `roms/` and takes approx. 30 minutes):

```powershell
./sim/run_tb_video.ps1
```

```powershell
./sim/run_tb_core.ps1 -RunMs 2500 -SnapFrames 25
```

Run the HDMI/VGA video test (three set-ups, approx. 15 minutes):

```powershell
./sim/run_tb_video_hd.ps1
```

Run the Next keyboard test (a few seconds):

```powershell
./sim/run_tb_keyboard.ps1
```

Run the PS/2 keyboard test (a few seconds):

```powershell
./sim/run_tb_ps2.ps1
```

Build the Tiki-100 core for the Next KS3 with Vivado (approx. 4 minutes). `core3.bit` is also copied to `platform/zxnext_ks3/sdcard/machines/tiki100/`:

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top tiki100_top_ks3
```

Details: [platform/zxnext_ks3/README.md](platform/zxnext_ks3/README.md)

## Repository layout

| Folder | Contents |
|---|---|
| [`rtl/tiki/`](rtl/tiki/) | The Tiki-100 core, platform-independent VHDL |
| [`rtl/common/`](rtl/common/) | Shared helper modules (line doubler etc.) |
| [`rtl/third_party/`](rtl/third_party/) | Reused code (T80, AY …) under its own licences |
| [`platform/zxnext_ks3/`](platform/zxnext_ks3/) | Top level, pins, build and SD card files for the Next KS3 |
| [`sim/`](sim/) | Testbenches and run scripts |
| [`firmware/`](firmware/) | C programs for the Next's extra CPUs: the helper (SD card, disk menu) and [`modem`](firmware/modem/) (Hayes modem on the ESP Wi-Fi module) |
| [`software/`](software/) | Tiki-100 programs for testing the core: [`gfxtest`](software/gfxtest/) (graphics mode test) [`raster`](software/raster/) (printer port sync and PIO line interrupts) and [`serterm`](software/serterm/) (terminal on serial port A, the ESP Wi-Fi module on the Next), each on a floppy image |
| [`tools/`](tools/) | Helper scripts (PROM decoder, image conversion) |
| [`docs/`](docs/) | Plan, research and hardware documentation |
| [`img/`](img/) | Photos of a real Tiki-100 (source for the cores-menu picture) |
| [`roms/`](roms/) | Put your own ROM dumps here. Ignored by git |

## Documentation

- [Project plan and hardware facts](docs/tiki100-fpga-plan.md)
- [Findings from the MAME driver](docs/research/mame-tiki100.md): video, memory map, I/O, keyboard
- [The ZX Spectrum Next KS3 as a platform](docs/research/zxnext-ks3.md)

## Sources and thanks

- Kontiki-100 main board schematics (Noratom 29095-1…6) and "Kontiki-100 Teknisk beskrivelse rev. C"
- [MAME](https://github.com/mamedev/mame): the `tiki100.cpp` driver by Curt Coder and Frode van der Meeren
- [tiki100.blogspot.com](https://tiki100.blogspot.com/) for hardware notes
- [ZX Spectrum Next FPGA](https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA) (SpecNext Ltd, GPL v3) for KS3 pins and platform details

## Licence

This project is licensed under the **GNU General Public License version 3 or later** (`GPL-3.0-or-later`), see [LICENSE](LICENSE). Source files carry an `SPDX-License-Identifier` line at the top.

Third-party code in [`rtl/third_party/`](rtl/third_party/) and [`platform/zxnext_ks3/constraints/reference/`](platform/zxnext_ks3/constraints/reference/) keeps its own licence. All of it is GPL v3 compatible.

The Tiki-100 ROMs are copyrighted and are not distributed with this project.
