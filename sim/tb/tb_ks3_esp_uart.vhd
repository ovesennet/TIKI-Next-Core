-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ks3_esp_uart.vhd  -  Self-checking testbench for ks3_esp_uart
--
-- The ESP is a serial sender at 115200 8N1 into esp_rx, and esp_tx is
-- decoded back into bytes.
--
-- Checks:
--   * a 3000-byte burst with nothing reading (more than the old 2 KB buffer)
--     is all kept, and read back whole and in order;
--   * the burst is read back at one pop per clock (the block RAM is read
--     one address ahead);
--   * reading while bytes arrive: each byte is read at the first clock edge
--     rx_valid shows it, and is right then (not the RAM's old output);
--   * esp_cts_n stays low (room) during the burst;
--   * bytes written with tx_wr go out on esp_tx in order.
-- Run with sim/run_tb_esp_uart.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ks3_esp_uart is
end entity;

architecture sim of tb_ks3_esp_uart is
  constant CLK_PERIOD : time := 50 ns;                 -- 20 MHz
  constant BIT_TIME   : time := 1 sec / 115_200;
  constant BURST      : natural := 3000;
  constant LIVE       : natural := 200;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';

  signal tx_data  : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_wr    : std_logic := '0';
  signal tx_full  : std_logic;
  signal rx_data  : std_logic_vector(7 downto 0);
  signal rx_valid : std_logic;
  signal rx_ready : std_logic;
  signal rx_ready_s, rx_ready_l : std_logic := '0';   -- stimulus / live reader
  signal esp_tx, esp_cts_n : std_logic;
  signal esp_rx   : std_logic := '1';

  signal cts_seen_high : boolean := false;

  -- the live reader: reads each byte at the first clock edge rx_valid shows it
  signal live_on   : boolean := false;
  signal live_cnt  : natural := 0;
  signal live_bad  : boolean := false;

  -- the n-th byte the ESP sends
  function pat(n : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned((n * 7 + n / 256) mod 256, 8));
  end function;

begin

  clk <= not clk after CLK_PERIOD / 2 when running else '0';

  dut : entity work.ks3_esp_uart
    port map (clk => clk, reset => reset,
              tx_data => tx_data, tx_wr => tx_wr, tx_full => tx_full,
              rx_data => rx_data, rx_valid => rx_valid, rx_ready => rx_ready,
              esp_tx => esp_tx, esp_rx => esp_rx, esp_cts_n => esp_cts_n);

  process (clk)
  begin
    if rising_edge(clk) and esp_cts_n = '1' and reset = '0' then
      cts_seen_high <= true;
    end if;
  end process;

  rx_ready <= rx_ready_s or rx_ready_l;

  live_reader : process (clk)
  begin
    if rising_edge(clk) then
      if rx_ready_l = '1' then
        rx_ready_l <= '0';                   -- popped at this edge
      elsif live_on and rx_valid = '1' then
        if rx_data /= pat(live_cnt) then
          live_bad <= true;
        end if;
        live_cnt   <= live_cnt + 1;
        rx_ready_l <= '1';
      end if;
    end if;
  end process;

  stim : process
    variable errors : natural := 0;
    variable got    : natural;
    variable ok     : boolean;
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

    procedure send(d : std_logic_vector(7 downto 0)) is
    begin
      esp_rx <= '0';
      wait for BIT_TIME;
      for i in 0 to 7 loop
        esp_rx <= d(i);
        wait for BIT_TIME;
      end loop;
      esp_rx <= '1';
      wait for BIT_TIME;
    end procedure;

  begin
    wait for 1 us;
    wait until rising_edge(clk);
    reset <= '0';

    -- 1. burst, nothing reading
    for i in 0 to BURST - 1 loop
      send(pat(i));
    end loop;
    wait for 20 * BIT_TIME;
    expect("burst: no CTS (room left)", not cts_seen_high);

    -- read back, one pop per clock while rx_valid stays high
    got := 0;
    ok := true;
    while got < BURST loop
      wait until falling_edge(clk);
      if rx_valid /= '1' then
        exit;
      end if;
      if rx_data /= pat(got) then
        ok := false;
      end if;
      rx_ready_s <= '1';
      got := got + 1;
      wait until rising_edge(clk);
      wait for 1 ns;
      rx_ready_s <= '0';
    end loop;
    rx_ready_s <= '0';
    report "burst read back: " & integer'image(got) & " bytes";
    expect("burst: all 3000 bytes kept", got = BURST);
    expect("burst: in order", ok);
    wait for 1 us;
    expect("burst: empty afterwards", rx_valid = '0');

    -- 2. reading while bytes arrive, at the first clock rx_valid shows each
    live_on <= true;
    for i in 0 to LIVE - 1 loop
      send(pat(i));
    end loop;
    wait for 20 * BIT_TIME;
    live_on <= false;
    expect("live: every byte read", live_cnt = LIVE);
    expect("live: each byte correct when first shown", not live_bad);

    -- 3. transmit
    for i in 0 to 3 loop
      tx_data <= pat(i + 50);
      tx_wr <= '1';
      wait until rising_edge(clk);
    end loop;
    tx_wr <= '0';
    ok := true;
    for i in 0 to 3 loop
      if esp_tx /= '0' then                -- the first one has already begun
        wait until esp_tx = '0';
      end if;
      wait for BIT_TIME / 2;
      for k in 0 to 7 loop
        wait for BIT_TIME;
        b(k) := esp_tx;
      end loop;
      wait for BIT_TIME;
      if b /= pat(i + 50) then ok := false; end if;
    end loop;
    expect("tx: four bytes out in order", ok);

    if errors = 0 then
      report "TEST PASSED";
    else
      report "TEST FAILED: " & integer'image(errors) & " error(s)" severity error;
    end if;
    running <= false;
    wait;
  end process;

end architecture;
