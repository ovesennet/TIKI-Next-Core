# Floppy drive sounds

The core can play the noises of the Tiki's 5.25" floppy drives, mixed into the sound on the audio jack, the speaker and HDMI:

- the motor starting, running and stopping;
- a click for each head step;
- the buzz of a seek.

The drive sounds are on by default and can be turned off in the disk menu (*Settings → Floppy drive sounds*, saved as `SND=1` / `SND=0` in `TIKI100.CFG`).

## Sources

- **MAME's drive samples:** `samples/floppy/525_*.wav` in the MAME source tree, mono, 44.1 kHz. `samples/README.md` licenses the sample files under **CC0 1.0**, so the converted samples can be stored in this repository and on the SD card.
- **MAME's playback rules:** `src/devices/sound/drivesound.cpp` (`floppy_sound_device`, BSD-3-Clause), with the sample set in `samples/floppy.xml`. Used as a behaviour reference; no code is copied.
- **The Tiki-100 MiSTer core** (github.com/knutel/Tiki100_MiSTer) does the same after MAME, and its mix levels are used here.

## The samples

| Sample | Use | Length |
|---|---|---|
| `525_spin_start_empty` / `525_spin_start_loaded` | motor starting, without / with a disk | 0.13 / 0.20 s |
| `525_spin_empty` / `525_spin_loaded` | motor running (looped) | 0.10 / 0.20 s |
| `525_spin_end` | motor stopping | 0.10 s |
| `525_step_1_1` | one head step | 0.075 s |
| `525_seek_6ms`, `525_seek_12ms`, `525_seek_20ms` | a seek at about that step rate (looped) | 0.17–0.34 s |

`tools/mkdrivesnd.py` makes `DRIVESND.BIN` from them (78,422 bytes, 39,179 samples): a windowed-sinc low-pass at 11 kHz, resampling to 25 kHz, and one common gain to a peak of 16000. Each sample is a signed 16-bit little-endian word. The file starts with a 64-byte header: the magic word `TKDS`, the number of samples, and the start and length of each one.

`core.cfg` has `resource=DRIVESND.BIN,4`, so the Next firmware loads the file into SRAM at 010000 before the core starts. Without the file the player finds no magic word and stays silent.

## Playback rules

**Spindle**, a small state machine (quiet, start, run, end):

- The motor turning on starts the "start" sample 10 ms later: the empty or loaded version, depending on whether the selected drive has a disk.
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
- MAME also changes the seek pitch by the ratio of nominal to actual step rate. The core does not: the FD1767's step rates are 6, 12, 20 and 30 ms, close to the samples.

The output is the spindle sound plus the head sound, clipped.

## How the core does it

- **Events from the floppy controller:** `tiki_fdc` gives one `step_out` pulse per step to a selected drive, at the programmed step rate (restore, seek, the step commands and verify). `tiki100_core` passes it out as `fd_step`, with `fd_motor` (system register bit 6, one motor line for both drives) and `fd_loaded` (the selected drive has an image).
- **Player:** `rtl/common/drive_sound.vhd`, in `ks3_tiki_system`. It runs on the 20 MHz clock with a 25 kHz tick and two voices (spindle, and head step or seek). At each tick it reads one 16-bit word per sounding voice from the SRAM, through the arbiter's port 0, which the ROM loader uses only at start-up.
- **Mix** (as the MiSTer core scales it):
  - Audio jack and speaker (12-bit DAC): AY × 4 + 512 + drive / 32.
  - HDMI: (AY − 383) × 32 + drive / 4, as 16-bit signed samples at 48 kHz.
- **Setting:** helper port 41 bit 0, on after reset. With it off the motor counts as off and steps are ignored; an "end" sound that has begun plays out.
