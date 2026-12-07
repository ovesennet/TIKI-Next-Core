-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- sigma_delta_dac.vhd  -  One-bit audio DAC (first-order delta-sigma)
--
-- The input (unsigned, WIDTH bits) is added to an accumulator every clock;
-- the carry out is the output bit. Its average over time is
-- din / 2**WIDTH. An RC low-pass filter on the board (as on the Next's
-- audio outputs) turns the bit stream into the analogue signal.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sigma_delta_dac is
  generic (WIDTH : positive := 10);
  port (
    clk   : in  std_logic;
    reset : in  std_logic;
    din   : in  unsigned(WIDTH - 1 downto 0);
    dout  : out std_logic
  );
end entity;

architecture rtl of sigma_delta_dac is
  signal acc : unsigned(WIDTH downto 0) := (others => '0');
begin
  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        acc <= (others => '0');
      else
        acc <= ('0' & acc(WIDTH - 1 downto 0)) + ('0' & din);
      end if;
    end if;
  end process;
  dout <= acc(WIDTH);
end architecture;
