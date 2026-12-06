-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ps2_rx.vhd  -  PS/2 receiver (device to host only)
--
-- A PS/2 device sends 11-bit frames: start bit (0), 8 data bits LSB first,
-- odd parity, stop bit (1). It drives the clock at 10-16.7 kHz; the host
-- reads the data line on each falling clock edge.
--
--   * Both lines are synchronised, and the clock is glitch filtered: it only
--     changes after FILTER equal samples in a row.
--   * A complete frame with a good start bit, parity and stop bit gives a
--     one-clock pulse on valid, with the byte on code.
--   * A bad frame gives a one-clock pulse on err.
--   * If a frame stops in the middle (no clock edge for about 200 us), the
--     receiver starts again from the start bit and pulses err, so one lost
--     bit can not shift every frame after it.
--
-- The lines are only read, never driven, so the host can not send commands
-- (for example to light the keyboard LEDs).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ps2_rx is
  generic (
    CLK_HZ : natural := 20_000_000;
    FILTER : natural := 8                 -- clock filter length in samples
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;
    ps2_clk  : in  std_logic;
    ps2_data : in  std_logic;
    code     : out std_logic_vector(7 downto 0);
    valid    : out std_logic;              -- one-clock pulse: code is new
    err      : out std_logic               -- one-clock pulse: frame dropped
  );
end entity;

architecture rtl of ps2_rx is
  constant TIMEOUT : natural := CLK_HZ / 5000;   -- 200 us

  signal clk_s  : std_logic_vector(1 downto 0) := "11";
  signal dat_s  : std_logic_vector(1 downto 0) := "11";
  signal filt   : std_logic := '1';
  signal fcnt   : natural range 0 to FILTER := 0;
  signal sr     : std_logic_vector(10 downto 0) := (others => '0');
  signal nbits  : natural range 0 to 11 := 0;
  signal idle   : natural range 0 to TIMEOUT := 0;
  signal code_r : std_logic_vector(7 downto 0) := (others => '0');
begin

  code <= code_r;

  process (clk)
    variable fr : std_logic_vector(10 downto 0);
  begin
    if rising_edge(clk) then
      valid <= '0';
      err   <= '0';
      clk_s <= clk_s(0) & to_x01(ps2_clk);
      dat_s <= dat_s(0) & to_x01(ps2_data);

      if reset = '1' then
        filt  <= '1';
        fcnt  <= 0;
        nbits <= 0;
        idle  <= 0;
      else
        -- glitch filter on the clock
        if clk_s(1) = filt then
          fcnt <= 0;
        elsif fcnt = FILTER - 1 then
          fcnt <= 0;
          filt <= clk_s(1);
          if clk_s(1) = '0' then
            -- falling edge: read one bit
            fr    := dat_s(1) & sr(10 downto 1);
            sr    <= fr;
            idle  <= 0;
            if nbits = 10 then
              nbits <= 0;
              if fr(0) = '0' and fr(10) = '1' and
                 (xor fr(9 downto 1)) = '1' then
                code_r <= fr(8 downto 1);
                valid  <= '1';
              else
                err <= '1';
              end if;
            else
              nbits <= nbits + 1;
            end if;
          end if;
        else
          fcnt <= fcnt + 1;
        end if;

        -- timeout in the middle of a frame
        if nbits /= 0 then
          if idle = TIMEOUT then
            nbits <= 0;
            idle  <= 0;
            err   <= '1';
          elsif not (filt = '1' and fcnt = FILTER - 1 and clk_s(1) = '0') then
            idle <= idle + 1;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
