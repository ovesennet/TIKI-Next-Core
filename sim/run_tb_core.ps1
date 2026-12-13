# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Boots the whole Tiki-100 core with the monitor ROM.
# Output: sim/out/tiki_boot_<n>.ppm + .png and a PC/system register trace.
# Usage: ./sim/run_tb_core.ps1 [-RunMs 1000] [-SnapFrames 10] [-Disk0 <image.dsk>]
#        [-Generics '-gTRACE_IO=true', ...]   (extra testbench generics)
#        [-Sim nvc|ghdl] [-Rom <rom.bin>]   (another ROM than the monitor)
#        [-Out <dir>]   (output folder, default sim/out; lets two runs go at once)
# NVC is used when it is installed: about 7.5 times faster than GHDL's mcode
# build on this design. Set $env:NVC to nvc.exe if it is not found.
param(
    [int]$RunMs = 1000,
    [int]$SnapFrames = 10,
    [string]$Disk0 = '',
    [string[]]$Generics = @(),
    [string]$Sim = '',
    [string]$Rom = '',
    [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = if ($Out) { $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out) } else { Join-Path $PSScriptRoot 'out' }
if ($Disk0) { $Disk0 = (Resolve-Path $Disk0).Path }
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
    'rtl/common/z80_dart.vhd',
    'rtl/common/z80_pio.vhd',
    'rtl/tiki/tiki_printer.vhd',
    'rtl/common/ay8912.vhd',
    'rtl/tiki/tiki_fdc.vhd',
    'rtl/tiki/tiki_hdc.vhd',
    'rtl/tiki/tiki100_core.vhd',
    'sim/tb/tb_tiki100_core.vhd'
) | ForEach-Object { Join-Path $root $_ }

# Find NVC
$nvc = $env:NVC
if (-not $nvc) {
    $cmd = Get-Command nvc -ErrorAction SilentlyContinue
    if ($cmd) { $nvc = $cmd.Source }
}
if (-not $nvc) {
    $p = Join-Path $env:LOCALAPPDATA 'Programs/nvc/PFiles/NVC/bin/nvc.exe'
    if (Test-Path $p) { $nvc = $p }
}
if (-not $Sim) { $Sim = if ($nvc) { 'nvc' } else { 'ghdl' } }

$g = @("-gRUN_MS=$RunMs", "-gSNAP_FRAMES=$SnapFrames",
       "-gROM_FILE=$(if ($Rom) { (Resolve-Path $Rom).Path } else { Join-Path $root 'roms/tikirom-2.03w.u10' })") + $Generics
if ($Disk0) { $g += "-gDISK0=$Disk0" }

Push-Location $out
try {
    Remove-Item tiki_boot_*.ppm, tiki_boot_*.png -ErrorAction SilentlyContinue
    if ($Sim -eq 'nvc') {
        if (-not $nvc) { throw 'NVC not found. Set $env:NVC to nvc.exe, or use -Sim ghdl.' }
        Write-Host "Simulator: NVC ($nvc)"
        & $nvc --std=2008 --work=work:nvc_work -a --relaxed $sources
        if ($LASTEXITCODE) { throw 'nvc -a failed' }
        & $nvc --std=2008 --work=work:nvc_work -e tb_tiki100_core @g
        if ($LASTEXITCODE) { throw 'nvc -e failed' }
        & $nvc --std=2008 --work=work:nvc_work -r tb_tiki100_core
        if ($LASTEXITCODE) { throw 'nvc -r failed (see the errors above)' }
    } else {
        Write-Host 'Simulator: GHDL'
        ghdl -a --std=08 -frelaxed -fsynopsys $sources
        if ($LASTEXITCODE) { throw 'ghdl -a failed' }
        ghdl -e --std=08 -frelaxed -fsynopsys tb_tiki100_core
        if ($LASTEXITCODE) { throw 'ghdl -e failed' }
        ghdl -r --std=08 -frelaxed -fsynopsys tb_tiki100_core @g --ieee-asserts=disable-at-0
        if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
    }
    Get-ChildItem tiki_boot_*.ppm -ErrorAction SilentlyContinue |
        ForEach-Object { python "$root/tools/ppm2png.py" $_.FullName }
} finally {
    Pop-Location
}
