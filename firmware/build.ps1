# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Builds the helper CPU firmware with SDCC: firmware/build/TIKIHELP.BIN
# (copied to platform/zxnext_ks3/sdcard/machines/tiki100/).
# Set $env:SDCC_BIN to SDCC's bin folder if it is not found.
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$bin  = $env:SDCC_BIN
if (-not $bin) { $bin = Join-Path $env:LOCALAPPDATA 'Programs/sdcc/bin' }
$sdcc   = Join-Path $bin 'sdcc.exe'
$sdas   = Join-Path $bin 'sdasz80.exe'
$mkbin  = Join-Path $bin 'makebin.exe'
if (-not (Test-Path $sdcc)) { throw "SDCC not found in $bin. Set `$env:SDCC_BIN." }

$out = Join-Path $here 'build'
New-Item -ItemType Directory -Force $out | Out-Null
# the core's version (VERSION in the repo root) as CORE_VERSION in build/version.h
$version = (Get-Content (Join-Path $root 'VERSION') -TotalCount 1).Trim()
Set-Content (Join-Path $out 'version.h') "#define CORE_VERSION `"$version`"" -Encoding ascii
$cflags = @('-mz80', '--opt-code-size', '--std-sdcc11', '-I', "$here/src", '-I', "$here/third_party/fatfs", '-I', $out)
$csrc = @("$here/src/main.c", "$here/src/disk.c", "$here/src/menu.c", "$here/src/osd.c",
          "$here/src/keys.c", "$here/src/sd.c", "$here/src/diskio.c", "$here/src/hd.c",
          "$here/src/print.c",
          "$here/third_party/fatfs/ff.c", "$here/third_party/fatfs/ffunicode.c")

Push-Location $out
try {
    & $sdas -plosgff crt0.rel "$here/src/crt0.s"
    if ($LASTEXITCODE) { throw 'sdasz80 failed' }
    $rels = @('crt0.rel')
    foreach ($c in $csrc) {
        $rel = [IO.Path]::GetFileNameWithoutExtension($c) + '.rel'
        & $sdcc @cflags -c $c -o $rel
        if ($LASTEXITCODE) { throw "sdcc failed on $c" }
        $rels += $rel
    }
    & $sdcc -mz80 --no-std-crt0 --code-loc 0x0080 --data-loc 0xA400 -o tikihelp.ihx @rels
    if ($LASTEXITCODE) { throw 'link failed' }
    & $mkbin -s 49152 -p tikihelp.ihx TIKIHELP.BIN
    if ($LASTEXITCODE) { throw 'makebin failed' }
    $size = (Get-Item TIKIHELP.BIN).Length
    if ($size -gt 0xA400) { throw "TIKIHELP.BIN is $size bytes: the code reaches the data area at A400" }
    Write-Host "TIKIHELP.BIN: $size bytes"
    $sd = Join-Path $root 'platform/zxnext_ks3/sdcard/machines/tiki100'
    if (Test-Path $sd) { Copy-Item TIKIHELP.BIN $sd }
} finally {
    Pop-Location
}
