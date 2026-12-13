# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
#
# Builds SERTERM.COM and a 400K Tiki-100 data disk holding it.
#
# Usage: ./software/serterm/build.ps1 [-Size 400|800]
# Output in software/serterm/build: SERTERM.COM, serterm.dsk (and .map).
# Needs z88dk (z88dk-z80asm, found on PATH or in C:\z88dk\bin) and Python 3.
param(
    [ValidateSet(400, 800)]
    [int]$Size = 400
)
$ErrorActionPreference = 'Stop'
$here  = $PSScriptRoot
$root  = Split-Path -Parent (Split-Path -Parent $here)
$build = Join-Path $here 'build'
New-Item -ItemType Directory -Force $build | Out-Null

$asm = Get-Command z88dk-z80asm -ErrorAction SilentlyContinue
$asm = if ($asm) { $asm.Source } else { 'C:\z88dk\bin\z88dk-z80asm.exe' }
if (-not (Test-Path $asm)) { throw 'z88dk-z80asm not found (install z88dk to C:\z88dk or put it on PATH)' }
if (-not $env:ZCCCFG) { $env:ZCCCFG = 'C:\z88dk\lib\config' }

& $asm -b -m "-O$build" '-oserterm.bin' (Join-Path $here 'serterm.asm')
if ($LASTEXITCODE) { throw 'z88dk-z80asm failed' }
$com = Join-Path $build 'SERTERM.COM'
Copy-Item (Join-Path $build 'serterm.bin') $com -Force
Write-Host ("SERTERM.COM: {0} bytes" -f (Get-Item $com).Length)

# The disk: a blank (not bootable) Tiki data disk with the program on it
$dsk = Join-Path $build 'serterm.dsk'
python -I (Join-Path $root 'tools/tikidsk.py') new $dsk --size $Size
if ($LASTEXITCODE) { throw 'tikidsk.py new failed' }
python -I (Join-Path $root 'tools/tikidsk.py') add $dsk $com
if ($LASTEXITCODE) { throw 'tikidsk.py add failed' }
python -I (Join-Path $root 'tools/tikidsk.py') list $dsk
