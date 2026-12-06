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
-- Start-up: the Next firmware loads the monitor ROM into SRAM from the SD
-- card (core.cfg: resource=tikirom-2.03w.u10,0, i.e. SRAM page 0). While
-- the Tiki is held in reset, a small loader copies the 8 KB from SRAM into
-- the core's ROM. Then the Tiki starts.
--
-- Video: tiki_video_hd draws the picture from graphics RAM at 1440 x 576,
-- 50 Hz (CEA-861 mode 29), the same signal on VGA and HDMI. The Tiki picture
-- is 1024 x 512 in the middle (every line twice). 576 lines is the timing the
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
-- Not yet connected: sound, floppy, serial ports.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity tiki100_top_ks3 is
  generic (
    ROM_PAGE    : natural := 0;    -- SRAM page (16 KB) the firmware loads the ROM to
    VIDEO_FRAME : boolean := false -- white outline on the picture edge (size check)
  );
  port (
    clock_50_i    : in    std_logic;
    btn_reset_n_i : in    std_logic;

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

    -- Kept inactive
    flash_cs_n_o  : out   std_logic;
    sd_cs0_n_o    : out   std_logic;
    sd_cs1_n_o    : out   std_logic;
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

  -- clock enables
  signal ce_div  : unsigned(2 downto 0) := (others => '0');
  signal ce_cpu  : std_logic := '0';

  -- ROM loader
  type load_state_t is (L_ADDR, L_WAIT1, L_WAIT2, L_READ, L_DONE);
  signal load_state : load_state_t := L_ADDR;
  signal load_idx   : unsigned(12 downto 0) := (others => '0');
  signal load_done  : std_logic := '0';
  signal rom_wr     : std_logic := '0';
  signal rom_addr   : std_logic_vector(12 downto 0) := (others => '0');
  signal rom_data   : std_logic_vector(7 downto 0) := (others => '0');
  signal sram_byte_addr : unsigned(21 downto 0);

  signal tiki_reset : std_logic;

  -- video
  signal ext_addr   : std_logic_vector(13 downto 0);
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
  signal ext_q      : std_logic_vector(15 downto 0);
  signal pal        : std_logic_vector(127 downto 0);
  signal mode       : std_logic_vector(7 downto 0);
  signal scroll     : std_logic_vector(7 downto 0);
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

  tiki_reset <= sys_rst or not load_done or not btn_sync(2);

  -- Z80 clock enable: 4 MHz = every 5th clk_sys
  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      if ce_div = 4 then
        ce_div <= (others => '0');
        ce_cpu <= '1';
      else
        ce_div <= ce_div + 1;
        ce_cpu <= '0';
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- ROM loader: 8 KB from SRAM page ROM_PAGE into the core's ROM
  -- One byte per 4 clocks (200 ns): address, 2 clocks wait, read.
  ---------------------------------------------------------------------------
  sram_byte_addr <= to_unsigned(ROM_PAGE * 16384, 22) + load_idx;

  process (clk_sys)
  begin
    if rising_edge(clk_sys) then
      rom_wr <= '0';
      if sys_rst = '1' then
        load_state <= L_ADDR;
        load_idx   <= (others => '0');
        load_done  <= '0';
        ram_cs_n_o <= '1';
        ram_oe_n_o <= '1';
        ram_lb_n_o <= '1';
        ram_ub_n_o <= '1';
      else
        case load_state is
          when L_ADDR =>
            ram_addr_o <= std_logic_vector(sram_byte_addr(21 downto 1));
            ram_cs_n_o <= '0';
            ram_oe_n_o <= '0';
            ram_lb_n_o <= '0';
            ram_ub_n_o <= '0';
            load_state <= L_WAIT1;
          when L_WAIT1 =>
            load_state <= L_WAIT2;
          when L_WAIT2 =>
            load_state <= L_READ;
          when L_READ =>
            if sram_byte_addr(0) = '0' then
              rom_data <= ram_data_io(7 downto 0);
            else
              rom_data <= ram_data_io(15 downto 8);
            end if;
            rom_addr <= std_logic_vector(load_idx);
            rom_wr   <= '1';
            if load_idx = 8191 then
              load_state <= L_DONE;
            else
              load_idx   <= load_idx + 1;
              load_state <= L_ADDR;
            end if;
          when L_DONE =>
            ram_cs_n_o <= '1';
            ram_oe_n_o <= '1';
            ram_lb_n_o <= '1';
            ram_ub_n_o <= '1';
            load_done  <= '1';
        end case;
      end if;
    end if;
  end process;

  ram_we_n_o  <= '1';
  ram_data_io <= (others => 'Z');

  ---------------------------------------------------------------------------
  -- The Tiki-100
  ---------------------------------------------------------------------------
  core : entity work.tiki100_core
    generic map (EXT_VIDEO => true)
    port map (
      clk         => clk_sys,
      reset       => tiki_reset,
      ce_pix      => '1',
      ce_cpu      => ce_cpu,
      rom_wr      => rom_wr,
      rom_addr    => rom_addr,
      rom_data    => rom_data,
      keys        => tiki_keys,
      rgb         => open,
      de          => open,
      hsync_n     => open,
      vsync_n     => open,
      ext_clk     => clk_pix,
      ext_addr    => ext_addr,
      ext_q       => ext_q,
      pal_out     => pal,
      mode_out    => mode,
      scroll_out  => scroll,
      led_grafikk => open,
      led_lock    => open,
      sysreg_out  => open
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
        keys  => ps2_keys(i)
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
      ram_addr  => ext_addr,
      ram_q     => ext_q,
      pal_in    => pal,
      mode_in   => mode,
      scroll_in => scroll,
      rgb       => rgb,
      de        => de,
      hsync     => hs,
      vsync     => vs
    );

  hs_n <= not hs;
  vs_n <= not vs;

  -- RRRGGGBB -> 8 bits per channel
  r8 <= rgb(7 downto 5) & rgb(7 downto 5) & rgb(7 downto 6);
  g8 <= rgb(4 downto 2) & rgb(4 downto 2) & rgb(4 downto 3);
  b8 <= rgb(1 downto 0) & rgb(1 downto 0) & rgb(1 downto 0) & rgb(1 downto 0);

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
    generic map (SERIALIZER => "OSERDES")
    port map (
      clk_pix  => clk_pix,
      clk_x5   => clk_x5,
      reset    => pix_rst,
      r8       => r8,
      g8       => g8,
      b8       => b8,
      de       => de,
      hsync    => hs_n,       -- levels as on the wire
      vsync    => vs_n,
      hdmi_p_o => hdmi_p_o,
      hdmi_n_o => hdmi_n_o
    );

  ---------------------------------------------------------------------------
  -- Unused hardware: inactive
  ---------------------------------------------------------------------------
  flash_cs_n_o <= '1';
  sd_cs0_n_o   <= '1';
  sd_cs1_n_o   <= '1';
  bus_rst_n_io <= 'Z';
  audioext_l_o <= '0';
  audioext_r_o <= '0';
  audioint_o   <= '0';

end architecture;
