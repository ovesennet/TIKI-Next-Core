# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Boots the whole Tiki-100 core with the monitor ROM in GHDL.
# Output: sim/out/tiki_boot_<n>.ppm + .png and a PC/system register trace.
# Usage: ./sim/run_tb_core.ps1 [-RunMs 1000] [-SnapFrames 10]
param(
    [int]$RunMs = 1000,
    [int]$SnapFrames = 10
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

$sources = @(
    'rtl/third_party/t80/T80_Pack.vhd',
    'rtl/third_party/t80/T80_ALU.vhd',
    'rtl/third_party/t80/T80_MCode.vhd',
    'rtl/third_party/t80/T80_Reg.vhd',
    'rtl/third_party/t80/T80.vhd',
    'rtl/third_party/t80/T80se.vhd',
    'rtl/tiki/tiki_memdec.vhd',
    'rtl/tiki/tiki_video.vhd',
    'rtl/common/z80_ctc.vhd',
    'rtl/tiki/tiki100_core.vhd',
    'sim/tb/tb_tiki100_core.vhd'
) | ForEach-Object { Join-Path $root $_ }

Push-Location $out
try {
    Remove-Item tiki_boot_*.ppm, tiki_boot_*.png -ErrorAction SilentlyContinue
    ghdl -a --std=08 -frelaxed -fsynopsys $sources
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 -frelaxed -fsynopsys tb_tiki100_core
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    ghdl -r --std=08 -frelaxed -fsynopsys tb_tiki100_core "-gRUN_MS=$RunMs" "-gSNAP_FRAMES=$SnapFrames" --ieee-asserts=disable-at-0
    if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
    Get-ChildItem tiki_boot_*.ppm | ForEach-Object { python "$root/tools/ppm2png.py" $_.FullName }
} finally {
    Pop-Location
}
