# Helper CPU firmware

Firmware for the helper CPU of the core on the Next: SD cards, the FAT file system, disk images, the disk menu, the settings and printing. Written in C for the Z80 and built with [SDCC](https://sdcc.sourceforge.net/).

```
src/           crt0.s (start-up), hw.h (I/O ports), main.c (main loop), disk.c (floppy
               images, write-back, settings), hd.c (hard disk images), print.c (printing),
               menu.c, osd.c, keys.c (disk menu), sd.c (SD card in SPI mode), diskio.c
               (FatFs disk layer), ffconf.h (FatFs settings)
third_party/   FatFs (unmodified)
build.ps1      Builds build/TIKIHELP.BIN and copies it to the SD card folder
modem/         The modem CPU's firmware, see modem/README.md
```

The helper's I/O ports are described at the top of `platform/zxnext_ks3/rtl/ks3_helper.vhd` and in the [technical reference](../docs/technical-reference.md#helper-io-ports).

## Memory

The program runs at 0000–A3FF (code from 0080), with its data at A400 and the stack below C000. C000–FFFF is a window onto any 16K page of the SRAM. The Next firmware loads the program into the SRAM from `machines/tiki100/TIKIHELP.BIN` (`resource=TIKIHELP.BIN,1` in `core.cfg`). At start, `main.c` checks the hardware version (port FE) against `HW_VERSION_EXPECTED` in `hw.h` and stops if they differ.

## What it does

- **Start-up:** mounts both SD cards (FatFs volumes `0:` and `1:`), reads the settings file, inserts the images named in it (else `TIKI100/A.DSK` and `B.DSK`) while the Tiki is held in reset, then starts the Tiki. A file that cannot be opened for writing (read-only) is mounted write-protected.
- **Floppy write-back:** every byte the Tiki's floppy controller writes marks its 512-byte block in the dirty bitmap (in hardware). When the controller has written nothing for 1 second, the helper copies the marked blocks from the SRAM into the image file (`f_lseek` + `f_write` straight from the SRAM window) and calls `f_sync`. A block the Tiki writes again meanwhile is marked again and copied in the next round. Changing or ejecting an image writes back the old one first.
- **Hard disks** (`hd.c`): the Tiki's hard disk card asks for one 512-byte block at a time, and the main loop answers each request through the controller's buffer (ports 70–75, copied with `OTIR` / `INIR`).
  - On insert, FatFs builds a fast-seek table (`FF_USE_FASTSEEK 1`), so finding a block reads no FAT sectors. A file in more than 15 pieces is refused.
  - An image in one piece (the usual case) is read and written as plain card blocks with `sd_read` / `sd_write`, starting at its first block: about 2 ms per sector. Writes through this path do not change the file's date.
  - Other images use `f_lseek` and then `f_read` or `f_write`.
- **Disk menu** (`menu.c`, `osd.c`, `keys.c`): opened with the DRIVE side button or F12. Drives A and B and hard disks 0 and 1 with their images; choose an image (a file browser over both cards: folders, and the image files of the valid sizes), eject, write protect on/off, reset the Tiki, settings, close. Keys: cursor up/down, SIDEOPP/SIDENED, RETUR, BRYT (back / close).
  - File names are shown in code page 865 (Nordic), so æ ø å Æ Ø Å show as themselves. A name with a character outside code page 865 is shown as its 8.3 name (for example `LÅDERU~1.DSK`). A path too long for the line is shown as `...` and its end.
- **Key help page:** opened with the NMI side button or F11, also from the menu. It shows where the Tiki's own keys are on the Next and PS/2 keyboards. Any key or button closes it.
- **Settings page** (*Settings* in the disk menu), written to the hardware through port 41:
  - **Floppy drive sounds** on/off (bit 0).
  - **Printer port sync** on/off (bit 1): VSYNC and HSYNC on the PIO's port A, the cable the Darklite demos need.
  - **Enable printing to file** on/off (bit 2), and **Filename**, typed on its line (letters, digits, `.`, `:`; SLETT deletes, RETUR keeps, BRYT cancels). Turning printing on turns printer port sync off, and the other way round.
- **Printing** (`print.c`): what the Tiki prints waits in a 256-byte buffer in the core (ports 42 status, 43 data). The main loop takes it, translates it and writes it to the print file: 128 bytes at a time, and when nothing has been printed for 10 s, which ends the job. Each job replaces the file (the first write creates it, later ones append). `C:` in the file name is the card the core was started from and `D:` the other card (as in NextZXOS); the file goes in the card's root folder, and the other card is used if that one is missing or has no FAT16/FAT32 volume. The settings page shows the card actually used. The Tiki's Norwegian 7-bit letters `[ \ ] { | }` become `Æ Ø Å æ ø å` in UTF-8. CR, LF, TAB and form feed are kept; other control bytes, bytes 7F–FF and ESC with the byte after it (Epson commands) are dropped.

## Settings file

`machines/tiki100/TIKI100.CFG`, one setting per line:

| Line | What | Default |
|---|---|---|
| `A=`, `B=` | Floppy images, for example `A=0:/Disks/TIKO.DSK` | `TIKI100/A.DSK` and `TIKI100/B.DSK` on the card with the settings file, when there is no settings file |
| `HD0=`, `HD1=` | Hard disk images | none |
| `SND=1` / `SND=0` | Floppy drive sounds | on |
| `SYNC=1` / `SYNC=0` | Printer port sync | on |
| `PRN=1` / `PRN=0` | Printing to a file | off |
| `PRNFILE=` | The print file | `D:PRINT.TXT` |

- The file lives on the card the Next started the core from (the one with `machines/tiki100/core.cfg`), else on card 0. Loading looks on that card first, then the other one.
- It is written when an image is changed and when the settings page is left. If writing fails on that card, the other card is tried. If both fail, the menu shows "Settings not saved (error nn)", with the FatFs error number.

## Building

```powershell
./firmware/build.ps1
```

The script writes `build/version.h` (`CORE_VERSION`, from the repository's `VERSION` file) for the disk menu's title, builds `build/TIKIHELP.BIN` and copies it to `platform/zxnext_ks3/sdcard/machines/tiki100/`. It fails if the code would reach the data area at A400.

### SDCC on Windows

SDCC can be unpacked from the official installer with 7-Zip, without running the installer or needing administrator rights:

```powershell
& 'C:\Program Files\7-Zip\7z.exe' x sdcc-4.6.0-x64-setup.exe -o"$env:LOCALAPPDATA\Programs\sdcc"
```

After unpacking, the preprocessor helper `bin\cc1` must be renamed and moved to `libexec\sdcc\cc1.exe` (the installer does this; 7-Zip does not). Otherwise `sdcc` stops with "cannot execute 'cc1'".

### Notes

- SDCC 4.6.0 stops with an internal error (`validateLink failed`) on a pointer into a struct's array member (`fno.fname + n - 4`); the code uses indexes instead.
- FatFs on the Z80 (SDCC 4.6.0, `--opt-code-size`):

  | Configuration | Code |
  |---|---|
  | All features, long file names | 26.1 KB + 1.5 KB code page table |
  | `FF_FS_MINIMIZE = 1`, long file names (used) | 22.9 KB + 1.5 KB |
  | `FF_FS_MINIMIZE = 1`, 8.3 names only | 18.4 KB |
