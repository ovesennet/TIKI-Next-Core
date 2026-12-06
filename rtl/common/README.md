# Shared modules

Platform-independent helper modules that are not Tiki-specific but are used by the top levels in `platform/`. Examples: line doubler (15 → 31 kHz), dual-port RAM wrappers and colour filters (black and white, green, amber, DAC curve).

| File | Status | What |
|---|---|---|
| `z80_ctc.vhd` | Self-checking testbench passes (`sim/run_tb_ctc.ps1`), boots with the monitor | Z80 CTC, written from the data-sheet behaviour: 4 channels, timer (prescaler 16/256) and counter mode, trigger start, software reset, reading the counter, interrupt vector, mode 2 interrupts with channel priority and "in service" until the CPU fetches RETI (ED 4D). Trigger inputs are pulses, not edges |
| `spi_master.vhd` | Self-checking testbench passes (`sim/run_tb_sd.ps1`) | Byte-wide SPI master, mode 0, for SD cards: SCK = clk / (2 × (div + 1)), so 400 kHz for card start-up and 10 MHz after at 20 MHz. MISO is sampled half a period after the card changes it |
| `ps2_rx.vhd` | Self-checking testbench passes (`sim/run_tb_ps2.ps1`) | PS/2 receiver (device to host only): synchronised and glitch-filtered clock, 11-bit frames with start, parity and stop checks, restart after 200 µs without a clock edge in the middle of a frame |
| `tmds_encoder.vhd` | Self-checking testbench passes (`sim/run_tb_tmds.ps1`) | TMDS encoder for DVI/HDMI, written from the DVI 1.0 specification (the Next's encoder has a non-commercial licence, so it is not used). 8-bit colour → 10-bit symbol, transition minimising and DC balance; control symbols during blanking. One clock latency |

The line doubler comes in milestone 4.
