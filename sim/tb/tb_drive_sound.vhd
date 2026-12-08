-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_drive_sound.vhd  -  Self-checking testbench for drive_sound
--
-- A memory model holds a sound file in the DRIVESND.BIN layout with the real
-- sample lengths. Spindle samples 0-4 hold id * 1000 + position mod 500;
-- head samples 5-8 hold (id - 4) * 6000. So the output tells which spindle
-- sample plays (output mod 6000, / 1000) and which head sample (output /
-- 6000). The clock is 20 MHz with CLK_HZ = 1 MHz, so a 25 kHz tick comes
-- every 40 clocks; all times below are in ticks.
-- Checks:
--   * the header is read (player valid)
--   * motor on with a disk: nothing for 10 ms, then "start loaded", then
--     "run loaded" looping; motor off: "end", then silence
--   * motor on without a disk: "start empty" then "run empty"
--   * a single step: the step sample, then silence
--   * steps 6 ms, 12 ms and 20 ms apart: the matching seek sample loops;
--     after the last step it goes on for 2 x the interval (at least 20 ms),
--     then the step sample plays on from 10 ms in
--   * steps 60 ms apart: single steps only
--   * enable = 0: steps and motor are ignored
-- Run with sim/run_tb_drive_sound.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_drive_sound is
end entity;

architecture sim of tb_drive_sound is
  constant BASE : natural := 16#010000#;
  type nat_array is array (0 to 8) of natural;
  constant LENS : nat_array := (3156, 5006, 2500, 5006, 2500, 1866, 4199, 6439, 8507);

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal enable, motor, loaded, step : std_logic := '0';
  signal req, ack : std_logic := '0';
  signal addr    : std_logic_vector(21 downto 0);
  signal data    : std_logic_vector(7 downto 0) := (others => '0');
  signal sample  : signed(15 downto 0);
  signal tick_n  : natural := 0;

  -- byte of the sound file at offset o
  function file_byte(o : natural) return std_logic_vector is
    variable w, k, start : natural;
    variable v : signed(15 downto 0);
  begin
    if o < 64 then
      k := o / 2;
      if k = 0 then w := 16#4B54#;
      elsif k = 1 then w := 16#5344#;
      elsif k = 2 then w := 9;
      elsif k < 3 + 18 then
        start := 0;
        for i in 0 to (k - 3) / 2 - 1 loop start := start + LENS(i); end loop;
        if (k - 3) mod 2 = 0 then w := start; else w := LENS((k - 3) / 2); end if;
      else
        w := 0;
      end if;
      v := signed(std_logic_vector(to_unsigned(w, 16)));
    else
      k := (o - 64) / 2;
      start := 0;
      w := 0;
      for i in 0 to 8 loop
        if k >= start and k < start + LENS(i) then
          if i <= 4 then
            w := i * 1000 + (k - start) mod 500;
          else
            w := (i - 4) * 6000;
          end if;
        end if;
        start := start + LENS(i);
      end loop;
      v := to_signed(w, 16);
    end if;
    if o mod 2 = 0 then
      return std_logic_vector(v(7 downto 0));
    end if;
    return std_logic_vector(v(15 downto 8));
  end function;
begin

  clk <= not clk after 25 ns when running else '0';

  dut : entity work.drive_sound
    generic map (CLK_HZ => 1000000, BASE => BASE)
    port map (clk => clk, reset => reset, enable => enable, motor => motor,
              loaded => loaded, step => step, mem_req => req, mem_addr => addr,
              mem_ack => ack, mem_data => data, sample => sample);

  -- memory: answers two clocks after a request
  mem : process
  begin
    wait until rising_edge(clk) and req = '1';
    wait until rising_edge(clk);
    ack  <= '1';
    data <= file_byte(to_integer(unsigned(addr)) - BASE);
    wait until rising_edge(clk);
    ack <= '0';
    wait until rising_edge(clk);
  end process;

  stim : process
    alias valid is << signal .tb_drive_sound.dut.valid : std_logic >>;
    alias head_pos is << signal .tb_drive_sound.dut.head_pos : unsigned(15 downto 0) >>;
    variable errors : natural := 0;
    variable ok : boolean;
    variable n, t0 : natural;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure ticks(k : natural) is
    begin
      for i in 1 to k * 40 loop
        wait until rising_edge(clk);
      end loop;
    end procedure;

    impure function spin_id return integer is
      variable v : integer := to_integer(sample);
    begin
      if v <= 0 then return -1; end if;
      return (v mod 6000) / 1000;
    end function;

    impure function head_id return integer is
    begin
      return to_integer(sample) / 6000 + 4;      -- 4 = none
    end function;

    procedure pulse is
    begin
      wait until rising_edge(clk);
      step <= '1';
      wait until rising_edge(clk);
      step <= '0';
    end procedure;
  begin
    for i in 1 to 5 loop wait until rising_edge(clk); end loop;
    reset <= '0';
    enable <= '1';
    wait until valid = '1' for 1 ms;
    expect("header read", valid = '1');

    ---------------------------------------------------------------------------
    -- spindle with a disk
    ---------------------------------------------------------------------------
    loaded <= '1';
    motor  <= '1';
    ticks(200);
    expect("motor on: silent for the first 10 ms", sample = 0);
    ticks(100);
    expect("then start (loaded) (got " & integer'image(spin_id) & ")", spin_id = 1);
    ticks(5006);
    expect("then run (loaded) (got " & integer'image(spin_id) & ")", spin_id = 3);
    ticks(12000);
    expect("run loops", spin_id = 3);
    motor <= '0';
    ticks(10);
    expect("motor off: end (got " & integer'image(spin_id) & ")", spin_id = 4);
    ticks(2600);
    expect("then silence", sample = 0);

    -- without a disk
    loaded <= '0';
    motor  <= '1';
    ticks(300);
    expect("no disk: start (empty)", spin_id = 0);
    ticks(3200);
    expect("no disk: run (empty)", spin_id = 2);
    motor <= '0';
    ticks(2600);
    expect("silence again", sample = 0);

    ---------------------------------------------------------------------------
    -- head
    ---------------------------------------------------------------------------
    pulse;
    ticks(10);
    expect("a step: the step sample", head_id = 5);
    ticks(1900);
    expect("step over: silence", sample = 0);

    -- seeks: interval in ticks, expected sample, timeout after the last step
    for k in 0 to 2 loop
      case k is
        when 0 => n := 150;   -- 6 ms
        when 1 => n := 300;   -- 12 ms
        when others => n := 500;  -- 20 ms
      end case;
      for i in 1 to 6 loop
        pulse;
        ticks(n);
      end loop;
      expect("steps " & integer'image(n / 25) & " ms apart: seek sample " &
             integer'image(6 + k) & " (got " & integer'image(head_id) & ")",
             head_id = 6 + k);
      -- n ticks since the last step already; the timeout is max(500, 2n)
      if n < 250 then t0 := 500; else t0 := 2 * n; end if;
      ticks(t0 - n - 20);
      expect("  still seeking just before the timeout", head_id = 6 + k);
      ticks(40);
      expect("  then the step sample, from 10 ms in (got " & integer'image(head_id) &
             ", position " & integer'image(to_integer(head_pos)) & ")",
             head_id = 5 and head_pos >= 250 and head_pos < 290);
      ticks(2000);
      expect("  then silence", sample = 0);
    end loop;

    -- slow steps: single steps
    ok := true;
    for i in 1 to 3 loop
      pulse;
      ticks(10);
      if head_id /= 5 then ok := false; end if;
      ticks(1490);
    end loop;
    expect("steps 60 ms apart: single steps", ok);
    ticks(500);

    ---------------------------------------------------------------------------
    -- off
    ---------------------------------------------------------------------------
    enable <= '0';
    motor  <= '1';
    pulse;
    ticks(500);
    expect("enable = 0: silent", sample = 0);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: drive_sound";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
