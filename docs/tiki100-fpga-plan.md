# Tiki-100 FPGA core for the ZX Spectrum Next – project summary

*Context document for continuing the project in a new Claude session. Last updated 4 December 2026.*

> **To Claude in a new session:** The user is a hobby programmer who repairs retro computers and makes YouTube videos about it. The user is new to VHDL/FPGA and has had a short introduction (entity/architecture, signals vs. variables, clocked processes = flip-flops, synthesis vs. simulation). Chat with the user in Norwegian, but **everything in the repository (docs, code, comments, messages) is written in English**. Keep the documentation (README files, this plan, `docs/research/`, `roms/README.md`) up to date continuously while working. Attach the schematics and the technical manual if needed.

---

## 1. Goal

Build an FPGA core that recreates the Norwegian **Tiki-100 (Kontiki-100, Tiki Data/Noratom 1984)** on the user's **ZX Spectrum Next KS3** (third Kickstarter, board Issue 5). As far as we know there is no Tiki-100 FPGA core yet, neither for the Next nor for MiSTer. The only emulation is software (MAME `tiki100.cpp`, Djupdal's emulator).

The project may also become a YouTube series ("Norwegian 80s computer reborn in FPGA").

## 2. Target platform: ZX Spectrum Next KS3

- **FPGA:** Xilinx **Artix-7 XC7A35T-2CSG324C**. Earlier Next models used a Spartan-6 XC6SLX16 (KS1) or an XC7A15T (KS2), and cores are NOT compatible between them.
- **Tools:** AMD **Vivado**. The free edition supports the XC7A35T. The official Next core uses Vivado 2022.2 for Issue 4/5. ISE 14.7 is only for the old Issue 2 board.
- **Resources:** approx. 33,000 logic cells and approx. 1.8 Mbit block RAM. All Tiki memory (64K RAM + 32K graphics + 8K ROM ≈ 0.85 Mbit) fits on-chip.
- **Extra cores:**
  - Placed in `c:/machines/<name>/` on the SD card, with the file `core3.bit` on the KS3 (Issue 5). `core.bit` is the name for the original Issue 2 board, which is what the multicore page describes.
  - `core.cfg` is an optional text file:
    - `name=` sets the name in the menu.
    - `resource=FILE,PAGE` loads a file (e.g. a ROM) into SRAM.
    - `userfile=SUBDIR,DESCRIPTION,PAGE,FLAGS,OFFSET` lets the user pick a file (e.g. a disk image).
    - `config=PAGE,OFFSET` writes the Next configuration into SRAM.
  - SRAM pages 0–31 can be used, but **not pages 16, 18 and 21** (used by the firmware).
  - Cores are flashed to slots 8–31. Slots 0–7 are reserved for anti-brick and the Next core, so experimenting is safe.
  - Start with **C** during hard reset (cores menu), or `.CORE NAME` in NextBASIC (8.3 name).
  - An asterisk next to the slot number means the bitstream has changed, and the menu offers an upgrade. The workflow is: build → copy → upgrade → test.
- **The user has no MiSTer.** The Next is the main platform, but the Tiki core is kept platform-independent, so a MiSTer port (Cyclone V, Quartus, `emu` top level) is a small addition later.

Details: [research/zxnext-ks3.md](research/zxnext-ks3.md)

## 3. Tiki-100 hardware – facts (from schematics 29095-1…6 and "Teknisk beskrivelse rev. C")

Where MAME or the PROM disagree with the manual, it is marked ⚠ and described in [research/mame-tiki100.md](research/mame-tiki100.md).

### CPU and clocks
- Z80A at 4 MHz, divided from an 8.00 MHz crystal (X1, U21 LS393 gives 4/2/1 MHz).
- One extra clock period on every M1 (U39, sheet 1): U39A samples M1 on the CPU clock and drives WAIT; U39B follows one clock later and presets U39A, so exactly one wait state.
- CPU access to graphics RAM is synchronised with SWCLK (U101 QD, sheet 4: 800 ns period, the CPU's turn while it is low). U127 (two J-K flip-flops, "processor interface" on sheet 4) holds VIWT until a falling and then a rising SWCLK edge have passed during the access; VIWT clears U39A. Result: 2–5 wait states per graphics RAM access (counted in simulation, 7 December 2026). Implemented in `tiki100_core` (7 December 2026).
- The CPU clock (8 MHz crystal X1) and the video clock (20 MHz crystal X100) are separate, so the phase between them is arbitrary.
- Memory decoding through PROM U4 (53LS140). 64K RAM = 8 × 64K×1 DRAM.
- ROM: U10 plus an extra 28-pin socket (U9). ⚠ The ROM images are 8 KB (2764), not 4 KB (2732A).

### System register, I/O 1C–1F (cleared on reset)
| Bit | Name | Active | Function |
|---|---|---|---|
| 7 | LMP1 | low | Lamp (⚠ manual: "GRAFIKK", MAME: LOCK) |
| 6 | MOTON | high | Floppy motor |
| 5 | LMP0 | low | Lamp (⚠ manual: "LOCK", MAME: GRAFIKK) |
| 4 | SDEN | high | Single density |
| 3 | VIRE | high | Graphics RAM enable |
| 2 | ROME | low | EPROM enable |
| 1 | DRIS1 | high | Floppy drive 1 |
| 0 | DRIS0 | high | Floppy drive 0 |

### Address map (from PROM U4)
| VIRE | ROME (bit 2) | 0000–3FFF | 4000–7FFF | 8000–BFFF | C000–FFFF |
|---|---|---|---|---|---|
| 0 | 0 | EPROM | RAM | RAM | RAM |
| 0 | 1 | RAM | RAM | RAM | RAM |
| 1 | 0 | EPROM | GFX | GFX | RAM |
| 1 | 1 | GFX | GFX | RAM | RAM |

⚠ The manual's table says VIRE=1/ROME=0 gives graphics in 0–32K and VIRE=1/ROME=1 is reserved. The decoded PROM (above) is authoritative.

At start-up the monitor program copies itself to the top of RAM (F000 and up) and disables the EPROM.

### I/O map (A4–A2 select the device; A7–A5 must be 0: U3 is enabled by A7 OR A6 and by A5, sheet 1)
| Addr | R/W | Function |
|---|---|---|
| 00–03 | read | Keyboard, one column per read (counter U21, mux 74159 U26) |
| 00–03 | write | Reset the column counter |
| 04/05 | r/w | Z80 DART (U28) channel A/B data |
| 06/07 | r/w | DART channel A/B status/control |
| 08/09 | r/w | Z80 PIO (U30) port A/B data: A = printer data, B = printer status/strobe and cassette (MAME: PB0 STRB, PB4 ACK, PB5 BUSY, PB6 no paper, PB7 tape in, PB6 out = tape out) |
| 0A/0B | r/w | PIO A/B control |
| 0C–0F | write | Graphics mode register |
| 10 | r/w | FDC FD1767 (U29) status/command |
| 11/12/13 | r/w | FDC track/sector/data |
| 14–15 | write | Graphics colour register |
| 16 | write | AY-3-8912 register select |
| 17 | r/w | AY-3-8912 data (port A = scroll register) |
| 18–1B | r/w | Z80 CTC (U27) channels 0–3 |
| 1C–1F | write | System register |

### Graphics
- 32 kB graphics RAM organised as 16K × 16 bit (4 × 4416 DRAM). 128 bytes per line, 256 lines. Byte 0 is top left, byte 127 top right, byte 128 starts line 2.
- CPU address: A1–A6 is the horizontal word (64 per line), A7–A14 is the line, A0 selects the byte (WE0/WE1, OE0/OE1).
- **Mode register (0C):**
  - bit 7 = write colour
  - bit 6 unused
  - bits 5–4 = mode (corrected after MAME): 00 = hold previous colour, 01 = 2 colours/1024 dots, 10 = 4 colours/512, 11 = 16 colours/256
  - bits 3–0 = palette entry
- **Colour register (14):** RRRGGGBB (bits 7–5 red, 4–2 green, 1–0 blue), i.e. 256 possible colours. ⚠ Stored inverted in the palette.
- **Palette:** 16 × 8 bit (S189 U110/U111). Written at the end of HBLANK (MRAMW), repeated every line while bit 7 of the mode register is 1. This allows one colour change per line. Software must clear bit 7, set the colour, then set entry + bit 7.
- **Scroll:** 8-bit value from AY-3-8912 port A (SCR0–7). It is added to the line address (U157/U158) **for both video and CPU access**.
- **Timing:**
  - The 20 MHz crystal X100 is the dot clock.
  - A 16-bit word is read every 16th pulse, and the CPU gets access every 8th.
  - Line 64 µs = 80 words × 16 dots: 64 active + 16 blanking. HBLANK approx. 13 µs, HSYNC 4.8 µs (= 6 words).
  - VBLANK 3.6 ms, active picture 16.4 ms. That is approx. 312 lines, 50 Hz PAL.
- **Pixel shifter:**
  - Shift registers U102 (LS166) and U103/U104 (LS194) shift "downwards" (LSB first).
  - U189 (LS253) selects the shift clock depending on the mode.
  - Hold register U106 provides the 4-bit palette address. ⚠ According to MAME it latches the 4 lowest bits of the shift register, so in 2- and 4-colour mode the high palette bits are the *next* dots.
- **Video output:** analogue RGB 0.3–1.0 V (resistor DAC R114–R128) with sync on all colours. DIN 0 is TTL RGB using the top bit (8 colours), DIN 1 is full RGB. There is also a PAL encoder (LM1886/LM1889) and a UHF modulator.

### Other circuits
- **Sound:** AY-3-8912 (U121) via buffer U45. BDIR/BC1 come from IORD/IOWR/VIP2 (U161). The output goes via R139/U164 to the speaker and phono.
- **Floppy:**
  - FD1767 controller.
  - Data separation via 9216B (U40), LS174, LS153.
  - Drive interface LS240 (U31).
  - Formats: 90k, 200k, 400k and 800k. Default is 40 tracks.
- **Serial:** Z80 DART with 75188/75189 drivers. Baud rate from the CTC (BAR0–2).
- **Parallel/cassette:** Z80 PIO, cassette interface LM393 (U41).
- **Keyboard:** matrix of 8 rows (R0–R7) × 12 columns (C1–C12), see sheet 6. Lamps GRAFIKK and LOCK.
- **Expansion bus:** 50-pin connectors P7/P10/P12 with the full CPU bus, video addresses and sync.

## 4. What has been built

| File | Status |
|---|---|
| `rtl/tiki/tiki_video.vhd` | Graphics subsystem, corrected against MAME. See [rtl/tiki/README.md](../rtl/tiki/README.md) |
| `sim/tb/tb_tiki_video.vhd` | Self-checking testbench, all four modes match a MAME-based reference model dot for dot. See [sim/README.md](../sim/README.md) |
| `rtl/tiki/tiki100_core.vhd` | The machine: T80, RAM, ROM port, memory decoder, system register, I/O decoding, keyboard columns, AY register file. Boots the monitor in simulation |
| `rtl/tiki/tiki_memdec.vhd` | PROM U4 as a 64 × 4 table |
| `rtl/third_party/t80/` | T80 v351 (BSD-style), see `SOURCE.md` |
| `sim/tb/tb_tiki100_core.vhd` | Boot testbench: loads the ROM, runs, saves screenshots and a PC/system register trace |
| `tools/decode_prom.py` | Decodes PROM U4 into the memory map, and can emit it as a VHDL constant |
| `tools/ppm2png.py` | Converts testbench frames to PNG |
| `platform/zxnext_ks3/constraints/reference/zxnext_pins_issue5.xdc` | Official KS3 pin file (GPL v3) |
| `platform/zxnext_ks3/constraints/tiki100_ks3.xdc` | Our pin file: only the ports we use, copied from the reference |
| `platform/zxnext_ks3/rtl/ks3_vga_ddr.vhd` | KS3 DDR VGA output (ODDRs, as in the Next top level) |
| `platform/zxnext_ks3/rtl/ks3_hdmi_out.vhd` | KS3 HDMI output (DVI signalling, no audio yet), ODDR or OSERDESE2 serializer |
| `platform/zxnext_ks3/rtl/tiki100_top_ks3.vhd`, `constraints/tiki100_top_ks3.xdc` | The Tiki-100 core on the KS3: clocks, ROM loader from SRAM, 1440×576 VGA/HDMI |
| `rtl/tiki/tiki_video_hd.vhd`, `sim/tb/tb_tiki_video_hd.vhd` | HDMI/VGA picture (1440 × 576 or 1280 × 720) from graphics RAM, and its self-checking testbench |
| `rtl/common/tmds_encoder.vhd`, `sim/tb/tb_tmds_encoder.vhd` | Own TMDS encoder (from the DVI spec) and its self-checking testbench |
| `platform/zxnext_ks3/rtl/ks3_hello_top.vhd` | "Hello world": 720×576@50 test picture on VGA and HDMI. Runs on the KS3 |
| `platform/zxnext_ks3/vivado/build.tcl`, `build.ps1` | Scripted non-project Vivado build → `vivado/build/<top>/core3.bit`, also copied to `sdcard/machines/tiki100/` |
| `platform/zxnext_ks3/sdcard/machines/tiki100/core.cfg`, `core.nxi` | Name, maker, year and the picture for the cores menu (firmware 26.11) |
| `tools/mknxi.py`, `tools/make_core_picture.py` | Make the `core.nxi` menu picture (258 × 108) |
| `roms/` | `tikirom-2.03w.u10` and `53ls140.u4` (local only, ignored by git) |

Tools installed on the user's PC: GHDL 6.1.0 (in `%LOCALAPPDATA%\Programs\ghdl`, on the user PATH), Python 3.12. Vivado 2026.1 (Artix-7 only, free Basic Tier licence valid to 4 December 2027) in `C:\AMDDesignTools\2026.1`. `build.ps1` finds it there.

## 5. Open questions / assumptions to verify

1. ✅ **Bit order:** MAME confirms that A0=0 is the left half and that the word is shifted out LSB first.
2. ✅ **Hold register U106:** implemented as in MAME (4 lowest bits of the shift register, mode bits 00 = hold, 01 = 2 colours, 10 = 4 colours, 11 = 16 colours, palette stored inverted).
3. **HSYNC/VSYNC placement** within the blanking period. The manual mentions "65 line periods", while 3.6 ms VBLANK is approx. 56 lines. Must be read from U113–U115/U149–U150 or measured on a real machine.
4. ✅ **Mode 10:** according to MAME this is 4 colours / 512. Should still be checked against pages 1.30–1.31 of the manual.
5. ✅ **Next KS3 pins:** `zxnext_pins_issue5.xdc` is in `platform/zxnext_ks3/constraints/reference/`. Note that the VGA output uses DDR (4 pins per colour), see [research/zxnext-ks3.md](research/zxnext-ks3.md).
6. ✅ **ROM dump:** `roms/tikirom-2.03w.u10` (8 KB, monitor v2.03 W, 1985-02-25) matches MAME. `roms/53ls140.u4` has a different CRC than the MAME dump but gives a sensible memory map. See [roms/README.md](../roms/README.md).
7. Whether the user has a monitor that accepts **15 kHz RGB** (e.g. 1084S/SCART). If so, the first test can skip the line doubler. Asked, not yet answered.
8. **Lamp bits** in the system register: the manual and MAME disagree on which of bit 5/7 is GRAFIKK vs. LOCK. Check sheet 1 of the schematics.

## 6. Architecture principles (decided)

- **Platform-independent Tiki core** (CPU, memory, video, I/O, keyboard) in `rtl/tiki/`, with thin top levels per platform in `platform/` (Next now, maybe MiSTer later). Plain VHDL only, no vendor primitives in the core.
- **The core is faithful to the original.** Optional adaptations live in separate modules *after* the core: display mode (colour / black and white / green / amber), a colour curve imitating the resistor DAC, "digital" 8 colours, scanlines, 15/31 kHz and CPU turbo.
- **Configuration** through `core.cfg` (`config=`), hotkeys or a simple menu in the core. Build parameters are set with generics.
- **ROMs** are never committed or built into the bitstream. They are loaded from the SD card with `resource=`.
- **Licence:** GPL-3.0-or-later (decided 4 December 2026). `LICENSE` is in the root and every source file has an SPDX line. Third-party code must be GPL v3 compatible.
- **Language:** everything in the repository is English (decided 4 December 2026).
- **Reuse existing HDL where possible:** T80 (Z80), an AY-3-8910 implementation, CTC/DART/PIO implementations. See [rtl/third_party/README.md](../rtl/third_party/README.md).

## 7. Plan / milestones

1. ✅ Video module + testbench
2. ✅ Run the testbench (GHDL 6.1.0) and fix errors. The video is corrected against MAME. The testbench checks all four modes dot for dot against a reference model (`sim/run_tb_video.ps1`)
3. ✅ Install Vivado, build a minimal "hello world" core (test picture on VGA) from the KS3 `.xdc`, and verify the whole chain Vivado → `c:/machines/tiki100/core3.bit` → C menu → screen. **Bitstream built on 5 December 2026** (`ks3_hello_top`, VGA + HDMI 720×576@50, WNS +3.6 ns, 250 LUTs). **Runs on the user's KS3 (5 December 2026)** after shortening the Vivado 2026.1 `.bit` header (see `platform/zxnext_ks3/README.md`)
4. ✅ Video for modern screens. **Decided 5 December 2026:** instead of a line doubler, `rtl/tiki/tiki_video_hd.vhd` draws the picture from graphics RAM (used as a frame buffer) at a standard HDMI timing, on VGA and HDMI, 1:1 horizontally. First 1280 × 720; on the user's monitor the picture came out small, because the monitor shows 720p unscaled in the middle of its 1080p panel. **Changed 5 December 2026** to 1440 × 576, 50 Hz (the Next's own 576-line timing with twice the pixels per line), which monitors scale to the full screen: 1024 × 512 picture (every line twice) with a border on all sides, as the user asked; mid-frame palette effects may be a few lines off. Verified pixel for pixel in simulation (`sim/run_tb_video_hd.ps1`). VGA checked on an LCD monitor (6 December 2026). A 15 kHz RGB output for CRTs such as the Commodore 1084 (the core's native Tiki timing on the VGA pins with composite sync, chosen by a setting) is planned for later (user's decision, 6 December 2026)
5. ✅ Top level: T80 + ROM (loaded via `resource=` in `core.cfg`) + 64K RAM + memory map (PROM table) / system register + video. Milestone: the monitor ROM starts and shows its start-up screen. **Reached in simulation on 5 December 2026** (`rtl/tiki/tiki100_core.vhd`, `sim/run_tb_core.ps1`): the banner appears after 2 s. The monitor then turns on the floppy motor and waits. **On the Next:** `platform/zxnext_ks3/rtl/tiki100_top_ks3.vhd` (ROM loaded from SRAM via `resource=`, HDMI/VGA video) **runs on the user's KS3 (5 December 2026):** the banner appears and, after the floppy timeout, the prompt to insert a floppy. Milestone 5 is reached on real hardware
6. 🔶 AY-3-8912 (sound + scroll), CTC, keyboard matrix. **AY written and checked in simulation 7 December 2026** (`rtl/common/ay8912.vhd`, `sim/run_tb_ay.ps1`); on the Next through a delta-sigma DAC to the audio jack and the internal speaker; beeps and game sound effects work on the board (7 December 2026), music not yet tried. (Next keyboard → Tiki matrix). **Keyboard done in simulation 5 December 2026** (`platform/zxnext_ks3/rtl/ks3_membrane.vhd`, `ks3_tiki_keymap.vhd`, `sim/run_tb_keyboard.ps1`): what is printed on the Next key is what the Tiki gets, EXTEND = CTRL, EXTEND + digits = F-keys.
   - **First board test (5 December 2026): no key had any effect.** Cause: the core had no CTC and no interrupts. The monitor reads the keyboard only in its 62.5 Hz CTC interrupt (channel 3: timer /256, time constant 125), so it never looked at the keys (0 keyboard reads in 3 s of simulation). **CTC added 6 December 2026** (`rtl/common/z80_ctc.vhd`, `sim/run_tb_ctc.ps1`): now about 190 keyboard reads per 250 ms in simulation. **The keyboard works on the board (6 December 2026).**
   - ✅ **PS/2 keyboard** (planned 5 December 2026; **built and checked in simulation 6 December 2026**, `sim/run_tb_ps2.ps1`; **works on the board (10 December 2026)**, the Norwegian keys and F11 / F12 included), alongside the Next keyboard. Both can be used at the same time.
     - **Pins:** `ps2_clk_io`/`ps2_data_io` (N5/N6) and `ps2_pin6_io`/`ps2_pin2_io` (L6/M6, the second device on a Y-splitter). The Next swaps keyboard and mouse between the two pairs with a setting (`zxn_ps2_mode`), so we run a receiver on **both** pairs and take key codes from either. A mouse is safe to have plugged in: it sends nothing until it is told to start.
     - **`rtl/common/ps2_rx.vhd`** (platform-independent): filters the PS/2 clock (synchroniser and glitch filter), reads 11-bit frames (start, 8 data bits LSB first, odd parity, stop), drops frames with a bad parity or stop bit, and restarts after a timeout so a lost bit cannot shift every frame after it.
     - **`rtl/tiki/tiki_ps2_keymap.vhd`** (platform-independent, also usable on MiSTer later): scan code set 2, handling the `E0` prefix (extended keys) and `F0` (release). A press sets and a release clears one bit in a 96-bit Tiki matrix register. All keys are released on the keyboard's power-on code (`AA`) and on a receive error.
     - **Positional mapping**, as in MAME: each PC key gives the Tiki key in the same place. The Tiki's layout is the Norwegian one, so on a **Norwegian PC keyboard** the legends match almost everywhere (1 ! … 0 = + ?, å æ ø, ' *, < >). Ctrl = CTRL, Shift = SHIFT, Alt = GRAFIKK, Caps Lock = LOCK, Esc = BRYT, Backspace = SLETT, Delete = ANGRE, Insert = UTVID, Tab = HTAB, Home = HJEM, Page Up/Down = SIDEOPP/SIDENED, arrows, F1–F6. The PS/2 keyboard also gives the Tiki's **numeric keypad** (0–9 . + - * / Enter), which the Next keyboard lacks. Tiki keys with no PC key (MAME leaves them unmapped): HJELP, VTAB, keypad % and =; on F7, F8, F9 and F10.
     - **Combined:** `tiki_keys = Next keyboard OR PS/2 keyboard`.
     - **Test:** `sim/tb/tb_ps2_keyboard.vhd` with a PS/2 device model sending real frames at about 12 kHz: presses and releases of normal and `E0` keys, several keys held at once, a frame with bad parity (ignored), and a broken frame followed by a good one (the timeout recovers).
     - **Later (optional):** send commands to the keyboard to light its Caps Lock LED from the Tiki's LOCK lamp. That needs the PS/2 transmit side and is not needed for typing.
     - **To check with the user:** whether a PS/2 keyboard (Norwegian layout?) is available. Many USB keyboards also work through a passive USB-to-PS/2 adapter
7. ✅ Floppy: simplified FD1767 with disk images read straight from an SD card. **Wanted by the user (5 December 2026):** pick images from the **external** SD card (or choose the card), not only from `c:/machines/<core>/` on the internal card as the C64 core does with `userfile=`. Once the core runs, the Next firmware is gone, so the core needs its own SD access anyway: SPI driver, FAT32 reader and a small on-screen menu (opened with a key) to choose card, folder and image for drive A/B, and to swap disks while running. The FPGA has two SD chip selects on one SPI bus (`sd_cs0_n_o`, `sd_cs1_n_o`); which one is the external slot on the KS3 must be checked on the board. Likely design: a small helper CPU with our own firmware in block RAM for FAT32 and the menu, and the FD1767 reading/writing sectors through it. `userfile=` remains a possible first step
   - **Design (6 December 2026).** The FD1767 is modelled at sector level, not bit level: no MFM encoding, the sector data comes straight from a disk image in memory.
     - **Facts:** FDC at I/O 10–13 (status/command, track, sector, data), 1 MHz clock (8 MHz / 8), INTRQ and DRQ not connected (the software polls the status register). System register: bits 0/1 select drive 0/1, bit 4 SDEN (1 = single density), bit 6 motor on. Side select is bit 1 of the read/write sector, read address and write track commands (the FD1797 "U" flag, as in MAME).
     - **Image files:** plain sector dumps, as used by MAME and the Tiki-100 emulator: byte offset = ((track × sides + side) × sectors per track + sector − 1) × sector size. Sizes: 90K (40 × 1 × 18 × 128, single density), 200K (40 × 1 × 10 × 512), 360K (40 × 2 × 9 × 512), 400K (40 × 2 × 10 × 512), 800K (80 × 2 × 10 × 512), all others double density. The geometry follows from the file size. The drive is taken to have the same number of tracks as the image (no double stepping), as in the Tiki-100 emulator.
     - **`rtl/tiki/tiki_fdc.vhd`:** all type I–IV commands. Step rates and head settle at the 1 MHz clock, index pulses at 300 rpm while the motor runs, data bytes at the real rate (32 µs double density, 64 µs single density) but without waiting for the sector to come round. A sector that is not there (wrong density, side 1 of a one-sided disk, sector number too high) gives "record not found" after 5 index pulses, as on the chip. No "lost data": the controller waits for the CPU. Write track (formatting) fills the track's sectors with the data byte from the format stream. Read track returns nothing.
     - **Image memory:** the controller reads and writes the image through a simple byte port (address, read/write, ready). On the Next that is the SRAM, which is free once the ROM has been copied.
     - **Step 1:** controller + self-checking testbench, then a boot test in simulation with a real image (the user's images in `c:/code/Tiki-100-emulator/src/plater/`, never committed). ✅ **Done 6 December 2026:** `sim/run_tb_fdc.ps1` passes, and the whole core boots TIKO (`tiko_kjerne_v4.01.dsk`, 400K) to its menu after about 7 s of machine time.
     - ~~Step 2: drive A from an image loaded with `userfile=`~~ **Dropped 6 December 2026:** `userfile=` loads only into SRAM pages 0–31 (the first 512K, with 16, 18 and 21 taken by the firmware), so the largest free run is 240K and the usual 400K images do not fit. The firmware also gives the core no file size. Agreed with the user to go straight to step 3.
     - **Step 3:** our own SD card access (helper CPU, FAT32, on-screen menu): any image size, either card, both drives, written back to the card. **Design (6 December 2026), to be reviewed by the user:**

       | Part | What |
       |---|---|
       | Images in SRAM | When an image is chosen, the whole file is copied from the SD card into the 4 MB SRAM (IS61WV204816; the ROM loader is done with it after start-up): drive A at 128K, drive B at 1M. The FDC reads and writes the SRAM through its byte port, unchanged, so its timing never depends on the card. |
       | Write-back | Every FDC write marks the 512-byte block of the image it hit in a "dirty" bitmap (one block RAM). When the FDC has been idle for about 1 second, and before an image is ejected or swapped, the helper writes the dirty blocks back into the file. Power-off within about 1 s of a write can lose that write (as with a real disk being written). |
       | Helper CPU | A second T80 at 20 MHz, separate from the Tiki, with 32K of program and data in block RAM (8 of the 16 free block RAMs). Its program (firmware) is built from C with SDCC and baked into the bitstream. |
       | Firmware | SPI SD driver (SD, SDHC, SDXC in SPI mode, both chip selects), [FatFs](http://elm-chan.org/fsw/ff/) for FAT16/FAT32 with long file names (licence: BSD-style, GPL-compatible), the menu, the write-back loop, and a settings file on the SD card that remembers the last images so they are inserted again at power-on. |
       | Helper I/O | SPI port (data, busy, chip select 0/1, 400 kHz for start-up and 10 MHz after), SRAM window (address register + data port with auto-increment, sharing the SRAM with the FDC, FDC first), dirty bitmap read/clear, drive registers (size, start address, write protect per drive), on-screen text buffer, the Tiki key matrix and the menu button, Tiki pause and reset, and a millisecond timer. |
       | On-screen menu | Drawn over the HDMI/VGA picture by `tiki_video_hd`: a text window (for example 48 × 20 characters of 8 × 8 dots, shown at 2×) from a text buffer the helper writes, with a public domain 8 × 8 font. The Tiki is paused while the menu is open and its keyboard is taken by the menu. |
       | Opening the menu | One of the Next's side buttons (the NMI buttons, pins T9 and T8), and F12 on a PS/2 keyboard. |
       | Menu | Choose the card (0 or 1; which one is the external slot is checked on the board), browse folders, pick a `.dsk` for drive A or B (the size must be one of the five image sizes), eject, write protect, reset the Tiki. |
       | Testing | The helper and its firmware run in simulation with a model of an SD card in SPI mode that serves a FAT32 card image file (made by a small Python script from a folder). Checks: card start-up, directory listing, mounting an image, a Tiki write coming back into the file. Then on the board. |

       **Changed 6 December 2026 (agreed with the user):** FatFs compiles to 23 KB of Z80 code with long file names, too much for 32K of block RAM. The helper's program and data now live in the **SRAM** instead, loaded by the Next firmware from `machines/tiki100/TIKIHELP.BIN` with `resource=` (like the ROM). Only about 3 block RAMs are added (text buffer, font, dirty bitmap). A small SRAM arbiter shares the SRAM: ROM loader at start-up, then the helper first and the FDC second.

       | SRAM (byte address) | Use |
       |---|---|
       | 000000–001FFF | Tiki ROM (`resource=TIKI203W.ROM,0`), copied into the core at start-up |
       | 004000–00FFFF | Helper program and data, 48K (`resource=TIKIHELP.BIN,1`): helper addresses 0000–BFFF |
       | any 16K page | Helper addresses C000–FFFF: a window onto any SRAM page (bank register), used to copy images |
       | 100000–1C7FFF | Drive A image (up to 800K) |
       | 200000–2C7FFF | Drive B image (up to 800K) |

       Helper I/O ports: 00 SPI data (write starts a transfer), 01 SPI status / chip selects, 02 SPI clock divider, 08 window page, 10–13 drive A size and write protect, 14–17 drive B, 18 FDC write counter, 20–22 dirty bitmap (index, read-and-clear with auto-increment), 30–31 millisecond timer, 40 Tiki pause / reset, 70–75 hard disk requests and sector buffer (hardware version 2), FE hardware version, FF debug character (printed in simulation).

       ~~Resource estimate: about 11 more block RAMs (8 helper, 1 text buffer, 1 font, 1 dirty bitmap), 45 of 50 in all. If that gets tight, the Tiki's 64K main RAM can move from block RAM to the SRAM.~~

       Order of work: (a) ✅ SPI SD card model + SPI port, tested (6 December 2026); (b) ✅ helper CPU and the SRAM window with the FDC sharing it, firmware that mounts a fixed file, boot TIKO in simulation from the card image (6 December 2026: `TIKI100/A.DSK` and `B.DSK` mounted from a FAT16 card image, TIKO boots to its menu; built for the KS3, 25% of the LUTs, timing met); (c) ✅ write-back (6 December 2026: firmware version 2; a Tiki write reaches the image file on the card in simulation, and on the board creating, renaming and deleting files in TIKO is kept after power-off); (d) ✅ on-screen menu and keyboard (6 December 2026, firmware version 3; works on the board: menu from the side button, images chosen for both drives, eject, close, reset);

       **Menu design (6 December 2026):**

       | Part | What |
       |---|---|
       | Opening | The DRIVE side button (DivMMC, pin T9) or F12 on a PS/2 keyboard. The Tiki is paused while the menu is open and sees no keys from it. **Added 7 December 2026:** the NMI side button (Multiface, pin T8) or F11 opens a key help page (helper port 6C bit 1). |
       | Picture | A text window of 48 × 24 characters (8 × 8 font shown at 2×, so 768 × 384 pixels) over the middle of the HDMI/VGA picture: white on blue, a highlighted line for the cursor. `rtl/common/osd_text.vhd` draws it from a text buffer (dual-clock block RAM, written by the helper) and a font ROM; the top level mixes it into the picture after `tiki_video_hd`. Font: font8x8 by Daniel Hepper (public domain). |
       | Keys | The helper reads the Tiki key matrix (Next and PS/2 keyboards together): cursor up/down, RETUR to choose, BRYT (BREAK / Esc) to go back, letters as shortcuts. |
       | Two cards | FatFs with two volumes: `0:` is SD card 0, `1:` is SD card 1, both mounted if present, so images can come from either card. |
       | Main screen | Drive A and B with the image name; choose an image (file browser), eject, write protect on/off, reset the Tiki, close the menu. |
       | File browser | Folders and `.dsk` files of the five valid sizes, scrolling list, `..` to go up. Not sorted at first (FAT order). |
       | Changing an image | The old image's dirty blocks are written back first, then the new file is copied into the SRAM. |
       | Settings | `TIKI100/TIKI100.CFG` on the card the helper started from: the last image path for A and B. Read at start-up (falling back to `TIKI100/A.DSK` / `B.DSK`), written when an image is changed. |
       | Helper I/O | 50/51 text address, 52 text data (auto-increment), 53 bit 0 = show the window; 60–6B the Tiki key matrix (column 0–11, 1 = pressed); 6C bit 0 = menu button or F12; 40 bit 2 = keys go to the helper only. |
       | Testing | `osd_text` with a self-checking testbench (pixels against a model); the menu firmware in `tb_ks3_system` with keys pressed by the testbench and the text buffer printed as text. | (e) on the board; (f) ✅ settings file (with the menu).
8. 🟡 DART/PIO, optional display modes and configuration. **PIO and printer port sync built (8 December 2026) and working on the board (8 December 2026)**: `rtl/common/z80_pio.vhd` (bit mode with MAME's interrupt timing, daisy chain after the CTC), the sync on port A with a menu setting (Settings → Printer port sync, default on, `SYNC=` in `TIKI100.CFG`), VSYNC moved to lines 275–278 starting at dot 1024 as in the MiSTer core, and (since 8 December 2026) an HDMI/VGA line doubler locked to the Tiki's frame, so per-line palette, mode and scroll changes show exactly as on the machine. Test program `software/raster` (RASTER.COM); `sim/run_tb_raster.ps1` checks the whole chain in simulation. "The Hollow" runs as on the original on the board (9 December 2026), after four fixes found with it: the CTC at 4 MHz, the printer port's HSYNC active low (/HSYNC, as on the expansion port) and delayed 48 dots, and the palette write at the end of HBLANK. **DART built (10 December 2026)**: `rtl/common/z80_dart.vhd`, in the daisy chain CTC → DART → PIO; channel A goes to the Next's ESP Wi-Fi module (`ks3_esp_uart`, 115200 baud), channel B is not connected. Test program `software/serterm` (SERTERM.COM). **Works on the board (10 December 2026):** `AT` gives `OK`, BRYT leaves the program. Modem emulation: item 14. **Printer port sync (wanted, 7 December 2026):** the Darklite demos ("Tiki Tiki Ta", "The Hollow") need a hardware modification: a cable from the video expansion port to the printer port, putting VSYNC on PIO port A bit 0 and HSYNC on bit 1. The demos put port A in bit mode (mode 3), wait for VSYNC and take a PIO interrupt on every line (The Hollow: interrupt control word 97, mask FD, bit 1 low; the expansion port's HSYNC is /HSYNC, active low, so the interrupt comes at the start of HSYNC) to change the palette per line. The MiSTer core (github.com/knutel/Tiki100_MiSTer, GPL-2.0-or-later) has this as an option "Printer port sync". Needs a Z80 PIO with mode 3 and interrupts, in the daisy chain CTC → DART → PIO, and palette changes timed to the line
9. ⬜ (Optional) MiSTer port. Not planned now: a Tiki-100 MiSTer core already exists (knutel/Tiki100_MiSTer)
10. ✅ Hard disk: built, simulated and working on the board (7 December 2026). TIKO 4.01 boots from TIKIEMUL's `HD0.dsk` in simulation; see "As built" in [research/hard-disk.md](research/hard-disk.md). The I/O decoding now includes A7-A5. The WD1010 Winchester controller on ports 20-27 (an expansion card on the real machine). The monitor ROM already has the driver and boots from it (drive 4). 8 MB images (256 cylinders × 2 heads × 16 sectors × 512 bytes), two drives, served sector by sector from the SD card by the helper. Researched 7 December 2026: [research/hard-disk.md](research/hard-disk.md). Found at the same time: the core decodes only A4-A2 for I/O, so ports 20-3F alias 00-1F; the real board (and MAME) also decode A7-A5 (fixed 7 December 2026)
11. ✅ Wait states: one per M1 cycle and the VIWT graphics RAM wait states, from schematic sheets 1 and 4 (7 December 2026). Without them the core ran too fast, which matters for software timed by counting instructions
12. ✅ HDMI audio (7 December 2026): `rtl/common/hdmi_tx.vhd` sends data islands with 48 kHz audio and the AVI / audio InfoFrames (HDMI mode, CEA mode 29); self-checking testbench passes. Works on the board (8 December 2026)
13. ✅ Floppy drive sounds (built and simulated 7 December 2026, working on the board 8 December 2026): MAME's CC0 5.25" drive samples (motor start/run/stop, step, seek) played from SRAM (`resource=DRIVESND.BIN`), driven by motor, disk-in and step events from `tiki_fdc`, mixed into the jack and HDMI. Optional: on/off in the menu's config page, default on. Plan: [research/floppy-sound.md](research/floppy-sound.md)
14. ✅ Modem emulation (**done for now, version 0.9.0, 11 December 2026: works on the board**, telehack.com connects; a long continuous stream can overflow the 32 KB ESP buffer with the Next's old ESP firmware 1.2.0.0, see [Better BBS support](../firmware/modem/README.md#better-bbs-support-updating-the-esps-firmware) for updating the ESP. Wanted 10 December 2026; **built and checked in simulation 10 December 2026**: its own CPU `platform/zxnext_ks3/rtl/ks3_modem.vhd`, a T80 with 16 KB block RAM, running `firmware/modem` in C; the ESP in normal mode, not transparent, so a lost connection gives `NO CARRIER`; commands in [firmware/modem/README.md](../firmware/modem/README.md); `sim/run_tb_modem.ps1`; not yet tried on the board). Wanted: make serial port A act like a Hayes modem on top of the ESP Wi-Fi module, so Tiki terminal software (Kermit and others) can call telnet BBSs with no changes: `ATDT host:port` (or `ATD`) opens a TCP connection, `CONNECT 9600` / `NO CARRIER` / `OK` / `ERROR` results, `+++` with guard time back to command mode, `ATH` hangs up, `ATO` returns online, `ATE`, `ATV`, `ATQ`, `ATZ`, and DCD on the DART following the connection (instead of always active). Probably in the KS3 platform, between the DART's byte port and `ks3_esp_uart`: either an FPGA state machine that drives the ESP's AT firmware (`AT+CIPSTART`, transparent mode `AT+CIPMODE=1` / `AT+CIPSEND`, `+++` and `AT+CIPCLOSE` towards the ESP), or the helper CPU doing the same in software. Telnet option negotiation (IAC bytes) should be answered or stripped. Same idea as the Next's own modem tools and the WiFi232 modems. Today the ESP's AT commands work directly from `software/serterm` (tried on the board 10 December 2026: `AT` gives `OK`).

## 8. Sources and references

- Kontiki-100 main board schematics, Noratom 29095-1 to -6 (1983): CPU/memory, I/O, video RAM/address mux, video scan/pixel shifter, connectors/modulator, keyboard/power supply. See [hardware/README.md](hardware/README.md).
- "Kontiki-100 Teknisk beskrivelse rev. C" (144 pages, PDF owned by the user). Key pages: 1.5–1.6 (CPU, system register, address map), 1.9 (I/O map), 1.28–1.35 (graphics).
- The MAME driver `tiki100.cpp` is the reference for behaviour.
- tiki100.blogspot.com: hardware notes (scroll affects CPU access, palette per line).
- specnext.com/multicore: how extra cores are installed.
- Source code of the ZX Spectrum Next core (gitlab.com/SpectrumNext/ZX_Spectrum_Next_FPGA): KS3 pins (`.xdc`), top level, AY.
