# Helper CPU firmware

Firmware for the helper CPU on the Next (SD card, FAT file system, disk menu), see the plan, milestone 7, step 3. Written in C for the Z80 and built with [SDCC](https://sdcc.sourceforge.net/).

```
src/           Our code: crt0.s (start-up), hw.h (I/O ports), sd.c (SD card in SPI
               mode), diskio.c (FatFs disk layer), ffconf.h (FatFs settings), main.c
third_party/   FatFs (unmodified)
build.ps1      Builds build/TIKIHELP.BIN and copies it to the SD card folder
```

The program runs at 0000–9FFF (code, from 0080) with its data at A000 and the stack below C000; C000–FFFF is the window onto the SRAM pages (see `hw.h`). The SRAM area is loaded by the Next firmware from `machines/tiki100/TIKIHELP.BIN` (`resource=TIKIHELP.BIN,1` in `core.cfg`). `main.c` checks the hardware version (port FE) against its own.

**What it does now (step b):** starts card 0 (or card 1 if card 0 does not answer), mounts the FAT file system, copies `TIKI100/A.DSK` and `TIKI100/B.DSK` into the drive areas of the SRAM while the Tiki is held in reset, then starts the Tiki. Writing back, the menu and the settings file come next.

Build:

```powershell
./firmware/build.ps1
```

## SDCC on Windows

SDCC 4.6.0, unpacked per user from the official installer with 7-Zip (no installer run, no administrator rights):

```powershell
& 'C:\Program Files\7-Zip\7z.exe' x sdcc-4.6.0-x64-setup.exe -o"$env:LOCALAPPDATA\Programs\sdcc"
```

After unpacking, the preprocessor helper `bin\cc1` must be renamed and moved to `libexec\sdcc\cc1.exe` (the installer does this; 7-Zip does not). Otherwise `sdcc` stops with "cannot execute 'cc1'".

## Size of FatFs on the Z80 (SDCC 4.6.0, `--opt-code-size`)

| Configuration | Code |
|---|---|
| All features, long file names | 26.1 KB + 1.5 KB code page table |
| `FF_FS_MINIMIZE = 1`, long file names | 22.9 KB + 1.5 KB |
| `FF_FS_MINIMIZE = 1`, 8.3 names only | 18.4 KB |
