-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki_printer.vhd  -  Self-checking testbench for tiki_printer on the PIO
--
-- The real z80_pio with tiki_printer on its ports, driven with TIKO 4.01's
-- printer routine (port B bit mode CF / F0, port A output 0F, OUT (09),07;
-- per character: read port B, OUT (08),c, OUT (09),07 / 06 / 07).
--
-- Checks:
--   * no printer (enable 0): port B reads NO PAPER and BUSY (TIKO gives up)
--     and a strobe gives no byte;
--   * printer: port B reads ACK 1, BUSY 0, NO PAPER 0 (and the output bits
--     3-0 as written);
--   * three characters come out in order, one stb each, with the byte that
--     was on port A;
--   * writes to port A without a strobe, and setting up the ports again,
--     give no byte;
--   * busy shows on port B bit 5.
-- Run with sim/run_tb_printer.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_tiki_printer is
end entity;

architecture sim of tb_tiki_printer is
  constant CLK_PERIOD : time := 50 ns;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';

  signal sel_b, cd, wr : std_logic := '0';
  signal din, dout     : std_logic_vector(7 downto 0) := (others => '0');
  signal pa_out, pb_out, pb_dir, pb_in : std_logic_vector(7 downto 0);
  signal enable, busy  : std_logic := '0';
  signal data          : std_logic_vector(7 downto 0);
  signal stb           : std_logic;

  -- what the printer received
  type log_t is array (0 to 15) of std_logic_vector(7 downto 0);
  signal got     : log_t;
  signal got_n   : natural := 0;
begin

  clk <= not clk after CLK_PERIOD / 2 when running else '0';

  pio : entity work.z80_pio
    port map (clk => clk, reset => reset, sel_b => sel_b, cd => cd, wr => wr,
              din => din, dout => dout,
              pa_in => x"FF", pa_out => pa_out, pa_dir => open,
              pb_in => pb_in, pb_out => pb_out, pb_dir => pb_dir,
              int_n => open, iei => '1', ieo => open, up_req => '0',
              iack => '0', vector => open, ack_mine => open,
              fetch => '0', fetch_d => x"00");

  dut : entity work.tiki_printer
    port map (clk => clk, reset => reset, enable => enable,
              pa_out => pa_out, pb_out => pb_out, pb_dir => pb_dir, pb_in => pb_in,
              data => data, stb => stb, busy => busy);

  process (clk)
  begin
    if rising_edge(clk) and stb = '1' then
      got(got_n) <= data;
      got_n <= got_n + 1;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable b      : std_logic_vector(7 downto 0);

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    -- OUT (port),v for ports 08-0B
    procedure pout(pn : natural; v : std_logic_vector(7 downto 0)) is
    begin
      sel_b <= '1' when pn mod 2 = 1 else '0';
      cd    <= '1' when pn >= 10 else '0';
      din   <= v;
      wr    <= '1';
      wait until rising_edge(clk);
      wr    <= '0';
      for i in 1 to 3 loop wait until rising_edge(clk); end loop;
    end procedure;

    procedure pin(pn : natural; v : out std_logic_vector(7 downto 0)) is
    begin
      sel_b <= '1' when pn mod 2 = 1 else '0';
      cd    <= '1' when pn >= 10 else '0';
      wait until rising_edge(clk);
      v := dout;
    end procedure;

    procedure setup is                     -- TIKO's printer set-up
    begin
      pout(16#0B#, x"CF");
      pout(16#0B#, x"F0");
      pout(16#0A#, x"0F");
      pout(16#09#, x"07");
    end procedure;

    procedure print(c : std_logic_vector(7 downto 0)) is
    begin
      pout(16#08#, c);
      pout(16#09#, x"07");
      pout(16#09#, x"06");
      pout(16#09#, x"07");
    end procedure;
  begin
    wait for 200 ns;
    wait until rising_edge(clk);
    reset <= '0';

    -- 1. no printer
    setup;
    pin(16#09#, b);
    report "no printer: port B = " & to_hstring(b);
    expect("no printer: NO PAPER and BUSY read 1", b(6) = '1' and b(5) = '1');
    print(x"41");
    wait for 1 us;
    expect("no printer: a strobe gives no byte", got_n = 0);

    -- 2. printer
    enable <= '1';
    wait until rising_edge(clk);
    pin(16#09#, b);
    report "printer: port B = " & to_hstring(b);
    expect("printer: ACK 1, BUSY 0, NO PAPER 0, outputs 0111",
           b(6 downto 4) = "001" and b(3 downto 0) = "0111");
    print(x"48");
    print(x"5B");
    print(x"0D");
    wait for 1 us;
    expect("printer: three bytes", got_n = 3);
    expect("printer: the bytes in order",
           got(0) = x"48" and got(1) = x"5B" and got(2) = x"0D");

    -- 3. no byte without a strobe, or from setting up again
    pout(16#08#, x"55");
    pout(16#08#, x"66");
    setup;
    pout(16#09#, x"07");
    wait for 1 us;
    expect("no strobe, set-up again: no byte", got_n = 3);

    -- 4. busy
    busy <= '1';
    wait until rising_edge(clk);
    pin(16#09#, b);
    expect("busy: port B bit 5 is 1", b(5) = '1' and b(6) = '0');
    busy <= '0';
    wait until rising_edge(clk);
    pin(16#09#, b);
    expect("not busy: port B bit 5 is 0", b(5) = '0');

    if errors = 0 then
      report "TEST PASSED";
    else
      report "TEST FAILED: " & integer'image(errors) & " error(s)" severity error;
    end if;
    running <= false;
    wait;
  end process;

end architecture;
