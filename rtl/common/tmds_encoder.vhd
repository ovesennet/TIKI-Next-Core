-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- TMDS encoder for DVI/HDMI video, written from the DVI 1.0 specification
-- (section 3.2.2, "Encoding algorithm").
--
-- One 8-bit colour value becomes a 10-bit symbol per pixel clock:
--   1. transition minimising: XOR or XNOR chain, whichever gives fewer
--      transitions (q_m, bit 8 says which one was used)
--   2. DC balancing: invert bits 7..0 when that moves the running disparity
--      towards zero (bit 9 says whether they were inverted)
-- During blanking (de = '0') one of four control symbols carries c(1:0).
-- On the blue channel c = vsync & hsync, on red and green c = "00".
--
-- Output bit 0 is sent first. One clock of latency.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tmds_encoder is
  port (
    clk  : in  std_logic;
    de   : in  std_logic;
    d    : in  std_logic_vector(7 downto 0);
    c    : in  std_logic_vector(1 downto 0);
    q    : out std_logic_vector(9 downto 0)
  );
end entity;

architecture rtl of tmds_encoder is

  function ones(v : std_logic_vector) return integer is
    variable n : integer := 0;
  begin
    for i in v'range loop
      if v(i) = '1' then
        n := n + 1;
      end if;
    end loop;
    return n;
  end function;

  -- running disparity (ones minus zeros sent so far), even, within -8..+8
  signal cnt : integer range -16 to 16 := 0;

begin

  process (clk)
    variable qm     : std_logic_vector(8 downto 0);
    variable n1d    : integer range 0 to 8;
    variable n1, n0 : integer range 0 to 8;
  begin
    if rising_edge(clk) then
      if de = '0' then
        cnt <= 0;
        case c is
          when "00"   => q <= "1101010100";
          when "01"   => q <= "0010101011";
          when "10"   => q <= "0101010100";
          when others => q <= "1010101011";
        end case;
      else
        -- stage 1: transition minimising
        n1d   := ones(d);
        qm(0) := d(0);
        if n1d > 4 or (n1d = 4 and d(0) = '0') then
          for i in 1 to 7 loop
            qm(i) := qm(i - 1) xnor d(i);
          end loop;
          qm(8) := '0';
        else
          for i in 1 to 7 loop
            qm(i) := qm(i - 1) xor d(i);
          end loop;
          qm(8) := '1';
        end if;

        -- stage 2: DC balance
        n1 := ones(qm(7 downto 0));
        n0 := 8 - n1;
        if cnt = 0 or n1 = n0 then
          q(9) <= not qm(8);
          q(8) <= qm(8);
          if qm(8) = '1' then
            q(7 downto 0) <= qm(7 downto 0);
            cnt <= cnt + (n1 - n0);
          else
            q(7 downto 0) <= not qm(7 downto 0);
            cnt <= cnt + (n0 - n1);
          end if;
        elsif (cnt > 0 and n1 > n0) or (cnt < 0 and n0 > n1) then
          q(9) <= '1';
          q(8) <= qm(8);
          q(7 downto 0) <= not qm(7 downto 0);
          if qm(8) = '1' then
            cnt <= cnt + 2 + (n0 - n1);
          else
            cnt <= cnt + (n0 - n1);
          end if;
        else
          q(9) <= '0';
          q(8) <= qm(8);
          q(7 downto 0) <= qm(7 downto 0);
          if qm(8) = '0' then
            cnt <= cnt - 2 + (n1 - n0);
          else
            cnt <= cnt + (n1 - n0);
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
