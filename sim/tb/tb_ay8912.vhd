-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ay8912.vhd  -  Self-checking testbench for ay8912
--
-- The chip clock enable is on every clock here, so times are in chip clocks.
-- Checks:
--   * tone A with period 100: a whole wave every 1600 clocks; period 0 acts
--     as 1 (16 clocks); the level is the register's
--   * all 16 steady levels (tone and noise off), in 3 dB steps
--   * noise on B with period 1: over one whole sequence of the 17-bit shift
--     register (131071 steps of 16 clocks) the output is high for 65536
--   * the 16 envelope shapes, three ramps each, step by step against a model
--     of the data sheet drawings; envelope period 3 gives a step every 48
--   * register read-back masks, port A, and audio = A + B + C
--
-- Run with sim/run_tb_ay.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ay8912 is
end entity;

architecture sim of tb_ay8912 is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal addr_wr, data_wr : std_logic := '0';
  signal din     : std_logic_vector(7 downto 0) := (others => '0');
  signal dout, port_a : std_logic_vector(7 downto 0);
  signal audio   : unsigned(9 downto 0);
  signal ch_a, ch_b, ch_c : unsigned(7 downto 0);

  type vol_t is array (0 to 15) of natural;
  constant VOLS : vol_t := (0, 2, 3, 4, 6, 8, 11, 16, 23, 32, 45, 64, 90, 128, 180, 255);

  -- envelope level at step k (0, 1, ...) for a shape, from the data sheet
  function env_model(shape, k : natural) return natural is
    variable cont, att, alt, hold : boolean;
    variable cyc, pos, base : natural;
  begin
    cont := shape >= 8;
    att  := (shape / 4) mod 2 = 1;
    alt  := (shape / 2) mod 2 = 1;
    hold := shape mod 2 = 1;
    cyc  := k / 16;
    pos  := k mod 16;
    if att then base := pos; else base := 15 - pos; end if;
    if cyc = 0 then
      return base;
    end if;
    if not cont then
      return 0;
    end if;
    if hold then
      if att xor alt then return 15; else return 0; end if;
    end if;
    if alt and cyc mod 2 = 1 then
      return 15 - base;
    end if;
    return base;
  end function;
begin

  clk <= not clk after 25 ns when running else '0';

  dut : entity work.ay8912
    port map (clk => clk, reset => reset, ce => '1', addr_wr => addr_wr,
              data_wr => data_wr, din => din, dout => dout, port_a => port_a,
              audio => audio, ch_a => ch_a, ch_b => ch_b, ch_c => ch_c);

  stim : process
    alias pre is << signal .tb_ay8912.dut.pre : unsigned(3 downto 0) >>;
    variable errors : natural := 0;
    variable n, highs : natural;
    variable ok : boolean;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure wr(r : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      din <= std_logic_vector(to_unsigned(r, 8));
      addr_wr <= '1';
      wait until rising_edge(clk);
      addr_wr <= '0';
      din <= std_logic_vector(to_unsigned(d, 8));
      data_wr <= '1';
      wait until rising_edge(clk);
      data_wr <= '0';
    end procedure;

    procedure clocks(c : natural) is
    begin
      for i in 1 to c loop
        wait until rising_edge(clk);
      end loop;
    end procedure;

  begin
    clocks(5);
    reset <= '0';
    clocks(5);

    ---------------------------------------------------------------------------
    -- tone A
    ---------------------------------------------------------------------------
    wr(0, 100); wr(1, 0);
    wr(7, 16#3E#);          -- tone A on, everything else off
    wr(8, 15);
    clocks(2000);
    -- time between two rising edges
    wait until rising_edge(clk) and ch_a = 0;
    wait until rising_edge(clk) and ch_a /= 0;
    n := 0;
    loop
      wait until rising_edge(clk);
      n := n + 1;
      exit when ch_a = 0;
    end loop;
    loop
      wait until rising_edge(clk);
      n := n + 1;
      exit when ch_a /= 0;
    end loop;
    expect("tone A period 100: a whole wave in 1600 clocks (got " & integer'image(n) & ")", n = 1600);
    expect("tone A level 15 = 255", ch_a = 255);
    expect("B and C silent", ch_b = 0 and ch_c = 0);

    wr(0, 0); wr(1, 0);
    clocks(100);
    wait until rising_edge(clk) and ch_a = 0;
    wait until rising_edge(clk) and ch_a /= 0;
    n := 0;
    loop
      wait until rising_edge(clk);
      n := n + 1;
      exit when ch_a = 0;
    end loop;
    loop
      wait until rising_edge(clk);
      n := n + 1;
      exit when ch_a /= 0;
    end loop;
    expect("tone period 0 acts as 1: 16 clocks (got " & integer'image(n) & ")", n = 16);

    ---------------------------------------------------------------------------
    -- steady levels
    ---------------------------------------------------------------------------
    wr(7, 16#3F#);          -- all off: steady levels
    ok := true;
    for v in 0 to 15 loop
      wr(8, v);
      clocks(20);
      if to_integer(ch_a) /= VOLS(v) then ok := false; end if;
    end loop;
    expect("16 steady levels in 3 dB steps", ok);
    wr(8, 0);

    ---------------------------------------------------------------------------
    -- noise on B, period 1: one whole shift register sequence
    ---------------------------------------------------------------------------
    wr(6, 1);
    wr(7, 16#2F#);          -- noise B on, tones off, noise A/C off
    wr(9, 15);
    highs := 0;
    -- sample in the middle of each 16-clock step
    for s in 1 to 131071 loop
      wait until rising_edge(clk) and pre = "0111";
      if ch_b /= 0 then highs := highs + 1; end if;
    end loop;
    expect("noise: 65536 high steps in one 131071-step sequence (got " &
           integer'image(highs) & ")", highs = 65536);
    wr(9, 0);

    ---------------------------------------------------------------------------
    -- envelope shapes, period 1
    ---------------------------------------------------------------------------
    wr(7, 16#3F#);          -- A steady, level from the envelope
    wr(8, 16#10#);
    wr(11, 1); wr(12, 0);
    for shape in 0 to 15 loop
      wr(13, shape);
      -- the envelope restarts at the next 16-clock tick; step k is shown from
      -- the clock after tick k; sample in the middle of each step
      wait until rising_edge(clk) and pre = "1111";
      ok := true;
      for k in 0 to 47 loop
        wait until rising_edge(clk) and pre = "0111";
        if to_integer(ch_a) /= VOLS(env_model(shape, k)) then
          if ok then
            report "shape " & integer'image(shape) & " step " & integer'image(k) &
                   ": got " & integer'image(to_integer(ch_a)) & ", expected " &
                   integer'image(VOLS(env_model(shape, k))) severity error;
          end if;
          ok := false;
        end if;
      end loop;
      expect("envelope shape " & integer'image(shape) & ", 48 steps", ok);
    end loop;

    -- envelope period 3: a step every 48 clocks (shape 12 rises 0..15 again)
    wr(11, 3);
    wr(13, 12);
    wait until rising_edge(clk) and ch_a = VOLS(5);
    n := 0;
    loop
      wait until rising_edge(clk);
      n := n + 1;
      exit when ch_a /= VOLS(5);
    end loop;
    expect("envelope period 3: a step every 48 clocks (got " & integer'image(n) & ")", n = 48);

    ---------------------------------------------------------------------------
    -- registers
    ---------------------------------------------------------------------------
    wr(1, 16#FF#);
    clocks(1);
    expect("R1 reads back 4 bits (0F)", dout = x"0F");
    wr(6, 16#FF#);
    clocks(1);
    expect("R6 reads back 5 bits (1F)", dout = x"1F");
    wr(14, 16#A5#);
    clocks(1);
    expect("port A shows R14", port_a = x"A5" and dout = x"A5");

    wr(7, 16#3F#);
    wr(8, 15); wr(9, 12); wr(10, 7);
    clocks(20);
    expect("audio = A + B + C (" & integer'image(to_integer(audio)) & ")",
           to_integer(audio) = 255 + 90 + 16);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: ay8912";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
