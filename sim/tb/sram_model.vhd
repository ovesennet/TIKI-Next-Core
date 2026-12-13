-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- sram_model.vhd  -  Simulation model of the KS3 SRAM (2M x 16, async)
--
-- Read: data out 10 ns after the inputs change while CS and OE are low and
-- WE is high, for the bytes selected by LB / UB. Write: the selected bytes
-- are stored when WE goes high (or CS goes high) while WE was low.
-- Before time 0 the model loads up to three files at byte addresses, as the
-- Next firmware does with resource= (FILE0 at ADDR0, FILE1 at ADDR1, FILE2
-- at ADDR2).
-- Untouched memory reads as 00.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sram_model is
  generic (
    FILE0 : string  := "";
    ADDR0 : natural := 0;
    FILE1 : string  := "";
    ADDR1 : natural := 0;
    FILE2 : string  := "";
    ADDR2 : natural := 0
  );
  port (
    addr : in    std_logic_vector(20 downto 0);
    data : inout std_logic_vector(15 downto 0);
    cs_n : in    std_logic;
    oe_n : in    std_logic;
    we_n : in    std_logic;
    lb_n : in    std_logic;
    ub_n : in    std_logic
  );
end entity;

architecture sim of sram_model is
begin

  process
    type char_file is file of character;
    type mem_t is array (0 to 4 * 1024 * 1024 - 1) of character;
    variable mem : mem_t := (others => character'val(0));
    variable a   : natural;

    procedure load(name : string; at : natural) is
      file f : char_file;
      variable st : file_open_status;
      variable c  : character;
      variable n  : natural := 0;
    begin
      if name'length = 0 then
        return;
      end if;
      file_open(st, f, name, read_mode);
      assert st = open_ok report "SRAM: cannot open " & name severity failure;
      while not endfile(f) loop
        read(f, c);
        mem(at + n) := c;
        n := n + 1;
      end loop;
      file_close(f);
      report "SRAM: " & integer'image(n) & " bytes from " & name & " at " &
             integer'image(at) severity note;
    end procedure;

    impure function byte(i : natural) return std_logic_vector is
    begin
      return std_logic_vector(to_unsigned(character'pos(mem(i)), 8));
    end function;

    variable lo, hi : std_logic_vector(7 downto 0);
  begin
    load(FILE0, ADDR0);
    load(FILE1, ADDR1);
    load(FILE2, ADDR2);
    data <= (others => 'Z');
    loop
      wait on addr, data, cs_n, oe_n, we_n, lb_n, ub_n;
      a := to_integer(unsigned(addr)) * 2;
      -- write: rising WE (or CS) ends the write
      if (we_n'event and we_n = '1' and we_n'last_value = '0' and cs_n = '0') or
         (cs_n'event and cs_n = '1' and we_n = '0') then
        if lb_n = '0' then
          mem(a) := character'val(to_integer(unsigned(to_x01(data(7 downto 0)))));
        end if;
        if ub_n = '0' then
          mem(a + 1) := character'val(to_integer(unsigned(to_x01(data(15 downto 8)))));
        end if;
      end if;
      if cs_n = '0' and oe_n = '0' and we_n = '1' then
        lo := (others => 'Z');
        hi := (others => 'Z');
        if lb_n = '0' then lo := byte(a); end if;
        if ub_n = '0' then hi := byte(a + 1); end if;
        data <= hi & lo after 10 ns;
      else
        data <= (others => 'Z') after 2 ns;
      end if;
    end loop;
  end process;

end architecture;
