# Floppy drive sound emulation (plan)

Plan, 7 December 2026. **Built the same day**, see "As built" at the end.

Goal: the Tiki's floppy drives make their real noises, mixed into the sound on the audio jack and on HDMI:
- the motor starting, running and stopping;
- a click for each head step;
- the buzz of a seek.

The drive sound is optional: on or off in the menu's config page, on by default.

## Sources

- **MAME's drive samples:** `samples/floppy/525_*.wav` in the MAME source tree, mono, 44.1 kHz.
  - `samples/README.md` licenses the sample files under **CC0 1.0** (no attribution needed), so converted samples may be stored in this repo and on the SD card.
- **MAME's playback rules:** `src/devices/sound/drivesound.cpp` (`floppy_sound_device`, BSD-3-Clause), with the sample set in `samples/floppy.xml`. A behaviour reference only.
- **The Tiki-100 MiSTer core** (github.com/knutel/Tiki100_MiSTer, GPL-2.0-or-later) already does this in `rtl/tiki100_drive_sound.sv`, after MAME. Its approach is summarised below; we write our own code.

## The samples

The 5.25" set, as MAME and the MiSTer core use it:

| Sample | Use | Length |
|---|---|---|
| `525_spin_start_empty` / `525_spin_start_loaded` | motor starting, without / with a disk | 0.13 / 0.20 s |
| `525_spin_empty` / `525_spin_loaded` | motor running (looped) | 0.10 / 0.20 s |
| `525_spin_end` | motor stopping | 0.10 s |
| `525_step_1_1` | one head step | 0.075 s |
| `525_seek_6ms`, `525_seek_12ms`, `525_seek_20ms` | a seek at about that step rate (looped) | 0.17–0.34 s |

`525_seek_2ms` exists but is not used for 5.25" drives.

The MiSTer core:
- resamples them to 25 kHz;
- scales them with one common gain to a peak of 480;
- stores them as 10-bit signed values. That is 39,186 samples, about 49 KB of block RAM, filled from a hex file at build time.

## Playback rules (MAME, as the MiSTer core does it)

**Spindle**, a small state machine (quiet, start, run, end):
- The motor turning on starts the "start" sample 10 ms later. It is the empty or loaded version, depending on whether a disk is in.
- After "start", the "run" sample loops while the motor is on.
- The motor turning off plays "end" at once.
- If the motor comes back on during "end", "start" plays again.

**Head:**
- A step while no step sound is playing plays the step sample.
- A step that comes while the previous step sound is still playing is a **seek**. The seek sample is picked by the time since the previous step:
  - up to 9 ms: the 6 ms sample;
  - up to 15 ms: the 12 ms sample;
  - up to 50 ms: the 20 ms sample;
  - slower: single steps only.
- The seek loops until no step has come for twice the step interval (at least 20 ms). Then the step sample plays on from 10 ms in, which is the sound of the head stopping.
- MAME also changes the seek pitch by nominal / actual rate. The MiSTer core does not, and we need not either: the FD1767's step rates are 6, 12, 20 and 30 ms.

**Mixing:** the spindle sound plus the head sound, clipped.

## Design for this core

### Events from the floppy controller

`tiki_fdc` already times its steps at the programmed rate (6/12/20/30 ms, the command's bits 1-0), so it can report each step as it happens:

- **step:** a new one-clock output `step_out`, for every step pulse to the drive. That covers restore, seek, the step commands, and the verify steps.
- **motor:** the system register's bit 6 (MOTON). The Tiki has one motor line for both drives.
- **disk in:** the *selected* drive has an image (`fd_size` of drive A or B, chosen by system register bits 1-0). The MiSTer core uses "any drive has an image"; using the selected drive is closer to the real machine.

These leave the core as three outputs (`fd_step`, `fd_motor`, `fd_loaded`). The sound player itself sits on the platform side, like the DAC.

### Where the samples live: SRAM, loaded by the Next firmware

The FPGA has 14 free block RAMs (36 of 50 used). The samples would need about 11 of them, leaving almost nothing for the PIO, the DART or later features. The SRAM has plenty of room instead.

- `tools/mkdrivesnd.py` makes `DRIVESND.BIN`:
  - It reads the nine WAVs, resamples them to 25 kHz, and applies one common gain.
  - Each sample becomes a signed 16-bit word, little-endian.
  - It adds a small table at the start: offset and length of each sample.
  - The result is about 80 KB.
- Because the samples are CC0, `DRIVESND.BIN` can go in `platform/zxnext_ks3/sdcard/machines/tiki100/` and in the repo, with a note on its source and licence. The WAVs are fetched from MAME by the user or the tool and are not stored here.
- `core.cfg` gets `resource=DRIVESND.BIN,4`, so the Next firmware loads it into SRAM at 010000 before the core starts, like the ROM and `TIKIHELP.BIN`. No helper code is needed. 010000-0FFFFF is free (see the SRAM map in the plan).
- If the file is missing, the table reads as zeros or garbage. The player then checks a magic word in the table and stays silent.

### The player (`platform/zxnext_ks3/rtl/ks3_drive_sound.vhd`, or `rtl/common/` if kept platform-neutral)

- It runs on the 20 MHz system clock, with a 25 kHz tick every 800 clocks.
- It has two voices: the spindle (start / run / end), and the head (step or seek).
- At each tick it reads one 16-bit word per active voice from SRAM, so 4 byte reads per 40 µs. It uses the SRAM arbiter's port 0, which only the ROM loader uses (at start-up). That port needs a read path, or a fourth port.
- The state machines follow the rules above, with times counted in ticks.
- Output: a signed 16-bit sum, clipped.

### Mixing

- **Audio jack / speaker:** AY (0-765) and the drive sound make a 12-bit value for the delta-sigma DAC: the AY sum × 4, plus the drive sound scaled to ±511, plus an offset. That is the MiSTer core's mix, scaled the same way.
- **HDMI:** the AY sample (signed, as now) plus the drive sound, as 16-bit signed, through the same 48 kHz handshake. Taking the 25 kHz drive sound at 48 kHz just repeats samples; for drive noise no filter is needed.
- Later, optionally: the drive sound on one stereo side.

### Settings (decided 7 December 2026)

- The drive sound is optional. It can be turned on or off in a settings (config) page in the on-screen menu, opened from the main disk menu.
- **Default: on.** The setting is saved in `TIKI100.CFG` as `SND=1` / `SND=0`. With no such line, or no settings file, it is on.
- The config page is meant for later settings too (volume, wait states, printer port sync).
- The helper sets a bit in a new helper port, and the player is silent when it is off. Turning it off while the motor runs lets the "end" sample play, as the MiSTer core does.
- A volume setting (e.g. 3 levels) would be easy to add to the same port.

### Testing

- `tb_tiki_fdc`: `step_out` gives the right number of pulses at the programmed rate for restore, seek and step.
- A self-checking testbench for the player, with an SRAM model holding a test `DRIVESND.BIN` (each sample a distinct ramp). It checks that:
  - the motor on / off gives start after 10 ms, then run looping, then end;
  - a single step gives the step sample;
  - steps every 6, 12 and 20 ms give the matching seek loop, which stops 2 × the interval after the last step and is followed by the tail of the step sample;
  - with the setting off, there is silence.
- System simulation: boot TIKO from a floppy and check the player's events (motor, steps during the boot).
- On the board: listen. The first thing to judge is the volume relative to the AY. **Done 8 December 2026: the drive sounds work on the board.**

## Order of work

1. `tools/mkdrivesnd.py` and `DRIVESND.BIN` (needs MAME's WAVs; ask before downloading).
2. `step_out` in `tiki_fdc`, plus a testbench check.
3. The player and its testbench.
4. SRAM port, mixing into the DAC and HDMI, `core.cfg`.
5. Config page in the menu with the drive sound on/off setting (default on), docs, build, try on the board.

About a day of work. No change is needed to the Tiki side beyond the three event outputs.

## Hard disk sound (later, optional)

MAME has no hard disk samples in this set. A short click per sector request from the hard disk card would be easy to add the same way if wanted.

## As built (7 December 2026)

- **Samples:** `tools/mkdrivesnd.py` makes `DRIVESND.BIN`: 78,422 bytes, 39,179 samples at 25 kHz.
  - Conversion: a windowed-sinc low-pass at 11 kHz, linear resampling, one gain (3.73) to a peak of 16000.
  - Location: `platform/zxnext_ks3/sdcard/machines/tiki100/DRIVESND.BIN`, loaded with `resource=DRIVESND.BIN,4`.
- **Floppy controller:** `tiki_fdc` has `step_out`, one pulse per step to a selected drive, at the programmed step rate. `tb_tiki_fdc` checks that a seek over 5 tracks gives 5 pulses 6 ms apart.
- **Core outputs:** `tiki100_core` passes `fd_step`, `fd_motor` (system register bit 6) and `fd_loaded` (the selected drive has an image) out.
- **Player:** `rtl/common/drive_sound.vhd`, with its own testbench (`sim/run_tb_drive_sound.ps1`, passes). It sits in `ks3_tiki_system` on SRAM port 0 after the ROM load.
- **Mix:**
  - 12-bit DAC: AY × 4 + 512 + drive / 32.
  - HDMI: (AY − 383) × 32 + drive / 4, through the existing 48 kHz handshake.
- **Setting:** helper port 41 bit 0 (hardware version 3), on after reset. The firmware (version 8) adds a "Settings" page to the menu with "Floppy drive sounds: on/off", saved as `SND=`.
