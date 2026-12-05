# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Tommy Ovesen
# Runs the self-checking HDMI/VGA video testbench (tiki_video_hd) with GHDL.
# Three set-ups:
#   1440 x 576, PIC_LINES = 512   (the KS3 setting)
#   1440 x 576, PIC_LINES = 512 with the white outline (FRAME)
#   1280 x 720, PIC_LINES = 720   (fill the height of a 720p frame)
# Output: sim/out/tiki<fmt>_<lines>[_frame]_16c.ppm + .png. Fails if any pixel
# is wrong.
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
    foreach ($run in @(@(576, 512, $false), @(576, 512, $true), @(720, 720, $false))) {
        $fmt = $run[0]; $lines = $run[1]; $frame = $run[2]
        $g = if ($frame) { 'true' } else { 'false' }
        ghdl -r --std=08 tb_tiki_video_hd "-gFMT=$fmt" "-gPIC_LINES=$lines" "-gFRAME=$g" --ieee-asserts=disable-at-0
        if ($LASTEXITCODE) { throw "ghdl -r failed for FMT=$fmt PIC_LINES=$lines FRAME=$g (see the errors above)" }
        $name = if ($frame) { "tiki${fmt}_${lines}_frame_16c" } else { "tiki${fmt}_${lines}_16c" }
        python "$root/tools/ppm2png.py" "$name.ppm" --yscale 1
    }
} finally {
    Pop-Location
}
