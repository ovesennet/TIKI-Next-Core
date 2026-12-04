# Simulation

Testbenches run with [GHDL](https://github.com/ghdl/ghdl) 6.x (`ghdl-mcode-*-ucrt64.zip` on Windows). All testbenches use VHDL-2008.

```
tb/       Testbenches
out/      Results (.ppm/.png, GHDL libraries). Ignored by git
run_*.ps1 One script per testbench
```

## `tb_tiki_video` – graphics subsystem

```powershell
./sim/run_tb_video.ps1
```

The testbench is self-checking:

1. Loads a 16-colour test palette through the colour and mode registers (ports 14 and 0C), one colour per line, the way the hardware does it. The colour value is written inverted.
2. Fills graphics RAM through the CPU port:
   - lines 0–127: 16 vertical colour bars and a white line every 32nd line
   - lines 128–255: pseudo-random bytes (xorshift16), so all bit combinations are tried
3. Checks one CPU read.
4. Captures one frame in each mode and compares all 1024 × 256 dots with a reference model written after `screen_update` in MAME `tiki100.cpp`:

| Mode (bits 5–4) | File | Expected |
|---|---|---|
| 11 | `tiki_frame_16c` | 16 colours / 256 dots |
| 01 | `tiki_frame_2c` | 2 colours / 1024 dots |
| 10 | `tiki_frame_4c` | 4 colours / 512 dots |
| 00 | `tiki_frame_hold` | the whole frame a single colour |

It ends with `TEST PASSED` or `TEST FAILED` (exit code 1). The run covers approx. 96 ms of machine time and takes approx. 30 seconds.

**The testbench itself has been tested:** removing the TEST bit from the shift register gives 24,576 errors in 2-colour mode and 16,384 in 4-colour mode.

**Not covered yet:** scroll, palette changes mid-frame, mode changes mid-line, and the placement of HSYNC and VSYNC.
