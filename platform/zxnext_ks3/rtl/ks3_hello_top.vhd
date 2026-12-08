-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- "Hello world" for the ZX Spectrum Next KS3 (Issue 5): a test picture on
-- both VGA and HDMI.
--
-- Purpose: prove that the clock, the MMCM, the DDR VGA output, the HDMI
-- output, the pin file and the build flow work before the Tiki-100 core is
-- put on the board.
--
-- Output: 720 x 576 at 50 Hz (CEA-861 mode 17, 27.000 MHz pixel clock,
-- 31.25 kHz), the same signal on VGA and HDMI. This is the mode the Next
-- itself uses on HDMI at 50 Hz, and the Tiki-100 is a 50 Hz machine.
--
-- Picture, from the top:
--   rows   0-191  8 colour bars (white, yellow, cyan, green, magenta, red,
--                 blue, black) in the Tiki-100 colour format RRRGGGBB
--   rows 192-383  ramps: red (8 steps), green (8 steps), blue (4 steps),
--                 i.e. every level the Tiki palette can make
--   rows 384-575  left: a 1-pixel checkerboard (tests the output timing)
--                 right: a box that moves one pixel per frame (shows that
--                 the design is alive)
--   a 1-pixel white frame around the whole visible area
--
-- Unused board signals are driven to safe, inactive levels.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library unisim;
use unisim.vcomponents.all;

entity ks3_hello_top is
  port (
    clock_50_i   : in    std_logic;

    -- VGA (DDR, see ks3_vga_ddr)
    rgb_r_o      : out   std_logic_vector(3 downto 0);
    rgb_g_o      : out   std_logic_vector(3 downto 0);
    rgb_b_o      : out   std_logic_vector(3 downto 0);
    hsync_o      : out   std_logic;
    vsync_o      : out   std_logic;
    vgaclk_o     : out   std_logic;
    vgaclkn_o    : out   std_logic;

    -- HDMI (TMDS straight from the FPGA, see ks3_hdmi_out)
    hdmi_p_o     : out   std_logic_vector(3 downto 0);
    hdmi_n_o     : out   std_logic_vector(3 downto 0);

    -- Kept inactive
    ram_cs_n_o   : out   std_logic;
    ram_oe_n_o   : out   std_logic;
    ram_we_n_o   : out   std_logic;
    ram_lb_n_o   : out   std_logic;
    ram_ub_n_o   : out   std_logic;
    flash_cs_n_o : out   std_logic;
    sd_cs0_n_o   : out   std_logic;
    sd_cs1_n_o   : out   std_logic;
    keyb_row_o   : out   std_logic_vector(7 downto 0);
    bus_rst_n_io : inout std_logic;
    audioext_l_o : out   std_logic;
    audioext_r_o : out   std_logic;
    audioint_o   : out   std_logic
  );
end entity;

architecture rtl of ks3_hello_top is

  -- 720 x 576 @ 50 Hz (CEA-861 mode 17), negative sync
  constant H_VIS   : natural := 720;
  constant H_FP    : natural := 12;
  constant H_SYNC  : natural := 64;
  constant H_TOTAL : natural := 864;
  constant V_VIS   : natural := 576;
  constant V_FP    : natural := 5;
  constant V_SYNC  : natural := 5;
  constant V_TOTAL : natural := 625;

  type colour_array is array (0 to 7) of std_logic_vector(7 downto 0);
  constant BARS : colour_array := (
    x"FF", x"FC", x"1F", x"1C", x"E3", x"E0", x"03", x"00");

  signal clk_fb, clk_fb_buf    : std_logic;
  signal clk0_mmcm, clk1_mmcm  : std_logic;
  signal clk2_mmcm             : std_logic;
  signal clk_pix, clk_pix_ph   : std_logic;
  signal clk_x5                : std_logic;
  signal locked                : std_logic;
  signal reset_sync            : std_logic_vector(3 downto 0) := (others => '1');
  signal reset                 : std_logic;

  signal hcnt   : unsigned(9 downto 0) := (others => '0');
  signal vcnt   : unsigned(9 downto 0) := (others => '0');
  signal frame  : unsigned(8 downto 0) := (others => '0');

  signal pix    : std_logic_vector(7 downto 0) := (others => '0');  -- RRRGGGBB
  signal hs_n   : std_logic := '1';
  signal vs_n   : std_logic := '1';
  signal de     : std_logic := '0';
  signal r8, g8, b8 : std_logic_vector(7 downto 0);

begin

  ---------------------------------------------------------------------------
  -- Clocks: 50 MHz -> VCO 675 MHz ->
  --   CLKOUT0  27 MHz pixel clock
  --   CLKOUT1  27 MHz delayed approx. 3 ns (28.8°) for the VGA colour pins
  --   CLKOUT2 135 MHz = 5 x pixel clock for the HDMI serializer
  ---------------------------------------------------------------------------
  mmcm : MMCME2_BASE
    generic map (
      CLKIN1_PERIOD    => 20.0,
      DIVCLK_DIVIDE    => 1,
      CLKFBOUT_MULT_F  => 13.5,
      CLKOUT0_DIVIDE_F => 25.0,
      CLKOUT1_DIVIDE   => 25,
      CLKOUT1_PHASE    => 28.8,
      CLKOUT2_DIVIDE   => 5
    )
    port map (
      CLKIN1   => clock_50_i,
      CLKFBIN  => clk_fb_buf,
      CLKFBOUT => clk_fb,
      CLKOUT0  => clk0_mmcm,
      CLKOUT1  => clk1_mmcm,
      CLKOUT2  => clk2_mmcm,
      LOCKED   => locked,
      PWRDWN   => '0',
      RST      => '0'
    );

  bufg_fb  : BUFG port map (I => clk_fb,    O => clk_fb_buf);
  bufg_pix : BUFG port map (I => clk0_mmcm, O => clk_pix);
  bufg_ph  : BUFG port map (I => clk1_mmcm, O => clk_pix_ph);
  bufg_x5  : BUFG port map (I => clk2_mmcm, O => clk_x5);

  process (clk_pix, locked)
  begin
    if locked = '0' then
      reset_sync <= (others => '1');
    elsif rising_edge(clk_pix) then
      reset_sync <= reset_sync(2 downto 0) & '0';
    end if;
  end process;
  reset <= reset_sync(3);

  ---------------------------------------------------------------------------
  -- Timing and test picture
  ---------------------------------------------------------------------------
  process (clk_pix)
    variable x, y   : natural;
    variable c      : std_logic_vector(7 downto 0);
    variable level  : unsigned(2 downto 0);
  begin
    if rising_edge(clk_pix) then
      if reset = '1' then
        hcnt  <= (others => '0');
        vcnt  <= (others => '0');
        frame <= (others => '0');
        pix   <= (others => '0');
        hs_n  <= '1';
        vs_n  <= '1';
        de    <= '0';
      else
        -- counters
        if hcnt = H_TOTAL - 1 then
          hcnt <= (others => '0');
          if vcnt = V_TOTAL - 1 then
            vcnt  <= (others => '0');
            frame <= frame + 1;
          else
            vcnt <= vcnt + 1;
          end if;
        else
          hcnt <= hcnt + 1;
        end if;

        -- sync (negative) and display enable
        if hcnt >= H_VIS + H_FP and hcnt < H_VIS + H_FP + H_SYNC then
          hs_n <= '0';
        else
          hs_n <= '1';
        end if;
        if vcnt >= V_VIS + V_FP and vcnt < V_VIS + V_FP + V_SYNC then
          vs_n <= '0';
        else
          vs_n <= '1';
        end if;
        if hcnt < H_VIS and vcnt < V_VIS then
          de <= '1';
        else
          de <= '0';
        end if;

        -- picture
        x := to_integer(hcnt);
        y := to_integer(vcnt);
        c := x"00";
        if x < H_VIS and y < V_VIS then
          if y < 192 then
            c := BARS(x / 90);
          elsif y < 384 then
            level := to_unsigned(x / 90, 3);
            if y < 256 then
              c := std_logic_vector(level) & "00000";             -- red
            elsif y < 320 then
              c := "000" & std_logic_vector(level) & "00";        -- green
            else
              c := "000000" & std_logic_vector(level(2 downto 1)); -- blue
            end if;
          elsif x < 360 then
            if (hcnt(0) xor vcnt(0)) = '1' then
              c := x"FF";
            end if;
          else
            if x >= 360 + to_integer(frame(7 downto 0)) and
               x <  392 + to_integer(frame(7 downto 0)) and
               y >= 464 and y < 496 then
              c := x"FC";
            else
              c := x"03";
            end if;
          end if;
          if x = 0 or x = H_VIS - 1 or y = 0 or y = V_VIS - 1 then
            c := x"FF";
          end if;
        end if;
        pix <= c;
      end if;
    end if;
  end process;

  -- RRRGGGBB -> 8 bits per channel (repeat the bits)
  r8 <= pix(7 downto 5) & pix(7 downto 5) & pix(7 downto 6);
  g8 <= pix(4 downto 2) & pix(4 downto 2) & pix(4 downto 3);
  b8 <= pix(1 downto 0) & pix(1 downto 0) & pix(1 downto 0) & pix(1 downto 0);

  vga : entity work.ks3_vga_ddr
    port map (
      clk_pix    => clk_pix,
      clk_pix_ph => clk_pix_ph,
      reset      => reset,
      r8         => r8,
      g8         => g8,
      b8         => b8,
      hsync_n    => hs_n,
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
    generic map (H_TOTAL => H_TOTAL, PIX_HZ => 27000000, VIC => 17)
    port map (
      clk_pix  => clk_pix,
      clk_x5   => clk_x5,
      r8       => r8,
      g8       => g8,
      b8       => b8,
      de       => de,
      hsync    => hs_n,
      vsync    => vs_n,
      hdmi_p_o => hdmi_p_o,
      hdmi_n_o => hdmi_n_o
    );

  ---------------------------------------------------------------------------
  -- Unused hardware: inactive
  ---------------------------------------------------------------------------
  ram_cs_n_o   <= '1';
  ram_oe_n_o   <= '1';
  ram_we_n_o   <= '1';
  ram_lb_n_o   <= '1';
  ram_ub_n_o   <= '1';
  flash_cs_n_o <= '1';
  sd_cs0_n_o   <= '1';
  sd_cs1_n_o   <= '1';
  keyb_row_o   <= (others => 'Z');
  bus_rst_n_io <= 'Z';
  audioext_l_o <= '0';
  audioext_r_o <= '0';
  audioint_o   <= '0';

end architecture;
