-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- osd_text.vhd  -  Text window over a video picture (on-screen menu)
--
-- A window of COLS x ROWS characters, 8 x 8 font (osd_font_pkg) shown at 2x
-- (each character 16 x 16 pixels), with its top left corner at active pixel
-- X0, line Y0. Inside the window the picture is replaced: text in FG on BG.
-- A character with bit 7 set is drawn inverted (BG on FG), for a cursor bar.
--
-- Text buffer: 64 bytes per row (address = row * 64 + column), written on
-- its own clock (wclk). show (any clock) switches the window on.
--
-- The video passes through with LATENCY clocks of delay (rgb, de, hsync,
-- vsync all delayed alike). The position comes from de and vsync: x counts
-- pixels from the start of de, y counts lines from the end of vsync.
-- Colours are RRRGGGBB.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.osd_font_pkg.all;

entity osd_text is
  generic (
    COLS : natural := 48;
    ROWS : natural := 24;
    X0   : natural := 336;
    Y0   : natural := 96;
    FG   : std_logic_vector(7 downto 0) := x"FF";   -- white
    BG   : std_logic_vector(7 downto 0) := x"06"    -- blue
  );
  port (
    -- text buffer
    wclk    : in  std_logic;
    we      : in  std_logic;
    waddr   : in  std_logic_vector(10 downto 0);
    wdata   : in  std_logic_vector(7 downto 0);
    show    : in  std_logic;

    -- video
    clk     : in  std_logic;
    rgb_in  : in  std_logic_vector(7 downto 0);
    de_in   : in  std_logic;
    hs_in   : in  std_logic;
    vs_in   : in  std_logic;
    rgb_out : out std_logic_vector(7 downto 0);
    de_out  : out std_logic;
    hs_out  : out std_logic;
    vs_out  : out std_logic
  );
end entity;

architecture rtl of osd_text is
  constant LATENCY : natural := 4;

  type text_t is array (0 to 2047) of std_logic_vector(7 downto 0);
  signal text : text_t := (others => x"20");

  signal show_s  : std_logic_vector(1 downto 0) := "00";
  signal x, y    : unsigned(11 downto 0) := (others => '0');
  signal de_d    : std_logic := '0';

  -- pipeline
  signal in1, in2, in3 : std_logic := '0';               -- inside the window
  signal fx1, fx2, fx3 : unsigned(2 downto 0) := (others => '0');
  signal fy1, fy2      : unsigned(2 downto 0) := (others => '0');
  signal taddr         : unsigned(10 downto 0) := (others => '0');
  signal ch            : std_logic_vector(7 downto 0) := x"20";
  signal inv3          : std_logic := '0';
  signal fbyte         : std_logic_vector(7 downto 0) := (others => '0');

  type d8_t is array (1 to LATENCY) of std_logic_vector(7 downto 0);
  type d1_t is array (1 to LATENCY) of std_logic;
  signal rgb_d : d8_t := (others => (others => '0'));
  signal de_dl, hs_dl, vs_dl : d1_t := (others => '0');
begin

  -- text buffer: written on wclk, read on clk
  process (wclk)
  begin
    if rising_edge(wclk) then
      if we = '1' then
        text(to_integer(unsigned(waddr))) <= wdata;
      end if;
    end if;
  end process;

  process (clk)
    variable wx, wy : unsigned(11 downto 0);
    variable inside : boolean;
    variable px     : std_logic;
  begin
    if rising_edge(clk) then
      show_s <= show_s(0) & show;

      -- position of the pixel now on rgb_in
      de_d <= de_in;
      if vs_in = '1' then
        y <= (others => '0');
      elsif de_d = '1' and de_in = '0' then
        y <= y + 1;
      end if;
      if de_in = '0' then
        x <= (others => '0');
      else
        x <= x + 1;
      end if;

      -- stage 1: inside the window? text address
      inside := de_in = '1' and x >= X0 and x < X0 + COLS * 16 and
                y >= Y0 and y < Y0 + ROWS * 16;
      wx := x - X0;
      wy := y - Y0;
      if inside then in1 <= '1'; else in1 <= '0'; end if;
      taddr <= wy(8 downto 4) & wx(9 downto 4);     -- row * 64 + column
      fx1 <= wx(3 downto 1);
      fy1 <= wy(3 downto 1);

      -- stage 2: character
      ch  <= text(to_integer(taddr));
      in2 <= in1;
      fx2 <= fx1;
      fy2 <= fy1;

      -- stage 3: font row
      fbyte <= OSD_FONT(to_integer(unsigned(ch(6 downto 0))) * 8 + to_integer(fy2));
      inv3  <= ch(7);
      in3   <= in2;
      fx3   <= fx2;

      -- stage 4: colour
      px := fbyte(7 - to_integer(fx3)) xor inv3;
      if in3 = '1' and show_s(1) = '1' then
        if px = '1' then
          rgb_out <= FG;
        else
          rgb_out <= BG;
        end if;
      else
        rgb_out <= rgb_d(LATENCY - 1);
      end if;

      -- delay line for the picture and the sync signals
      rgb_d(1) <= rgb_in;
      de_dl(1) <= de_in;
      hs_dl(1) <= hs_in;
      vs_dl(1) <= vs_in;
      for i in 2 to LATENCY loop
        rgb_d(i) <= rgb_d(i - 1);
        de_dl(i) <= de_dl(i - 1);
        hs_dl(i) <= hs_dl(i - 1);
        vs_dl(i) <= vs_dl(i - 1);
      end loop;
    end if;
  end process;

  de_out <= de_dl(LATENCY);
  hs_out <= hs_dl(LATENCY);
  vs_out <= vs_dl(LATENCY);

end architecture;
