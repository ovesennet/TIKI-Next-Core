# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking SPI master + SD card model testbench with GHDL,
# for an SDHC and an SDSC card (a few seconds).
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/common/spi_master.vhd" "$root/sim/tb/sd_card_model.vhd" "$root/sim/tb/tb_sd_spi.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_sd_spi
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    foreach ($hc in 'true', 'false') {
        ghdl -r --std=08 tb_sd_spi "-gSDHC=$hc" --ieee-asserts=disable-at-0
        if ($LASTEXITCODE) { throw "ghdl -r failed with SDHC=$hc (see the errors above)" }
    }
} finally {
    Pop-Location
}
