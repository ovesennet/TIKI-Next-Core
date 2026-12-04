# Third-party code

Each component gets its own subfolder with its original licence file, and a line here saying where it came from (URL + commit). Files here are not modified. Adaptations go in wrappers in `rtl/tiki/`.

The project is GPL-3.0-or-later. Everything placed here **must be GPL v3 compatible**. BSD/MIT-style licences (like T80) and GPL v3 are fine. GPL v2 *only* and "non-commercial" licences are not.

| Folder | What | Suggested source | Licence |
|---|---|---|---|
| `t80/` | Z80 CPU | T80 from MiSTer-devel (e.g. `T80.vhd`, `T80_ALU`, `T80_MCode`, `T80_Pack`, `T80_Reg`, `T80s`/`T80pa`). Not the Next variant `t80n`, which has Z80N extensions | BSD-style (Wallner) |
| `ay/` | AY-3-8912 | `ym2149.vhd` from the Next repository, or `jt49` (Jose Tejada) | GPL v3 |
| `z80_ctc/`, `z80_dart/`, `z80_pio/` | Z80 peripherals | Available in several MiSTer cores (e.g. Amstrad/Coleco/MSX). To be evaluated | Varies |
| `fdc/` | WD17xx/FD1797 | `wd1793` from MiSTer (Sorgelig), Verilog | GPL |

Nothing has been downloaded yet. That happens in milestones 5–7.
