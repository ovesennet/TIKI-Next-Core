# ZX Spectrum Next KS3 (Issue 5, XC7A35T-2CSG324)

```
rtl/          tiki100_top_ks3.vhd: clocks (MMCM), VGA/HDMI output, SRAM, Next keyboard → Tiki matrix
constraints/  tiki100_ks3.xdc (derived from reference/zxnext_pins_issue5.xdc)
vivado/       build.tcl that creates the project from a script. The Vivado project itself is generated in vivado/build/ and ignored by git
sdcard/       Copied to the root of the SD card. machines/tiki100/ gets core.bit + core.cfg
```

Platform notes: [../../docs/research/zxnext-ks3.md](../../docs/research/zxnext-ks3.md)

Workflow: build in Vivado → copy `core.bit` to `sdcard/machines/tiki100/` and from there to the SD card → hold C during hard reset → upgrade the slot (asterisk) → start.
