# Tiki-100 FPGA core

An FPGA recreation of the **Tiki-100** (originally Kontiki-100), the Norwegian Z80 computer from Tiki Data / Noratom (1984) that was used in many Norwegian schools in the 1980s. The core runs on the **ZX Spectrum Next KS3** (board Issue 5).

It runs the original monitor ROM and TIKO with the picture on HDMI and VGA, takes floppy and hard disk images from the SD card through an on-screen disk menu, and adds a Wi-Fi modem on serial port A and printing to a text file on the SD card.

![TIKO's program menu on a ZX Spectrum Next](img/tiki2.jpg)

*TIKO booted from a hard disk image, on a ZX Spectrum Next.*

## Features

- **The machine:** Z80A at 4 MHz with the real machine's wait states, 64 KB RAM, 32 KB graphics RAM, the 8 KB monitor ROM (loaded from the SD card), and the memory map taken from the original decoder PROM.
- **Graphics:** all three modes (1024 × 256 in 2 colours, 512 × 256 in 4, 256 × 256 in 16), the 256-colour palette, hardware scrolling, and palette, mode and scroll changes in the middle of the picture, as demos use them.
- **Video out:** 1440 × 576 at 50 Hz on HDMI and VGA at the same time. The Tiki picture is shown at 1024 × 512 in the middle, locked to the Tiki's own frame.
- **Sound:** the AY-3-8912, on the audio jack, the internal speaker and HDMI. Optional floppy drive sounds.
- **Keyboard:** the Next keyboard and a PS/2 keyboard, both at once. See [Keyboard](platform/zxnext_ks3/README.md#keyboard).
- **Floppy disks:** the FD1767 controller with two drives. Images of 90K, 200K, 360K, 400K and 800K are loaded from either SD card, and what the Tiki writes goes back into the image file.
- **Hard disks:** the WD1010 hard disk card with two 8 MB drives. The monitor ROM boots from it.
- **Disk menu:** opened with the DRIVE side button or F12. Choose images, eject, write protect, reset the Tiki, and change settings.
- **Serial port A:** a Hayes modem on the Next's Wi-Fi module, for calling telnet BBSs. See [Calling a BBS](software/serterm/README.md#calling-a-bbs-telehackcom-step-by-step).
- **Printer port:** what the Tiki prints can go into a text file on the SD card, with the Norwegian letters translated to UTF-8. The port can instead carry the "printer port sync" signals that some demos need.

## Pictures

| | |
|---|---|
| ![The TIKI-100 core in the Next's core menu](img/tiki1.jpg) | ![The disk menu over TIKO](img/tiki3.jpg) |
| *The core in the Next's cores menu.* | *The disk menu (DRIVE button or F12), shown over the running Tiki.* |
| ![The settings page](img/tiki4.jpg) | ![The key help page](img/tiki5.jpg) |
| *Settings: floppy drive sounds, printer port sync and printing to a file.* | *The key help page (NMI button or F11): Tiki keys on the Next and PS/2 keyboards.* |

## Architecture

![Block diagram of the core](docs/images/architecture.png)

The Tiki-100 itself (blue) is platform-independent VHDL and runs on one 20 MHz clock with clock enables. Around it, the Next platform (green) adds:

- **A helper CPU:** a second Z80 that handles the SD cards, disk images, the disk menu and printing to file.
- **A modem CPU:** a third Z80 that turns serial port A into a Hayes modem on the Wi-Fi module.
- **Video out:** the Tiki's lines are doubled to 1440 × 576 for HDMI and VGA, locked to the Tiki's own frame.
- **Shared SRAM:** the ROM, the helper program, the drive sounds and the floppy images live in the 4 MB SRAM.

The details are in the [technical reference](docs/technical-reference.md).

## The Tiki-100 at a glance

| | |
|---|---|
| CPU | Z80A, 4 MHz |
| Memory | 64 KB RAM, 32 KB graphics RAM, 8 KB monitor ROM |
| Graphics | 1024×256 (2 colours), 512×256 (4 colours), 256×256 (16 colours). Palette of 256 colours, hardware scrolling |
| Sound | AY-3-8912 |
| I/O | Z80 CTC, DART (2 × serial), PIO (parallel/cassette), FD1767 floppy controller |
| OS | TIKO (CP/M compatible), booted from floppy or hard disk |

## Installing on the ZX Spectrum Next

1. Copy the files from `platform/zxnext_ks3/sdcard/machines/tiki100/` to `c:/machines/tiki100/` on the Next's SD card: `core3.bit`, `core.cfg`, `core.nxi` (the picture in the cores menu), `TIKIHELP.BIN` (the disk menu) and `DRIVESND.BIN` (floppy drive sounds).
2. Put the monitor ROM `tikirom-2.03w.u10` in the same folder, **renamed to `TIKI203W.ROM`**. The ROM is **not** included. You need your own copy, dumped from your own machine. See [roms/README.md](roms/README.md) for checksums.
3. Put your `.dsk` floppy images anywhere on either SD card. The first time, the core looks for `TIKI100/A.DSK` and `TIKI100/B.DSK`. After that, choose images in the disk menu (DRIVE side button, or F12 on a PS/2 keyboard).
4. Hold **C** during a hard reset to open the cores menu, and flash the core to a free slot (8–31). It shows as `TIKI-100 v<version>`.
5. Start the core from the cores menu, or with `.CORE TIKI100` in NextBASIC.

The core needs Next firmware 1.26 or later. The picture and description in the cores menu need firmware 26.11 or later.

If the picture is small in the middle of the screen, the monitor is showing the 576-line mode unscaled: set its picture format for this input to 16:9, *Fill* or *Auto fill*.

There is no way back to the Next from the core: switch the Next off and on.

More: [platform/zxnext_ks3/README.md](platform/zxnext_ks3/README.md) (disk menu, settings, keyboard tables, printing).

## Version

The version is in [`VERSION`](VERSION). The build shows it in three places:

- the Next's cores menu (`name=TIKI-100 v<version>` in `core.cfg`, set by the build);
- the title of the disk menu;
- the modem's answer to `ATI` on serial port A.

## Building from source

You need:

- **AMD Vivado** (the free edition is enough) to build for the Next KS3 (Artix-7 XC7A35T)
- **[SDCC](https://sdcc.sourceforge.net/)** for the helper and modem firmware
- **[GHDL](https://github.com/ghdl/ghdl/releases)** 6.x for simulation, and [NVC](https://github.com/nickg/nvc) for the whole-machine simulations (optional, much faster)
- **Python 3** for the scripts in `tools/` (some need Pillow)
- **[z88dk](https://z88dk.org/)** for the Tiki-100 test programs in `software/`

Build the helper firmware, then the core (5–10 minutes; `core3.bit` and `core.cfg` are written to `platform/zxnext_ks3/sdcard/machines/tiki100/`):

```powershell
./firmware/build.ps1
```

```powershell
./platform/zxnext_ks3/vivado/build.ps1 -Top tiki100_top_ks3
```

The testbenches are described in [sim/README.md](sim/README.md). For example, the graphics test:

```powershell
./sim/run_tb_video.ps1
```

## Repository layout

| Folder | Contents |
|---|---|
| [`rtl/tiki/`](rtl/tiki/) | The Tiki-100 core, platform-independent VHDL |
| [`rtl/common/`](rtl/common/) | Shared modules: Z80 CTC, DART and PIO, AY-3-8912, HDMI, on-screen text, PS/2 and others |
| [`rtl/third_party/`](rtl/third_party/) | Code by others (T80 CPU, font) under its own licences |
| [`platform/zxnext_ks3/`](platform/zxnext_ks3/) | Top level, pins, build and SD card files for the Next KS3 |
| [`firmware/`](firmware/) | C programs for the core's two extra CPUs: the helper (SD card, disk menu, printing) and the [modem](firmware/modem/) |
| [`software/`](software/) | Tiki-100 programs, each on a floppy image: [`gfxtest`](software/gfxtest/) (graphics mode test), [`raster`](software/raster/) (printer port sync test) and [`serterm`](software/serterm/) (terminal for serial port A) |
| [`sim/`](sim/) | Testbenches and run scripts |
| [`tools/`](tools/) | Helper scripts (disk images, SD card images, menu picture, PROM decoder) |
| [`docs/`](docs/) | Technical reference and hardware notes |
| [`img/`](img/) | Photos of a real Tiki-100 (source for the cores-menu picture) and of the core running on a Next |
| [`roms/`](roms/) | Put your own ROM dumps here. Ignored by git |

## Documentation

- [Technical reference](docs/technical-reference.md): the Tiki-100 hardware, how the core is built, and what has not been compared with a real machine
- [Notes on the MAME driver](docs/research/mame-tiki100.md): where MAME, the manual and the PROM differ
- [The hard disk card](docs/research/hard-disk.md)
- [Floppy drive sounds](docs/research/floppy-sound.md)
- [The ZX Spectrum Next KS3 as a platform](docs/research/zxnext-ks3.md)

## Sources and thanks

Documentation and references:

- Kontiki-100 main board schematics (Noratom 29095-1…6) and "Kontiki-100 Teknisk beskrivelse rev. C"
- [MAME](https://github.com/mamedev/mame): the `tiki100` driver by Curt Coder and Frode van der Meeren, used as the reference for the machine's behaviour
- The TIKI-100 emulator by Asbjørn Djupdal, and its hard disk emulation by Ronny Hansen (from RetroCore), used as behaviour references
- [Tiki100_MiSTer](https://github.com/knutel/Tiki100_MiSTer), the Tiki-100 core for MiSTer, used as a reference for the CTC clock, the printer port sync and the drive sounds
- [tiki100.blogspot.com](https://tiki100.blogspot.com/) for hardware notes
- [hdl-util/hdmi](https://github.com/hdl-util/hdmi), used as a reference for the HDMI data islands and InfoFrames
- [ZX Spectrum Next FPGA](https://gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA) (SpecNext Ltd) for the KS3 pins and platform details
- The AmigaNext core, whose `core.nxi` showed the menu picture format
- [ESP Update](https://github.com/Threetwosevensixseven/espupdate) by Robin Verhagen-Guest, for updating the Next's Wi-Fi module

Open source code and data used in the core:

| What | Used for | Licence |
|---|---|---|
| [T80](https://github.com/MiSTer-devel/ZX-Spectrum_MISTer) (Daniel Wallner, MikeJ, Sorgelig) | The Z80 CPU of the Tiki, the helper and the modem | BSD-style |
| [FatFs](http://elm-chan.org/fsw/ff/) (ChaN) | FAT file system in the helper firmware | FatFs licence (BSD-style) |
| [font8x8](https://github.com/dhepper/font8x8) (Daniel Hepper) | Font of the on-screen menu | Public domain |
| MAME floppy drive samples (`samples/floppy`) | Floppy drive sounds (`DRIVESND.BIN`) | CC0 1.0 |
| `zxnext_pins_issue5.xdc` from the ZX Spectrum Next FPGA project | Starting point for the pin file | GPL v3 |

Tools: [SDCC](https://sdcc.sourceforge.net/), [z88dk](https://z88dk.org/), [GHDL](https://github.com/ghdl/ghdl), [NVC](https://github.com/nickg/nvc) and AMD Vivado.

Developed with the help of Anthropic Claude.

## Licence

This project is licensed under the **GNU General Public License version 3 or later** (`GPL-3.0-or-later`), see [LICENSE](LICENSE). Source files carry an `SPDX-License-Identifier` line at the top.

Third-party code in [`rtl/third_party/`](rtl/third_party/), [`firmware/third_party/`](firmware/third_party/) and [`platform/zxnext_ks3/constraints/reference/`](platform/zxnext_ks3/constraints/reference/) keeps its own licence. All of it is GPL v3 compatible.

The Tiki-100 ROMs are copyrighted and are not distributed with this project.
