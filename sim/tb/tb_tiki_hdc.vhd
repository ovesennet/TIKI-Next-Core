-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki_hdc.vhd  -  Self-checking testbench for tiki_hdc
--
-- A host model serves requests like the helper CPU does: a read fills the
-- buffer with a pattern made from the block number, a write is checked
-- against the bytes the "Tiki" wrote. Checks:
--   * no image on the drive: every port reads FF, commands are ignored
--   * the ROM's probe: 512 bytes to the data port, sector number read back,
--     RESTORE, status READY + SEEK COMPLETE
--   * READ SECTOR: BUSY while the host works, the block number and drive,
--     then DRQ and the 512 bytes, DRQ off after the last
--   * WRITE SECTOR: DRQ at once, 512 bytes, BUSY and a write request, the
--     host sees the same bytes
--   * heads 2-3 are drive 1
--   * sector 17 and a host error give ERROR with error register 10
--   * an unknown command gives ERROR with error register 04
--
-- Run with sim/run_tb_hdc.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_tiki_hdc is
end entity;

architecture sim of tb_tiki_hdc is
  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';

  signal addr    : std_logic_vector(2 downto 0) := "000";
  signal wr, rd  : std_logic := '0';
  signal din     : std_logic_vector(7 downto 0) := (others => '0');
  signal dout    : std_logic_vector(7 downto 0);
  signal mounted : std_logic_vector(1 downto 0) := "00";
  signal req_rd, req_wr, req_drive : std_logic;
  signal req_block : std_logic_vector(12 downto 0);
  signal done, done_err, buf_rst, buf_rd, buf_wr : std_logic := '0';
  signal buf_din, buf_q : std_logic_vector(7 downto 0);
  signal busy    : std_logic;

  -- host model control
  signal host_fail : boolean := false;
  signal host_bad  : natural := 0;            -- bytes that differed on a write

  function pattern(blk, i : natural) return std_logic_vector is
  begin
    return std_logic_vector(to_unsigned((blk * 7 + i * 13 + i / 256) mod 256, 8));
  end function;
begin

  clk <= not clk after 25 ns when running else '0';

  dut : entity work.tiki_hdc
    port map (clk => clk, reset => reset, addr => addr, wr => wr, rd => rd,
              din => din, dout => dout, mounted => mounted,
              req_rd => req_rd, req_wr => req_wr, req_drive => req_drive,
              req_block => req_block, done => done, done_err => done_err,
              buf_rst => buf_rst, buf_rd => buf_rd, buf_wr => buf_wr,
              buf_din => buf_din, buf_q => buf_q, busy_out => busy);

  -- host: serves each request after a while, like the helper
  host : process
    variable blk : natural;
  begin
    wait until rising_edge(clk) and (req_rd = '1' or req_wr = '1');
    blk := to_integer(unsigned(req_block));
    for i in 1 to 200 loop wait until rising_edge(clk); end loop;
    buf_rst <= '1';
    wait until rising_edge(clk);
    buf_rst <= '0';
    if req_rd = '1' then
      for i in 0 to 511 loop
        buf_din <= pattern(blk, i);
        buf_wr  <= '1';
        wait until rising_edge(clk);
        buf_wr  <= '0';
        wait until rising_edge(clk);
      end loop;
    else
      host_bad <= 0;
      for i in 0 to 511 loop
        wait until rising_edge(clk);
        wait until rising_edge(clk);           -- the buffer output follows the index
        if buf_q /= pattern(blk + 1, i) then
          host_bad <= host_bad + 1;
        end if;
        buf_rd <= '1';
        wait until rising_edge(clk);
        buf_rd <= '0';
      end loop;
    end if;
    done     <= '1';
    done_err <= '1' when host_fail else '0';
    wait until rising_edge(clk);
    done     <= '0';
    done_err <= '0';
  end process;

  stim : process
    variable errors : natural := 0;
    variable v      : std_logic_vector(7 downto 0);
    variable ok     : boolean;
    variable n      : natural;

    procedure expect(name : string; c : boolean) is
    begin
      if c then
        report name & ": ok";
      else
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    procedure outp(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      addr <= std_logic_vector(to_unsigned(a, 3));
      din  <= std_logic_vector(to_unsigned(d, 8));
      wr   <= '1';
      wait until rising_edge(clk);
      wr   <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure inp(a : natural; d : out std_logic_vector(7 downto 0)) is
    begin
      wait until rising_edge(clk);
      addr <= std_logic_vector(to_unsigned(a, 3));
      wait until rising_edge(clk);
      d  := dout;
      rd <= '1';
      wait until rising_edge(clk);
      rd <= '0';
      wait until rising_edge(clk);
    end procedure;

    procedure wait_ready is
    begin
      n := 0;
      loop
        inp(7, v);
        exit when v(7) = '0' or n = 100000;
        n := n + 1;
      end loop;
    end procedure;

    -- cylinder, head, sector, then a command
    procedure chs(c, h, s : natural) is
    begin
      outp(3, s);
      outp(4, c mod 256);
      outp(5, c / 256);
      outp(6, 16#20# + h);
    end procedure;
  begin
    for i in 1 to 5 loop wait until rising_edge(clk); end loop;
    reset <= '0';

    ---------------------------------------------------------------------------
    -- no image: FF everywhere
    ---------------------------------------------------------------------------
    ok := true;
    for a in 0 to 7 loop
      inp(a, v);
      if v /= x"FF" then ok := false; end if;
    end loop;
    expect("no image: all ports read FF", ok);
    outp(7, 16#20#);
    expect("no image: a command starts nothing", busy = '0' and req_rd = '0');

    ---------------------------------------------------------------------------
    -- the ROM's probe
    ---------------------------------------------------------------------------
    mounted <= "01";
    for i in 0 to 511 loop outp(0, 0); end loop;
    inp(7, v);
    expect("probe: not busy", v(7) = '0');
    outp(6, 16#20#);
    outp(3, 1);
    inp(3, v);
    expect("probe: sector number reads back 1", v = x"01");
    outp(7, 16#10#);
    wait_ready;
    inp(7, v);
    expect("RESTORE: status 50 (got " & to_hstring(v) & ")", v = x"50");

    ---------------------------------------------------------------------------
    -- READ SECTOR: cylinder 5, head 1, sector 3 -> block 5*32 + 16 + 2
    ---------------------------------------------------------------------------
    chs(5, 1, 3);
    outp(7, 16#20#);
    inp(7, v);
    expect("READ: busy at once", v(7) = '1');
    expect("READ: request for block 178 on drive 0",
           req_rd = '1' and req_drive = '0' and to_integer(unsigned(req_block)) = 178);
    wait_ready;
    inp(7, v);
    expect("READ: status 58 when done (got " & to_hstring(v) & ")", v = x"58");
    ok := true;
    for i in 0 to 511 loop
      inp(0, v);
      if v /= pattern(178, i) then ok := false; end if;
    end loop;
    expect("READ: 512 bytes from the host", ok);
    inp(7, v);
    expect("READ: DRQ off after the last byte", v = x"50");

    ---------------------------------------------------------------------------
    -- WRITE SECTOR: cylinder 255, head 0, sector 16 -> block 255*32 + 15
    ---------------------------------------------------------------------------
    chs(255, 0, 16);
    outp(7, 16#30#);
    inp(7, v);
    expect("WRITE: DRQ at once, not busy (got " & to_hstring(v) & ")", v = x"58");
    for i in 0 to 511 loop
      outp(0, to_integer(unsigned(pattern(255 * 32 + 15 + 1, i))));
    end loop;
    inp(7, v);
    expect("WRITE: busy after 512 bytes", v(7) = '1');
    expect("WRITE: request for block 8175",
           req_wr = '1' and to_integer(unsigned(req_block)) = 8175);
    wait_ready;
    inp(7, v);
    expect("WRITE: status 50 when done (got " & to_hstring(v) & ")", v = x"50");
    expect("WRITE: the host got the same 512 bytes", host_bad = 0);

    ---------------------------------------------------------------------------
    -- drive 1 (heads 2-3)
    ---------------------------------------------------------------------------
    chs(0, 2, 1);
    inp(7, v);
    expect("head 2 with no image on drive 1: FF", v = x"FF");
    mounted <= "11";
    chs(1, 3, 1);
    outp(7, 16#20#);
    wait until rising_edge(clk);
    expect("head 3: drive 1, block 48", req_drive = '1' and to_integer(unsigned(req_block)) = 48);
    wait_ready;
    inp(0, v);
    expect("drive 1: first byte", v = pattern(48, 0));

    ---------------------------------------------------------------------------
    -- errors
    ---------------------------------------------------------------------------
    chs(0, 0, 17);
    outp(7, 16#20#);
    inp(7, v);
    expect("sector 17: ERROR, no request", v = x"51" and req_rd = '0');
    inp(1, v);
    expect("sector 17: error register 10", v = x"10");

    host_fail <= true;
    chs(0, 0, 1);
    outp(7, 16#20#);
    wait_ready;
    inp(7, v);
    expect("host error: ERROR, no DRQ (got " & to_hstring(v) & ")", v = x"51");
    inp(1, v);
    expect("host error: error register 10", v = x"10");
    host_fail <= false;

    outp(7, 16#50#);
    inp(7, v);
    inp(1, v);
    expect("unknown command: error register 04", v = x"04");
    outp(7, 16#10#);
    inp(7, v);
    expect("RESTORE clears the error", v = x"50");

    running <= false;
    if errors = 0 then
      report "TEST PASSED: tiki_hdc";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
