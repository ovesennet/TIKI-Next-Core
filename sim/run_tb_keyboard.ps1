# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking Next keyboard testbench (ks3_membrane +
# ks3_tiki_keymap) with GHDL. Takes a few seconds. Fails on any wrong key.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/platform/zxnext_ks3/rtl/ks3_membrane.vhd" "$root/platform/zxnext_ks3/rtl/ks3_tiki_keymap.vhd" "$root/sim/tb/tb_ks3_keyboard.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_ks3_keyboard
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    ghdl -r --std=08 tb_ks3_keyboard --ieee-asserts=disable-at-0
    if ($LASTEXITCODE) { throw 'ghdl -r failed (see the errors above)' }
} finally {
    Pop-Location
}
