# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Checks that Vivado builds a module the way it simulates: synthesizes one
# entity on its own, writes Vivado's netlist of it as VHDL, and runs an
# existing self-checking testbench against that netlist with Vivado's
# simulator (xsim).
#
# Example: Vivado 2026.1 builds a ks3_tiki_keymap written with a procedure and
# record variables with Z and '.' stuck pressed, although the source passes
# tb_ks3_keyboard.
#
# Usage:
#   ./sim/run_netlist.ps1 -All     (both keyboard maps and the on-screen text window)
#   ./sim/run_netlist.ps1 -Entity ks3_tiki_keymap -Source platform/zxnext_ks3/rtl/ks3_tiki_keymap.vhd `
#       -Other platform/zxnext_ks3/rtl/ks3_membrane.vhd -Tb tb_ks3_keyboard
# The netlist has no generics: -SynthGenerics gives the values to synthesize
# with, and -TbGenerics tells the testbench to use the netlist (see tb_osd_text).
param(
    [string]$Entity = '',
    [string]$Source = '',
    [string[]]$Other = @(),      # other sources (read in synthesis too, and given to the testbench as RTL)
    [string]$Tb = '',
    [string[]]$SynthGenerics = @(),
    [string[]]$TbGenerics = @(),
    [switch]$All
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$here = $PSScriptRoot

$vbin = $env:VIVADO_BIN
if (-not $vbin) {
    $vbin = Get-ChildItem 'C:\AMDDesignTools\*\Vivado\bin' -Directory -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $vbin) { throw 'Vivado not found. Set $env:VIVADO_BIN to Vivado''s bin folder.' }

function Test-Netlist([string]$entity, [string]$source, [string[]]$other, [string]$tb,
                      [string[]]$sgen = @(), [string[]]$tgen = @()) {
    $dir = Join-Path $here "out/netsim/$entity"
    New-Item -ItemType Directory -Force $dir | Out-Null
    Push-Location $dir
    try {
        $src   = (Join-Path $root $source) -replace '\\', '/'
        $reads = ($other | ForEach-Object { 'read_vhdl -vhdl2008 ' + ((Join-Path $root $_) -replace '\\', '/') }) -join "`n"
        $gens  = ($sgen | ForEach-Object { '-generic ' + $_ }) -join ' '
        @"
$reads
read_vhdl -vhdl2008 $src
synth_design -top $entity -part xc7a35tcsg324-2 -mode out_of_context $gens
write_vhdl -mode funcsim -force netlist.vhd
"@ | Set-Content synth.tcl
        & "$vbin\vivado.bat" -mode batch -nojournal -log synth.log -source synth.tcl *> $null
        if ($LASTEXITCODE) { throw "synthesis of $entity failed, see $dir\synth.log" }
        $files = @($other | ForEach-Object { Join-Path $root $_ }) + @('netlist.vhd', (Join-Path $root "sim/tb/$tb.vhd"))
        & "$vbin\xvhdl.bat" --2008 @files *> xvhdl.out
        if ($LASTEXITCODE) { Get-Content xvhdl.out | Select-String ERROR; throw 'xvhdl failed' }
        $tg = @($tgen | ForEach-Object { '-generic_top'; '"' + $_ + '"' })   # quoted: the .bat splits at '='
        & "$vbin\xelab.bat" -debug off @tg $tb -s tbsim *> xelab.out
        if ($LASTEXITCODE) { Get-Content xelab.out | Select-String ERROR; throw 'xelab failed' }
        & "$vbin\xsim.bat" tbsim -R *> xsim.out
        $lines = Get-Content xsim.out
        $lines | Select-String 'Error|FAILED' | Select-Object -First 10 | ForEach-Object { Write-Host $_.Line }
        if ($lines | Select-String 'TEST PASSED') {
            Write-Host "$entity netlist: TEST PASSED"
        } else {
            throw "$entity netlist: TEST FAILED (see $dir\xsim.out)"
        }
    } finally {
        Pop-Location
    }
}

if ($All) {
    Test-Netlist 'ks3_tiki_keymap' 'platform/zxnext_ks3/rtl/ks3_tiki_keymap.vhd' `
        @('platform/zxnext_ks3/rtl/ks3_membrane.vhd') 'tb_ks3_keyboard'
    Test-Netlist 'tiki_ps2_keymap' 'rtl/tiki/tiki_ps2_keymap.vhd' `
        @('rtl/common/ps2_rx.vhd') 'tb_ps2_keyboard'
    Test-Netlist 'osd_text' 'rtl/common/osd_text.vhd' @('rtl/common/osd_font_pkg.vhd') 'tb_osd_text' `
        @('COLS=3', 'ROWS=2', 'X0=10', 'Y0=5') @('NETLIST=true')
} else {
    Test-Netlist $Entity $Source $Other $Tb $SynthGenerics $TbGenerics
}
