-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ks3_modem.vhd  -  Self-checking testbench for ks3_modem and its firmware
--
-- The modem CPU runs the real firmware (firmware/modem, through
-- modem_rom_pkg). The ESP is a byte-level model of its AT firmware (normal
-- mode, single connection): it answers AT, ATE0, AT+CIPMUX=0,
-- AT+CIPMODE=0, AT+GMR, AT+CIPCLOSE, AT+CIPSTART to the host "bbs.test"
-- (CONNECT / OK; any other host: DNS Fail / ERROR) and AT+CIPSEND=n
-- ('>' then n bytes, SEND OK), and can send "+IPD" data and "CLOSED" on
-- request. ESP_MODE picks the firmware: 0 has no passive receive mode
-- (AT+CIPRECVMODE=1 gives ERROR, data comes as "+IPD,n:data"); 1 and 2 take
-- it, hold what arrives, say "+IPD,n" and hand it out on AT+CIPRECVDATA=n,
-- as AT 1.7 ("+CIPRECVDATA,n:data", an empty fetch gives n = 0) or AT 2.x
-- ("+CIPRECVDATA:n,data", an empty fetch gives ERROR). sim/run_tb_modem.ps1
-- runs all three. The Tiki side types characters and collects what comes
-- back.
-- The millisecond is 100 us here (MS_DIV 2000), so the guard time S12 = 1
-- (20 "ms") is 2 ms of simulated time.
--
-- Checks: AT -> OK with echo; ATI; AT+GMR passed on to the ESP; ATDT to an
-- unknown host -> NO CARRIER; ATDT bbs.test (ended with CR LF) -> CONNECT, DCD on,
-- AT+CIPSTART with port 23; typed data goes out with CIPSEND, CR as CR NUL;
-- +IPD data reaches the Tiki with the telnet commands taken out (IAC WILL
-- ECHO answered with IAC DO ECHO, IAC IAC as one FF); +++ -> OK, still
-- connected; ATO -> CONNECT; +++ and ATH -> OK, DCD off, CIPCLOSE sent; the
-- other end closing -> NO CARRIER; DTR dropped -> NO CARRIER. ATI names
-- passive receive when it is in use; a 600-byte burst reaches the Tiki
-- whole and in order (in passive mode fetched with AT+CIPRECVDATA=256).
-- Run with sim/run_tb_modem.ps1 (builds the firmware first).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ks3_modem is
  generic (ESP_MODE : natural := 1);
end entity;

architecture sim of tb_ks3_modem is
  constant CLK_PERIOD : time := 50 ns;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';

  signal t_tx_data : std_logic_vector(7 downto 0) := (others => '0');
  signal t_tx_done : std_logic := '0';
  signal t_rx_data : std_logic_vector(7 downto 0);
  signal t_rx_valid, t_rx_ready : std_logic := '0';
  signal dtr_n, dcd_n, cts_n : std_logic := '0';

  signal e_rx_data : std_logic_vector(7 downto 0) := (others => '0');
  signal e_rx_valid, e_rx_ready, e_tx_wr : std_logic := '0';
  signal e_tx_data : std_logic_vector(7 downto 0);
  signal dbg_wr    : std_logic;
  signal dbg_char  : std_logic_vector(7 downto 0);

  -- what the Tiki received
  signal tiki_log  : string(1 to 4096) := (others => ' ');
  signal tiki_len  : natural := 0;
  -- the ESP model: requests from the stimulus, and its logs
  signal esp_send_ipd    : boolean := false;
  signal esp_send_closed : boolean := false;
  signal esp_send_big    : boolean := false;
  signal esp_data        : string(1 to 256) := (others => ' ');   -- CIPSEND data
  signal esp_data_len    : natural := 0;
  signal esp_cmds        : string(1 to 8192) := (others => ' ');  -- AT lines
  signal esp_cmds_len    : natural := 0;
  signal esp_connected   : boolean := false;

  function contains(s : string; n : natural; pat : string) return boolean is
  begin
    if n < pat'length then return false; end if;
    for i in s'low to s'low + n - pat'length loop
      if s(i to i + pat'length - 1) = pat then return true; end if;
    end loop;
    return false;
  end function;

begin

  clk <= not clk after CLK_PERIOD / 2 when running else '0';

  dut : entity work.ks3_modem
    generic map (MS_DIV => 2000)
    port map (
      clk => clk, reset => reset,
      tiki_tx_data => t_tx_data, tiki_tx_done => t_tx_done,
      tiki_rx_data => t_rx_data, tiki_rx_valid => t_rx_valid, tiki_rx_ready => t_rx_ready,
      tiki_dtr_n => dtr_n, tiki_dcd_n => dcd_n, tiki_cts_n => cts_n,
      esp_rx_data => e_rx_data, esp_rx_valid => e_rx_valid, esp_rx_ready => e_rx_ready,
      esp_tx_data => e_tx_data, esp_tx_wr => e_tx_wr, esp_tx_full => '0',
      dbg_wr => dbg_wr, dbg_char => dbg_char);

  -- the Tiki takes every byte at once
  t_rx_ready <= t_rx_valid;
  process (clk)
  begin
    if rising_edge(clk) then
      if t_rx_valid = '1' and tiki_len < tiki_log'length then
        tiki_log(tiki_len + 1) <= character'val(to_integer(unsigned(t_rx_data)));
        tiki_len <= tiki_len + 1;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- ESP model
  ---------------------------------------------------------------------------
  esp : process (clk)
    variable outq   : string(1 to 4096);
    variable oh, ot : natural := 0;          -- queue head / tail (count)
    variable ln     : string(1 to 128);
    variable ll     : natural := 0;
    variable data_left : natural := 0;
    variable n      : natural;
    variable c      : character;
    variable ipd_req, closed_req, big_req : boolean := false;
    variable passive_on : boolean := false;
    variable held   : string(1 to 2048);     -- passive mode: data not fetched
    variable hn, k  : natural := 0;
    variable big    : string(1 to 600);

    procedure say(s : string) is
    begin
      for i in s'range loop
        ot := ot + 1;
        outq(ot) := s(i);
      end loop;
    end procedure;
    constant CRLF : string := CR & LF;

    -- data from the other end: held (passive mode) or sent at once
    procedure arrive(d : string) is
    begin
      if passive_on then
        held(hn + 1 to hn + d'length) := d;
        hn := hn + d'length;
        say(CRLF & "+IPD," & integer'image(d'length) & CRLF);
      else
        say(CRLF & "+IPD," & integer'image(d'length) & ":" & d);
      end if;
    end procedure;

    function starts(l : string; p : string) return boolean is
    begin
      return l'length >= p'length and l(l'low to l'low + p'length - 1) = p;
    end function;
  begin
    if rising_edge(clk) then
      -- a byte from the modem
      if e_tx_wr = '1' then
        c := character'val(to_integer(unsigned(e_tx_data)));
        if data_left > 0 then
          esp_data(esp_data_len + 1) <= c;
          esp_data_len <= esp_data_len + 1;
          data_left := data_left - 1;
          if data_left = 0 then
            say(CRLF & "Recv bytes" & CRLF & CRLF & "SEND OK" & CRLF);
          end if;
        elsif c = LF then
          -- log the command line
          for i in 1 to ll loop
            esp_cmds(esp_cmds_len + i) <= ln(i);
          end loop;
          esp_cmds(esp_cmds_len + ll + 1) <= '|';
          esp_cmds_len <= esp_cmds_len + ll + 1;
          if ll = 2 and ln(1 to 2) = "AT" then
            say(CRLF & "OK" & CRLF);
          elsif ll = 4 and ln(1 to 4) = "ATE0" then
            say(CRLF & "OK" & CRLF);
          elsif starts(ln(1 to ll), "AT+CIPMUX=0") or starts(ln(1 to ll), "AT+CIPMODE=0") then
            say(CRLF & "OK" & CRLF);
          elsif starts(ln(1 to ll), "AT+GMR") then
            say("AT version:1.7.4.0" & CRLF & "SDK version:3.0.4" & CRLF & "OK" & CRLF);
          elsif starts(ln(1 to ll), "AT+CIPRECVMODE=1") and ESP_MODE > 0 then
            passive_on := true;
            say(CRLF & "OK" & CRLF);
          elsif starts(ln(1 to ll), "AT+CIPRECVDATA=") then
            n := 0;
            for i in 16 to ll loop
              if ln(i) >= '0' and ln(i) <= '9' then
                n := n * 10 + character'pos(ln(i)) - character'pos('0');
              end if;
            end loop;
            k := n;
            if hn < k then k := hn; end if;
            if ESP_MODE = 2 and k = 0 then
              say(CRLF & "ERROR" & CRLF);
            elsif ESP_MODE = 2 then
              say("+CIPRECVDATA:" & integer'image(k) & "," & held(1 to k) & CRLF & "OK" & CRLF);
            else
              say("+CIPRECVDATA," & integer'image(k) & ":" & held(1 to k) & CRLF & "OK" & CRLF);
            end if;
            if k > 0 then
              held(1 to hn - k) := held(k + 1 to hn);
              hn := hn - k;
            end if;
          elsif starts(ln(1 to ll), "AT+CIPCLOSE") then
            hn := 0;
            if esp_connected then
              say("CLOSED" & CRLF & CRLF & "OK" & CRLF);
              esp_connected <= false;
            else
              say(CRLF & "ERROR" & CRLF);
            end if;
          elsif starts(ln(1 to ll), "AT+CIPSTART=""TCP"",""bbs.test"",") then
            say("CONNECT" & CRLF & CRLF & "OK" & CRLF);
            esp_connected <= true;
          elsif starts(ln(1 to ll), "AT+CIPSTART=") then
            say("DNS Fail" & CRLF & CRLF & "ERROR" & CRLF);
          elsif starts(ln(1 to ll), "AT+CIPSEND=") then
            n := 0;
            for i in 12 to ll loop
              if ln(i) >= '0' and ln(i) <= '9' then
                n := n * 10 + character'pos(ln(i)) - character'pos('0');
              end if;
            end loop;
            data_left := n;
            say(CRLF & "OK" & CRLF & "> ");
          else
            say(CRLF & "ERROR" & CRLF);
          end if;
          ll := 0;
        elsif c /= CR then
          if ll < ln'length then
            ll := ll + 1;
            ln(ll) := c;
          end if;
        end if;
      end if;

      -- requests from the stimulus
      if esp_send_ipd and not ipd_req then
        -- IAC WILL ECHO, "Hi", IAC IAC, "!"
        arrive(character'val(255) & character'val(251) & character'val(1) &
               "Hi" & character'val(255) & character'val(255) & "!");
      end if;
      ipd_req := esp_send_ipd;
      if esp_send_big and not big_req then
        for i in big'range loop
          big(i) := character'val(character'pos('A') + i mod 26);
        end loop;
        arrive(big);
      end if;
      big_req := esp_send_big;
      if esp_send_closed and not closed_req then
        say("CLOSED" & CRLF);
        esp_connected <= false;
        hn := 0;
      end if;
      closed_req := esp_send_closed;

      -- the queue towards the modem
      if e_rx_valid = '1' and e_rx_ready = '1' then
        oh := oh + 1;
        if oh = ot then oh := 0; ot := 0; end if;
      end if;
      if oh < ot then
        e_rx_valid <= '1';
        e_rx_data  <= std_logic_vector(to_unsigned(character'pos(outq(oh + 1)), 8));
      else
        e_rx_valid <= '0';
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  stim : process
    variable errors : natural := 0;
    variable mark   : natural;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure key(c : character) is
    begin
      t_tx_data <= std_logic_vector(to_unsigned(character'pos(c), 8));
      t_tx_done <= '1';
      wait until rising_edge(clk);
      t_tx_done <= '0';
      wait for 5 us;
    end procedure;

    procedure typ(s : string) is
    begin
      for i in s'range loop key(s(i)); end loop;
    end procedure;

    -- waits until the Tiki has received pat after position mark
    procedure wait_for(pat : string; t : time; ok : out boolean) is
      variable t0 : time := now;
    begin
      ok := false;
      while now - t0 < t loop
        wait for 2 us;
        if contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, pat) then
          ok := true;
          return;
        end if;
      end loop;
    end procedure;

    procedure show is
    begin
      report "Tiki got: """ & tiki_log(mark + 1 to tiki_len) & """";
    end procedure;

    variable ok : boolean;
  begin
    wait for 1 us;
    reset <= '0';
    wait for 20 ms;                        -- the firmware sets up the ESP
    report "ESP got commands: " & esp_cmds(1 to esp_cmds_len);
    expect("start: ESP set up (ATE0, CIPMUX, CIPMODE)",
           contains(esp_cmds, esp_cmds_len, "ATE0|AT+CIPMUX=0|AT+CIPMODE=0|"));
    expect("start: DCD off", dcd_n = '1');

    mark := tiki_len;
    typ("AT" & CR);
    wait_for("OK" & CR & LF, 40 ms, ok);
    show;
    expect("AT: echo and OK", ok and contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, "AT" & CR));

    mark := tiki_len;
    typ("ATI" & CR);
    wait_for("OK", 40 ms, ok);
    show;
    expect("ATI: name", ok and contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, "TIKI-100"));
    expect("ATI: core version", contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, "core v"));
    expect("ATI: passive receive named when in use",
           contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, "passive") = (ESP_MODE > 0));

    mark := tiki_len;
    typ("AT+GMR" & CR);
    wait_for("OK", 40 ms, ok);
    show;
    expect("AT+GMR: passed on to the ESP", ok and contains(tiki_log(mark + 1 to tiki_log'length), tiki_len - mark, "AT version:1.7"));

    typ("ATS12=1" & CR);                   -- guard time 20 ms (2 ms here)
    wait for 5 ms;

    mark := tiki_len;
    typ("ATDT nohost.test:23" & CR);
    wait_for("NO CARRIER", 40 ms, ok);
    show;
    expect("ATDT unknown host: NO CARRIER", ok);

    mark := tiki_len;
    typ("ATDT bbs.test" & CR & LF);    -- CR LF, as SERTERM sends
    wait_for("CONNECT", 40 ms, ok);
    show;
    expect("ATDT bbs.test: CONNECT", ok);
    expect("connected: CIPSTART with port 23",
           contains(esp_cmds, esp_cmds_len, "AT+CIPSTART=""TCP"",""bbs.test"",23|"));
    expect("connected: DCD on", dcd_n = '0');

    typ("hi" & CR);
    wait for 15 ms;
    report "ESP got data: """ & esp_data(1 to esp_data_len) & """";
    expect("data out: h i CR NUL", esp_data_len = 4 and esp_data(1 to 4) = "hi" & CR & NUL);

    mark := tiki_len;
    esp_send_ipd <= true;
    wait for 15 ms;
    show;
    expect("data in: telnet removed, IAC IAC as FF",
           tiki_len - mark = 4 and tiki_log(mark + 1 to mark + 4) = "Hi" & character'val(255) & "!");
    expect("telnet: WILL ECHO answered with DO ECHO",
           esp_data_len = 7 and esp_data(5 to 7) = character'val(255) & character'val(253) & character'val(1));

    -- a burst bigger than one fetch
    mark := tiki_len;
    esp_send_big <= true;
    wait for 40 ms;
    expect("burst: 600 bytes reach the Tiki", tiki_len - mark = 600);
    ok := tiki_len - mark >= 600;
    if ok then
      for i in 1 to 600 loop
        if tiki_log(mark + i) /= character'val(character'pos('A') + i mod 26) then
          ok := false;
        end if;
      end loop;
    end if;
    expect("burst: in order", ok);
    if ESP_MODE > 0 then
      expect("burst: fetched with AT+CIPRECVDATA=256",
             contains(esp_cmds, esp_cmds_len, "AT+CIPRECVDATA=256|"));
    end if;

    -- escape
    wait for 4 ms;
    mark := tiki_len;
    typ("+++");
    wait_for("OK", 40 ms, ok);
    show;
    expect("+++: OK", ok);
    expect("+++: still connected (DCD on)", dcd_n = '0');

    mark := tiki_len;
    typ("ATO" & CR);
    wait_for("CONNECT", 40 ms, ok);
    show;
    expect("ATO: CONNECT", ok);

    wait for 4 ms;
    typ("+++");
    wait for 6 ms;
    mark := tiki_len;
    typ("ATH" & CR);
    wait_for("OK", 40 ms, ok);
    show;
    expect("ATH: OK", ok);
    expect("ATH: DCD off", dcd_n = '1');
    expect("ATH: CIPCLOSE sent", contains(esp_cmds, esp_cmds_len, "AT+CIPCLOSE|") and not esp_connected);

    -- the other end hangs up
    mark := tiki_len;
    typ("ATDT bbs.test:2323" & CR);
    wait_for("CONNECT", 40 ms, ok);
    expect("ATDT with port 2323", ok and contains(esp_cmds, esp_cmds_len, """bbs.test"",2323|"));
    mark := tiki_len;
    esp_send_closed <= true;
    wait_for("NO CARRIER", 40 ms, ok);
    show;
    expect("closed by the other end: NO CARRIER", ok);
    expect("closed: DCD off", dcd_n = '1');

    -- DTR dropped
    mark := tiki_len;
    typ("ATD bbs.test" & CR);
    wait_for("CONNECT", 40 ms, ok);
    mark := tiki_len;
    dtr_n <= '1';
    wait_for("NO CARRIER", 40 ms, ok);
    show;
    expect("DTR dropped: NO CARRIER", ok);
    expect("DTR dropped: closed", not esp_connected and dcd_n = '1');
    dtr_n <= '0';

    if errors = 0 then
      report "TEST PASSED (ESP_MODE " & integer'image(ESP_MODE) & ")";
    else
      report "TEST FAILED (ESP_MODE " & integer'image(ESP_MODE) & "): " &
             integer'image(errors) & " error(s)" severity error;
    end if;
    running <= false;
    wait;
  end process;

end architecture;
