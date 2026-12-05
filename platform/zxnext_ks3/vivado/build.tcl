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
set out  [file join $here build $top]
file mkdir $out

set part xc7a35tcsg324-2

# Sources for each top level. Shared files first.
set sources [list \
  [file join $root rtl common tmds_encoder.vhd] \
  [file join $plat rtl ks3_vga_ddr.vhd] \
  [file join $plat rtl ks3_hdmi_out.vhd] \
]
switch -- $top {
  ks3_hello_top {
    lappend sources [file join $plat rtl ks3_hello_top.vhd]
  }
  default {
    error "Unknown top level: $top"
  }
}

foreach f $sources { read_vhdl -vhdl2008 $f }
read_xdc [file join $plat constraints tiki100_ks3.xdc]

synth_design -top $top -part $part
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

write_bitstream -force [file join $out core3.bit]
puts "Bitstream: [file join $out core3.bit]"
