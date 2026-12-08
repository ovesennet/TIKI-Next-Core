# Tools

Python 3. Run from the repository root. `ppm2png.py` and `decode_prom.py` use only the standard library. The picture tools need Pillow (`pip install pillow`).

| Script | What |
|---|---|
| `ppm2png.py` | Converts P3 PPM files from the testbenches to PNG. Doubles the lines by default (`--yscale N`), giving the correct aspect ratio |
| `decode_prom.py` | Decodes the memory decoder PROM U4 (`roms/53ls140.u4`) into a memory map. With `--vhdl` the table is printed as a VHDL constant |
| `mknxi.py` | Makes a `core.nxi` picture for the Next cores menu from any PNG/BMP/JPG (258 × 108, palette of RGB333 colours), or shows one with `-d`. Format: [platform/zxnext_ks3/README.md](../platform/zxnext_ks3/README.md#menu-picture-and-description) |
| `make_core_picture.py` | Puts a cut-out photo of the machine on the menu backdrop (blue, table, shadow) in the style of the official Next pictures, with smooth edges |
| `mkdrivesnd.py` | Makes `DRIVESND.BIN` (floppy drive sounds) from MAME's nine 5.25" drive samples (`samples/floppy/525_*.wav`, CC0 1.0): resampled to 25 kHz, one common gain to a peak of 16000, signed 16-bit words after a 64-byte header with each sample's start and length. Output goes to `platform/zxnext_ks3/sdcard/machines/tiki100/` |
| `tikidsk.py` | Makes blank Tiki-100 floppy images (200K, 400K, 800K; data disks, not bootable) and adds, lists and extracts CP/M files. Used by [software/gfxtest](../software/gfxtest/) and [software/raster](../software/raster/) |
| `check_raster.py` | Checks the pictures of `sim/run_tb_raster.ps1`: every line one colour, each one RRRGGGBB step from the line above |

```powershell
python tools/ppm2png.py sim/out/tiki_frame_16c.ppm
```

```powershell
python tools/decode_prom.py roms/53ls140.u4
```
