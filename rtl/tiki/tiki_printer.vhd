-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_printer.vhd  -  A Centronics printer on the Tiki-100's printer port
--
-- The Tiki's printer port is the PIO: port A the data lines, port B the
-- handshake (MAME: bit 0 STRB out, bit 4 ACK in, bit 5 BUSY in, bit 6 NO
-- PAPER in, bit 7 cassette in). TIKO 4.01's printer routine (LST:) sets port
-- B to bit mode with bits 7-4 as inputs and 3-0 as outputs, port A to output,
-- and for each character:
--
--     wait while BUSY (bit 5) is 1; give up if NO PAPER (bit 6) is 1
--     OUT (08), character
--     OUT (09), 07 / 06 / 07          STRB (bit 0) low for one write
--
-- It never looks at ACK. This entity plays the printer:
--
--   * enable = '0': no printer, as before. Port B reads FF, so NO PAPER is 1
--     and TIKO gives up at once instead of waiting.
--   * enable = '1': port B reads 0001 xxxx with BUSY = busy, as Djupdal's
--     emulator does (ACK 1, BUSY and NO PAPER 0). On each falling edge of
--     STRB (bit 0 an output and going from 1 to 0) the byte on port A goes
--     out on data with a one-clock stb. busy (a full buffer further on)
--     makes the Tiki wait, so nothing is lost.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;

entity tiki_printer is
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;
    enable : in  std_logic;                      -- a printer is connected

    -- the PIO's ports
    pa_out : in  std_logic_vector(7 downto 0);
    pb_out : in  std_logic_vector(7 downto 0);
    pb_dir : in  std_logic_vector(7 downto 0);   -- 1 = input
    pb_in  : out std_logic_vector(7 downto 0);

    -- the printed bytes
    data   : out std_logic_vector(7 downto 0);
    stb    : out std_logic;                      -- one clock per byte
    busy   : in  std_logic                       -- the receiver is full
  );
end entity;

architecture rtl of tiki_printer is
  signal strobe   : std_logic;                   -- STRB as the printer sees it
  signal strobe_d : std_logic := '1';
begin

  -- an input pin is not driven: the line stays high
  strobe <= pb_out(0) or pb_dir(0);

  pb_in <= x"FF" when enable = '0' else
           "00" & busy & "1" & "1111";

  process (clk)
  begin
    if rising_edge(clk) then
      stb      <= '0';
      strobe_d <= strobe;
      if reset = '1' then
        strobe_d <= '1';
      elsif enable = '1' and strobe_d = '1' and strobe = '0' then
        data <= pa_out;
        stb  <= '1';
      end if;
    end if;
  end process;

end architecture;
