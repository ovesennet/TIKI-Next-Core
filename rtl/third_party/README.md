# Third-party code

Each component gets its own subfolder with its original licence file, and a line here saying where it came from (URL + commit). Files here are not modified. Adaptations go in wrappers in `rtl/tiki/`.

The project is GPL-3.0-or-later. Everything placed here **must be GPL v3 compatible**. BSD/MIT-style licences (like T80) and GPL v3 are fine. GPL v2 *only* and "non-commercial" licences are not.

| Folder | What | Suggested source | Licence |
|---|---|---|---|
| `t80/` | Z80 CPU | ✅ Added. T80 v351 from MiSTer-devel/ZX-Spectrum_MISTer, see `t80/SOURCE.md`. Not the Next variant `t80n`, which has Z80N extensions | BSD-style (Wallner) |
| `font8x8/` | 8 × 8 font for the on-screen menu | ✅ Added. font8x8 by Daniel Hepper, see `font8x8/SOURCE.md` | Public domain |
| `ay/` | AY-3-8912 | `ym2149.vhd` from the Next repository, or `jt49` (Jose Tejada) | GPL v3 |
| `z80_ctc/`, `z80_dart/`, `z80_pio/` | Z80 peripherals | Available in several MiSTer cores (e.g. Amstrad/Coleco/MSX). To be evaluated | Varies |
| `fdc/` | WD17xx/FD1797 | `wd1793` from MiSTer (Sorgelig), Verilog | GPL |

T80 was added in milestone 5. The rest follows in milestones 6–8.
