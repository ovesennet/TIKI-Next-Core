# ROM files

The ROMs are not included with the core; use dumps of your own machine. On the Next they are loaded from the SD card with `resource=` in `core.cfg`: copy `tikirom-2.03w.u10` to `c:/machines/tiki100/` as **`TIKI203W.ROM`**.

| File | Size | CRC32 | What |
|---|---|---|---|
| `tikirom-2.03w.u10` | 8192 | 79662476 | Monitor ROM v2.03 W (MAME default for tiki100) |
| `tikirom-1.35.u10` | 8192 | 7dac5ee7 | Monitor ROM v1.35 |
| `tikirom-1.30.u10` | 8192 | c482dcaf | Kontiki-100, v1.30 |
| `53ls140.u4` | 256 | 894b756f | Memory decoding PROM (U4) |

The core only needs `tikirom-2.03w.u10` (text: "MONTIKI - ver 2.03 - (c) PBJ - Oslo 1985 02 25"). The PROM is only used by `tools/decode_prom.py`, which decodes it into the memory map table in `rtl/tiki/tiki_memdec.vhd`.

A `53ls140.u4` dump with CRC32 **190b4374** has also been seen. Its contents are consistent: only bits 0–3 of the lowest 64 bytes are used and the rest are copies, and it gives a sensible memory map, so the difference from MAME's dump is probably in unused bits or addresses.

If you dump from your own machine, check the hash against the table:

```powershell
Get-FileHash -Algorithm SHA1 roms/tikirom-2.03w.u10
```

(SHA1 for 2.03W is `96336633ecaf1b2190c36c43295ac9f785d1f83a`.)
