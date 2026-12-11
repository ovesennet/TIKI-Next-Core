-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- Tiki-100 on the ZX Spectrum Next KS3 (Issue 5).
--
-- Clocks (from the 50 MHz oscillator):
--   PLL   clk_sys  20 MHz        the Tiki-100 core: 20 MHz dot clock
--                                (ce_pix always on), Z80 at 4 MHz (ce_cpu
--                                every 5th clock)
--   MMCM  clk_pix  54.0625 MHz   1440 x 576 at 50 Hz (0.12 % above the
--                                standard 54 MHz)
--         clk_ph   54.0625 MHz   delayed approx. 3 ns, for the VGA colour pins
--         clk_x5   270.3125 MHz  HDMI serializers
--
-- Start-up: the Next firmware loads the monitor ROM (resource=TIKI203W.ROM,0)
-- and the helper CPU's program (resource=TIKIHELP.BIN,1) into the SRAM.
-- ks3_tiki_system copies the ROM into the core, then starts the Tiki and the
-- helper. The helper reads the SD card (FAT) and copies disk images into the
-- SRAM for the floppy controller.
--
-- Video: tiki_video_hd doubles the Tiki's own lines to 1440 x 576, 50 Hz
-- (CEA-861 mode 29 timing with 1730 pixels per line and 624 lines, so a
-- frame lasts exactly one Tiki frame and the output stays locked to it),
-- the same signal on VGA and HDMI. The Tiki picture is 1024 x 512 in the
-- middle (every line twice). 576 lines is the timing the
-- Next and its other cores use, so monitors scale it to the whole screen;
-- 1280 x 720 was tried first, and a monitor showed it pixel for pixel in the
-- middle of its 1080p panel, far too small.
--
-- The reset button restarts the Tiki (the ROM stays loaded).
--
-- Keyboard: ks3_membrane scans the Next keyboard and ks3_tiki_keymap turns
-- it into the Tiki key matrix (see that file for which key gives what).
-- A PS/2 keyboard works at the same time (tiki_ps2_keymap, positional
-- mapping as in MAME). The Next can swap the keyboard and mouse between the
-- two PS/2 pin pairs, so both pairs have a receiver; the PS/2 lines are only
-- read, never driven.
--
-- Floppy: disk images from the SD card through the helper CPU (see
-- ks3_tiki_system, ks3_helper and firmware/).
--
-- Disk menu: the DRIVE side button (DivMMC) or F12 on a PS/2 keyboard asks
-- the helper for its menu; the NMI side button (Multiface) or F11 for its
-- key help page. osd_text draws the helper's text window over the HDMI/VGA
-- picture.
--
-- Sound: the AY-3-8912 (mono) through a low-pass and a return-to-zero
-- delta-sigma DAC to both channels of the audio jack and to the internal
-- speaker.
--
-- HDMI audio: the same sound, 48 kHz on both channels (hdmi_tx data islands).
-- Floppy drive sounds (drive_sound, samples in SRAM from DRIVESND.BIN) are
-- mixed into both.
--
-- Not yet connected: serial ports.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity tiki100_top_ks3 is
  generic (
    ROM_PAGE    : natural := 0;    -- SRAM page (16 KB) the firmware loads the ROM to
    VIDEO_FRAME : boolean := false; -- white outline on the picture edge (size check)
    KEYTEST     : natural := 0      -- 1: Next keys type their position (diagnosis)
  );
  port (
    clock_50_i    : in    std_logic;
    btn_reset_n_i : in    std_logic;
    btn_divmmc_n_i    : in std_logic;   -- side button DRIVE: disk menu
    btn_multiface_n_i : in std_logic;   -- side button NMI: key help

    -- SRAM
    ram_addr_o    : out   std_logic_vector(20 downto 0);
    ram_data_io   : inout std_logic_vector(15 downto 0);
    ram_cs_n_o    : out   std_logic;
    ram_oe_n_o    : out   std_logic;
    ram_we_n_o    : out   std_logic;
    ram_lb_n_o    : out   std_logic;
    ram_ub_n_o    : out   std_logic;

    -- VGA
    rgb_r_o       : out   std_logic_vector(3 downto 0);
    rgb_g_o       : out   std_logic_vector(3 downto 0);
    rgb_b_o       : out   std_logic_vector(3 downto 0);
    hsync_o       : out   std_logic;
    vsync_o       : out   std_logic;
    vgaclk_o      : out   std_logic;
    vgaclkn_o     : out   std_logic;

    -- HDMI
    hdmi_p_o      : out   std_logic_vector(3 downto 0);
    hdmi_n_o      : out   std_logic_vector(3 downto 0);

    -- SD card (SPI)
    sd_cs0_n_o    : out   std_logic;
    sd_cs1_n_o    : out   std_logic;
    sd_sclk_o     : out   std_logic;
    sd_mosi_o     : out   std_logic;
    sd_miso_i     : in    std_logic;

    -- ESP Wi-Fi module UART: the Tiki's serial port A (ks3_esp_uart)
    esp_tx_o      : out   std_logic;
    esp_rx_i      : in    std_logic;
    esp_cts_n_o   : out   std_logic;

    -- Kept inactive
    flash_cs_n_o  : out   std_logic;
    keyb_row_o    : out   std_logic_vector(7 downto 0);
    keyb_col_i    : in    std_logic_vector(6 downto 0);
    ps2_clk_io    : inout std_logic;
    ps2_data_io   : inout std_logic;
    ps2_pin6_io   : inout std_logic;    -- second PS/2 device: clock
    ps2_pin2_io   : inout std_logic;    -- second PS/2 device: data
    bus_rst_n_io  : inout std_logic;
    audioext_l_o  : out   std_logic;
    audioext_r_o  : out   std_logic;
    audioint_o    : out   std_logic
  );
end entity;

architecture rtl of tiki100_top_ks3 is
  signal sera_tx_data, sera_rx_data : std_logic_vector(7 downto 0);
  signal sera_tx_done, sera_rx_valid, sera_rx_ready : std_logic;
  signal sera_dtr_n, sera_dcd_n, sera_cts_n : std_logic;
  signal esp_rx_data, esp_tx_data : std_logic_vector(7 downto 0);
  signal esp_rx_valid, esp_rx_ready, esp_tx_wr, esp_tx_full : std_logic;

  -- clocks
  signal pll_fb, pll_clk0, pll_locked     : std_logic;
  signal mmcm_fb, mmcm_fb_buf             : std_logic;
  signal mmcm_clk0, mmcm_clk1, mmcm_clk2  : std_logic;
  signal mmcm_locked                      : std_logic;
  signal clk_sys, clk_pix, clk_ph, clk_x5 : std_logic;

  -- resets
  signal sys_rst_sync : std_logic_vector(3 downto 0) := (others => '1');
  signal sys_rst      : std_logic;
  signal pix_rst_sync : std_logic_vector(7 downto 0) := (others => '1');
  signal pix_rst      : std_logic;
  signal btn_sync     : std_logic_vector(2 downto 0) := (others => '1');

  signal btn_reset  : std_logic;
  signal menu_sync  : std_logic_vector(2 downto 0) := (others => '0');
  signal help_sync  : std_logic_vector(2 downto 0) := (others => '0');
  signal menu_btn   : std_logic;
  signal help_btn   : std_logic;
  signal ps2_f11    : std_logic_vector(1 downto 0);
  signal ps2_f12    : std_logic_vector(1 downto 0);
  signal osd_we     : std_logic;
  signal osd_addr   : std_logic_vector(10 downto 0);
  signal osd_data   : std_logic_vector(7 downto 0);
  signal osd_show   : std_logic;
  signal rgb_o      : std_logic_vector(7 downto 0);
  signal audio      : unsigned(9 downto 0);
  signal drive_snd  : signed(15 downto 0);
  signal mix_dac    : unsigned(11 downto 0) := (others => '0');
  signal mix_hdmi   : signed(15 downto 0) := (others => '0');
  signal audio_bit  : std_logic;
  -- low-pass in front of the DAC: two one-pole stages, 6 fraction bits
  signal lp_cnt     : natural range 0 to 19 := 0;
  signal lp1, lp2   : signed(19 downto 0) := (others => '0');  -- 0..4095 x 64
  -- HDMI audio: a sample handshake from clk_pix (48 kHz) to clk_sys and back
  signal aud_tick, aud_valid : std_logic := '0';
  signal aud_req, aud_ack    : std_logic := '0';   -- toggles
  signal req_s, ack_s        : std_logic_vector(2 downto 0) := (others => '0');
  signal aud_hold            : signed(15 downto 0) := (others => '0');
  signal aud_s               : signed(15 downto 0) := (others => '0');
  signal de_o, hs_o, vs_o : std_logic;

  -- video
  signal ext_addr   : std_logic_vector(10 downto 0);
  signal next_keys  : std_logic_vector(55 downto 0);
  signal tiki_keys  : std_logic_vector(12*8-1 downto 0);
  signal next_tiki  : std_logic_vector(12*8-1 downto 0);
  type ps2_keys_arr is array (0 to 1) of std_logic_vector(12*8-1 downto 0);
  signal ps2_keys   : ps2_keys_arr;
  type ps2_code_arr is array (0 to 1) of std_logic_vector(7 downto 0);
  signal ps2_code   : ps2_code_arr;
  signal ps2_valid  : std_logic_vector(1 downto 0);
  signal ps2_err    : std_logic_vector(1 downto 0);
  signal ps2_c      : std_logic_vector(1 downto 0);
  signal ps2_d      : std_logic_vector(1 downto 0);
  signal ext_q      : std_logic_vector(7 downto 0);
  signal ext_sync   : std_logic;
  signal rgb        : std_logic_vector(7 downto 0);
  signal de, hs, vs, hs_n, vs_n : std_logic;
  signal r8, g8, b8 : std_logic_vector(7 downto 0);

begin

  ---------------------------------------------------------------------------
  -- Clocks
  ---------------------------------------------------------------------------
  pll : PLLE2_BASE
    generic map (
      CLKIN1_PERIOD  => 20.0,
      DIVCLK_DIVIDE  => 1,
      CLKFBOUT_MULT  => 16,       -- VCO 800 MHz
      CLKOUT0_DIVIDE => 40        -- 20 MHz
    )
    port map (
      CLKIN1 => clock_50_i, CLKFBIN => pll_fb, CLKFBOUT => pll_fb,
      CLKOUT0 => pll_clk0, LOCKED => pll_locked, PWRDWN => '0', RST => '0');

  bufg_sys : BUFG port map (I => pll_clk0, O => clk_sys);

  mmcm : MMCME2_BASE
    generic map (
      CLKIN1_PERIOD    => 20.0,
      DIVCLK_DIVIDE    => 1,
      CLKFBOUT_MULT_F  => 21.625,  -- VCO 1081.25 MHz
      CLKOUT0_DIVIDE_F => 20.0,    -- 54.0625 MHz
      CLKOUT1_DIVIDE   => 20,      -- 54.0625 MHz, 58.5 degrees = approx. 3 ns later
      CLKOUT1_PHASE    => 58.5,
      CLKOUT2_DIVIDE   => 4        -- 270.3125 MHz
    )
    port map (
      CLKIN1 => clock_50_i, CLKFBIN => mmcm_fb_buf, CLKFBOUT => mmcm_fb,
      CLKOUT0 => mmcm_clk0, CLKOUT1 => mmcm_clk1, CLKOUT2 => mmcm_clk2,
      LOCKED => mmcm_locked, PWRDWN => '0', RST => '0');

  bufg_fb  : BUFG port map (I => mmcm_fb,   O => mmcm_fb_buf);
  bufg_pix : BUFG port map (I => mmcm_clk0, O => clk_pix);
  bufg_ph  : BUFG port map (I => mmcm_clk1, O => clk_ph);
  bufg_x5  : BUFG port map (I => mmcm_clk2, O => clk_x5);

  ---------------------------------------------------------------------------
  -- Resets
  ---------------------------------------------------------------------------
  process (clk_sys, pll_locked)
  begin
    if pll_locked = '0' then
      sys_rst_sync <= (others => '1');
    elsif rising_edge(clk_sys) then
      sys_rst_sync <= sys_rst_sync(2 downto 0) & '0';
    end if;
  end process;
  sys_rst <= sys_rst_sync(3);

  process (clk_pix, mmcm_locked)
  begin
    if mmcm_locked = '0' then
      pix_rst_sync <= (others => '1');
    elsif rising_edge(clk_pix) then
      pix_rst_sync <= pix_rst_sync(6 downto 0) & '0';
    end if;
  end process;
  pix_rst <= pix_rst_sync(7);

  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      btn_sync <= btn_sync(1 downto 0) & btn_reset_n_i;
    end if;
  end process;

  btn_reset <= not btn_sync(2);

  -- menu request: DRIVE side button or F12; help: NMI side button or F11
  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      menu_sync <= menu_sync(1 downto 0) & (not btn_divmmc_n_i);
      help_sync <= help_sync(1 downto 0) & (not btn_multiface_n_i);
    end if;
  end process;
  menu_btn <= menu_sync(2) or ps2_f12(0) or ps2_f12(1);
  help_btn <= help_sync(2) or ps2_f11(0) or ps2_f11(1);

  ---------------------------------------------------------------------------
  -- The Tiki-100 with the helper CPU, SRAM and SD card
  ---------------------------------------------------------------------------
  -- serial port A: a Hayes modem (its own CPU) on the ESP Wi-Fi module
  modem : entity work.ks3_modem
    port map (
      clk           => clk_sys,
      reset         => sys_rst,
      tiki_tx_data  => sera_tx_data,
      tiki_tx_done  => sera_tx_done,
      tiki_rx_data  => sera_rx_data,
      tiki_rx_valid => sera_rx_valid,
      tiki_rx_ready => sera_rx_ready,
      tiki_dtr_n    => sera_dtr_n,
      tiki_dcd_n    => sera_dcd_n,
      tiki_cts_n    => sera_cts_n,
      esp_rx_data   => esp_rx_data,
      esp_rx_valid  => esp_rx_valid,
      esp_rx_ready  => esp_rx_ready,
      esp_tx_data   => esp_tx_data,
      esp_tx_wr     => esp_tx_wr,
      esp_tx_full   => esp_tx_full,
      dbg_wr        => open,
      dbg_char      => open
    );

  esp : entity work.ks3_esp_uart
    port map (
      clk       => clk_sys,
      reset     => sys_rst,
      tx_data   => esp_tx_data,
      tx_wr     => esp_tx_wr,
      tx_full   => esp_tx_full,
      rx_data   => esp_rx_data,
      rx_valid  => esp_rx_valid,
      rx_ready  => esp_rx_ready,
      esp_tx    => esp_tx_o,
      esp_rx    => esp_rx_i,
      esp_cts_n => esp_cts_n_o
    );

  system : entity work.ks3_tiki_system
    generic map (ROM_PAGE => ROM_PAGE)
    port map (
      clk        => clk_sys,
      reset      => sys_rst,
      btn_reset  => btn_reset,
      keys       => tiki_keys,
      rgb        => open,
      de         => open,
      hsync_n    => open,
      vsync_n    => open,
      ext_clk    => clk_pix,
      ext_addr   => ext_addr,
      ext_q      => ext_q,
      ext_sync   => ext_sync,
      audio      => audio,
      drive_snd  => drive_snd,
      sera_tx_data  => sera_tx_data,
      sera_tx_done  => sera_tx_done,
      sera_rx_data  => sera_rx_data,
      sera_rx_valid => sera_rx_valid,
      sera_rx_ready => sera_rx_ready,
      sera_dtr_n    => sera_dtr_n,
      sera_dcd_n    => sera_dcd_n,
      sera_cts_n    => sera_cts_n,
      ram_addr   => ram_addr_o,
      ram_data   => ram_data_io,
      ram_cs_n   => ram_cs_n_o,
      ram_oe_n   => ram_oe_n_o,
      ram_we_n   => ram_we_n_o,
      ram_lb_n   => ram_lb_n_o,
      ram_ub_n   => ram_ub_n_o,
      sd_cs0_n   => sd_cs0_n_o,
      sd_cs1_n   => sd_cs1_n_o,
      sd_sck     => sd_sclk_o,
      sd_mosi    => sd_mosi_o,
      sd_miso    => sd_miso_i,
      fd_busy    => open,
      hd_busy    => open,
      menu_btn   => menu_btn,
      help_btn   => help_btn,
      osd_we     => osd_we,
      osd_addr   => osd_addr,
      osd_data   => osd_data,
      osd_show   => osd_show,
      dbg_wr     => open,
      dbg_char   => open
    );

  ---------------------------------------------------------------------------
  -- Keyboard: Next membrane -> Tiki key matrix
  ---------------------------------------------------------------------------
  membrane : entity work.ks3_membrane
    port map (
      clk   => clk_sys,
      reset => sys_rst,
      row_o => keyb_row_o,
      col_i => keyb_col_i,
      keys  => next_keys
    );

  keymap : entity work.ks3_tiki_keymap
    generic map (KEYTEST => KEYTEST /= 0)
    port map (
      next_keys => next_keys,
      tiki_keys => next_tiki
    );

  -- PS/2 keyboard on either pin pair (read only)
  ps2_clk_io  <= 'Z';
  ps2_data_io <= 'Z';
  ps2_pin6_io <= 'Z';
  ps2_pin2_io <= 'Z';
  ps2_c <= ps2_pin6_io & ps2_clk_io;
  ps2_d <= ps2_pin2_io & ps2_data_io;

  ps2_gen : for i in 0 to 1 generate
    rx : entity work.ps2_rx
      generic map (CLK_HZ => 20_000_000)
      port map (
        clk      => clk_sys,
        reset    => sys_rst,
        ps2_clk  => ps2_c(i),
        ps2_data => ps2_d(i),
        code     => ps2_code(i),
        valid    => ps2_valid(i),
        err      => ps2_err(i)
      );

    map_i : entity work.tiki_ps2_keymap
      port map (
        clk   => clk_sys,
        reset => sys_rst,
        code  => ps2_code(i),
        valid => ps2_valid(i),
        err   => ps2_err(i),
        keys  => ps2_keys(i),
        f11   => ps2_f11(i),
        f12   => ps2_f12(i)
      );
  end generate;

  tiki_keys <= next_tiki or ps2_keys(0) or ps2_keys(1);

  ---------------------------------------------------------------------------
  -- Video: 1440 x 576 on VGA and HDMI
  ---------------------------------------------------------------------------
  video : entity work.tiki_video_hd
    generic map (FRAME => VIDEO_FRAME)
    port map (
      clk       => clk_pix,
      reset     => pix_rst,
      buf_addr  => ext_addr,
      buf_q     => ext_q,
      sync      => ext_sync,
      locked    => open,
      rgb       => rgb,
      de        => de,
      hsync     => hs,
      vsync     => vs
    );

  -- the helper's menu window over the picture
  osd : entity work.osd_text
    port map (
      wclk    => clk_sys,
      we      => osd_we,
      waddr   => osd_addr,
      wdata   => osd_data,
      show    => osd_show,
      clk     => clk_pix,
      rgb_in  => rgb,
      de_in   => de,
      hs_in   => hs,
      vs_in   => vs,
      rgb_out => rgb_o,
      de_out  => de_o,
      hs_out  => hs_o,
      vs_out  => vs_o
    );

  hs_n <= not hs_o;
  vs_n <= not vs_o;

  -- RRRGGGBB -> 8 bits per channel
  r8 <= rgb_o(7 downto 5) & rgb_o(7 downto 5) & rgb_o(7 downto 6);
  g8 <= rgb_o(4 downto 2) & rgb_o(4 downto 2) & rgb_o(4 downto 3);
  b8 <= rgb_o(1 downto 0) & rgb_o(1 downto 0) & rgb_o(1 downto 0) & rgb_o(1 downto 0);

  vga : entity work.ks3_vga_ddr
    port map (
      clk_pix    => clk_pix,
      clk_pix_ph => clk_ph,
      reset      => pix_rst,
      r8         => r8,
      g8         => g8,
      b8         => b8,
      hsync_n    => hs_n,     -- 576p uses negative sync
      vsync_n    => vs_n,
      rgb_r_o    => rgb_r_o,
      rgb_g_o    => rgb_g_o,
      rgb_b_o    => rgb_b_o,
      hsync_o    => hsync_o,
      vsync_o    => vsync_o,
      vgaclk_o   => vgaclk_o,
      vgaclkn_o  => vgaclkn_o
    );

  hdmi : entity work.ks3_hdmi_out
    generic map (SERIALIZER => "OSERDES", H_TOTAL => 1730)
    port map (
      clk_pix  => clk_pix,
      clk_x5   => clk_x5,
      reset    => pix_rst,
      r8       => r8,
      g8       => g8,
      b8       => b8,
      de       => de_o,
      hsync    => hs_n,       -- levels as on the wire
      vsync    => vs_n,
      aud_tick  => aud_tick,
      aud_valid => aud_valid,
      aud_l     => aud_s,
      aud_r     => aud_s,
      hdmi_p_o => hdmi_p_o,
      hdmi_n_o => hdmi_n_o
    );

  ---------------------------------------------------------------------------
  -- Unused hardware: inactive
  ---------------------------------------------------------------------------
  flash_cs_n_o <= '1';
  bus_rst_n_io <= 'Z';
  ---------------------------------------------------------------------------
  -- Sound: AY (0-765) through a one-bit DAC, mono to both jack channels and
  -- the internal speaker
  ---------------------------------------------------------------------------
  dac : entity work.sigma_delta_dac
    generic map (WIDTH => 12, CELL => 4)   -- return-to-zero, 5 MHz bit rate
    port map (clk => clk_sys, reset => sys_rst, din => unsigned(lp2(17 downto 6)), dout => audio_bit);

  -- Low-pass for the jack: two one-pole stages, y += (x - y) / 8, at 1 MHz
  -- (every 20 clocks), each about 20 kHz, together -3 dB at about 13 kHz,
  -- -20 dB at 60 kHz and -32 dB at 125 kHz. The AY's noise at the shortest
  -- periods (the drums in "The Hollow") has most of its energy far above
  -- hearing; unfiltered it reached the TV's line input and came out as
  -- distortion (9 December 2026). HDMI needs no filter: the TV keeps only
  -- what is below 24 kHz.
  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      if lp_cnt = 19 then
        lp_cnt <= 0;
        lp1 <= lp1 + shift_right(signed("00" & mix_dac & "000000") - lp1, 3);
        lp2 <= lp2 + shift_right(lp1 - lp2, 3);
      else
        lp_cnt <= lp_cnt + 1;
      end if;
    end if;
  end process;

  -- the mix, as the MiSTer core scales it: AY (0-765) x 4, plus the drive
  -- sound (peak 16000) / 32, about +-500, plus 512, for the 12-bit DAC
  -- (3/4 of it reaches the pin: return-to-zero cells of 4 clocks);
  -- for HDMI the AY around 0 x 32 plus the drive sound / 4.
  -- (9 December 2026: half this level, centred at mid-scale, made the
  -- distortion worse; see sigma_delta_dac.)
  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      mix_dac  <= unsigned(resize(signed('0' & audio) * 4 + 512 +
                                  shift_right(drive_snd, 5), 12));
      mix_hdmi <= shift_left(resize(signed('0' & audio), 16) - 383, 5) +
                  shift_right(drive_snd, 2);
    end if;
  end process;

  -- HDMI: at each 48 kHz tick (clk_pix) ask clk_sys for the sound level;
  -- clk_sys holds it in aud_hold and answers; aud_hold is stable when the
  -- answer arrives. aud_hold is the mixed sample (mix_hdmi).
  process (clk_pix)
  begin
    if rising_edge(clk_pix) then
      aud_valid <= '0';
      if aud_tick = '1' then
        aud_req <= not aud_req;
      end if;
      ack_s <= ack_s(1 downto 0) & aud_ack;
      if ack_s(2) /= ack_s(1) then
        aud_s     <= aud_hold;
        aud_valid <= '1';
      end if;
    end if;
  end process;

  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      req_s <= req_s(1 downto 0) & aud_req;
      if req_s(2) /= req_s(1) then
        aud_hold <= mix_hdmi;
        aud_ack  <= not aud_ack;
      end if;
    end if;
  end process;

  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      audioext_l_o <= audio_bit;
      audioext_r_o <= audio_bit;
      audioint_o   <= audio_bit;
    end if;
  end process;

end architecture;
