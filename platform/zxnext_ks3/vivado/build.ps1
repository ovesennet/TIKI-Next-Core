# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
#
# Builds a KS3 bitstream with Vivado in batch mode.
#   ./platform/zxnext_ks3/vivado/build.ps1                # ks3_hello_top
#   ./platform/zxnext_ks3/vivado/build.ps1 -Top <entity>    # e.g. tiki100_top_ks3
# Set $env:VIVADO to vivado.bat if Vivado is not on PATH or in the default folder.

param([string]$Top = "ks3_hello_top",
      [string]$Generic = "")   # e.g. "KEYTEST=1": test build in build\<top>_test, not copied

$ErrorActionPreference = "Stop"
$here = $PSScriptRoot

$vivado = $env:VIVADO
if (-not $vivado) {
    $cmd = Get-Command vivado.bat -ErrorAction SilentlyContinue
    if ($cmd) { $vivado = $cmd.Source }
}
if (-not $vivado) {
    $vivado = Get-ChildItem "C:\AMDDesignTools\*\Vivado\bin\vivado.bat", "C:\Xilinx\Vivado\*\bin\vivado.bat" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $vivado) { throw "Vivado not found. Set `$env:VIVADO to the path of vivado.bat." }

# the Tiki core needs the modem CPU's program (firmware/modem), and the
# cores menu shows the version from VERSION (core.cfg's name= line)
if ($Top -eq 'tiki100_top_ks3') {
    & (Join-Path $here '../../../firmware/modem/build.ps1')
    $version = (Get-Content (Join-Path $here '../../../VERSION') -TotalCount 1).Trim()
    $cfg = Join-Path $here '../sdcard/machines/tiki100/core.cfg'
    $lines = Get-Content $cfg | ForEach-Object { if ($_ -like 'name=*') { "name=TIKI-100 v$version" } else { $_ } }
    [IO.File]::WriteAllText((Resolve-Path $cfg), (($lines -join "`n") + "`n"))
}

$out = if ($Generic) { Join-Path $here "build\${Top}_test" } else { Join-Path $here "build\$Top" }
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    & $vivado -mode batch -nojournal -log build.log -source (Join-Path $here "build.tcl") -tclargs $Top ($Generic -replace '=', ':')
    if ($LASTEXITCODE -ne 0) { throw "Vivado failed (exit $LASTEXITCODE). See $out\build.log" }
} finally {
    Pop-Location
}
# Only the real core goes into the SD card folder; test designs stay in build/.
if ($Top -eq "tiki100_top_ks3" -and -not $Generic) {
    $sd = Join-Path $here "..\sdcard\machines\tiki100"
    Copy-Item (Join-Path $out "core3.bit") $sd -Force
    Write-Host "Done: $out\core3.bit (also copied to $sd)"
} else {
    Write-Host "Done: $out\core3.bit"
}
