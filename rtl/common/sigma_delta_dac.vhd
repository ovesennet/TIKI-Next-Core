-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- sigma_delta_dac.vhd  -  One-bit audio DAC (first-order delta-sigma)
--
-- The input (unsigned, WIDTH bits) is added to an accumulator once per
-- output cell; the carry out is the output bit. An RC low-pass filter on the
-- board (as on the Next's audio outputs) turns the bit stream into the
-- analogue signal.
--
-- CELL = 1: the bit is output for one clock (non-return-to-zero). The
-- average is din / 2**WIDTH, but the number of edges depends on din (most
-- at mid-scale), and on a real pin every edge adds a small error because
-- rise and fall are not identical: the error depends on the signal, which
-- is distortion, worst around mid-scale.
--
-- CELL > 1: return-to-zero. Each bit lasts CELL clocks: the bit for
-- CELL - 1 clocks, then always 0. A '1' always makes exactly two edges and a
-- '0' none, so the edge error is proportional to the signal (a gain error,
-- not distortion). The average is din / 2**WIDTH * (CELL - 1) / CELL.
-- (Added 9 December 2026: loud AY music, the drum voice of "The Hollow",
-- sounded distorted on the Next's audio jack with CELL = 1.)
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sigma_delta_dac is
  generic (
    WIDTH : positive := 10;
    CELL  : positive := 1               -- clocks per output bit (see above)
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;
    din   : in  unsigned(WIDTH - 1 downto 0);
    dout  : out std_logic
  );
end entity;

architecture rtl of sigma_delta_dac is
  signal acc : unsigned(WIDTH downto 0) := (others => '0');
  signal ph  : natural range 0 to CELL - 1 := 0;
  signal q   : std_logic := '0';
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        acc <= (others => '0');
        ph  <= 0;
        q   <= '0';
      elsif CELL = 1 then
        acc <= ('0' & acc(WIDTH - 1 downto 0)) + ('0' & din);
        q   <= acc(WIDTH);
      else
        if ph = CELL - 1 then
          ph  <= 0;
          acc <= ('0' & acc(WIDTH - 1 downto 0)) + ('0' & din);
          q   <= '0';                     -- the return to zero
        else
          ph <= ph + 1;
          q  <= acc(WIDTH);
        end if;
      end if;
    end if;
  end process;
  dout <= q;
end architecture;
