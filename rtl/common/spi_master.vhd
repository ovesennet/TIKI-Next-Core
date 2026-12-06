-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- spi_master.vhd  -  Byte-wide SPI master, mode 0 (for SD cards)
--
-- A pulse on start sends tx (MSB first) and receives rx at the same time.
-- busy is high from the clock after start until rx is valid.
--
-- SCK idles low. MOSI changes on the falling edge (and before the first
-- rising edge); MISO is sampled just before each rising edge, on the clock
-- edge that drives SCK high, so the card has a whole half period to answer.
-- SCK = clk / (2 * (div + 1)): with a 20 MHz clock, div = 24 gives 400 kHz
-- (SD card start-up) and div = 0 gives 10 MHz.
--
-- Chip selects are not handled here; they are plain register bits.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spi_master is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;
    div   : in  std_logic_vector(7 downto 0);
    start : in  std_logic;
    tx    : in  std_logic_vector(7 downto 0);
    rx    : out std_logic_vector(7 downto 0);
    busy  : out std_logic;
    sck   : out std_logic;
    mosi  : out std_logic;
    miso  : in  std_logic
  );
end entity;

architecture rtl of spi_master is
  signal run   : std_logic := '0';
  signal sck_r : std_logic := '0';
  signal sh    : std_logic_vector(7 downto 0) := (others => '1');
  signal rx_r  : std_logic_vector(7 downto 0) := (others => '1');
  signal nbit  : natural range 0 to 7 := 0;
  signal cnt   : unsigned(7 downto 0) := (others => '0');
begin

  sck  <= sck_r;
  mosi <= sh(7);
  rx   <= rx_r;
  busy <= run;

  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        run   <= '0';
        sck_r <= '0';
        sh    <= (others => '1');
        nbit  <= 0;
      elsif run = '0' then
        if start = '1' then
          run  <= '1';
          sh   <= tx;
          nbit <= 0;
          cnt  <= unsigned(div);
        end if;
      elsif cnt /= 0 then
        cnt <= cnt - 1;
      else
        cnt <= unsigned(div);
        if sck_r = '0' then
          sck_r <= '1';
          rx_r  <= rx_r(6 downto 0) & to_x01(miso);
        else
          sck_r <= '0';
          if nbit = 7 then
            run <= '0';
            sh  <= (others => '1');           -- MOSI high between bytes
          else
            nbit <= nbit + 1;
            sh   <= sh(6 downto 0) & '1';
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
