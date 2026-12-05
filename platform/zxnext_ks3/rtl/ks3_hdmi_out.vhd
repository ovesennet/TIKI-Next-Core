-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- HDMI (DVI signalling) output for the ZX Spectrum Next KS3 (Issue 5).
--
-- The KS3 drives the HDMI connector straight from the FPGA (TMDS_33).
-- Channel order on hdmi_p_o/hdmi_n_o, as in the Next's own top level:
--   3 = clock, 2 = red, 1 = green, 0 = blue
--
-- Each 10-bit TMDS symbol is sent LSB first. clk_x5 runs at 5 x the pixel
-- clock and 2 bits are sent per clk_x5 cycle (10 bits per pixel).
-- clk_x5 and clk_pix must come from the same MMCM, rising edges aligned.
--
-- Two serializers (generic SERIALIZER):
--   "ODDR"     a shift register in logic on clk_x5 and an ODDR, as the Next
--              does it. Fine at 27 MHz (clk_x5 = 135 MHz).
--   "OSERDES"  the FPGA's own 10:1 serializers (two OSERDESE2 in cascade).
--              Needed for 720p (74.25 MHz, clk_x5 = 371 MHz), which is too
--              fast for a shift register in logic. reset must be held for a
--              few clk_pix cycles after the clocks are stable.
--
-- No HDMI data islands are sent, so the sink sees plain DVI: RGB video,
-- no audio. Audio can be added later with data islands.

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

entity ks3_hdmi_out is
  generic (
    SERIALIZER : string := "ODDR"   -- "ODDR" or "OSERDES"
  );
  port (
    clk_pix  : in  std_logic;
    reset    : in  std_logic := '0'; -- clk_pix domain, used by "OSERDES"
    clk_x5   : in  std_logic;
    -- video, clk_pix domain
    r8       : in  std_logic_vector(7 downto 0);
    g8       : in  std_logic_vector(7 downto 0);
    b8       : in  std_logic_vector(7 downto 0);
    de       : in  std_logic;
    hsync    : in  std_logic;   -- sync levels as they should appear on the wire
    vsync    : in  std_logic;
    -- KS3 pins
    hdmi_p_o : out std_logic_vector(3 downto 0);
    hdmi_n_o : out std_logic_vector(3 downto 0)
  );
end entity;

architecture rtl of ks3_hdmi_out is

  type sym_array is array (0 to 3) of std_logic_vector(9 downto 0);
  signal sym    : sym_array;                 -- clk_pix domain
  signal shift  : sym_array := (others => (others => '0'));
  signal phase  : integer range 0 to 4 := 0;
  signal serial : std_logic_vector(3 downto 0);

begin

  enc_b : entity work.tmds_encoder
    port map (clk => clk_pix, de => de, d => b8, c => vsync & hsync, q => sym(0));
  enc_g : entity work.tmds_encoder
    port map (clk => clk_pix, de => de, d => g8, c => "00", q => sym(1));
  enc_r : entity work.tmds_encoder
    port map (clk => clk_pix, de => de, d => r8, c => "00", q => sym(2));
  sym(3) <= "0000011111";  -- the clock channel: 5 high, 5 low per pixel

  gen_oddr : if SERIALIZER = "ODDR" generate
    -- load a new symbol every 5 clk_x5 cycles, shift 2 bits per cycle
    process (clk_x5)
    begin
      if rising_edge(clk_x5) then
        if phase = 4 then
          phase <= 0;
          shift <= sym;
        else
          phase <= phase + 1;
          for i in 0 to 3 loop
            shift(i) <= "00" & shift(i)(9 downto 2);
          end loop;
        end if;
      end if;
    end process;

    gen_ch : for i in 0 to 3 generate
      oddr_tmds : ODDR
        generic map (DDR_CLK_EDGE => "SAME_EDGE", INIT => '0', SRTYPE => "ASYNC")
        port map (Q => serial(i), C => clk_x5, CE => '1',
                  D1 => shift(i)(0), D2 => shift(i)(1), R => '0', S => '0');
    end generate;
  end generate;

  gen_oserdes : if SERIALIZER = "OSERDES" generate
    signal sym_q   : sym_array := (others => (others => '0'));
    signal rst_q   : std_logic := '1';
    signal shift1, shift2 : std_logic_vector(3 downto 0);
  begin
    -- register the symbols and the reset in clk_pix (= CLKDIV)
    process (clk_pix)
    begin
      if rising_edge(clk_pix) then
        sym_q <= sym;
        rst_q <= reset;
      end if;
    end process;

    gen_ch : for i in 0 to 3 generate
      -- master: bits 0-7 (D1 is sent first)
      master : OSERDESE2
        generic map (
          DATA_RATE_OQ => "DDR", DATA_RATE_TQ => "SDR", DATA_WIDTH => 10,
          SERDES_MODE => "MASTER", TRISTATE_WIDTH => 1, INIT_OQ => '0', INIT_TQ => '0',
          SRVAL_OQ => '0', SRVAL_TQ => '0', TBYTE_CTL => "FALSE", TBYTE_SRC => "FALSE")
        port map (
          OQ => serial(i), OFB => open, TQ => open, TFB => open,
          SHIFTOUT1 => open, SHIFTOUT2 => open, TBYTEOUT => open,
          CLK => clk_x5, CLKDIV => clk_pix,
          D1 => sym_q(i)(0), D2 => sym_q(i)(1), D3 => sym_q(i)(2), D4 => sym_q(i)(3),
          D5 => sym_q(i)(4), D6 => sym_q(i)(5), D7 => sym_q(i)(6), D8 => sym_q(i)(7),
          OCE => '1', RST => rst_q,
          SHIFTIN1 => shift1(i), SHIFTIN2 => shift2(i),
          T1 => '0', T2 => '0', T3 => '0', T4 => '0', TBYTEIN => '0', TCE => '0');

      -- slave: bits 8-9 on D3/D4, shifted into the master
      slave : OSERDESE2
        generic map (
          DATA_RATE_OQ => "DDR", DATA_RATE_TQ => "SDR", DATA_WIDTH => 10,
          SERDES_MODE => "SLAVE", TRISTATE_WIDTH => 1, INIT_OQ => '0', INIT_TQ => '0',
          SRVAL_OQ => '0', SRVAL_TQ => '0', TBYTE_CTL => "FALSE", TBYTE_SRC => "FALSE")
        port map (
          OQ => open, OFB => open, TQ => open, TFB => open,
          SHIFTOUT1 => shift1(i), SHIFTOUT2 => shift2(i), TBYTEOUT => open,
          CLK => clk_x5, CLKDIV => clk_pix,
          D1 => '0', D2 => '0', D3 => sym_q(i)(8), D4 => sym_q(i)(9),
          D5 => '0', D6 => '0', D7 => '0', D8 => '0',
          OCE => '1', RST => rst_q,
          SHIFTIN1 => '0', SHIFTIN2 => '0',
          T1 => '0', T2 => '0', T3 => '0', T4 => '0', TBYTEIN => '0', TCE => '0');
    end generate;
  end generate;

  gen_obuf : for i in 0 to 3 generate
    obuf_tmds : OBUFDS
      port map (I => serial(i), O => hdmi_p_o(i), OB => hdmi_n_o(i));
  end generate;

end architecture;
