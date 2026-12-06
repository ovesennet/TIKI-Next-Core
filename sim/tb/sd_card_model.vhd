-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- sd_card_model.vhd  -  Simulation model of an SD card in SPI mode
--
-- Behaviour from the SD Physical Layer Simplified Specification, SPI mode:
--   CMD0  GO_IDLE_STATE        R1 = 01
--   CMD8  SEND_IF_COND         R7 = 01 00 00 01 <check pattern>
--   CMD55 + ACMD41             R1 = 01 for the first INIT_TRIES calls, then 00
--   CMD58 READ_OCR             R3 = 00 + OCR (CCS bit set when SDHC)
--   CMD16 SET_BLOCKLEN         R1 = 00 (only 512 is accepted)
--   CMD17 READ_SINGLE_BLOCK    R1, a few FF, token FE, 512 bytes, 2 CRC bytes
--   CMD24 WRITE_BLOCK          R1, then the host sends FE + 512 bytes + CRC;
--                              answer 05 (accepted), busy (00) for a while
--   CMD13 SEND_STATUS          R2 = 00 00
--   others                     R1 = 04 (illegal command)
-- MISO changes 14 ns after the falling SCK edge (the longest output delay in
-- the specification). One FF byte comes between a command and its response (Ncr = 1), as cards
-- may do. CRCs are not checked. The address is a block number when SDHC is
-- true, else a byte address (must be a multiple of 512).
--
-- The card contents: the file IMAGE_FILE if given (whole 512-byte blocks),
-- else a pattern. Up to BLOCKS blocks. The contents can be written back to
-- DUMP_FILE when dump goes high.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sd_card_model is
  generic (
    IMAGE_FILE : string  := "";
    DUMP_FILE  : string  := "";
    BLOCKS     : natural := 2048;
    SDHC       : boolean := true;
    INIT_TRIES : natural := 2
  );
  port (
    cs_n : in  std_logic;
    sck  : in  std_logic;
    mosi : in  std_logic;
    miso : out std_logic;
    dump : in  std_logic := '0';
    -- statistics for testbenches
    nreads  : out natural;
    nwrites : out natural
  );
end entity;

architecture sim of sd_card_model is
  type mem_t is array (natural range <>) of natural range 0 to 255;
  type cmem_t is array (natural range <>) of character;   -- one byte each
begin

  process
    type char_file is file of character;
    file f : char_file;
    variable st : file_open_status;
    variable ch : character;

    variable mem : cmem_t(0 to BLOCKS * 512 - 1);

    -- response queue
    variable q     : mem_t(0 to 1023);
    variable qh, qt : natural := 0;
    variable tx    : std_logic_vector(7 downto 0) := x"FF";
    variable rx    : std_logic_vector(7 downto 0) := x"FF";
    variable nb    : natural := 0;              -- bits of the current byte

    -- command parser
    variable cmd   : mem_t(0 to 5);
    variable ncmd  : natural := 0;
    variable app   : boolean := false;
    variable tries : natural := 0;
    variable ready : boolean := false;

    -- write data phase
    type wstate_t is (W_NONE, W_TOKEN, W_DATA, W_CRC);
    variable wst   : wstate_t := W_NONE;
    variable waddr : natural := 0;
    variable wcnt  : natural := 0;
    variable reads, writes : natural := 0;

    procedure put(b : natural) is
    begin
      q(qt) := b;
      qt := (qt + 1) mod q'length;
    end procedure;

    impure function get return natural is
      variable b : natural;
    begin
      if qh = qt then
        return 16#FF#;
      end if;
      b := q(qh);
      qh := (qh + 1) mod q'length;
      return b;
    end function;

    impure function block_addr return natural is
      variable a : natural;
    begin
      a := cmd(1) * 2**24 + cmd(2) * 2**16 + cmd(3) * 2**8 + cmd(4);
      if SDHC then
        return a;
      else
        return a / 512;
      end if;
    end function;

    procedure do_command is
      variable n, b : natural;
    begin
      n := cmd(0) mod 64;
      put(16#FF#);                              -- Ncr
      if app then
        app := false;
        if n = 41 then
          if tries < INIT_TRIES then
            tries := tries + 1;
            put(16#01#);
          else
            ready := true;
            put(16#00#);
          end if;
        else
          put(16#04#);
        end if;
        return;
      end if;
      case n is
        when 0 =>
          ready := false;
          tries := 0;
          put(16#01#);
        when 8 =>
          put(16#01#); put(0); put(0); put(cmd(3)); put(cmd(4));
        when 55 =>
          app := true;
          if ready then put(16#00#); else put(16#01#); end if;
        when 58 =>
          if ready then put(16#00#); else put(16#01#); end if;
          if SDHC then put(16#C0#); else put(16#80#); end if;
          put(16#FF#); put(16#80#); put(16#00#);
        when 16 =>
          put(16#00#);
        when 13 =>
          put(16#00#); put(16#00#);
        when 17 =>
          b := block_addr;
          if not ready or b >= BLOCKS then
            put(16#04#);
          else
            reads := reads + 1;
            nreads <= reads;
            put(16#00#);
            put(16#FF#); put(16#FF#);           -- access time
            put(16#FE#);
            for i in 0 to 511 loop
              put(character'pos(mem(b * 512 + i)));
            end loop;
            put(16#12#); put(16#34#);          -- CRC (not checked)
          end if;
        when 24 =>
          b := block_addr;
          if not ready or b >= BLOCKS then
            put(16#04#);
          else
            put(16#00#);
            waddr := b;
            wst   := W_TOKEN;
          end if;
        when others =>
          put(16#04#);
      end case;
    end procedure;

    procedure got_byte(b : natural) is
    begin
      case wst is
        when W_TOKEN =>
          if b = 16#FE# then
            wst  := W_DATA;
            wcnt := 0;
          end if;
        when W_DATA =>
          mem(waddr * 512 + wcnt) := character'val(b);
          wcnt := wcnt + 1;
          if wcnt = 512 then
            wst  := W_CRC;
            wcnt := 0;
          end if;
        when W_CRC =>
          wcnt := wcnt + 1;
          if wcnt = 2 then
            wst := W_NONE;
            writes := writes + 1;
            nwrites <= writes;
            put(16#05#);                        -- data accepted
            for i in 1 to 4 loop put(16#00#); end loop;   -- busy
          end if;
        when W_NONE =>
          if ncmd = 0 then
            if b / 64 = 1 then                  -- 01xxxxxx starts a command
              cmd(0) := b;
              ncmd   := 1;
            end if;
          else
            cmd(ncmd) := b;
            ncmd := ncmd + 1;
            if ncmd = 6 then
              ncmd := 0;
              do_command;
            end if;
          end if;
      end case;
    end procedure;

    procedure dump_image is
      file fo : char_file;
    begin
      file_open(st, fo, DUMP_FILE, write_mode);
      for i in mem'range loop
        write(fo, mem(i));
      end loop;
      file_close(fo);
      report "SD card: wrote " & DUMP_FILE severity note;
    end procedure;

    variable n : natural := 0;
  begin
    nreads  <= 0;
    nwrites <= 0;
    for i in mem'range loop
      mem(i) := character'val((i / 512 * 7 + i) mod 256);
    end loop;
    if IMAGE_FILE'length > 0 then
      file_open(st, f, IMAGE_FILE, read_mode);
      assert st = open_ok report "SD card: cannot open " & IMAGE_FILE severity failure;
      while not endfile(f) and n < mem'length loop
        read(f, ch);
        mem(n) := ch;
        n := n + 1;
      end loop;
      file_close(f);
      report "SD card: " & integer'image(n) & " bytes from " & IMAGE_FILE severity note;
    end if;
    miso <= '1';

    loop
      wait on cs_n, sck, dump;
      if dump'event and dump = '1' and DUMP_FILE'length > 0 then
        dump_image;
      elsif cs_n'event then
        nb := 0;
        if cs_n = '0' then
          tx := std_logic_vector(to_unsigned(get, 8));
          miso <= tx(7) after 14 ns;
        else
          miso <= '1';
        end if;
      elsif cs_n = '0' and rising_edge(sck) then
        rx := rx(6 downto 0) & to_x01(mosi);
        nb := nb + 1;
        if nb = 8 then
          got_byte(to_integer(unsigned(rx)));
        end if;
      elsif cs_n = '0' and falling_edge(sck) then
        if nb = 8 then
          nb := 0;
          tx := std_logic_vector(to_unsigned(get, 8));
          miso <= tx(7) after 14 ns;
        else
          miso <= tx(7 - nb) after 14 ns;
        end if;
      end if;
    end loop;
  end process;

end architecture;
