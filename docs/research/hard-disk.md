# Tiki-100 hard disk (WD1010 Winchester controller)

Research notes, 7 December 2026. Sources:

- The monitor ROM `roms/tikirom-2.03w.u10`, disassembled with `z88dk-dis`.
- The Windows emulator TIKIEMUL (`C:\code\Tiki-100-emulator`), file `src/hdd.c`. It is MIT-licensed, ported from Ronny Hansen's RetroCore. It is a behaviour reference only; no code is copied.
- MAME `tiki100.cpp`.
- The two hard disk images `HD0.dsk` and `HD1.dsk` in the emulator's `src/plater` folder.

## Summary

- The hard disk controller was an expansion card built around a Western Digital WD1010. It sits on I/O ports **20-27**.
- The Tiki's own **monitor ROM 2.03 W already holds the hard disk driver** and **boots from the hard disk**. No extra ROM is needed, and TIKO runs from it as drive 4.
- An image is a raw **8 MB** dump:
  - 256 cylinders × 2 heads × 16 sectors × 512 bytes.
  - `offset = cylinder × 16384 + head × 8192 + (sector − 1) × 512`.
- **Two drives.**
  - Heads 0-1 are drive 0, heads 2-3 are drive 1. The ROM picks the drive through the head number.
  - Each drive is its own 8 MB image.
- The ROM uses only three commands: RESTORE (`10`), READ SECTOR (`20`) and WRITE SECTOR (`30`). Each moves one 512-byte sector through the data port with INIR/OTIR.

## Ports (as the ROM and TIKIEMUL use them)

| Port | Write | Read |
|---|---|---|
| 20 | data (sector buffer) | data (sector buffer) |
| 21 | write precompensation (the ROM writes 0) | error register |
| 22 | sector count | sector count |
| 23 | sector number (1-16) | sector number |
| 24 | cylinder low | cylinder low |
| 25 | cylinder high | – |
| 26 | SDH: bits 2-0 head, bits 4-3 drive select, bits 6-5 sector size (01 = 512) | – |
| 27 | command | status: bit 7 BUSY, 6 READY, 4 SEEK COMPLETE, 3 DRQ, 0 ERROR |

**Port decoding.** The main board decodes A5-A7 too, not only A0-A4. MAME switches on `(port & 0xFF) >> 2` and leaves 20 and up to the expansion bus. Our core looks only at A4-A2 (`io_dev`), so ports 20-3F alias 00-1F:

- `IN (23)` reads a keyboard column today.
- `OUT (20)` resets the keyboard column counter.

This should be fixed whatever is done about the hard disk.

**No card, or no drive on the selected head.** Every port reads `FF`. The ROM then sees BUSY and gives up. TIKIEMUL does the same per drive: with no image on the drive the SDH points at, the ports read `FF` and commands are ignored.

## How the ROM drives it (ROM 0x0D2A-0x0DE4, run at F92E-F9E8)

The ROM copies its disk driver to F800-F9FF. Drive numbers 4 and up go to the hard disk; 0-3 go to the floppy.

- **Probe / home** (F92E):
  1. Writes 512 zero bytes to port 20.
  2. Reads status: if BUSY is set, there is no disk.
  3. Sets up SDH and sector 1 and reads port 23 back. It must be 1.
  4. Sends RESTORE (`10`), waits, then writes SDH = 0.
- **Wait** (F959): loops while status bit 7 (BUSY) is set, then returns status bit 0 (ERROR). DRQ is never looked at.
- **Seek**: cylinder to 24/25.
- **Read**:
  1. SDH and sector.
  2. Command `20`.
  3. Wait until not BUSY.
  4. `INIR` twice from port 20 (512 bytes).
  5. Wait again and check ERROR; up to 10 tries.
- **Write**:
  1. SDH and sector.
  2. Command `30`.
  3. **At once** `OTIR` twice to port 20, with no wait for DRQ.
  4. Wait and check ERROR; up to 10 tries.
- **SDH** (F9C5):
  - head = (drive & 3) × 2 + the side bit (bit 7 of the CP/M sector number).
  - SDH = head | 0x08 or 0x10 (drive select) | 0x20 (512-byte sectors).
  - Precompensation 0.

So a controller must:

- have the sector's data ready when BUSY drops after a read command;
- take 512 bytes right after a write command;
- hold BUSY while it fetches or stores the sector. The ROM waits for as long as BUSY is set, so a slow SD card is no problem.

**Booting** (ROM 0x05F2):

1. The boot loop alternates drive 0 (floppy A) and drive 4 (hard disk), 18 tries in all.
2. Each try selects the drive, seeks to track 0 and reads sector 1 to FB00.
3. It copies the first 128 bytes to 0080 and jumps to FB00.

The hard disk's boot sector starts with `LD SP,0080 / LD C,4 / CALL F01B`, so it selects drive 4 again and loads the system from the hard disk. With no floppy in A, the Tiki boots from the hard disk.

## Why 8 MB per drive

The firmware accepts only images of exactly 8 MB. The WD1010 itself is not what sets that size.

- **The software.**
  - TIKO is CP/M 2.2 compatible, and CP/M 2.2 can address at most 8 MB per drive.
  - A bigger disk would need a TIKO that splits it into several logical drives. None is known here.
- **The ROM's driver.**
  - It uses 2 heads per drive: head = (drive & 3) × 2 + side.
  - It uses 16 sectors of 512 bytes per track.
  - That is 16 KB per cylinder, so 256 cylinders give exactly 8 MB.
- **The controller chip.**
  - A WD1010 can address up to 1024 cylinders and 8 heads, far more than the software uses.
  - `tiki_hdc` takes only cylinders 0-255 (cylinder high must be 0) and answers anything else with "ID not found". Widening that is a small change if it is ever needed.

What could change:

- **Smaller images** would be easy to allow: any whole number of 16 KB cylinders, with "ID not found" for sectors past the end of the file. How TIKO reacts to such a disk has not been checked.
- **Larger images** are only useful with software that uses them: a TIKO BIOS with another disk layout, or partitions. TIKO's disk parameter block for drive 4 has not been examined yet.

With TIKO as it is, each drive holds 8 MB, 16 MB with both.

## The images in TIKIEMUL

`HD0.dsk` and `HD1.dsk`:

- Each is 8 388 608 bytes with TIKO 4.01 on it, and both have the same boot sector.
- HD0 also holds tools such as `COMCMD8088`.
- Every 16 KB cylinder has data, so the whole 8 MB must be served.

TIKIEMUL turns floppy A off while a hard disk is mounted. That is the emulator's choice: on the real machine the boot loop simply tries both.

## What this means for the FPGA core

- **Storage.** 8 MB per drive does not fit in the KS3's 4 MB SRAM, which already holds the ROM, the helper and the two floppy images. Sectors have to come **from the SD card on demand**. The image file stays on the card, and the helper CPU reads or writes one 512-byte sector per command.
- **Controller (new, e.g. `rtl/tiki/tiki_hdc.vhd`).**
  - The task-file registers.
  - A 512-byte sector buffer in block RAM.
  - BUSY held while the helper works.
  - A request flag, with drive, cylinder, head and sector, for the helper.
  - `FF` on every port when the selected drive has no image.
  - The core must then decode A7-A5 properly.
- **Helper firmware.** The helper polls the request flag along with its other work.
  - On a read, it reads the sector from the image file into the buffer through a helper port, then clears BUSY.
  - On a write, it reads the buffer and writes the sector to the file, then clears BUSY.
  - The file's first sector can be found at mount time. If the file is contiguous (usual for an 8 MB file copied to a card), the sector address is a plain addition, and each request is one SD block read or write: well under a millisecond at the SPI speed in use. Fragmented files would need FatFs's fast seek (`FF_USE_FASTSEEK`) or could be refused.
- **Menu.** Hard disk 0 and 1 entries:
  - choose an `.dsk`/`.hdd` file of exactly 8 MB;
  - eject;
  - write protect on/off.
  The settings file remembers them like the floppies.
- **Size.** One block RAM for the buffer and a few hundred LUTs. The FPGA is at about 26 % of its logic.

## As built (7 December 2026)

Works on the board (7 December 2026).


- **`rtl/tiki/tiki_hdc.vhd`:**
  - The task file, a 512-byte buffer, and BUSY while the host works.
  - Commands: RESTORE, SEEK, READ SECTOR and WRITE SECTOR. Any other command gives error 04 (aborted).
  - A sector outside the disk, or a host error, gives error 10 (ID not found).
  - With no image on the drive the SDH points at, every port reads `FF`.
  - Testbench: `sim/run_tb_hdc.ps1`.
- **I/O decoding:** the core now decodes A7-A5, so the main board answers only on 00-1F.
- **Helper ports 70-75** (hardware version 2):
  - 70: the request (read or write, drive) and "done".
  - 71-72: the block number.
  - 73: buffer index reset.
  - 74: buffer data, with auto-increment.
  - 75: which drives have an image.
- **Firmware version 6** (`firmware/src/hd.c`):
  - On insert, the image gets a FatFs fast-seek table. A file in more than 15 pieces is refused.
  - An image in one piece is then used without FatFs: block n is card block `lba0 + n`, read or written with `sd_read` / `sd_write`.
  - Other images go through FatFs: `f_lseek`, then `f_read` or `f_write`.
  - The 512 bytes move between memory and the controller's buffer with `OTIR` / `INIR`.
  - Settings lines: `HD0=<path>` and `HD1=<path>`.
  - Menu entries: choose, eject and write protect for hard disks 0 and 1. The browser shows `.dsk` and `.hdd` files of 8 MB.
- **Simulated:**
  - Setup: TIKIEMUL's `HD0.dsk` on the card, no floppy.
  - The Tiki tries drive A for about 0.8 s, then probes the hard disk, reads its boot sector and boots TIKO 4.01 from it.
  - **Speed:** each READ SECTOR keeps the controller busy for 2.1 ms, about 240 KB/s. The helper's program counter was sampled every millisecond to find where the time went:
    - With a byte-by-byte C copy to the buffer and FatFs on every request, a sector took 8 ms.
    - With `OTIR` for the copy, 5.6 ms.
    - With the direct block path as well, 2.1 ms.
  - Building the fast-seek table took 1.2 s in simulation. The simulated card has 2 KB clusters, so 4096 FAT entries are walked. A real card with 32 KB clusters has 256.
