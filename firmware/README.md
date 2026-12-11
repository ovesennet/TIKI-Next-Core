# Helper CPU firmware

Firmware for the helper CPU on the Next (SD card, FAT file system, disk menu), see the plan, milestone 7, step 3. Written in C for the Z80 and built with [SDCC](https://sdcc.sourceforge.net/).

```
src/           Our code: crt0.s (start-up), hw.h (I/O ports), sd.c (SD card in SPI
               mode), diskio.c (FatFs disk layer), ffconf.h (FatFs settings), main.c
third_party/   FatFs (unmodified)
build.ps1      Builds build/TIKIHELP.BIN and copies it to the SD card folder. Writes
               build/version.h (CORE_VERSION from the repo's VERSION file) for the
               disk menu's title
```

The program runs at 0000–9FFF (code, from 0080) with its data at A000 and the stack below C000; C000–FFFF is the window onto the SRAM pages (see `hw.h`). The SRAM area is loaded by the Next firmware from `machines/tiki100/TIKIHELP.BIN` (`resource=TIKIHELP.BIN,1` in `core.cfg`). `main.c` checks the hardware version (port FE) against its own.

**What it does now (version 9):**

- Mounts both SD cards (FatFs volumes `0:` and `1:`), then inserts the images named in `machines/tiki100/TIKI100.CFG` (else `TIKI100/A.DSK` and `B.DSK`) while the Tiki is held in reset, then starts the Tiki. A file that can not be opened for writing (read-only) is mounted write-protected.
- **Key help page** (version 4): opened with the NMI side button or F11 (also from the menu); the Tiki's own keys on the Next and PS/2 keyboards. Any key or button closes it.
- **Disk menu** (`menu.c`, `osd.c`, `keys.c`): opened with the DRIVE side button or F12. Drives A and B with their images; choose an image (file browser over both cards: folders and `.dsk` files of the five sizes), eject, write protect on/off, reset the Tiki, close. Keys: cursor up/down, SIDEOPP/SIDENED, RETUR, BRYT (back / close). Changing an image writes back the old one first and saves the settings file. File names (version 5): long names in code page 865 (Nordic), so æ ø å Æ Ø Å show as themselves; a name with a character outside code page 865 falls back to its 8.3 name (e.g. `LÅDERU~1.DSK`). A path too long for the line is shown as `...` and its end. Moving the cursor in the browser redraws only the two rows that change, and a full redraw reads the folder once (version 5; before, every row read the folder from the start, which made moving slow in big folders) (until version 4 the code page was 437, which has no ø, so such names were shown as 8.3 names). Simulated 7 December 2026: `Disks/Låderunner langt navn æøå.dsk` listed, chosen and loaded under its long name.
- **Hard disks** (version 6, `hd.c`): the Tiki's hard disk card asks for one 512-byte block at a time.
  - The main loop answers each request through the controller's buffer (ports 70-75, copied with `OTIR` / `INIR`).
  - An image in one piece (the usual case) is read and written as plain card blocks with `sd_read` / `sd_write`, starting at its first block. That takes 2.1 ms per sector in simulation, against 5.6 ms through FatFs.
  - Other images use `f_lseek` and then `f_read` or `f_write`.
  - Writes through the direct path do not change the file's date.
  - The image stays on the card; 8 MB does not fit in the SRAM.
  - On insert, FatFs builds a fast-seek table (`FF_USE_FASTSEEK 1`), so finding a block reads no FAT sectors. A file in more than 15 pieces is refused.
  - Settings lines: `HD0=` and `HD1=`.
  - Menu entries: choose, eject and write protect for hard disks 0 and 1. The browser lists `.dsk` and `.hdd` files of 8 MB.
  - Needs hardware version 2.
- **Settings page** (version 8): "Settings" in the disk menu.
  - **Floppy drive sounds** on/off (port 41 bit 0), saved as `SND=1` / `SND=0`.
  - **Printer port sync** on/off (version 9, port 41 bit 1), saved as `SYNC=1` / `SYNC=0`: VSYNC and HSYNC on the PIO's port A, the cable the Darklite demos need.
  - Default on: a settings file without the line, or no file, means on.
  - Needs hardware version 4.
- **Settings file** (version 7; saving checked on the board 8 December 2026): `machines/tiki100/TIKI100.CFG`.
  - It lives on the card the Next started the core from, found by its `machines/tiki100/core.cfg`; else on card 0.
  - Loading looks on that card first, then the other one.
  - Saving writes to that card. If that fails, it tries the other card. If both fail, the menu shows "Settings not saved (error nn)", with the FatFs error number.
  - Until version 6, a failed save went unnoticed. The file then went to card 0, even when card 0 was a second card without the `machines/tiki100` folder.
- **Writing back:** every byte the Tiki's floppy controller writes marks its 512-byte block in the dirty bitmap (hardware). When the FDC has written nothing for 1 second, the helper copies the marked blocks from the SRAM into the image file (`f_lseek` + `f_write` straight from the SRAM window) and calls `f_sync`. A block the Tiki writes again meanwhile is marked again and copied in the next round.

Source files: `main.c` (start-up, write-back loop, menu button, hard disk requests), `disk.c` (images, write-back, settings), `hd.c` (hard disk images), `menu.c`, `osd.c`, `keys.c`, `sd.c`, `diskio.c`.

**SDCC 4.6.0 notes:** a pointer into a struct's array member (`fno.fname + n - 4`) made SDCC stop with an internal error (`validateLink failed`); written with indexes instead. A function that leaves the SPI clock slow must not return early: an absent card 1 once left every transfer at 400 kHz (found by tracing the helper's program counter in simulation).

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
