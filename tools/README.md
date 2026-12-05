# Tools

Python 3. Run from the repository root. `ppm2png.py` and `decode_prom.py` use only the standard library. The picture tools need Pillow (`pip install pillow`).

| Script | What |
|---|---|
| `ppm2png.py` | Converts P3 PPM files from the testbenches to PNG. Doubles the lines by default (`--yscale N`), giving the correct aspect ratio |
| `decode_prom.py` | Decodes the memory decoder PROM U4 (`roms/53ls140.u4`) into a memory map. With `--vhdl` the table is printed as a VHDL constant |
| `mknxi.py` | Makes a `core.nxi` picture for the Next cores menu from any PNG/BMP/JPG (258 × 108, palette of RGB333 colours), or shows one with `-d`. Format: [platform/zxnext_ks3/README.md](../platform/zxnext_ks3/README.md#menu-picture-and-description) |
| `make_core_picture.py` | Puts a cut-out photo of the machine on the menu backdrop (blue, table, shadow) in the style of the official Next pictures, with smooth edges |

```powershell
python tools/ppm2png.py sim/out/tiki_frame_16c.ppm
```

```powershell
python tools/decode_prom.py roms/53ls140.u4
```
