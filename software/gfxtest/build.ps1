# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
#
# Builds GFXTEST.COM and a 400K Tiki-100 data disk holding it.
#
# Usage: ./software/gfxtest/build.ps1 [-Size 400|800]
# Output in software/gfxtest/build: GFXTEST.COM, gfxtest.dsk (and .map).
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

# The font: font8x8 (public domain) from rtl/third_party
python -I (Join-Path $here 'mkfont.py') (Join-Path $root 'rtl/third_party/font8x8/font8x8_basic.h') (Join-Path $build 'font.inc')
if ($LASTEXITCODE) { throw 'mkfont.py failed' }

Remove-Item (Join-Path $build 'gfxtest*.bin') -ErrorAction SilentlyContinue
& $asm -b -m "-I$build" "-O$build" '-ogfxtest.bin' (Join-Path $here 'gfxtest.asm')
if ($LASTEXITCODE) { throw 'z88dk-z80asm failed' }

# One binary per section: the loader (at 0100) followed by the body, which
# the loader copies up to 8000.
$loader = [System.IO.File]::ReadAllBytes((Join-Path $build 'gfxtest_loader.bin'))
$body   = [System.IO.File]::ReadAllBytes((Join-Path $build 'gfxtest_body.bin'))
if (0x8000 + $body.Length -gt 0xC000) { throw "body is $($body.Length) bytes, past C000 (the CCP)" }
$com = Join-Path $build 'GFXTEST.COM'
[System.IO.File]::WriteAllBytes($com, [byte[]]($loader + $body))
Write-Host ("GFXTEST.COM: {0} bytes (loader {1}, body {2} at 8000-{3:X4})" -f `
    ($loader.Length + $body.Length), $loader.Length, $body.Length, (0x8000 + $body.Length - 1))

# The disk: a blank (not bootable) Tiki data disk with the program on it
$dsk = Join-Path $build 'gfxtest.dsk'
python -I (Join-Path $root 'tools/tikidsk.py') new $dsk --size $Size
if ($LASTEXITCODE) { throw 'tikidsk.py new failed' }
python -I (Join-Path $root 'tools/tikidsk.py') add $dsk $com
if ($LASTEXITCODE) { throw 'tikidsk.py add failed' }
python -I (Join-Path $root 'tools/tikidsk.py') list $dsk
