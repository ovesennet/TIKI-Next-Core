# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking testbench for ks3_esp_uart (the UART to the ESP
# Wi-Fi module) with GHDL.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out/esp_uart'
New-Item -ItemType Directory -Force $out | Out-Null
Push-Location $out
try {
    ghdl -a --std=08 "$root/platform/zxnext_ks3/rtl/ks3_esp_uart.vhd" "$root/sim/tb/tb_ks3_esp_uart.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_ks3_esp_uart
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    $log = @(ghdl -r --std=08 tb_ks3_esp_uart --ieee-asserts=disable-at-0 2>&1 | ForEach-Object { "$_" })
    $log | Write-Host
    if (-not ($log -match 'TEST PASSED')) { throw 'tb_ks3_esp_uart failed' }
} finally {
    Pop-Location
}
