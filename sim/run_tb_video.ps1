# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking video testbench with GHDL.
# Output: sim/out/tiki_frame_{16c,2c,4c,hold}.ppm + .png. Fails if any dot is wrong.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/tiki/tiki_video.vhd" "$root/sim/tb/tb_tiki_video.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_tiki_video
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    ghdl -r --std=08 tb_tiki_video
    if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
    Get-ChildItem tiki_frame_*.ppm | ForEach-Object { python "$root/tools/ppm2png.py" $_.FullName }
} finally {
    Pop-Location
}
