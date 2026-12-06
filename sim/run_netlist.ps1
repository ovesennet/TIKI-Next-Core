# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Checks that Vivado builds a module the way it simulates: synthesizes one
# entity on its own, writes Vivado's netlist of it as VHDL, and runs an
# existing self-checking testbench against that netlist with Vivado's
# simulator (xsim).
#
# Found a real fault: Vivado 2026.1 built an earlier ks3_tiki_keymap with Z and
# '.' stuck pressed, while the source passed tb_ks3_keyboard (December 2026).
#
# Usage:
#   ./sim/run_netlist.ps1 -Entity ks3_tiki_keymap -Source platform/zxnext_ks3/rtl/ks3_tiki_keymap.vhd `
#       -Other platform/zxnext_ks3/rtl/ks3_membrane.vhd -Tb tb_ks3_keyboard
#   ./sim/run_netlist.ps1 -Keyboards     (both keyboard maps)
param(
    [string]$Entity = '',
    [string]$Source = '',
    [string[]]$Other = @(),      # other sources the testbench needs (as RTL)
    [string]$Tb = '',
    [switch]$Keyboards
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

function Test-Netlist([string]$entity, [string]$source, [string[]]$other, [string]$tb) {
    $dir = Join-Path $here "out/netsim/$entity"
    New-Item -ItemType Directory -Force $dir | Out-Null
    Push-Location $dir
    try {
        $src = (Join-Path $root $source) -replace '\\', '/'
        @"
read_vhdl -vhdl2008 $src
synth_design -top $entity -part xc7a35tcsg324-2 -mode out_of_context
write_vhdl -mode funcsim -force netlist.vhd
"@ | Set-Content synth.tcl
        & "$vbin\vivado.bat" -mode batch -nojournal -log synth.log -source synth.tcl *> $null
        if ($LASTEXITCODE) { throw "synthesis of $entity failed, see $dir\synth.log" }
        $files = @($other | ForEach-Object { Join-Path $root $_ }) + @('netlist.vhd', (Join-Path $root "sim/tb/$tb.vhd"))
        & "$vbin\xvhdl.bat" --2008 @files *> xvhdl.out
        if ($LASTEXITCODE) { Get-Content xvhdl.out | Select-String ERROR; throw 'xvhdl failed' }
        & "$vbin\xelab.bat" -debug off $tb -s tbsim *> xelab.out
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

if ($Keyboards) {
    Test-Netlist 'ks3_tiki_keymap' 'platform/zxnext_ks3/rtl/ks3_tiki_keymap.vhd' `
        @('platform/zxnext_ks3/rtl/ks3_membrane.vhd') 'tb_ks3_keyboard'
    Test-Netlist 'tiki_ps2_keymap' 'rtl/tiki/tiki_ps2_keymap.vhd' `
        @('rtl/common/ps2_rx.vhd') 'tb_ps2_keyboard'
} else {
    Test-Netlist $Entity $Source $Other $Tb
}
