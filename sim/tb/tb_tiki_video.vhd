-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki_video.vhd  -  Self-checking testbench for tiki_video
--
-- 1. Loads a 16-colour test palette through the colour and mode registers,
--    one colour per line, the way the real machine does it.
-- 2. Fills graphics RAM through the CPU port:
--      lines   0-127: 16 vertical colour bars (in 16-colour mode) and a white
--                     line every 32nd line
--      lines 128-255: pseudo-random bytes, so all bit combinations are tried
-- 3. Captures one frame in each mode (11, 01, 10, 00). Every dot is compared
--    with a reference model written after MAME tiki100.cpp (screen_update),
--    and the frame is written to sim/out/tiki_frame_<mode>.ppm.
--      11 = 16 colours / 256,  01 = 2 colours / 1024,  10 = 4 colours / 512
--      00 = hold: the whole frame must be a single colour
--
-- Run with sim/run_tb_video.ps1. The testbench stops with a failure (non-zero
-- exit code) if one or more dots are wrong.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_tiki_video is
end entity;

architecture sim of tb_tiki_video is

  signal clk      : std_logic := '0';
  signal running  : boolean := true;
  signal reset    : std_logic := '1';

  signal cpu_addr : std_logic_vector(14 downto 0) := (others => '0');
  signal cpu_din  : std_logic_vector(7 downto 0)  := (others => '0');
  signal cpu_dout : std_logic_vector(7 downto 0);
  signal cpu_we   : std_logic := '0';

  signal io_addr  : std_logic_vector(4 downto 0) := (others => '0');
  signal io_din   : std_logic_vector(7 downto 0) := (others => '0');
  signal io_wr    : std_logic := '0';

  signal scroll   : std_logic_vector(7 downto 0) := (others => '0');

  signal rgb      : std_logic_vector(7 downto 0);
  signal de       : std_logic;
  signal hsync_n  : std_logic;
  signal vsync_n  : std_logic;

  -- RRRGGGBB, CGA-like: 8 half-intensity + 8 full-intensity colours
  type pal_t is array (0 to 15) of std_logic_vector(7 downto 0);
  constant TEST_PAL : pal_t := (
    x"00", x"02", x"10", x"12", x"80", x"82", x"90", x"92",
    x"49", x"03", x"1C", x"1F", x"E0", x"E3", x"FC", x"FF");

  -- Graphics RAM contents as a function of the byte address
  function ram_byte(a : natural) return natural is
    variable ln, col, n : natural;
    variable x : unsigned(15 downto 0);
  begin
    ln  := a / 128;
    col := a mod 128;
    if ln < 128 then
      if ln mod 32 = 0 then
        return 16#FF#;                   -- colour 15 (white) in both dots
      else
        n := col / 8;                    -- 16 bars of 8 bytes = 16 dots
        return n * 16 + n;
      end if;
    else
      x := to_unsigned(a, 16) xor x"A5C3";   -- xorshift16
      x := x xor shift_left(x, 7);
      x := x xor shift_right(x, 9);
      x := x xor shift_left(x, 8);
      return to_integer(x(7 downto 0));
    end if;
  end function;

begin

  -- 20 MHz clock, ce_pix always active
  clk <= not clk after 25 ns when running else '0';

  dut : entity work.tiki_video
    port map (
      clk      => clk,
      ce_pix   => '1',
      reset    => reset,
      cpu_addr => cpu_addr,
      cpu_din  => cpu_din,
      cpu_dout => cpu_dout,
      cpu_we   => cpu_we,
      io_addr  => io_addr,
      io_din   => io_din,
      io_wr    => io_wr,
      scroll   => scroll,
      rgb      => rgb,
      de       => de,
      hsync_n  => hsync_n,
      vsync_n  => vsync_n
    );

  stim : process
    procedure io_write(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      io_addr <= std_logic_vector(to_unsigned(a, 5));
      io_din  <= std_logic_vector(to_unsigned(d, 8));
      io_wr   <= '1';
      wait until rising_edge(clk);
      io_wr   <= '0';
    end procedure;

    procedure mem_write(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      cpu_addr <= std_logic_vector(to_unsigned(a, 15));
      cpu_din  <= std_logic_vector(to_unsigned(d, 8));
      cpu_we   <= '1';
      wait until rising_edge(clk);
      cpu_we   <= '0';
    end procedure;

    -- Captures one frame in the given mode, checks every dot and writes a
    -- PPM file. Adds the number of errors to 'errors'.
    procedure capture(mode : natural; name : string; errors : inout natural) is
      file f       : text;
      variable l   : line;
      variable r, g, b : integer;
      variable x, a   : natural;
      variable data   : unsigned(15 downto 0);
      variable cur    : natural := 0;
      variable latch  : boolean;
      variable expect : std_logic_vector(7 downto 0);
      variable first  : std_logic_vector(7 downto 0);
      variable errs   : natural := 0;
    begin
      io_write(16#0C#, mode * 16);       -- select mode, no palette write
      wait until falling_edge(vsync_n);  -- the frame after the mode change
      wait until rising_edge(vsync_n);

      file_open(f, "tiki_frame_" & name & ".ppm", write_mode);
      write(l, string'("P3"));       writeline(f, l);
      write(l, string'("1024 256")); writeline(f, l);
      write(l, string'("255"));      writeline(f, l);

      for y in 0 to 255 loop
        for h in 0 to 63 loop
          -- Reference model (MAME): word = byte A0=1 << 8 | byte A0=0
          a    := y * 128 + h * 2;
          data := to_unsigned(ram_byte(a + 1) * 256 + ram_byte(a), 16);
          for dot in 0 to 15 loop
            case mode is
              when 1      => latch := true;
              when 2      => latch := (dot mod 2) = 0;
              when 3      => latch := (dot mod 4) = 0;
              when others => latch := false;
            end case;
            if latch then
              cur := to_integer(data(3 downto 0));
            end if;
            expect := TEST_PAL(cur);
            -- TEST pattern: bit 1 of the word number is shifted in at bit 15
            data := shift_right(data, 1);
            if (h / 2) mod 2 = 1 then data(15) := '1'; end if;

            -- Wait for the next visible dot from the DUT
            loop
              wait until rising_edge(clk);
              exit when de = '1';
            end loop;
            x := h * 16 + dot;

            if mode = 0 then
              -- Hold mode: every dot must equal the first one
              if x = 0 and y = 0 then first := rgb; end if;
              expect := first;
            end if;

            if rgb /= expect then
              errs := errs + 1;
              if errs <= 10 then
                report "Mode " & name & ": wrong dot (" & integer'image(x) &
                       "," & integer'image(y) & "): got " &
                       integer'image(to_integer(unsigned(rgb))) & ", expected " &
                       integer'image(to_integer(unsigned(expect)))
                  severity error;
              end if;
            end if;

            r := to_integer(unsigned(rgb(7 downto 5))) * 255 / 7;
            g := to_integer(unsigned(rgb(4 downto 2))) * 255 / 7;
            b := to_integer(unsigned(rgb(1 downto 0))) * 255 / 3;
            write(l, r); write(l, string'(" "));
            write(l, g); write(l, string'(" "));
            write(l, b);
            writeline(f, l);
          end loop;
        end loop;
      end loop;

      file_close(f);
      report "Mode " & name & ": " & integer'image(errs) & " errors" severity note;
      errors := errors + errs;
    end procedure;

    variable errors : natural := 0;
  begin
    wait for 200 ns;
    wait until rising_edge(clk);
    reset <= '0';

    -- Palette: disable writing, set colour, select entry + write, wait 2 lines.
    -- The colour register is stored inverted, so we write the inverted value.
    for i in 0 to 15 loop
      io_write(16#0C#, 16#30#);
      io_write(16#14#, to_integer(unsigned(not TEST_PAL(i))));
      io_write(16#0C#, 16#80# + 16#30# + i);
      wait for 130 us;
    end loop;
    io_write(16#0C#, 16#30#);

    -- Graphics RAM: 128 bytes per line
    for a in 0 to 32767 loop
      mem_write(a, ram_byte(a));
    end loop;

    -- Quick check of a CPU read
    wait until rising_edge(clk);
    cpu_addr <= std_logic_vector(to_unsigned(128 + 40, 15));  -- line 1, byte 40
    wait until rising_edge(clk);
    wait until rising_edge(clk);
    if cpu_dout /= x"55" then
      report "CPU read wrong: expected 55" severity error;
      errors := errors + 1;
    end if;

    capture(3, "16c",  errors);
    capture(1, "2c",   errors);
    capture(2, "4c",   errors);
    capture(0, "hold", errors);

    running <= false;
    assert errors = 0
      report "TEST FAILED: " & integer'image(errors) & " errors in total" severity failure;
    report "TEST PASSED: all modes match the reference model" severity note;
    wait;
  end process;

end architecture;
