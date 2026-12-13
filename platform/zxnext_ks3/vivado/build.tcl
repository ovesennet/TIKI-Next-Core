# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
#
# Non-project Vivado build for the ZX Spectrum Next KS3 (XC7A35T-2CSG324).
#
# Usage (from any folder):
#   vivado -mode batch -source platform/zxnext_ks3/vivado/build.tcl -tclargs <top>
#
# <top> is the top-level entity, e.g. ks3_hello_top. Results go to
# platform/zxnext_ks3/vivado/build/<top>/ (ignored by git):
#   core3.bit            the bitstream for c:/machines/tiki100/ on the SD card
#   timing_summary.rpt  timing; the build fails if timing is not met
#   utilization.rpt     resource use

set top [expr {[llength $argv] > 0 ? [lindex $argv 0] : "ks3_hello_top"}]

set here [file normalize [file dirname [info script]]]
set root [file normalize [file join $here .. .. ..]]
set plat [file join $root platform zxnext_ks3]
# optional second argument: generics, e.g. "KEYTEST=1" (output in build/<top>_test)
set gens [expr {[llength $argv] > 1 ? [lindex $argv 1] : ""}]
# build.ps1 sends ':' for '=' (vivado.bat would split the argument at '=')
set gens [string map {: =} $gens]
if {$gens ne ""} {
  set out [file join $here build ${top}_test]
} else {
  set out [file join $here build $top]
}
file mkdir $out

set part xc7a35tcsg324-2

# Sources for each top level. Shared files first.
set sources [list \
  [file join $root rtl common tmds_encoder.vhd] \
  [file join $root rtl common hdmi_tx.vhd] \
  [file join $plat rtl ks3_vga_ddr.vhd] \
  [file join $plat rtl ks3_hdmi_out.vhd] \
]
# T80 is VHDL-93 and is read as such.
set sources93 [list]
set xdcs [list [file join $plat constraints tiki100_ks3.xdc]]
switch -- $top {
  ks3_hello_top {
    lappend sources [file join $plat rtl ks3_hello_top.vhd]
  }
  tiki100_top_ks3 {
    foreach f {T80_Pack T80_ALU T80_MCode T80_Reg T80 T80se} {
      lappend sources93 [file join $root rtl third_party t80 $f.vhd]
    }
    lappend sources [file join $root rtl common z80_ctc.vhd]
    lappend sources [file join $root rtl common z80_dart.vhd]
    lappend sources [file join $root rtl common z80_pio.vhd]
    lappend sources [file join $root rtl tiki tiki_printer.vhd]
    lappend sources [file join $root rtl common ay8912.vhd]
    lappend sources [file join $root rtl common sigma_delta_dac.vhd]
    lappend sources [file join $root rtl common ps2_rx.vhd]
    lappend sources [file join $root rtl tiki tiki_ps2_keymap.vhd]
    lappend sources [file join $root rtl tiki tiki_fdc.vhd]
    lappend sources [file join $root rtl tiki tiki_hdc.vhd]
    lappend sources [file join $root rtl common drive_sound.vhd]
    lappend sources [file join $root rtl common spi_master.vhd]
    lappend sources [file join $root rtl common osd_font_pkg.vhd]
    lappend sources [file join $root rtl common osd_text.vhd]
    foreach f {tiki_memdec tiki_video tiki_video_hd tiki100_core} {
      lappend sources [file join $root rtl tiki $f.vhd]
    }
    lappend sources [file join $plat rtl ks3_membrane.vhd]
    lappend sources [file join $plat rtl ks3_tiki_keymap.vhd]
    lappend sources [file join $plat rtl ks3_sram.vhd]
    lappend sources [file join $plat rtl ks3_helper.vhd]
    lappend sources [file join $plat rtl ks3_tiki_system.vhd]
    lappend sources [file join $plat rtl ks3_esp_uart.vhd]
    # the modem CPU's program, made by firmware/modem/build.ps1
    set modem_pkg [file join $root firmware modem build modem_rom_pkg.vhd]
    if {![file exists $modem_pkg]} {
      error "$modem_pkg is missing: run firmware/modem/build.ps1 first"
    }
    lappend sources $modem_pkg
    lappend sources [file join $plat rtl ks3_modem.vhd]
    lappend sources [file join $plat rtl tiki100_top_ks3.vhd]
    lappend xdcs [file join $plat constraints tiki100_top_ks3.xdc]
  }
  default {
    error "Unknown top level: $top"
  }
}

foreach f $sources93 { read_vhdl $f }
foreach f $sources { read_vhdl -vhdl2008 $f }
foreach f $xdcs { read_xdc $f }

if {$gens ne ""} {
  synth_design -top $top -part $part -generic $gens
} else {
  synth_design -top $top -part $part
}
opt_design
place_design
phys_opt_design
route_design

report_timing_summary -file [file join $out timing_summary.rpt]
report_utilization    -file [file join $out utilization.rpt]
report_drc            -file [file join $out drc.rpt]

set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "Timing: WNS = $wns ns, WHS = $whs ns"
if {$wns < 0 || $whs < 0} {
  error "Timing not met (WNS $wns, WHS $whs). See [file join $out timing_summary.rpt]"
}

# Vivado 2026.1 adds ";SW_CRC=...;SW_HDR_SHA256=..." (about 100 bytes) to
# the first header field of the .bit file. Cores built with older Vivado
# versions (the working C64 and QL core3.bit files) do not have it, and with
# it the Next fails to start the core: it flashes without an error, the
# start falls back to the menu, and the slot still reads as not flashed.
# Cut the field back to "<design>;UserID=...;Version=..." like older files.
# The configuration data itself is not touched.
proc shorten_bit_header {path} {
  set f [open $path rb]
  set data [read $f]
  close $f
  # 13 fixed bytes, then field 'a': 'a', 2-byte big-endian length, text + NUL
  if {[string index $data 13] ne "a"} {
    error "$path: unexpected .bit header"
  }
  binary scan [string range $data 14 15] Su len
  set text [string range $data 16 [expr {16 + $len - 2}]]
  set short [lindex [split $text ";"] 0]
  foreach part [lrange [split $text ";"] 1 end] {
    if {[string match "UserID=*" $part] || [string match "Version=*" $part]} {
      append short ";$part"
    }
  }
  if {$short eq $text} { return }
  set head [string range $data 0 13]
  set rest [string range $data [expr {16 + $len}] end]
  set new "$head[binary format S [expr {[string length $short] + 1}]]$short\x00$rest"
  set f [open $path wb]
  puts -nonewline $f $new
  close $f
  puts "Header field a: $short"
}

write_bitstream -force [file join $out core3.bit]
shorten_bit_header [file join $out core3.bit]
puts "Bitstream: [file join $out core3.bit]"
