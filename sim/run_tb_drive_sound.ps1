# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking drive sound player testbench with GHDL.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/common/drive_sound.vhd" "$root/sim/tb/tb_drive_sound.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_drive_sound
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    ghdl -r --std=08 tb_drive_sound --ieee-asserts=disable-at-0
    if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
} finally {
    Pop-Location
}
