-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_hdc.vhd  -  Tiki-100 hard disk card (WD1010 Winchester controller)
--
-- The task-file registers and the 512-byte sector buffer of the WD1010, as
-- the Tiki's monitor ROM uses them (see docs/research/hard-disk.md). The disk
-- itself is outside: a "host" (the platform's helper CPU) gets a request for
-- each sector, moves the data between the buffer and the image file, and
-- says when it is done. The controller is BUSY in between, which the ROM
-- waits out.
--
-- Two drives of 8 MB each: 256 cylinders x 2 heads x 16 sectors x 512 bytes.
-- Heads 0-1 are drive 0, heads 2-3 (and up) drive 1, as on the Tiki.
-- Block number in the image (512-byte blocks):
--   cylinder * 32 + (head and 1) * 16 + sector - 1
--
-- Ports (addr = A2-A0, from I/O 20-27)
--   0  data (sector buffer, the pointer steps after each access)
--   1  write: precompensation (ignored); read: error register
--   2  sector count             3  sector number (1-16)
--   4  cylinder low             5  cylinder high (must be 0)
--   6  SDH: bits 2-0 head
--   7  write: command; read: status
--        bit 7 BUSY, 6 READY, 4 SEEK COMPLETE, 3 DRQ, 0 ERROR
-- With no image on the drive the SDH points at, every port reads FF and
-- commands are ignored: the ROM then finds no hard disk.
--
-- Commands
--   1x  RESTORE: cylinder 0, done at once
--   7x  SEEK: done at once
--   2x  READ SECTOR: BUSY until the host has filled the buffer, then DRQ and
--       the 512 bytes can be read from port 0
--   3x  WRITE SECTOR: DRQ at once; after the 512th byte to port 0, BUSY until
--       the host has stored the buffer
--   others: ERROR, error register 04 (aborted command)
-- A sector outside the disk (cylinder high not 0, sector 0 or above 16), or a
-- host error, gives ERROR with error register 10 (ID not found).
--
-- Host side (all one-clock strobes)
--   req_rd / req_wr  held while a read or write waits for the host, with
--                    req_drive and req_block
--   done, done_err   the request is finished (with an error)
--   buf_rst          buffer index to 0
--   buf_rd           index + 1 (buf_q is the byte at the index)
--   buf_wr           write buf_din at the index, index + 1
-- The host may only use the buffer while a request is held.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_hdc is
  port (
    clk       : in  std_logic;
    reset     : in  std_logic;

    -- Tiki side: one-clock strobes at the end of the I/O cycle
    addr      : in  std_logic_vector(2 downto 0);
    wr        : in  std_logic;
    rd        : in  std_logic;
    din       : in  std_logic_vector(7 downto 0);
    dout      : out std_logic_vector(7 downto 0);   -- register at addr

    -- drives with an image
    mounted   : in  std_logic_vector(1 downto 0);

    -- host side
    req_rd    : out std_logic;
    req_wr    : out std_logic;
    req_drive : out std_logic;
    req_block : out std_logic_vector(12 downto 0);
    done      : in  std_logic;
    done_err  : in  std_logic;
    buf_rst   : in  std_logic;
    buf_rd    : in  std_logic;
    buf_wr    : in  std_logic;
    buf_din   : in  std_logic_vector(7 downto 0);
    buf_q     : out std_logic_vector(7 downto 0);

    busy_out  : out std_logic                       -- for a lamp
  );
end entity;

architecture rtl of tiki_hdc is
  signal err_reg  : std_logic_vector(7 downto 0) := (others => '0');
  signal seccnt   : std_logic_vector(7 downto 0) := (others => '0');
  signal secnum   : std_logic_vector(7 downto 0) := (others => '0');
  signal cyl_lo   : std_logic_vector(7 downto 0) := (others => '0');
  signal cyl_hi   : std_logic_vector(7 downto 0) := (others => '0');
  signal sdh      : std_logic_vector(7 downto 0) := (others => '0');

  signal busy     : std_logic := '0';
  signal drq      : std_logic := '0';
  signal err      : std_logic := '0';
  signal sc       : std_logic := '0';
  signal wcmd     : std_logic := '0';               -- a write command takes data
  signal r_rd     : std_logic := '0';
  signal r_wr     : std_logic := '0';
  signal r_drive  : std_logic := '0';
  signal r_block  : std_logic_vector(12 downto 0) := (others => '0');

  signal drive    : std_logic;
  signal present  : std_logic;
  signal bad      : std_logic;                      -- sector outside the disk
  signal blk_num  : std_logic_vector(12 downto 0);
  signal status   : std_logic_vector(7 downto 0);
  signal reg_q    : std_logic_vector(7 downto 0);

  -- sector buffer: the Tiki uses it while not busy, the host while busy
  type buf_t is array (0 to 511) of std_logic_vector(7 downto 0);
  signal buf      : buf_t := (others => (others => '0'));
  signal ptr      : unsigned(9 downto 0) := (others => '0');   -- bit 9 = past the end
  signal hidx     : unsigned(8 downto 0) := (others => '0');
  signal b_addr   : unsigned(8 downto 0);
  signal b_we     : std_logic;
  signal b_din    : std_logic_vector(7 downto 0);
  signal b_q      : std_logic_vector(7 downto 0);
  signal t_wr     : std_logic;                      -- Tiki writes a data byte
begin

  drive   <= sdh(2) or sdh(1);
  present <= mounted(1) when drive = '1' else mounted(0);
  bad     <= '1' when cyl_hi /= x"00" or unsigned(secnum) = 0 or unsigned(secnum) > 16 else '0';
  blk_num <= cyl_lo & sdh(0) & std_logic_vector(unsigned(secnum(3 downto 0)) - 1);
  status  <= busy & '1' & '0' & sc & drq & "00" & err;

  dout <= reg_q when present = '1' else x"FF";

  with addr select reg_q <=
    b_q     when "000",
    err_reg when "001",
    seccnt  when "010",
    secnum  when "011",
    cyl_lo  when "100",
    cyl_hi  when "101",
    sdh     when "110",
    status  when others;

  ---------------------------------------------------------------------------
  -- sector buffer (one port, shared)
  ---------------------------------------------------------------------------
  t_wr   <= '1' when wr = '1' and addr = "000" and busy = '0' and ptr(9) = '0' else '0';
  b_addr <= hidx when busy = '1' else ptr(8 downto 0);
  b_we   <= buf_wr when busy = '1' else t_wr;
  b_din  <= buf_din when busy = '1' else din;

  process (clk)
  begin
    if rising_edge(clk) then
      if b_we = '1' then
        buf(to_integer(b_addr)) <= b_din;
      end if;
      b_q <= buf(to_integer(b_addr));
    end if;
  end process;

  buf_q <= b_q;

  ---------------------------------------------------------------------------
  -- registers and commands
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      -- host buffer index
      if buf_rst = '1' then
        hidx <= (others => '0');
      elsif buf_rd = '1' or buf_wr = '1' then
        hidx <= hidx + 1;
      end if;

      if reset = '1' then
        err_reg <= (others => '0');
        seccnt  <= (others => '0');
        secnum  <= (others => '0');
        cyl_lo  <= (others => '0');
        cyl_hi  <= (others => '0');
        sdh     <= (others => '0');
        busy    <= '0';
        drq     <= '0';
        err     <= '0';
        sc      <= '0';
        wcmd    <= '0';
        r_rd    <= '0';
        r_wr    <= '0';
        ptr     <= (others => '0');
      else
        -- Tiki writes
        if wr = '1' then
          case addr is
            when "000" =>
              if t_wr = '1' then
                ptr <= ptr + 1;
                if ptr = 511 then
                  drq <= '0';
                  if wcmd = '1' then
                    wcmd <= '0';
                    if bad = '1' then
                      err     <= '1';
                      err_reg <= x"10";
                    else
                      busy    <= '1';
                      r_wr    <= '1';
                      r_drive <= drive;
                      r_block <= blk_num;
                    end if;
                  end if;
                end if;
              end if;
            when "010" => seccnt <= din;
            when "011" => secnum <= din;
            when "100" => cyl_lo <= din;
            when "101" => cyl_hi <= din;
            when "110" => sdh    <= din;
            when "111" =>
              if present = '1' and busy = '0' then
                err     <= '0';
                err_reg <= x"00";
                drq     <= '0';
                wcmd    <= '0';
                case din(7 downto 4) is
                  when "0001" =>                       -- RESTORE
                    cyl_lo <= x"00";
                    cyl_hi <= x"00";
                    sc     <= '1';
                    ptr    <= (others => '0');
                  when "0111" =>                       -- SEEK
                    sc     <= '1';
                  when "0010" =>                       -- READ SECTOR
                    sc <= '1';
                    if bad = '1' then
                      err     <= '1';
                      err_reg <= x"10";
                    else
                      busy    <= '1';
                      r_rd    <= '1';
                      r_drive <= drive;
                      r_block <= blk_num;
                    end if;
                  when "0011" =>                       -- WRITE SECTOR
                    sc   <= '1';
                    drq  <= '1';
                    wcmd <= '1';
                    ptr  <= (others => '0');
                  when others =>
                    err     <= '1';
                    err_reg <= x"04";
                end case;
              end if;
            when others =>
              null;
          end case;
        end if;

        -- Tiki reads of the data port
        if rd = '1' and addr = "000" and busy = '0' and ptr(9) = '0' then
          ptr <= ptr + 1;
          if ptr = 511 then
            drq <= '0';
          end if;
        end if;

        -- the host is done
        if done = '1' and busy = '1' then
          busy <= '0';
          ptr  <= (others => '0');
          if done_err = '1' then
            err     <= '1';
            err_reg <= x"10";
          elsif r_rd = '1' then
            drq <= '1';
          end if;
          r_rd <= '0';
          r_wr <= '0';
        end if;
      end if;
    end if;
  end process;

  req_rd    <= r_rd;
  req_wr    <= r_wr;
  req_drive <= r_drive;
  req_block <= r_block;
  busy_out  <= busy;

end architecture;
