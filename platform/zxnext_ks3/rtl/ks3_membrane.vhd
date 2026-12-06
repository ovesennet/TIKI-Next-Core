-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_membrane.vhd  -  Scanner for the ZX Spectrum Next keyboard membrane
--
-- The Next keyboard is an 8 x 7 matrix. The FPGA pulls one row low at a time
-- (keyb_row_o, the others are left floating) and reads the 7 columns
-- (keyb_col_i, pulled up; a pressed key on the active row reads '0').
--
--   Columns 0-4 are the 40 Spectrum keys, columns 5-6 the Next's extra keys:
--
--          col 0  col 1  col 2  col 3  col 4    col 5       col 6
--   row 0  CAPS   Z      X      C      V        EXTEND      UP
--   row 1  A      S      D      F      G        CAPS LOCK   GRAPH
--   row 2  Q      W      E      R      T        TRUE VIDEO  INV VIDEO
--   row 3  1      2      3      4      5        BREAK       EDIT
--   row 4  0      9      8      7      6        ;           "
--   row 5  P      O      I      U      Y        ,           .
--   row 6  ENTER  L      K      J      H        DELETE      RIGHT
--   row 7  SPACE  SYM    M      N      B        LEFT        DOWN
--
-- (Layout from the Next's own membrane.vhd, GPL v3, Victor Trucco and Alvin
-- Albrecht. This scanner is written from scratch.)
--
--   * Each row is driven for TICK clocks (default 360 at 20 MHz = 18 us,
--     the same row time as the Next) before the columns are read, so the
--     membrane lines have time to settle. A whole scan takes 144 us.
--   * Debounce: every SAMPLE scans (default 32, about 4.6 ms) the scanned
--     matrix is compared with the one from the previous sample. A key changes
--     on the output only when both samples agree.
--   * Output: keys(row*7 + col) = '1' while the key is pressed.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_membrane is
  generic (
    TICK   : positive := 360;   -- clocks per row
    SAMPLE : positive := 32     -- scans between debounce samples
  );
  port (
    clk       : in  std_logic;
    reset     : in  std_logic;
    row_o     : out std_logic_vector(7 downto 0);   -- to keyb_row_o: '0' or 'Z'
    col_i     : in  std_logic_vector(6 downto 0);   -- from keyb_col_i
    keys      : out std_logic_vector(55 downto 0)   -- '1' = pressed
  );
end entity;

architecture rtl of ks3_membrane is
  signal tick_cnt  : natural range 0 to TICK - 1 := 0;
  signal row       : natural range 0 to 7 := 0;
  signal scan_cnt  : natural range 0 to SAMPLE - 1 := 0;
  signal col_s1, col_s2 : std_logic_vector(6 downto 0) := (others => '1');
  signal scan      : std_logic_vector(55 downto 0) := (others => '0');  -- being scanned
  signal sample1   : std_logic_vector(55 downto 0) := (others => '0');  -- last sample
  signal keys_r    : std_logic_vector(55 downto 0) := (others => '0');
begin

  -- open-drain rows: only the active row is pulled low
  gen_rows : for i in 0 to 7 generate
    row_o(i) <= '0' when row = i and reset = '0' else 'Z';
  end generate;

  keys <= keys_r;

  process (clk)
    variable s : std_logic_vector(55 downto 0);
  begin
    if rising_edge(clk) then
      col_s1 <= col_i;
      col_s2 <= col_s1;
      if reset = '1' then
        tick_cnt <= 0;
        row      <= 0;
        scan_cnt <= 0;
        scan     <= (others => '0');
        sample1  <= (others => '0');
        keys_r   <= (others => '0');
      elsif tick_cnt /= TICK - 1 then
        tick_cnt <= tick_cnt + 1;
      else
        tick_cnt <= 0;
        -- end of the row time: store this row (pressed = '0' on the column)
        s := scan;
        s(row * 7 + 6 downto row * 7) := not col_s2;
        scan <= s;
        if row /= 7 then
          row <= row + 1;
        else
          row <= 0;
          -- a whole scan is done
          if scan_cnt /= SAMPLE - 1 then
            scan_cnt <= scan_cnt + 1;
          else
            scan_cnt <= 0;
            for k in 0 to 55 loop
              if s(k) = sample1(k) then
                keys_r(k) <= s(k);
              end if;
            end loop;
            sample1 <= s;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
