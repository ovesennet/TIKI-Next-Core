# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking TMDS encoder testbench with GHDL. Fails on any error.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/common/tmds_encoder.vhd" "$root/sim/tb/tb_tmds_encoder.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_tmds_encoder
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    ghdl -r --std=08 tb_tmds_encoder
    if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
} finally {
    Pop-Location
}
