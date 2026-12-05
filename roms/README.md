# ROM files

This folder is ignored by git. The ROMs must not be distributed with the core. On the Next they are loaded from the SD card with `resource=` in `core.cfg`: copy `tikirom-2.03w.u10` to `c:/machines/tiki100/` as **`TIKI203W.ROM`**.

| File | Size | CRC32 | What |
|---|---|---|---|
| `tikirom-2.03w.u10` | 8192 | 79662476 | Monitor ROM v2.03 W (MAME default for tiki100) |
| `tikirom-1.35.u10` | 8192 | 7dac5ee7 | Monitor ROM v1.35 |
| `tikirom-1.30.u10` | 8192 | c482dcaf | Kontiki-100, v1.30 |
| `53ls140.u4` | 256 | 894b756f | Memory decoding PROM (U4) |

## What is here (4 December 2026)

| File | CRC32 | Status |
|---|---|---|
| `tikirom-2.03w.u10` | 79662476 | ✅ Matches MAME. Text: "MONTIKI - ver 2.03 - (c) PBJ - Oslo 1985 02 25" |
| `53ls140.u4` | **190b4374** | ⚠ Different CRC from MAME (894b756f), but the contents are consistent: only bits 0–3 of the lowest 64 bytes are used, the rest are copies. The memory map is decoded with `tools/decode_prom.py` (see `docs/research/mame-tiki100.md`). The difference is probably in unused bits or addresses. Compare with the MAME file if you have it |

If you dump from your own machine, check the hash against the table:

```powershell
Get-FileHash -Algorithm SHA1 roms/tikirom-2.03w.u10
```

(SHA1 for 2.03W is `96336633ecaf1b2190c36c43295ac9f785d1f83a`.)
