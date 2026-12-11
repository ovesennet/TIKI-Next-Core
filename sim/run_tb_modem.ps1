# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Builds the modem firmware and runs the self-checking modem testbench with GHDL,
# once per ESP model (ESP_MODE 0: no passive receive; 1: passive, AT 1.7
# answers; 2: passive, AT 2.x answers), the three at the same time.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out/modem'
New-Item -ItemType Directory -Force $out | Out-Null

& (Join-Path $root 'firmware/modem/build.ps1')

$t80 = 'T80_Pack', 'T80_ALU', 'T80_MCode', 'T80_Reg', 'T80', 'T80se' |
    ForEach-Object { "$root/rtl/third_party/t80/$_.vhd" }
Push-Location $out
try {
    ghdl -a --std=08 -frelaxed -fsynopsys @t80
    if ($LASTEXITCODE) { throw 'ghdl -a (T80) failed' }
    ghdl -a --std=08 "$root/firmware/modem/build/modem_rom_pkg.vhd" `
        "$root/platform/zxnext_ks3/rtl/ks3_modem.vhd" "$root/sim/tb/tb_ks3_modem.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 -frelaxed -fsynopsys tb_ks3_modem
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    $jobs = 0, 1, 2 | ForEach-Object {
        Start-Job -ArgumentList $out, $_ -ScriptBlock {
            param($dir, $mode)
            Set-Location $dir
            ghdl -r --std=08 -frelaxed -fsynopsys tb_ks3_modem "-gESP_MODE=$mode" `
                --ieee-asserts=disable-at-0 2>&1 | ForEach-Object { "$_" }
        }
    }
    $failed = @()
    foreach ($i in 0..2) {
        $log = @(Receive-Job -Wait -AutoRemoveJob $jobs[$i])
        Write-Host "===== ESP_MODE $i ====="
        $log | Write-Host
        if (-not ($log -match 'TEST PASSED')) { $failed += $i }
    }
    if ($failed) { throw "modem testbench failed for ESP_MODE $($failed -join ', ')" }
    Write-Host 'All three ESP models passed.'
} finally {
    Pop-Location
}
