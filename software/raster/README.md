# RASTER – printer port sync test

`RASTER.COM` is a small Tiki-100 program (Z80 assembly, runs under TIKO) that tests the Z80 PIO and the **printer port sync**, the way the Darklite demos ("Tiki Tiki Ta", "The Hollow") make their raster effects.

On a real Tiki-100 those demos need a cable from the video expansion port to the printer port: VSYNC on PIO port A bit 0 (active high), /HSYNC on bit 1 (active low). The core has it built in. Turn it on in the disk menu: **Settings → Printer port sync** (on by default).

## Running it

`build/raster.dsk` is a 400K **data disk** that cannot boot. Boot TIKO from another image or the hard disk, put `raster.dsk` in drive B (disk menu: DRIVE side button or F12), and type:

```
b:
raster
```

Any key returns to TIKO.

## What you should see

The whole picture fills with 256 thin horizontal colour bands, one per line, rolling slowly upwards. Each line has its own colour.

- The program clears the graphics RAM and selects 16-colour mode, so every pixel uses palette entry 0.
- The PIO interrupts at the start of every HSYNC (bit 1 goes low). It uses bit mode and watches bit 1 only: interrupt control word 97 and mask FD, as in "The Hollow".
- The interrupt routine counts lines from VSYNC and writes a new colour to the colour register. Mode register bit 7 stays set, so palette entry 0 is rewritten at the end of every line.

What can go wrong:

- **Sync off, or no PIO:** port A reads FF and no interrupt comes. After about a second the program prints `RASTER: no line interrupts from the PIO.` and returns.
- **TIKO's own interrupts:** the keyboard and clock interrupts of the CTC go before the PIO in the daisy chain. While one of them runs, a line can be missed, so a band may now and then jump for one frame. The demos turn TIKO's interrupts off; this test leaves them on so the keyboard keeps working.

## How it works with TIKO

- TIKO's mode 2 vector table (page `I`) is copied to BE00. The PIO's entry (vector F8) is set there, and `I` is pointed at the copy. TIKO's CTC interrupts keep working through it.
- On exit the PIO interrupt is turned off and port A is set back to input. `I`, the text palette, the mode register, the scroll register and the cursor-blink hook are put back as in `gfxtest`.

## Building

```powershell
./software/raster/build.ps1
```

This needs z88dk (`z88dk-z80asm`) and Python 3. The output goes to `software/raster/build/`: `RASTER.COM` and `raster.dsk`, made with `tools/tikidsk.py`.

The same line interrupt, without TIKO, is the test ROM `sim/progs/raster_rom.asm`. `sim/run_tb_raster.ps1` runs it in simulation and checks the picture line by line.
