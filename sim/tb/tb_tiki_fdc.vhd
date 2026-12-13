-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki_fdc.vhd  -  Self-checking testbench for tiki_fdc
--
-- Image memory: 1 MB with a byte pattern that differs in every sector.
-- Drive 0: a 400K image (40 tracks, 2 sides, 10 x 512) at address 0.
-- Drive 1: a 90K image (40 tracks, 1 side, 18 x 128, single density) at
-- address 80000 (hex).
--
-- Time runs 10 times faster than in the Tiki (US_CLKS = 2), so the test
-- takes seconds; the controller counts all its delays in microseconds.
--
-- Checks: not ready, restore, seek with and without verify, seek error,
-- step / step in / step out, index pulses, read sector on both sides, multiple
-- sectors ending in "record not found", sector out of range, wrong density,
-- side 1 of a one-sided disk, read address (with CRC, sector register =
-- track), write sector and read it back, write protect, force interrupt,
-- single density sectors, write track (format).
--
-- Run with sim/run_tb_fdc.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_tiki_fdc is
end entity;

architecture sim of tb_tiki_fdc is
  constant MEM_SIZE : natural := 2**20;
  constant BASE1    : natural := 16#80000#;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';

  signal addr    : std_logic_vector(1 downto 0) := "00";
  signal wr, rd  : std_logic := '0';
  signal din     : std_logic_vector(7 downto 0) := (others => '0');
  signal dout    : std_logic_vector(7 downto 0);
  signal sel     : std_logic_vector(1 downto 0) := "00";
  signal motor   : std_logic := '0';
  signal sden    : std_logic := '0';
  signal wprot   : std_logic_vector(1 downto 0) := "00";

  signal mem_addr : std_logic_vector(21 downto 0);
  signal mem_rd, mem_wr, mem_ack : std_logic := '0';
  signal mem_dout, mem_din : std_logic_vector(7 downto 0) := (others => '0');
  signal step     : std_logic;
  signal step_n   : natural := 0;
  signal step_tprev, step_tlast : time := 0 ns;

  type mem_t is array (0 to MEM_SIZE - 1) of natural range 0 to 255;

  function pattern(i : natural) return natural is
  begin
    return (i + i / 509 + i / 65536) mod 256;
  end function;

  function init_mem return mem_t is
    variable m : mem_t;
  begin
    for i in m'range loop
      m(i) := pattern(i);
    end loop;
    return m;
  end function;

  signal mem : mem_t := init_mem;

  function crc_byte(crc : std_logic_vector(15 downto 0); b : natural) return std_logic_vector is
    variable c : std_logic_vector(15 downto 0) := crc;
    variable v : std_logic_vector(7 downto 0) := std_logic_vector(to_unsigned(b, 8));
  begin
    for i in 7 downto 0 loop
      c := (c(14 downto 0) & '0') xor (x"1021" and (15 downto 0 => c(15) xor v(i)));
    end loop;
    return c;
  end function;
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  dut : entity work.tiki_fdc
    generic map (US_CLKS => 2, RNF_REVS => 5)
    port map (
      clk => clk, reset => reset,
      addr => addr, wr => wr, rd => rd, din => din, dout => dout,
      sel => sel, motor => motor, sden => sden,
      size0 => std_logic_vector(to_unsigned(409600, 20)),
      size1 => std_logic_vector(to_unsigned(92160, 20)),
      base0 => (others => '0'),
      base1 => std_logic_vector(to_unsigned(BASE1, 22)),
      wprot => wprot,
      mem_addr => mem_addr, mem_rd => mem_rd, mem_wr => mem_wr,
      mem_dout => mem_dout, mem_din => mem_din, mem_ack => mem_ack,
      busy_out => open, step_out => step);

  -- step pulses: count them and keep the time between the last two
  step_count : process
  begin
    wait until rising_edge(clk) and step = '1';
    step_n     <= step_n + 1;
    step_tprev <= step_tlast;
    step_tlast <= now;
  end process;

  -- image memory, answers after two clocks
  memory : process (clk)
    variable wait_n : natural := 0;
  begin
    if rising_edge(clk) then
      mem_ack <= '0';
      if (mem_rd = '1' or mem_wr = '1') and mem_ack = '0' then
        if wait_n = 1 then
          wait_n := 0;
          mem_ack <= '1';
          if mem_wr = '1' then
            mem(to_integer(unsigned(mem_addr))) <= to_integer(unsigned(mem_dout));
          else
            mem_din <= std_logic_vector(to_unsigned(mem(to_integer(unsigned(mem_addr))), 8));
          end if;
        else
          wait_n := wait_n + 1;
        end if;
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable v      : std_logic_vector(7 downto 0);
    type buf_t is array (0 to 8191) of natural range 0 to 255;
    variable buf    : buf_t;
    variable n      : natural;
    variable ok     : boolean;
    variable st     : std_logic_vector(7 downto 0);
    variable crc    : std_logic_vector(15 downto 0);
    variable seen   : boolean;
    variable n0     : natural;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure wreg(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      addr <= std_logic_vector(to_unsigned(a, 2));
      din  <= std_logic_vector(to_unsigned(d, 8));
      wr   <= '1';
      wait until rising_edge(clk);
      wr   <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure rreg(a : natural; d : out std_logic_vector(7 downto 0)) is
    begin
      wait until rising_edge(clk);
      addr <= std_logic_vector(to_unsigned(a, 2));
      wait until rising_edge(clk);
      d  := dout;
      rd <= '1';
      wait until rising_edge(clk);
      rd <= '0';
      wait until rising_edge(clk);
    end procedure;

    -- wait until not busy; returns the final status
    procedure wait_done(s : out std_logic_vector(7 downto 0)) is
      variable x : std_logic_vector(7 downto 0);
    begin
      loop
        rreg(0, x);
        exit when x(0) = '0';
      end loop;
      s := x;
    end procedure;

    -- run a read command; collect the data bytes in buf, count in n
    procedure read_cmd(c : natural; s : out std_logic_vector(7 downto 0)) is
      variable x : std_logic_vector(7 downto 0);
    begin
      n := 0;
      wreg(0, c);
      wait for 1 us;
      loop
        rreg(0, x);
        if x(1) = '1' then
          rreg(3, v);
          buf(n) := to_integer(unsigned(v));
          n := n + 1;
        end if;
        exit when x(0) = '0' and x(1) = '0';
      end loop;
      s := x;
    end procedure;

    -- run a write command; data byte i is (i*3 + k) mod 256
    procedure write_cmd(c : natural; k : natural; s : out std_logic_vector(7 downto 0)) is
      variable x : std_logic_vector(7 downto 0);
    begin
      n := 0;
      wreg(0, c);
      wait for 1 us;
      loop
        rreg(0, x);
        if x(1) = '1' then
          wreg(3, (n * 3 + k) mod 256);
          n := n + 1;
        end if;
        exit when x(0) = '0' and x(1) = '0';
      end loop;
      s := x;
    end procedure;

    -- compare buf(0..len-1) with memory at addr
    impure function buf_is(a : natural; len : natural) return boolean is
    begin
      for i in 0 to len - 1 loop
        if buf(i) /= mem(a + i) then
          return false;
        end if;
      end loop;
      return true;
    end function;

    function off400(t, s, sec : natural) return natural is
    begin
      return ((t * 2 + s) * 10 + sec - 1) * 512;
    end function;

    function off90(t, sec : natural) return natural is
    begin
      return BASE1 + (t * 18 + sec - 1) * 128;
    end function;

  begin
    wait for 1 us;
    wait until rising_edge(clk);
    reset <= '0';
    wait for 1 us;

    ---------------------------------------------------------------------------
    -- no drive selected, motor off
    ---------------------------------------------------------------------------
    rreg(0, st);
    expect("no drive: type I status not ready (" & to_hstring(st) & ")", st(7) = '1');
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("read sector with no drive: not ready (" & to_hstring(st) & ")",
           st = x"80" and n = 0);

    ---------------------------------------------------------------------------
    -- drive 0, 400K, double density
    ---------------------------------------------------------------------------
    sel   <= "01";
    motor <= '1';
    sden  <= '0';
    wait for 1 us;

    wreg(0, 16#08#);                         -- restore, head load
    wait_done(st);
    rreg(1, v);
    expect("restore: track 0 (status " & to_hstring(st) & ", track " & to_hstring(v) & ")",
           st(2) = '1' and st(4) = '0' and st(7) = '0' and v = x"00");

    -- index pulses appear in the type I status (one revolution = 20 ms here)
    seen := false;
    for i in 1 to 300 loop
      rreg(0, st);
      if st(1) = '1' then seen := true; end if;
      wait for 100 us;
    end loop;
    expect("index pulses while the motor runs", seen);


    n0 := step_n;
    wreg(3, 5);
    wreg(0, 16#1C#);                         -- seek, head load, verify
    wait_done(st);
    rreg(1, v);
    expect("seek 5 with verify (status " & to_hstring(st) & ", track " & to_hstring(v) & ")",
           st(4) = '0' and st(2) = '0' and v = x"05");
    -- 6 ms rate: 6000 time units of US_CLKS clocks
    expect("seek 5: 5 step pulses, 6 ms apart (" & integer'image(step_n - n0) & ", " &
           time'image(step_tlast - step_tprev) & ")",
           step_n - n0 = 5 and step_tlast - step_tprev = 6000 * 2 * 50 ns);

    wreg(3, 42);
    wreg(0, 16#1C#);
    wait_done(st);
    expect("seek 42 on a 40-track disk: seek error (" & to_hstring(st) & ")", st(4) = '1');

    wreg(3, 39);
    wreg(0, 16#18#);                         -- seek back without verify
    wait_done(st);
    wreg(0, 16#1C#);                         -- seek to the same: verify only
    wait_done(st);
    expect("track register 39 but head 39: verify ok (" & to_hstring(st) & ")", st(4) = '0');

    wreg(0, 16#08#);
    wait_done(st);
    wreg(0, 16#58#);                         -- step in, update
    wait_done(st);
    wreg(0, 16#58#);
    wait_done(st);
    rreg(1, v);
    expect("step in twice: track 2", v = x"02");
    wreg(0, 16#78#);                         -- step out, update
    wait_done(st);
    rreg(1, v);
    expect("step out: track 1", v = x"01");
    wreg(0, 16#3C#);                         -- step (out), update, verify
    wait_done(st);
    rreg(1, v);
    expect("step in the last direction: track 0, track 0 signal, verify ok (" &
           to_hstring(st) & ")", v = x"00" and st(2) = '1' and st(4) = '0');

    -- read sector 7, side 1, track 3
    wreg(3, 3);
    wreg(0, 16#18#);
    wait_done(st);
    wreg(2, 7);
    read_cmd(16#82#, st);
    expect("read T3 S1 sector 7: 512 bytes (" & integer'image(n) & "), status " & to_hstring(st),
           n = 512 and st = x"00");
    expect("read T3 S1 sector 7: data", buf_is(off400(3, 1, 7), 512));

    wreg(2, 7);
    read_cmd(16#80#, st);
    expect("read T3 S0 sector 7: data from side 0", n = 512 and buf_is(off400(3, 0, 7), 512));

    -- multiple sectors from 9: 9 and 10, then record not found
    wreg(2, 9);
    read_cmd(16#92#, st);
    expect("multiple from sector 9: 1024 bytes (" & integer'image(n) & ") then RNF (" &
           to_hstring(st) & ")", n = 1024 and st = x"10");
    expect("multiple: data of sectors 9 and 10", buf_is(off400(3, 1, 9), 1024));
    rreg(2, v);
    expect("multiple: sector register 11", v = x"0B");

    wreg(2, 11);
    read_cmd(16#80#, st);
    expect("sector 11: record not found, no data", n = 0 and st = x"10");

    sden <= '1';
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("single density on a double density disk: RNF", n = 0 and st = x"10");
    sden <= '0';

    wreg(1, 4);                              -- track register wrong
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("track register 4 with the head on 3: RNF", n = 0 and st = x"10");
    wreg(1, 3);

    -- read address
    read_cmd(16#C0#, st);
    crc := x"FFFF";
    for i in 1 to 3 loop crc := crc_byte(crc, 16#A1#); end loop;
    crc := crc_byte(crc, 16#FE#);
    for i in 0 to 3 loop crc := crc_byte(crc, buf(i)); end loop;
    expect("read address: 6 bytes, track 3 side 0, size 2, status 0 (" & integer'image(n) &
           " bytes, " & to_hstring(st) & ")",
           n = 6 and buf(0) = 3 and buf(1) = 0 and buf(2) >= 1 and buf(2) <= 10 and
           buf(3) = 2 and st = x"00");
    expect("read address: CRC", buf(4) = to_integer(unsigned(crc(15 downto 8))) and
                                buf(5) = to_integer(unsigned(crc(7 downto 0))));
    rreg(2, v);
    expect("read address: sector register = track", v = x"03");

    -- write sector 2, side 0, and read it back
    wreg(2, 2);
    write_cmd(16#A0#, 5, st);
    ok := true;
    for i in 0 to 511 loop
      if mem(off400(3, 0, 2) + i) /= (i * 3 + 5) mod 256 then ok := false; end if;
    end loop;
    expect("write T3 S0 sector 2: 512 bytes (" & integer'image(n) & "), status " & to_hstring(st),
           n = 512 and st = x"00");
    expect("write: memory holds the data", ok);
    expect("write: sector 3 untouched", mem(off400(3, 0, 3)) = pattern(off400(3, 0, 3)) and
                                         mem(off400(3, 0, 1) + 511) = pattern(off400(3, 0, 1) + 511));
    wreg(2, 2);
    read_cmd(16#80#, st);
    expect("read back the written sector", n = 512 and buf_is(off400(3, 0, 2), 512));

    -- write protect
    wprot <= "01";
    wreg(2, 4);
    write_cmd(16#A0#, 9, st);
    expect("write protected: status 40, nothing written (" & to_hstring(st) & ")",
           st = x"40" and n = 0 and mem(off400(3, 0, 4)) = pattern(off400(3, 0, 4)));
    rreg(0, st);
    wprot <= "00";

    -- force interrupt in the middle of a read
    wreg(2, 5);
    wreg(0, 16#80#);
    n := 0;
    while n < 10 loop
      rreg(0, st);
      if st(1) = '1' then rreg(3, v); n := n + 1; end if;
    end loop;
    wreg(0, 16#D0#);
    rreg(0, st);
    expect("force interrupt stops the read (" & to_hstring(st) & ")", st(0) = '0' and st(1) = '0');
    wreg(0, 16#D0#);                         -- again, now idle: type I status
    rreg(0, st);
    expect("force interrupt when idle: type I status (track 0 bit off on track 3: " &
           to_hstring(st) & ")", st(0) = '0' and st(2) = '0');

    -- motor off: not ready
    motor <= '0';
    wait for 1 us;
    rreg(0, st);
    expect("motor off: not ready", st(7) = '1');
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("motor off: read gives not ready", st = x"80" and n = 0);
    motor <= '1';

    ---------------------------------------------------------------------------
    -- drive 1, 90K, single density
    ---------------------------------------------------------------------------
    sel  <= "10";
    sden <= '1';
    wait for 1 us;
    wreg(0, 16#08#);
    wait_done(st);
    expect("drive 1 restore: track 0 signal", st(2) = '1');
    wreg(3, 2);
    wreg(0, 16#1C#);
    wait_done(st);
    expect("drive 1 seek 2 with verify", st(4) = '0');

    wreg(2, 18);
    read_cmd(16#80#, st);
    expect("drive 1 T2 sector 18: 128 bytes (" & integer'image(n) & "), status " & to_hstring(st),
           n = 128 and st = x"00" and buf_is(off90(2, 18), 128));

    wreg(2, 1);
    read_cmd(16#82#, st);
    expect("drive 1 side 1 (one-sided disk): RNF", n = 0 and st = x"10");

    sden <= '0';
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("drive 1 double density: RNF", n = 0 and st = x"10");
    sden <= '1';

    -- the heads are separate: drive 0 is still on track 3
    sel <= "01";
    sden <= '0';
    wreg(1, 3);
    wreg(2, 1);
    read_cmd(16#80#, st);
    expect("drive 0 head still on track 3", n = 512 and buf_is(off400(3, 0, 1), 512));
    sel <= "10";
    sden <= '1';
    wreg(1, 2);

    -- write track on drive 1, track 2: FM format stream, fill byte 77
    n := 0;
    wreg(0, 16#F0#);
    wait for 1 us;
    loop
      rreg(0, st);
      if st(1) = '1' then
        -- ... FF x 6, 00 x 6, FE, ID, F7, gap, FB, 77 x 128 ...
        if n mod 200 = 50 then
          wreg(3, 16#FB#);
        elsif n mod 200 > 50 and n mod 200 <= 178 then
          wreg(3, 16#77#);
        else
          wreg(3, 16#FF#);
        end if;
        n := n + 1;
      end if;
      exit when st(0) = '0' and st(1) = '0';
    end loop;
    ok := true;
    for i in 0 to 18 * 128 - 1 loop
      if mem(off90(2, 1) + i) /= 16#77# then ok := false; end if;
    end loop;
    expect("write track: one revolution of bytes (" & integer'image(n) & "), status " &
           to_hstring(st), n = 3125 and st = x"00");
    expect("write track: all 18 sectors of track 2 filled with 77", ok);
    expect("write track: tracks 1 and 3 untouched",
           mem(off90(2, 1) - 1) = pattern(off90(2, 1) - 1) and
           mem(off90(3, 1)) = pattern(off90(3, 1)));

    running <= false;
    if errors = 0 then
      report "TEST PASSED: tiki_fdc";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
