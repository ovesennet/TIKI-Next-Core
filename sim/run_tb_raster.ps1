# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Printer port sync test: assembles sim/progs/raster_rom.asm (a test ROM
# with a PIO line interrupt that gives every line its own colour), runs it
# in the core testbench with the sync cable on, and checks the pictures with
# tools/check_raster.py: in each frame every line must be one colour, one
# step from the line above. Needs z88dk (z88dk-z80asm).
param([int]$RunMs = 200)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

$asm = Get-Command z88dk-z80asm -ErrorAction SilentlyContinue
$asm = if ($asm) { $asm.Source } else { 'C:\z88dk\bin\z88dk-z80asm.exe' }
if (-not $env:ZCCCFG) { $env:ZCCCFG = 'C:\z88dk\lib\config' }
& $asm -b "-O$out" '-oraster_rom.bin' (Join-Path $PSScriptRoot 'progs/raster_rom.asm')
if ($LASTEXITCODE) { throw 'z88dk-z80asm failed' }
$rom = Join-Path $out 'raster_rom.bin'
$b = [System.IO.File]::ReadAllBytes($rom)
[System.IO.File]::WriteAllBytes($rom, [byte[]]($b + (,0xFF * (8192 - $b.Length))))

& (Join-Path $PSScriptRoot 'run_tb_core.ps1') -RunMs $RunMs -SnapFrames 3 -Rom $rom -Generics '-gPR_SYNC=true', '-gTRACE_FDC=false'
$pics = Get-ChildItem (Join-Path $out 'tiki_boot_*.ppm') | Sort-Object Name
python (Join-Path $root 'tools/check_raster.py') @($pics | Select-Object -Skip 1 | ForEach-Object FullName)
if ($LASTEXITCODE) { throw 'raster check failed' }
