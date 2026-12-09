# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking HDMI/VGA video testbench (tiki_video_hd) with GHDL.
# Two set-ups at 1440 x 576 (the KS3 setting, every Tiki line twice):
# plain, and with the white outline (FRAME).
# Output: sim/out/tiki576_512[_frame]_16c.ppm + .png. Fails if any pixel is
# wrong or the output does not lock to the Tiki frame.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$out  = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null

Push-Location $out
try {
    ghdl -a --std=08 "$root/rtl/tiki/tiki_video.vhd" "$root/rtl/tiki/tiki_video_hd.vhd" "$root/sim/tb/tb_tiki_video_hd.vhd"
    if ($LASTEXITCODE) { throw 'ghdl -a failed' }
    ghdl -e --std=08 tb_tiki_video_hd
    if ($LASTEXITCODE) { throw 'ghdl -e failed' }
    foreach ($frame in @($false, $true)) {
        $g = if ($frame) { 'true' } else { 'false' }
        ghdl -r --std=08 tb_tiki_video_hd "-gFRAME=$g" --ieee-asserts=disable-at-0
        if ($LASTEXITCODE) { throw "ghdl -r failed for FRAME=$g (see the errors above)" }
        $name = if ($frame) { "tiki576_512_frame_16c" } else { "tiki576_512_16c" }
        python "$root/tools/ppm2png.py" "$name.ppm" --yscale 1
    }
} finally {
    Pop-Location
}
