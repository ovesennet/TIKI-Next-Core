# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the whole KS3 system (Tiki core + helper CPU + SRAM and SD card models).
# Builds the firmware and an SD card image first.
# Usage: ./sim/run_tb_system.ps1 -DiskA <a.dsk> [-DiskB <b.dsk>] [-RunMs 3000]
#        [-SnapFrames 50] [-Extra 'PATH=HOSTFILE', ...] [-Dump] [-MenuTest]
#        [-CardImage <card.img>]   (use this card image instead of building one,
#                              e.g. a card_after.img from an earlier run)
# Output in sim/out: sys_<n>.ppm/.png, card.img (and card_after.img with -Dump).
# Uses NVC (see run_tb_core.ps1 for how it is found).
param(
    [string]$DiskA = '',
    [string]$DiskB = '',
    [int]$RunMs = 3000,
    [int]$SnapFrames = 50,
    [string[]]$Extra = @(),
    [switch]$Dump,
    [switch]$MenuTest,
    [string[]]$Generics = @(),
    [string]$CardImage = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

# firmware
& (Join-Path $root 'firmware/build.ps1')
$help = Join-Path $root 'firmware/build/TIKIHELP.BIN'

# SD card image
$files = @()
if ($DiskA) { $files += "TIKI100/A.DSK=$((Resolve-Path $DiskA).Path)" }
if ($DiskB) { $files += "TIKI100/B.DSK=$((Resolve-Path $DiskB).Path)" }
$files += $Extra
$card = Join-Path $out 'card.img'
if ($CardImage) {
    Copy-Item (Resolve-Path $CardImage).Path $card -Force
} else {
    python (Join-Path $root 'tools/mkfatimg.py') $card @files
    if ($LASTEXITCODE) { throw 'mkfatimg failed' }
}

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
    'rtl/common/spi_master.vhd',
    'rtl/common/drive_sound.vhd',
    'rtl/tiki/tiki_fdc.vhd',
    'rtl/tiki/tiki_hdc.vhd',
    'rtl/tiki/tiki100_core.vhd',
    'platform/zxnext_ks3/rtl/ks3_sram.vhd',
    'platform/zxnext_ks3/rtl/ks3_helper.vhd',
    'platform/zxnext_ks3/rtl/ks3_tiki_system.vhd',
    'sim/tb/sram_model.vhd',
    'sim/tb/sd_card_model.vhd',
    'sim/tb/tb_ks3_system.vhd'
) | ForEach-Object { Join-Path $root $_ }

$nvc = $env:NVC
if (-not $nvc) {
    $cmd = Get-Command nvc -ErrorAction SilentlyContinue
    if ($cmd) { $nvc = $cmd.Source }
}
if (-not $nvc) { $nvc = Join-Path $env:LOCALAPPDATA 'Programs/nvc/PFiles/NVC/bin/nvc.exe' }
if (-not (Test-Path $nvc)) { throw 'NVC not found. Set $env:NVC to nvc.exe.' }

$g = @("-gRUN_MS=$RunMs", "-gSNAP_FRAMES=$SnapFrames",
       "-gROM_FILE=$(Join-Path $root 'roms/tikirom-2.03w.u10')",
       "-gHELP_FILE=$help", "-gCARD_IMAGE=$card",
       "-gDRIVESND_FILE=$(Join-Path $root 'platform/zxnext_ks3/sdcard/machines/tiki100/DRIVESND.BIN')")
if ($Dump) { $g += "-gDUMP_FILE=$(Join-Path $out 'card_after.img')" }
if ($MenuTest) { $g += '-gMENU_TEST=true' }
$g += $Generics

Push-Location $out
try {
    Remove-Item sys_*.ppm, sys_*.png -ErrorAction SilentlyContinue
    & $nvc --std=2008 --work=work:nvc_work -a --relaxed $sources
    if ($LASTEXITCODE) { throw 'nvc -a failed' }
    & $nvc --std=2008 --work=work:nvc_work -e tb_ks3_system @g
    if ($LASTEXITCODE) { throw 'nvc -e failed' }
    & $nvc --std=2008 -H 256m --work=work:nvc_work -r tb_ks3_system
    if ($LASTEXITCODE) { throw 'nvc -r failed (see the errors above)' }
    Get-ChildItem sys_*.ppm -ErrorAction SilentlyContinue |
        ForEach-Object { python "$root/tools/ppm2png.py" $_.FullName }
} finally {
    Pop-Location
}
