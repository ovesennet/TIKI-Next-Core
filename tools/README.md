# Tools

Python 3, standard library only. Run from the repository root.

| Script | What |
|---|---|
| `ppm2png.py` | Converts P3 PPM files from the testbenches to PNG. Doubles the lines by default (`--yscale N`), giving the correct aspect ratio |
| `decode_prom.py` | Decodes the memory decoder PROM U4 (`roms/53ls140.u4`) into a memory map. With `--vhdl` the table is printed as a VHDL constant |

```powershell
python tools/ppm2png.py sim/out/tiki_frame_16c.ppm
```

```powershell
python tools/decode_prom.py roms/53ls140.u4
```
