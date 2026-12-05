-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- VGA output for the ZX Spectrum Next KS3 (Issue 5).
--
-- The KS3 has 4 pins per colour. Each pin carries two bits per pixel using
-- DDR: bits 3..0 on the rising edge and bits 7..4 on the falling edge.
-- vgaclk_o clocks the high bits into the ADV7125 DAC and vgaclkn_o clocks
-- the low bits into a 74ALVC574 latch. The scheme (and the 3 ns delayed
-- clock for the colour pins) follows zxnext_top_issue5.vhd from the
-- ZX Spectrum Next FPGA project (Alvin Albrecht, Fabio Belavenuto, GPL v3).

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity ks3_vga_ddr is
  port (
    clk_pix    : in  std_logic;                     -- pixel clock
    clk_pix_ph : in  std_logic;                     -- pixel clock delayed approx. 3 ns
    reset      : in  std_logic;                     -- synchronous to clk_pix
    -- pixel input, registered in clk_pix
    r8         : in  std_logic_vector(7 downto 0);
    g8         : in  std_logic_vector(7 downto 0);
    b8         : in  std_logic_vector(7 downto 0);
    hsync_n    : in  std_logic;
    vsync_n    : in  std_logic;
    -- KS3 pins
    rgb_r_o    : out std_logic_vector(3 downto 0);
    rgb_g_o    : out std_logic_vector(3 downto 0);
    rgb_b_o    : out std_logic_vector(3 downto 0);
    hsync_o    : out std_logic;
    vsync_o    : out std_logic;
    vgaclk_o   : out std_logic;
    vgaclkn_o  : out std_logic
  );
end entity;

architecture rtl of ks3_vga_ddr is
  signal r_q, g_q, b_q : std_logic_vector(7 downto 0) := (others => '0');
  signal hs_q, vs_q    : std_logic_vector(1 downto 0) := "11";
  signal reset_ph      : std_logic := '1';
begin

  -- Sync gets two clocks of delay to match the ADV7125 pipeline.
  process (clk_pix)
  begin
    if rising_edge(clk_pix) then
      hs_q <= hs_q(0) & hsync_n;
      vs_q <= vs_q(0) & vsync_n;
    end if;
  end process;

  -- Colour is moved to the falling edge to give the ODDRs on the
  -- delayed clock half a cycle of setup time.
  process (clk_pix)
  begin
    if falling_edge(clk_pix) then
      r_q      <= r8;
      g_q      <= g8;
      b_q      <= b8;
      reset_ph <= reset;
    end if;
  end process;

  oddr_vgaclk : ODDR
    generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
    port map (Q => vgaclk_o, C => clk_pix, CE => '1',
              D1 => '1', D2 => '0', R => '0', S => reset);

  oddr_vgaclkn : ODDR
    generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
    port map (Q => vgaclkn_o, C => clk_pix, CE => '1',
              D1 => '0', D2 => '1', R => '0', S => reset);

  oddr_hsync : ODDR
    generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
    port map (Q => hsync_o, C => clk_pix, CE => '1',
              D1 => hs_q(1), D2 => hs_q(1), R => '0', S => reset);

  oddr_vsync : ODDR
    generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '1', SRTYPE => "SYNC")
    port map (Q => vsync_o, C => clk_pix, CE => '1',
              D1 => vs_q(1), D2 => vs_q(1), R => '0', S => reset);

  gen_rgb : for i in 0 to 3 generate
    oddr_r : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_r_o(i), C => clk_pix_ph, CE => '1',
                D1 => r_q(i), D2 => r_q(i + 4), R => reset_ph, S => '0');
    oddr_g : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_g_o(i), C => clk_pix_ph, CE => '1',
                D1 => g_q(i), D2 => g_q(i + 4), R => reset_ph, S => '0');
    oddr_b : ODDR
      generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "SYNC")
      port map (Q => rgb_b_o(i), C => clk_pix_ph, CE => '1',
                D1 => b_q(i), D2 => b_q(i + 4), R => reset_ph, S => '0');
  end generate;

end architecture;
