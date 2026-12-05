# Shared modules

Platform-independent helper modules that are not Tiki-specific but are used by the top levels in `platform/`. Examples: line doubler (15 → 31 kHz), dual-port RAM wrappers and colour filters (black and white, green, amber, DAC curve).

| File | Status | What |
|---|---|---|
| `tmds_encoder.vhd` | Self-checking testbench passes (`sim/run_tb_tmds.ps1`) | TMDS encoder for DVI/HDMI, written from the DVI 1.0 specification (the Next's encoder has a non-commercial licence, so it is not used). 8-bit colour → 10-bit symbol, transition minimising and DC balance; control symbols during blanking. One clock latency |

The line doubler comes in milestone 4.
