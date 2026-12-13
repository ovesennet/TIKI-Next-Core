-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_z80_ctc.vhd  -  Self-checking testbench for z80_ctc
--
-- Wired as in the Tiki-100 (MAME): ce = the 2 MHz CTC clock, trg0 and trg1
-- pulse on every ce, trg2 = zc0, trg3 = zc2.
--
-- Checks: timer period with prescaler 16 and 256, counter mode chained from
-- channel 0, reading the counter, the interrupt vector, priority between
-- channels, "in service" blocking until RETI (ED 4D), timer start on a
-- trigger, software reset, and that disabling interrupts drops a pending one.
--
-- Run with sim/run_tb_ctc.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_z80_ctc is
end entity;

architecture sim of tb_z80_ctc is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal ce      : std_logic := '0';
  signal ch      : std_logic_vector(1 downto 0) := "00";
  signal wr      : std_logic := '0';
  signal din     : std_logic_vector(7 downto 0) := (others => '0');
  signal dout    : std_logic_vector(7 downto 0);
  signal int_n   : std_logic;
  signal iack    : std_logic := '0';
  signal vector  : std_logic_vector(7 downto 0);
  signal fetch   : std_logic := '0';
  signal fetch_d : std_logic_vector(7 downto 0) := (others => '0');
  signal trg, zc : std_logic_vector(3 downto 0);
  signal cecnt   : natural range 0 to 9 := 0;

  -- zero-count pulses counted per channel
  type nat4 is array (0 to 3) of natural;
  signal zcount  : nat4 := (others => 0);
  signal zc_last : nat4 := (others => 0);   -- ce number of the last zc
  signal ce_no   : natural := 0;
  signal zc_per  : nat4 := (others => 0);   -- ce between the last two zc
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  -- ce every 10th clock = 2 MHz
  process (clk)
  begin
    if rising_edge(clk) then
      if cecnt = 9 then cecnt <= 0; ce <= '1'; else cecnt <= cecnt + 1; ce <= '0'; end if;
      if ce = '1' then
        ce_no <= ce_no + 1;
        for i in 0 to 3 loop
          if zc(i) = '1' then
            zcount(i)  <= zcount(i) + 1;
            zc_per(i)  <= ce_no - zc_last(i);
            zc_last(i) <= ce_no;
          end if;
        end loop;
      end if;
    end if;
  end process;

  trg <= zc(2) & zc(0) & "11";

  dut : entity work.z80_ctc
    port map (clk => clk, reset => reset, ce => ce, ch => ch, wr => wr,
              din => din, dout => dout, int_n => int_n, iack => iack,
              vector => vector, fetch => fetch, fetch_d => fetch_d,
              trg => trg, zc => zc);

  stim : process
    variable errors : natural := 0;

    procedure write(c : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      ch  <= std_logic_vector(to_unsigned(c, 2));
      din <= std_logic_vector(to_unsigned(d, 8));
      wr  <= '1';
      wait until rising_edge(clk);
      wr  <= '0';
    end procedure;

    procedure expect(name : string; ok : boolean) is
    begin
      if ok then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    -- interrupt acknowledge cycle; returns the vector
    procedure ack(v : out std_logic_vector(7 downto 0)) is
    begin
      wait until rising_edge(clk);
      iack <= '1';
      for i in 1 to 4 loop wait until rising_edge(clk); end loop;
      v := vector;
      iack <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure op(b : natural) is
    begin
      wait until rising_edge(clk);
      fetch_d <= std_logic_vector(to_unsigned(b, 8));
      fetch   <= '1';
      wait until rising_edge(clk);
      fetch   <= '0';
    end procedure;

    procedure reti is
    begin
      op(16#ED#); op(16#4D#);
    end procedure;

    procedure wait_ce(n : natural) is
    begin
      for i in 1 to n loop
        wait until rising_edge(clk) and ce = '1';
      end loop;
    end procedure;

    variable v : std_logic_vector(7 downto 0);
    variable z0, z2 : natural;
    variable r1, r2 : natural;
  begin
    wait for 200 ns;
    wait until rising_edge(clk);
    reset <= '0';
    wait_ce(2);

    expect("after reset: no interrupt", int_n = '1');

    -- vector 0x40
    write(0, 16#40#);

    -- channel 0: timer, prescaler 16, TC 10, no interrupt -> zc0 every 160 ce
    write(0, 16#05#);              -- timer, presc 16, TC follows, control
    write(0, 10);
    wait_ce(700);
    expect("ch0 timer /16 x 10: zc every 160 ce (got " & integer'image(zc_per(0)) & ")", zc_per(0) = 160);
    expect("ch0 without interrupt enable: no interrupt", int_n = '1');

    -- reading the counter: it goes down
    ch <= "00";
    wait until rising_edge(clk);
    r1 := to_integer(unsigned(dout));
    wait_ce(16);
    wait until rising_edge(clk);
    r2 := to_integer(unsigned(dout));
    expect("ch0 counter read steps down (" & integer'image(r1) & " -> " & integer'image(r2) & ")",
           r2 = r1 - 1 or (r1 = 1 and r2 = 10));

    -- channel 2: counter mode on zc0, TC 3, interrupt -> zc2 every 480 ce
    write(2, 16#C5#);              -- IE, counter mode, TC follows, control
    write(2, 3);
    wait until int_n = '0' for 600 us;
    expect("ch2 counter on zc0: interrupt", int_n = '0');
    ack(v);
    expect("ch2 vector = 44 (got " & to_hstring(v) & ")", v = x"44");
    expect("int_n released after acknowledge", int_n = '1');
    wait_ce(1000);
    expect("ch2 period = 3 x 160 = 480 ce (got " & integer'image(zc_per(2)) & ")", zc_per(2) = 480);
    expect("ch2 in service: next interrupt held back", int_n = '1');
    reti;
    wait until rising_edge(clk);
    expect("after RETI: the waiting ch2 interrupt comes", int_n = '0');
    ack(v);
    reti;

    -- channel 0 interrupt too: priority. Make ch0 interrupt as well.
    write(0, 16#85#);              -- IE, timer /16, TC follows
    write(0, 10);
    -- wait until both are pending: ch2 fires together with every 3rd zc0
    wait until rising_edge(clk) and zc(2) = '1';
    wait_ce(2);
    ack(v);
    expect("ch0 and ch2 pending: ch0 first (vector 40, got " & to_hstring(v) & ")", v = x"40");
    expect("ch0 in service blocks ch2", int_n = '1');
    -- ch0 interrupts can not nest in themselves either; clear it
    reti;
    wait until rising_edge(clk);
    expect("after RETI of ch0: ch2 now", int_n = '0');
    ack(v);
    expect("then ch2 (vector 44, got " & to_hstring(v) & ")", v = x"44");
    reti;

    -- disabling interrupts drops pending ones; software reset stops counting
    write(0, 16#03#);              -- ch0: reset, no IE
    write(2, 16#03#);              -- ch2: reset, no IE
    wait until rising_edge(clk);
    wait until rising_edge(clk);
    expect("after disabling: no interrupt", int_n = '1');
    z0 := zcount(0);
    z2 := zcount(2);
    wait_ce(1000);
    expect("software reset stops ch0", zcount(0) = z0);
    expect("ch2 stops (reset)", zcount(2) = z2);

    -- channel 1: timer /256 with trigger start (trg1 pulses every ce)
    write(1, 16#AD#);              -- IE, timer, /256, trigger start, TC follows
    write(1, 2);
    wait until int_n = '0' for 2 ms;
    expect("ch1 timer /256 x 2 with trigger start: interrupt", int_n = '0');
    ack(v);
    expect("ch1 vector = 42 (got " & to_hstring(v) & ")", v = x"42");
    reti;
    wait_ce(1200);
    expect("ch1 period = 512 ce (got " & integer'image(zc_per(1)) & ")", zc_per(1) = 512);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: z80_ctc";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
