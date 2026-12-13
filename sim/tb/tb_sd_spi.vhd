-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_sd_spi.vhd  -  Self-checking testbench for spi_master + sd_card_model
--
-- Drives the SPI master like the helper firmware will: card start-up at
-- 400 kHz (80 clocks with CS high, CMD0, CMD8, CMD55 + ACMD41 until ready,
-- CMD58 for the card type), then 10 MHz, a block read, a block write and a
-- read back. Generic SDHC picks a block-addressed (SDHC) or byte-addressed
-- (SDSC) card; the "driver" here uses the OCR CCS bit to choose, as the
-- firmware must.
--
-- Run with sim/run_tb_sd.ps1 (both card types).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sd_spi is
  generic (SDHC : boolean := true);
end entity;

architecture sim of tb_sd_spi is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal div     : std_logic_vector(7 downto 0) := x"18";
  signal start   : std_logic := '0';
  signal tx, rx  : std_logic_vector(7 downto 0);
  signal busy    : std_logic;
  signal sck, mosi, miso : std_logic;
  signal cs_n    : std_logic := '1';
  signal nreads, nwrites : natural;
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  spi : entity work.spi_master
    port map (clk => clk, reset => reset, div => div, start => start, tx => tx,
              rx => rx, busy => busy, sck => sck, mosi => mosi, miso => miso);

  card : entity work.sd_card_model
    generic map (BLOCKS => 64, SDHC => SDHC, INIT_TRIES => 2)
    port map (cs_n => cs_n, sck => sck, mosi => mosi, miso => miso,
              nreads => nreads, nwrites => nwrites);

  stim : process
    variable errors : natural := 0;
    variable r      : natural;
    variable tries  : natural;
    variable ok     : boolean;
    variable ccs    : boolean;
    variable t0     : time;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure xfer(b : natural; v : out natural) is
    begin
      wait until rising_edge(clk);
      tx    <= std_logic_vector(to_unsigned(b, 8));
      start <= '1';
      wait until rising_edge(clk);
      start <= '0';
      wait until rising_edge(clk);
      while busy = '1' loop
        wait until rising_edge(clk);
      end loop;
      v := to_integer(unsigned(rx));
    end procedure;

    procedure send(b : natural) is
      variable d : natural;
    begin
      xfer(b, d);
    end procedure;

    -- command; returns R1 (FF if no answer within 8 bytes)
    procedure command(c : natural; arg : natural; crc : natural; r1 : out natural) is
      variable v : natural;
      variable a : unsigned(31 downto 0) := to_unsigned(arg, 32);
    begin
      send(16#40# + c);
      send(to_integer(a(31 downto 24)));
      send(to_integer(a(23 downto 16)));
      send(to_integer(a(15 downto 8)));
      send(to_integer(a(7 downto 0)));
      send(crc);
      for i in 1 to 8 loop
        xfer(16#FF#, v);
        exit when v /= 16#FF#;
      end loop;
      r1 := v;
    end procedure;

    function addr(blk : natural; hc : boolean) return natural is
    begin
      if hc then return blk; else return blk * 512; end if;
    end function;

    function pattern(blk, i : natural) return natural is
    begin
      return (blk * 7 + blk * 512 + i) mod 256;
    end function;

    variable v : natural;
  begin
    wait for 200 ns;
    wait until rising_edge(clk);
    reset <= '0';

    -- 80 clocks with CS high, at 400 kHz
    t0 := now;
    for i in 1 to 10 loop send(16#FF#); end loop;
    expect("start-up clocks at 400 kHz (10 bytes in " & time'image(now - t0) & ")",
           now - t0 > 190 us and now - t0 < 230 us);

    cs_n <= '0';
    command(0, 0, 16#95#, r);
    expect("CMD0: idle (R1 = " & integer'image(r) & ")", r = 1);

    command(8, 16#1AA#, 16#87#, r);
    xfer(16#FF#, v); xfer(16#FF#, v); xfer(16#FF#, v);
    ok := v = 1;
    xfer(16#FF#, v);
    expect("CMD8: R7 echoes 1AA", r = 1 and ok and v = 16#AA#);

    tries := 0;
    loop
      command(55, 0, 16#FF#, r);
      command(41, 16#40000000#, 16#FF#, r);
      tries := tries + 1;
      exit when r = 0 or tries = 10;
    end loop;
    expect("ACMD41: ready after " & integer'image(tries) & " tries", r = 0 and tries = 3);

    command(58, 0, 16#FF#, r);
    xfer(16#FF#, v);
    ccs := (v / 64) mod 2 = 1;
    for i in 1 to 3 loop send(16#FF#); end loop;
    expect("CMD58: card type " & boolean'image(ccs) & " as the model", r = 0 and ccs = SDHC);

    if not ccs then
      command(16, 512, 16#FF#, r);
      expect("CMD16: block length 512", r = 0);
    end if;

    -- 10 MHz from here
    div <= x"00";
    t0 := now;
    send(16#FF#);
    expect("one byte at 10 MHz in " & time'image(now - t0), now - t0 < 1100 ns);

    -- read block 5
    command(17, addr(5, ccs), 16#FF#, r);
    expect("CMD17: R1 = 0", r = 0);
    for i in 1 to 100 loop
      xfer(16#FF#, v);
      exit when v = 16#FE#;
    end loop;
    expect("read: data token", v = 16#FE#);
    ok := true;
    for i in 0 to 511 loop
      xfer(16#FF#, v);
      if v /= pattern(5, i) then ok := false; end if;
    end loop;
    send(16#FF#); send(16#FF#);              -- CRC
    expect("read block 5: 512 bytes as expected", ok);

    -- write block 9
    command(24, addr(9, ccs), 16#FF#, r);
    expect("CMD24: R1 = 0", r = 0);
    send(16#FF#);
    send(16#FE#);
    for i in 0 to 511 loop send((i * 3 + 1) mod 256); end loop;
    send(16#FF#); send(16#FF#);
    xfer(16#FF#, v);
    expect("write: data accepted (" & integer'image(v mod 32) & ")", v mod 32 = 5);
    tries := 0;
    loop
      xfer(16#FF#, v);
      tries := tries + 1;
      exit when v = 16#FF# or tries = 100;
    end loop;
    expect("write: busy ends", v = 16#FF#);

    -- read it back
    command(17, addr(9, ccs), 16#FF#, r);
    for i in 1 to 100 loop
      xfer(16#FF#, v);
      exit when v = 16#FE#;
    end loop;
    ok := true;
    for i in 0 to 511 loop
      xfer(16#FF#, v);
      if v /= (i * 3 + 1) mod 256 then ok := false; end if;
    end loop;
    send(16#FF#); send(16#FF#);
    expect("read back block 9", ok);

    -- the blocks around are untouched
    command(17, addr(8, ccs), 16#FF#, r);
    for i in 1 to 100 loop
      xfer(16#FF#, v);
      exit when v = 16#FE#;
    end loop;
    ok := true;
    for i in 0 to 511 loop
      xfer(16#FF#, v);
      if v /= pattern(8, i) then ok := false; end if;
    end loop;
    send(16#FF#); send(16#FF#);
    expect("block 8 untouched", ok);
    expect("card counted 3 reads and 1 write", nreads = 3 and nwrites = 1);

    command(30, 0, 16#FF#, r);
    expect("unknown command: illegal (R1 = " & integer'image(r) & ")", r = 4);

    cs_n <= '1';
    send(16#FF#);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: spi_master + sd_card_model (SDHC = " & boolean'image(SDHC) & ")";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
