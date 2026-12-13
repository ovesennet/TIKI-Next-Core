-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_osd_text.vhd  -  Self-checking testbench for osd_text
--
-- A small video timing (80 x 50 active pixels) with a picture that differs
-- in every pixel, and a 3 x 2 character window at pixel 10, line 5:
--   row 0: 'A', 'b', '#' inverted;  row 1: ae, ' ', AA (Norwegian letters)
-- Every output pixel of a frame is compared with a model built from the same
-- font ROM: inside the window FG/BG by the font (2x), outside the picture
-- delayed unchanged; de/hsync/vsync come out with the same delay. Then the
-- window is switched off and the whole frame must equal the picture.
--
-- Run with sim/run_tb_osd.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.osd_font_pkg.all;

entity tb_osd_text is
  generic (
    -- true when osd_text is Vivado's netlist (synthesized with COLS=3 ROWS=2
    -- X0=10 Y0=5), which has no generics
    NETLIST : boolean := false
  );
end entity;

architecture sim of tb_osd_text is
  constant H_ACT : natural := 80;
  constant H_TOT : natural := 100;
  constant V_ACT : natural := 50;
  constant V_TOT : natural := 58;     -- 4 sync, 2 back porch, 50 active, 2 front
  constant X0    : natural := 10;
  constant Y0    : natural := 5;
  constant FG    : std_logic_vector(7 downto 0) := x"FF";
  constant BG    : std_logic_vector(7 downto 0) := x"06";

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal hc      : natural range 0 to H_TOT - 1 := 0;
  signal vc      : natural range 0 to V_TOT - 1 := 0;
  signal rgb_in, rgb_out : std_logic_vector(7 downto 0);
  signal de_in, hs_in, vs_in, de_out, hs_out, vs_out : std_logic;

  signal we    : std_logic := '0';
  signal waddr : std_logic_vector(10 downto 0) := (others => '0');
  signal wdata : std_logic_vector(7 downto 0) := (others => '0');
  signal show  : std_logic := '0';

  type text_t is array (0 to 1, 0 to 2) of natural;
  constant TXT : text_t := ((16#41#, 16#62#, 16#80# + 16#23#), (16#01#, 16#20#, 16#06#));

  function pic(x, y : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned((x * 7 + y * 13) mod 256, 8));
  end function;

  function model(x, y : natural; shown : boolean) return std_logic_vector is
    variable c, r, ch, row : natural;
    variable bits : std_logic_vector(7 downto 0);
    variable px   : std_logic;
  begin
    if shown and x >= X0 and x < X0 + 3 * 16 and y >= Y0 and y < Y0 + 2 * 16 then
      c  := (x - X0) / 16;
      r  := (y - Y0) / 16;
      ch := TXT(r, c);
      row := ((y - Y0) mod 16) / 2;
      bits := OSD_FONT((ch mod 128) * 8 + row);
      px := bits(7 - ((x - X0) mod 16) / 2);
      if ch >= 128 then px := not px; end if;
      if px = '1' then return FG; else return BG; end if;
    end if;
    return pic(x, y);
  end function;
begin

  clk <= not clk after 10 ns when running else '0';

  -- video timing: active area first, then blanking; hsync and vsync high
  process (clk)
  begin
    if rising_edge(clk) then
      if hc = H_TOT - 1 then
        hc <= 0;
        if vc = V_TOT - 1 then vc <= 0; else vc <= vc + 1; end if;
      else
        hc <= hc + 1;
      end if;
    end if;
  end process;

  de_in  <= '1' when hc < H_ACT and vc >= 6 and vc < 6 + V_ACT else '0';
  hs_in  <= '1' when hc >= H_ACT + 5 and hc < H_ACT + 15 else '0';
  vs_in  <= '1' when vc < 4 else '0';
  rgb_in <= pic(hc, vc - 6) when de_in = '1' else x"00";

  -- components (not entity instantiation), so that only the branch in use is
  -- bound: the netlist's osd_text has no generics
  rtl_dut : if not NETLIST generate
    component osd_text is
      generic (COLS, ROWS, X0, Y0 : natural; FG, BG : std_logic_vector(7 downto 0));
      port (wclk, we : in std_logic; waddr : in std_logic_vector(10 downto 0);
            wdata : in std_logic_vector(7 downto 0); show, clk : in std_logic;
            rgb_in : in std_logic_vector(7 downto 0); de_in, hs_in, vs_in : in std_logic;
            rgb_out : out std_logic_vector(7 downto 0); de_out, hs_out, vs_out : out std_logic);
    end component;
  begin
    dut : osd_text
      generic map (COLS => 3, ROWS => 2, X0 => X0, Y0 => Y0, FG => FG, BG => BG)
      port map (wclk => clk, we => we, waddr => waddr, wdata => wdata, show => show,
                clk => clk, rgb_in => rgb_in, de_in => de_in, hs_in => hs_in,
                vs_in => vs_in, rgb_out => rgb_out, de_out => de_out,
                hs_out => hs_out, vs_out => vs_out);
  end generate;

  net_dut : if NETLIST generate
    component osd_text is
      port (wclk, we : in std_logic; waddr : in std_logic_vector(10 downto 0);
            wdata : in std_logic_vector(7 downto 0); show, clk : in std_logic;
            rgb_in : in std_logic_vector(7 downto 0); de_in, hs_in, vs_in : in std_logic;
            rgb_out : out std_logic_vector(7 downto 0); de_out, hs_out, vs_out : out std_logic);
    end component;
  begin
    dut : osd_text
      port map (wclk => clk, we => we, waddr => waddr, wdata => wdata, show => show,
                clk => clk, rgb_in => rgb_in, de_in => de_in, hs_in => hs_in,
                vs_in => vs_in, rgb_out => rgb_out, de_out => de_out,
                hs_out => hs_out, vs_out => vs_out);
  end generate;

  stim : process
    variable errors, checked, inside : natural := 0;
    variable x, y : natural;
    variable got_vs : boolean;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    -- check one whole frame of the output; counts its own position
    procedure check_frame(shown : boolean; name : string) is
      variable e0 : natural := errors;
    begin
      checked := 0;
      inside  := 0;
      wait until rising_edge(clk) and vs_out = '1';
      wait until rising_edge(clk) and vs_out = '0';
      y := 0;
      while y < V_ACT loop
        wait until rising_edge(clk) and de_out = '1';
        x := 0;
        while de_out = '1' loop
          if rgb_out /= model(x, y, shown) then
            if errors - e0 < 5 then
              report name & ": pixel " & integer'image(x) & "," & integer'image(y) &
                     " got " & to_hstring(rgb_out) & " expected " &
                     to_hstring(model(x, y, shown)) severity error;
            end if;
            errors := errors + 1;
          end if;
          if shown and x >= X0 and x < X0 + 48 and y >= Y0 and y < Y0 + 32 then
            inside := inside + 1;
          end if;
          checked := checked + 1;
          x := x + 1;
          wait until rising_edge(clk);
        end loop;
        expect(name & ": line " & integer'image(y) & " has " & integer'image(H_ACT) & " pixels",
               x = H_ACT);
        y := y + 1;
      end loop;
      expect(name & ": " & integer'image(checked) & " pixels checked, " &
             integer'image(inside) & " in the window, " &
             integer'image(errors - e0) & " wrong", errors = e0);
    end procedure;

    procedure put(addr, d : natural) is
    begin
      wait until rising_edge(clk);
      waddr <= std_logic_vector(to_unsigned(addr, 11));
      wdata <= std_logic_vector(to_unsigned(d, 8));
      we    <= '1';
      wait until rising_edge(clk);
      we    <= '0';
    end procedure;
  begin
    for r in 0 to 1 loop
      for c in 0 to 2 loop
        put(r * 64 + c, TXT(r, c));
      end loop;
    end loop;
    show <= '1';
    check_frame(true, "window on");

    -- the sync signals come out with the same delay as the picture
    wait until rising_edge(clk) and hs_in = '1';
    for i in 1 to 4 loop wait until rising_edge(clk); end loop;
    expect("hsync delayed by 4 clocks", hs_out = '1');

    show <= '0';
    wait until rising_edge(clk) and vs_in = '1';
    check_frame(false, "window off");

    running <= false;
    if errors = 0 then
      report "TEST PASSED: osd_text";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
