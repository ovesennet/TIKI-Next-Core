-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_z80_dart.vhd  -  Self-checking testbench for z80_dart
--
-- Both channels are looped back (TxD -> RxD), and all clock pins get the
-- same strobe, one every 8 system clocks. Checks:
--   * after reset: Tx buffer empty, all sent, nothing received
--   * 8N1 at x16: a character comes back, RR0 D0 set until it is read; the
--     frame on TxD lasts 10 bits of 16 clocks
--   * 7E1: unused bit 7 reads 1, no parity error; then channel B sends
--     7O1 into it: parity error (RR1 D4), error reset clears it
--   * 8N2 at x64 and x1
--   * the three-character FIFO and overrun (RR1 D5; the fourth character
--     overwrites the newest one in the FIFO, as in the data sheet)
--   * interrupts with "status affects vector": receive (all characters),
--     vector 4C for channel A, in service until RETI, a second character
--     waiting interrupts again after RETI; transmit (48), cleared by the
--     reset Tx interrupt pending command; ext/status on channel B (CTS,
--     vector 42, RR0 D5 latched until the reset command); priority A rx
--     over B tx; RR2 reads the modified vector, 46 (= 011) with nothing
--     pending; interrupt on first character only
--   * iei low blocks; up_req leaves the acknowledge to the device above
--   * the byte port: a byte goes into the FIFO, the next only one character
--     time later; ext_tx_done with each sent byte
-- Run with sim/run_tb_dart.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_z80_dart is
end entity;

architecture sim of tb_z80_dart is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal ba, cd, wr, rd : std_logic := '0';
  signal din, dout : std_logic_vector(7 downto 0) := (others => '0');
  signal tick    : std_logic := '0';
  signal txda, txdb, rxda, rxdb : std_logic;
  signal a_from_b : std_logic := '0';         -- 1: TxDB -> RxDA
  signal ctsb_n  : std_logic := '1';
  signal int_n, ieo, ack_mine : std_logic;
  signal iei     : std_logic := '1';
  signal up_req  : std_logic := '0';
  signal iack    : std_logic := '0';
  signal vector  : std_logic_vector(7 downto 0);
  signal fetch   : std_logic := '0';
  signal fetch_d : std_logic_vector(7 downto 0) := (others => '0');
  signal exta, exta_rx_valid, exta_rx_ready, exta_tx_done : std_logic := '0';
  signal exta_rx_data, exta_tx_data : std_logic_vector(7 downto 0) := (others => '0');
  signal tick_n  : natural := 0;
begin

  clk <= not clk after 10 ns when running else '0';

  process (clk)
  begin
    if rising_edge(clk) then
      if tick_n = 7 then tick_n <= 0; tick <= '1'; else tick_n <= tick_n + 1; tick <= '0'; end if;
    end if;
  end process;

  rxda <= txdb when a_from_b = '1' else txda;
  rxdb <= txdb;

  dut : entity work.z80_dart
    port map (clk => clk, reset => reset, ba => ba, cd => cd, wr => wr, rd => rd,
              din => din, dout => dout,
              txca => tick, rxca => tick, txda => txda, rxda => rxda,
              rtsa_n => open, dtra_n => open,
              txcb => tick, rxcb => tick, txdb => txdb, rxdb => rxdb,
              rtsb_n => open, dtrb_n => open, ctsb_n => ctsb_n,
              exta => exta, exta_rx_data => exta_rx_data, exta_rx_valid => exta_rx_valid,
              exta_rx_ready => exta_rx_ready, exta_tx_data => exta_tx_data,
              exta_tx_done => exta_tx_done,
              int_n => int_n, iei => iei, ieo => ieo, up_req => up_req,
              iack => iack, vector => vector, ack_mine => ack_mine,
              fetch => fetch, fetch_d => fetch_d);

  stim : process
    variable errors : natural := 0;
    variable v : std_logic_vector(7 downto 0);
    variable t0, t1 : time;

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
      ba <= b; cd <= c; din <= d; wr <= '1';
      wait until rising_edge(clk);
      wr <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure read(b, c : std_logic; d : out std_logic_vector(7 downto 0)) is
    begin
      ba <= b; cd <= c;
      wait until rising_edge(clk);
      wait for 1 ns;
      d := dout;
      rd <= '1';
      wait until rising_edge(clk);
      rd <= '0';
      wait until rising_edge(clk);
    end procedure;

    -- write register r of channel b
    procedure wreg(b : std_logic; r : natural; d : std_logic_vector(7 downto 0)) is
    begin
      if r /= 0 then
        write(b, '1', std_logic_vector(to_unsigned(r, 8)));
      end if;
      write(b, '1', d);
    end procedure;

    procedure rreg(b : std_logic; r : natural; d : out std_logic_vector(7 downto 0)) is
    begin
      if r /= 0 then
        write(b, '1', std_logic_vector(to_unsigned(r, 8)));
      end if;
      read(b, '1', d);
    end procedure;

    -- one character time at x16 with up to 11 bits, plus margin
    procedure wait_char(mult : natural := 16) is
    begin
      clocks(8 * mult * 12 + 64);
    end procedure;

    procedure reti is
    begin
      fetch_d <= x"ED"; fetch <= '1'; wait until rising_edge(clk);
      fetch <= '0'; clocks(2);
      fetch_d <= x"4D"; fetch <= '1'; wait until rising_edge(clk);
      fetch <= '0'; clocks(2);
    end procedure;

    procedure acknowledge(vec : out std_logic_vector(7 downto 0); mine : out std_logic) is
    begin
      iack <= '1';
      clocks(3);
      vec  := vector;
      mine := ack_mine;
      iack <= '0';
      clocks(2);
    end procedure;

    variable m : std_logic;
  begin
    clocks(5);
    reset <= '0';
    clocks(5);

    -- after reset
    rreg('0', 0, v);
    expect("reset: Tx buffer empty, nothing received", v(2) = '1' and v(0) = '0');
    rreg('0', 1, v);
    expect("reset: all sent", v(0) = '1');

    -- channel A: x16, 8N1, Rx and Tx on
    wreg('0', 0, x"18");                       -- channel reset
    wreg('0', 4, x"44");                       -- x16, 1 stop, no parity
    wreg('0', 3, x"C1");                       -- Rx 8 bits, enable
    wreg('0', 5, x"68");                       -- Tx 8 bits, enable
    write('0', '0', x"A5");
    -- the start bit
    wait until falling_edge(txda) for 10 us;
    t0 := now;
    wait_char;
    rreg('0', 0, v);
    expect("8N1 x16: character available", v(0) = '1');
    read('0', '0', v);
    expect("8N1 x16: data A5", v = x"A5");
    rreg('0', 0, v);
    expect("8N1 x16: read empties the FIFO", v(0) = '0');
    rreg('0', 1, v);
    expect("8N1 x16: all sent, no errors", v = x"01");

    -- frame length: start to the end of the stop bit = 10 x 16 ticks
    write('0', '0', x"00");
    wait until falling_edge(txda) for 10 us;
    t0 := now;
    wait until rising_edge(txda) for 40 us;
    t1 := now;
    -- 0x00: start + 8 zero bits = 9 bit times low
    expect("8N1 x16: 9 bits low for 00 (" & time'image(t1 - t0) & ")",
           t1 - t0 = 9 * 16 * 8 * 20 ns);
    wait_char;
    read('0', '0', v);

    -- 7E1
    wreg('0', 4, x"47");                       -- x16, 1 stop, parity, even
    wreg('0', 3, x"41");                       -- Rx 7 bits
    wreg('0', 5, x"28");                       -- Tx 7 bits
    write('0', '0', x"41");
    wait_char;
    read('0', '0', v);
    expect("7E1: data 41 with bit 7 = 1 (" & to_hstring(v) & ")", v = x"C1");
    rreg('0', 1, v);
    expect("7E1: no parity error", v(4) = '0');
    -- channel B sends 7O1 into channel A's 7E1 receiver
    wreg('1', 4, x"45");                       -- x16, 1 stop, parity, odd
    wreg('1', 5, x"28");
    a_from_b <= '1';
    clocks(8 * 16 * 2);
    write('1', '0', x"43");
    wait_char;
    a_from_b <= '0';
    rreg('0', 1, v);
    expect("parity: error flagged", v(4) = '1');
    read('0', '0', v);
    wreg('0', 0, x"30");                       -- error reset
    rreg('0', 1, v);
    expect("parity: error reset clears it", v(4) = '0');

    -- 8N2 at x64
    wreg('0', 4, x"CC");                       -- x64, 2 stop
    wreg('0', 3, x"C1");
    wreg('0', 5, x"68");
    write('0', '0', x"3C");
    wait_char(64);
    read('0', '0', v);
    expect("8N2 x64: data 3C", v = x"3C");

    -- x1
    wreg('0', 4, x"04");
    write('0', '0', x"96");
    wait_char(1);
    read('0', '0', v);
    expect("8N1 x1: data 96 (" & to_hstring(v) & ")", v = x"96");

    -- FIFO and overrun at x1 (fast)
    for i in 1 to 4 loop
      write('0', '0', std_logic_vector(to_unsigned(16#10# + i, 8)));
      wait_char(1);
    end loop;
    rreg('0', 1, v);
    expect("FIFO: overrun after four characters", v(5) = '1');
    read('0', '0', v);
    expect("FIFO: first 11", v = x"11");
    read('0', '0', v);
    expect("FIFO: second 12", v = x"12");
    read('0', '0', v);
    expect("FIFO: then 14 (it overwrote 13) (" & to_hstring(v) & ")", v = x"14");
    rreg('0', 0, v);
    expect("FIFO: empty", v(0) = '0');
    wreg('0', 0, x"30");

    -- interrupts: vector 40, status affects vector (channel B WR1 D2)
    wreg('1', 2, x"40");
    wreg('1', 1, x"04");
    rreg('1', 2, v);
    expect("RR2: 46 with nothing pending (" & to_hstring(v) & ")", v = x"46");
    wreg('0', 1, x"10");                       -- A: Rx interrupt on all characters
    write('0', '0', x"5A");
    clocks(16);                                -- into the shift register
    write('0', '0', x"5B");                    -- a second one follows
    wait_char(1);
    wait_char(1);
    expect("Rx interrupt requested", int_n = '0');
    rreg('1', 2, v);
    expect("RR2: 4C for A receive (" & to_hstring(v) & ")", v = x"4C");
    acknowledge(v, m);
    expect("acknowledge: vector 4C, mine (" & to_hstring(v) & ")", v = x"4C" and m = '1');
    expect("in service: int_n high, ieo low", int_n = '1' and ieo = '0');
    wait_char(1);
    read('0', '0', v);
    expect("Rx: first character 5A", v = x"5A");
    reti;
    expect("RETI: the waiting character interrupts again", int_n = '0' and ieo = '1');
    acknowledge(v, m);
    read('0', '0', v);
    expect("Rx: second character 5B", v = x"5B");
    reti;
    expect("RETI: nothing pending", int_n = '1');

    -- transmit interrupt
    wreg('0', 1, x"02");                       -- A: Tx interrupt only
    write('0', '0', x"77");
    clocks(32);
    expect("Tx interrupt when the buffer empties", int_n = '0');
    acknowledge(v, m);
    expect("Tx vector 48 (" & to_hstring(v) & ")", v = x"48");
    wreg('0', 0, x"28");                       -- reset Tx interrupt pending
    reti;
    expect("reset Tx int pending clears it", int_n = '1');
    wait_char(1);
    read('0', '0', v);

    -- ext/status on channel B
    wreg('0', 1, x"00");
    wreg('1', 1, x"05");                       -- ext int, status affects vector
    ctsb_n <= '0';
    clocks(8);
    expect("ext/status interrupt on CTS", int_n = '0');
    acknowledge(v, m);
    expect("ext/status vector 42 (" & to_hstring(v) & ")", v = x"42");
    ctsb_n <= '1';
    clocks(8);
    rreg('1', 0, v);
    expect("RR0: CTS latched as active", v(5) = '1');
    wreg('1', 0, x"10");                       -- reset ext/status
    rreg('1', 0, v);
    expect("RR0: after the reset, CTS is inactive", v(5) = '0');
    reti;
    expect("ext/status cleared", int_n = '1');

    -- priority: A rx over B tx
    wreg('1', 4, x"04");
    wreg('1', 3, x"C1");
    wreg('1', 5, x"68");
    wreg('1', 1, x"06");                       -- B: Tx interrupt
    wreg('0', 1, x"10");                       -- A: Rx all
    write('0', '0', x"01");
    write('1', '0', x"02");
    wait_char(1);
    acknowledge(v, m);
    expect("priority: A receive first (" & to_hstring(v) & ")", v = x"4C");
    read('0', '0', v);
    reti;
    acknowledge(v, m);
    expect("then B transmit (" & to_hstring(v) & ")", v = x"40");
    wreg('1', 0, x"28");
    reti;
    read('1', '0', v);
    expect("B loopback data 02", v = x"02");
    wreg('1', 1, x"04");

    -- first character only
    wreg('0', 1, x"08");                       -- Rx interrupt on first character
    wreg('0', 0, x"20");                       -- enable on next character
    write('0', '0', x"61");
    wait_char(1);
    expect("first character: interrupt", int_n = '0');
    acknowledge(v, m);
    read('0', '0', v);
    reti;
    write('0', '0', x"62");
    wait_char(1);
    expect("first character: none for the second", int_n = '1');
    read('0', '0', v);

    -- iei and up_req
    wreg('0', 1, x"10");
    write('0', '0', x"63");
    wait_char(1);
    iei <= '0';
    clocks(2);
    expect("iei low: no request, ieo low", int_n = '1' and ieo = '0');
    iei <= '1';
    up_req <= '1';
    clocks(2);
    acknowledge(v, m);
    expect("up_req: the acknowledge is not ours", m = '0');
    up_req <= '0';
    acknowledge(v, m);
    expect("without up_req: ours", m = '1');
    read('0', '0', v);
    reti;
    wreg('0', 1, x"00");

    -- byte port
    wreg('0', 4, x"44");                       -- x16, 8N1: 10 bits = 160 ticks
    exta <= '1';
    clocks(4);
    expect("byte port: ready", exta_rx_ready = '1');
    exta_rx_data <= x"C3";
    exta_rx_valid <= '1';
    wait until rising_edge(clk);
    exta_rx_valid <= '0';
    clocks(2);
    expect("byte port: busy for one character time", exta_rx_ready = '0');
    rreg('0', 0, v);
    expect("byte port: character available", v(0) = '1');
    read('0', '0', v);
    expect("byte port: data C3", v = x"C3");
    t0 := now;
    wait until exta_rx_ready = '1' for 100 us;
    t1 := now;
    expect("byte port: ready again after about 160 ticks (" & time'image(t1 - t0) & ")",
           t1 - t0 > 150 * 8 * 20 ns and t1 - t0 < 170 * 8 * 20 ns);
    -- with the FIFO full the byte port takes nothing
    for i in 1 to 3 loop
      exta_rx_data <= std_logic_vector(to_unsigned(16#30# + i, 8));
      exta_rx_valid <= '1';
      wait until rising_edge(clk) and exta_rx_ready = '1';
      wait until rising_edge(clk);
    end loop;
    exta_rx_valid <= '1';
    exta_rx_data <= x"34";
    clocks(8 * 16 * 30);
    expect("byte port: waits while the FIFO is full", exta_rx_ready = '0');
    rreg('0', 1, v);
    expect("byte port: no overrun", v(5) = '0');
    read('0', '0', v);
    wait until rising_edge(clk) and exta_rx_ready = '1' for 100 us;
    wait until rising_edge(clk);
    exta_rx_valid <= '0';
    read('0', '0', v);
    read('0', '0', v);
    read('0', '0', v);
    expect("byte port: the fourth comes after a read (" & to_hstring(v) & ")", v = x"34");
    write('0', '0', x"E7");
    wait until exta_tx_done = '1' for 100 us;
    expect("byte port: sent byte E7 reported", exta_tx_done = '1' and exta_tx_data = x"E7");
    exta <= '0';

    if errors = 0 then
      report "TEST PASSED";
    else
      report "TEST FAILED: " & integer'image(errors) & " error(s)" severity error;
    end if;
    running <= false;
    wait;
  end process;

end architecture;
