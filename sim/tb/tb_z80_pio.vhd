-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_z80_pio.vhd  -  Self-checking testbench for z80_pio
--
-- Checks:
--   * after reset: input mode, data reads return the pins
--   * mode 0: reads return the output register, direction all outputs
--   * mode 3: I/O register, mixed read (pins for inputs, output register
--     for outputs), direction = I/O register
--   * the bit-mode interrupt as "The Hollow" sets it up (vector, ICW 97 =
--     enable, OR, active low, mask follows; mask FD = only bit 1): no
--     interrupt when the word is written while the bit is already low, one
--     on the next falling edge, none on the rising edge
--   * acknowledge: vector on the bus, ack_mine, port in service, int_n high
--     until RETI (ED 4D), then a new edge interrupts again
--   * an edge while in service is not remembered
--   * iei low blocks requests and RETI; up_req makes the PIO leave the
--     acknowledge to the device above
--   * AND / active high on port B with two monitored bits
--   * the interrupt enable word (xxxx0011)
-- Run with sim/run_tb_pio.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_z80_pio is
end entity;

architecture sim of tb_z80_pio is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal sel_b, cd, wr : std_logic := '0';
  signal din, dout : std_logic_vector(7 downto 0) := (others => '0');
  signal pa_in, pb_in : std_logic_vector(7 downto 0) := x"FF";
  signal pa_out, pa_dir, pb_out, pb_dir : std_logic_vector(7 downto 0);
  signal int_n, ieo, ack_mine : std_logic;
  signal iei     : std_logic := '1';
  signal up_req  : std_logic := '0';
  signal iack    : std_logic := '0';
  signal vector  : std_logic_vector(7 downto 0);
  signal fetch   : std_logic := '0';
  signal fetch_d : std_logic_vector(7 downto 0) := (others => '0');
begin

  clk <= not clk after 10 ns when running else '0';

  dut : entity work.z80_pio
    port map (clk => clk, reset => reset, sel_b => sel_b, cd => cd, wr => wr,
              din => din, dout => dout, pa_in => pa_in, pa_out => pa_out,
              pa_dir => pa_dir, pb_in => pb_in, pb_out => pb_out, pb_dir => pb_dir,
              int_n => int_n, iei => iei, ieo => ieo, up_req => up_req,
              iack => iack, vector => vector, ack_mine => ack_mine,
              fetch => fetch, fetch_d => fetch_d);

  stim : process
    variable errors : natural := 0;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure clocks(n : natural) is
    begin
      for i in 1 to n loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure write(b, c : std_logic; d : std_logic_vector(7 downto 0)) is
    begin
      sel_b <= b; cd <= c; din <= d; wr <= '1';
      wait until rising_edge(clk);
      wr <= '0';
      wait until rising_edge(clk);
    end procedure;

    impure function read(b : std_logic) return std_logic_vector is
    begin
      return dout;
    end function;

    procedure ack is
    begin
      iack <= '1';
      clocks(3);
      iack <= '0';
      clocks(1);
    end procedure;

    procedure opcode(d : std_logic_vector(7 downto 0)) is
    begin
      fetch_d <= d; fetch <= '1';
      wait until rising_edge(clk);
      fetch <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure reti is
    begin
      opcode(x"ED");
      opcode(x"4D");
    end procedure;
  begin
    clocks(3);
    reset <= '0';
    clocks(2);

    -- after reset: input mode
    pa_in <= x"5A";
    sel_b <= '0'; cd <= '0';
    clocks(1);
    expect("reset: input mode, read = pins", dout = x"5A" and pa_dir = x"FF");

    -- mode 0
    write('0', '1', x"0F");
    write('0', '0', x"C3");
    sel_b <= '0'; cd <= '0';
    clocks(1);
    expect("mode 0: read = output register", dout = x"C3" and pa_out = x"C3" and pa_dir = x"00");

    -- mode 3, bits 0 and 1 inputs
    write('0', '1', x"CF");
    write('0', '1', x"03");
    pa_in <= x"F2";                      -- bit 1 high, bit 0 low
    sel_b <= '0'; cd <= '0';
    clocks(1);
    expect("mode 3: read mixes pins and output register",
           dout = x"C2" and pa_dir = x"03");

    -- The Hollow: vector, ICW 97, mask FD, while HSYNC (bit 1) is low
    pa_in(1) <= '0';
    clocks(2);
    write('0', '1', x"40");              -- vector 40
    write('0', '1', x"97");
    write('0', '1', x"FD");
    clocks(5);
    expect("bit already low when the mask is written: no interrupt", int_n = '1');
    pa_in(0) <= '1';                     -- an unmonitored bit
    clocks(3);
    expect("unmonitored bit changes: no interrupt", int_n = '1');
    pa_in(1) <= '1';
    clocks(3);
    expect("rising edge: no interrupt", int_n = '1');
    pa_in(1) <= '0';
    clocks(2);
    expect("falling edge: interrupt", int_n = '0' and ieo = '1');

    ack;
    expect("acknowledge: vector 40, ack_mine", vector = x"40" and ack_mine = '1');
    expect("in service: int_n high, ieo low", int_n = '1' and ieo = '0');
    pa_in(1) <= '1'; clocks(2);
    pa_in(1) <= '0'; clocks(2);
    expect("edge while in service: not remembered", int_n = '1');
    reti;
    clocks(2);
    expect("after RETI: no interrupt, ieo high", int_n = '1' and ieo = '1');
    pa_in(1) <= '1'; clocks(2);
    pa_in(1) <= '0'; clocks(2);
    expect("next falling edge: interrupt again", int_n = '0');

    -- up_req: the device above answers
    up_req <= '1';
    ack;
    expect("up_req: acknowledge left to the device above", ack_mine = '0' and int_n = '0');
    up_req <= '0';
    ack;
    expect("then the PIO's own acknowledge", ack_mine = '1' and int_n = '1');

    -- iei low: RETI is for a device above
    iei <= '0';
    reti;
    iei <= '1';
    clocks(1);
    expect("RETI with iei low: still in service", ieo = '0');
    reti;
    clocks(1);
    expect("RETI with iei high: done", ieo = '1');

    -- iei low blocks a request
    iei <= '0';
    pa_in(1) <= '1'; clocks(2);
    pa_in(1) <= '0'; clocks(2);
    expect("iei low: int_n high", int_n = '1');
    iei <= '1';
    clocks(1);
    expect("iei high again: the request shows", int_n = '0');
    ack; reti; clocks(1);

    -- port B: AND, active high, bits 2 and 3
    write('1', '1', x"CF");
    write('1', '1', x"0C");
    pb_in <= x"00";
    clocks(2);
    write('1', '1', x"50");
    write('1', '1', x"F7");              -- enable, AND, high, mask follows
    write('1', '1', x"F3");              -- monitor bits 2 and 3
    pb_in(2) <= '1'; clocks(3);
    expect("AND: one bit high: no interrupt", int_n = '1');
    pb_in(3) <= '1'; clocks(3);
    expect("AND: both high: interrupt", int_n = '0');
    ack;
    expect("port B vector 50", vector = x"50" and ack_mine = '1');
    reti; clocks(1);

    -- interrupt enable word
    write('1', '1', x"03");              -- disable
    pb_in <= x"00"; clocks(2);
    pb_in <= x"0C"; clocks(3);
    expect("disabled: no interrupt", int_n = '1');
    write('1', '1', x"83");              -- enable
    pb_in <= x"00"; clocks(2);
    pb_in <= x"0C"; clocks(3);
    expect("enabled again: interrupt", int_n = '0');

    running <= false;
    if errors = 0 then
      report "TEST PASSED: z80_pio";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
