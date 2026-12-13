# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking testbench for tiki_printer (the printer on the
# Tiki's printer port, on the real z80_pio) with GHDL.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out/printer'
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/common/z80_pio.vhd" "$root/rtl/tiki/tiki_printer.vhd" "$root/sim/tb/tb_tiki_printer.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_tiki_printer
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    $log = @(ghdl -r --std=08 tb_tiki_printer --ieee-asserts=disable-at-0 2>&1 | ForEach-Object { "$_" })
    $log | Write-Host
    if (-not ($log -match 'TEST PASSED')) { throw 'tb_tiki_printer failed' }
} finally {
    Pop-Location
}
