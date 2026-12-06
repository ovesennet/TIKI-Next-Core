-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_ps2_keymap.vhd  -  PS/2 scan codes (set 2) -> Tiki-100 key matrix
--
-- Takes the bytes from ps2_rx and keeps a 96-bit Tiki key matrix,
-- keys(col*8 + bit), the same layout as tiki100_core's keys input.
--
--   * E0 = the next code is an extended key, F0 = the next code is a release.
--   * A press sets and a release clears the key's bit.
--   * E1 (only sent by Pause) skips the 7 bytes that follow it.
--   * All keys are released on a receive error, the keyboard's power-on code
--     (AA) and its error codes (00, FC, FF).
--
-- The mapping is positional, as in MAME: each PC key gives the Tiki key in
-- the same place. The Tiki keyboard has the Norwegian layout, so on a
-- Norwegian PC keyboard the legends nearly all match.
--
--   Ctrl = CTRL, Shift = SHIFT, Alt and AltGr = GRAFIKK, Caps Lock = LOCK,
--   Esc = BRYT, Backspace = SLETT, Delete = ANGRE, Insert = UTVID,
--   Tab = HTAB, Home = HJEM, Page Up = SIDEOPP, Page Down = SIDENED,
--   arrows, F1-F6, the numeric keypad.
--   Tiki keys with no PC key: F7 = HJELP, F8 = VTAB, F9 = keypad %,
--   F10 = keypad =.
--   F11 and F12 are not Tiki keys: they are given on their own outputs (f11,
--   f12), for the help page and the disk menu.
--
-- Two PC keys on one Tiki key (left and right Shift, Ctrl, Alt) share the
-- bit: releasing one releases the Tiki key even if the other is still held.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_ps2_keymap is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;
    code  : in  std_logic_vector(7 downto 0);
    valid : in  std_logic;
    err   : in  std_logic;
    keys  : out std_logic_vector(95 downto 0);   -- '1' = pressed
    f11   : out std_logic;                       -- '1' while F11 is held
    f12   : out std_logic                        -- '1' while F12 is held
  );
end entity;

architecture rtl of tiki_ps2_keymap is

  constant NONE : natural := 127;

  -- Tiki key number (col*8 + bit, columns 0-11 = MAME Y1-Y12) for a scan code
  function tiki_key(ext : std_logic; c : std_logic_vector(7 downto 0)) return natural is
  begin
    if ext = '0' then
      case c is
        -- top row
        when x"76" => return 0*8+2;     -- Esc        BRYT
        when x"05" => return 7*8+5;     -- F1
        when x"06" => return 8*8+0;     -- F2
        when x"04" => return 8*8+1;     -- F3
        when x"0C" => return 7*8+6;     -- F4
        when x"03" => return 8*8+2;     -- F5
        when x"0B" => return 8*8+3;     -- F6
        when x"83" => return 6*8+7;     -- F7         HJELP
        when x"0A" => return 8*8+6;     -- F8         VTAB
        when x"01" => return 9*8+6;     -- F9         keypad %
        when x"09" => return 9*8+7;     -- F10        keypad =
        -- digit row
        when x"16" => return 1*8+1;     -- 1
        when x"1E" => return 2*8+0;     -- 2
        when x"26" => return 2*8+4;     -- 3
        when x"25" => return 3*8+0;     -- 4
        when x"2E" => return 3*8+4;     -- 5
        when x"36" => return 4*8+0;     -- 6
        when x"3D" => return 4*8+4;     -- 7
        when x"3E" => return 5*8+0;     -- 8
        when x"46" => return 5*8+4;     -- 9
        when x"45" => return 6*8+0;     -- 0
        when x"4E" => return 6*8+4;     -- (US -)     + ?
        when x"55" => return 7*8+0;     -- (US =)     @ `
        when x"66" => return 0*8+6;     -- Backspace  SLETT
        -- Q row
        when x"0D" => return 10*8+3;    -- Tab        HTAB
        when x"15" => return 1*8+6;     -- Q
        when x"1D" => return 2*8+1;     -- W
        when x"24" => return 2*8+5;     -- E
        when x"2D" => return 3*8+1;     -- R
        when x"2C" => return 3*8+5;     -- T
        when x"35" => return 4*8+1;     -- Y
        when x"3C" => return 4*8+5;     -- U
        when x"43" => return 5*8+1;     -- I
        when x"44" => return 5*8+5;     -- O
        when x"4D" => return 6*8+1;     -- P
        when x"54" => return 6*8+5;     -- (US [)     å
        when x"5B" => return 7*8+1;     -- (US ])     ^ |
        when x"5D" => return 7*8+2;     -- (US \)     ' *
        -- A row
        when x"58" => return 1*8+7;     -- Caps Lock  LOCK
        when x"1C" => return 1*8+3;     -- A
        when x"1B" => return 2*8+2;     -- S
        when x"23" => return 2*8+6;     -- D
        when x"2B" => return 3*8+2;     -- F
        when x"34" => return 3*8+6;     -- G
        when x"33" => return 4*8+2;     -- H
        when x"3B" => return 4*8+6;     -- J
        when x"42" => return 5*8+2;     -- K
        when x"4B" => return 5*8+6;     -- L
        when x"4C" => return 6*8+2;     -- (US ;)     ø
        when x"52" => return 6*8+6;     -- (US ')     æ
        when x"5A" => return 0*8+3;     -- Enter      RETUR
        -- Z row
        when x"12" => return 0*8+1;     -- left Shift
        when x"59" => return 0*8+1;     -- right Shift
        when x"61" => return 1*8+4;     -- (ISO key)  < >
        when x"1A" => return 1*8+5;     -- Z
        when x"22" => return 2*8+3;     -- X
        when x"21" => return 2*8+7;     -- C
        when x"2A" => return 3*8+3;     -- V
        when x"32" => return 3*8+7;     -- B
        when x"31" => return 4*8+3;     -- N
        when x"3A" => return 4*8+7;     -- M
        when x"41" => return 5*8+3;     -- , ;
        when x"49" => return 5*8+7;     -- . :
        when x"4A" => return 6*8+3;     -- (US /)     - _
        -- bottom row
        when x"14" => return 0*8+0;     -- left Ctrl
        when x"11" => return 1*8+0;     -- left Alt   GRAFIKK
        when x"29" => return 0*8+4;     -- Space
        -- numeric keypad
        when x"7C" => return 9*8+2;     -- *
        when x"7B" => return 9*8+1;     -- -
        when x"79" => return 9*8+0;     -- +
        when x"6C" => return 9*8+3;     -- 7
        when x"75" => return 9*8+4;     -- 8
        when x"7D" => return 9*8+5;     -- 9
        when x"6B" => return 10*8+0;    -- 4
        when x"73" => return 10*8+1;    -- 5
        when x"74" => return 10*8+2;    -- 6
        when x"69" => return 10*8+4;    -- 1
        when x"72" => return 11*8+2;    -- 2
        when x"7A" => return 11*8+3;    -- 3
        when x"70" => return 10*8+5;    -- 0
        when x"71" => return 10*8+6;    -- .
        when others => return NONE;
      end case;
    else
      case c is
        when x"14" => return 0*8+0;     -- right Ctrl
        when x"11" => return 1*8+0;     -- AltGr      GRAFIKK
        when x"4A" => return 0*8+5;     -- keypad /
        when x"5A" => return 11*8+4;    -- keypad Enter
        when x"70" => return 7*8+4;     -- Insert     UTVID
        when x"71" => return 1*8+2;     -- Delete     ANGRE
        when x"6C" => return 11*8+0;    -- Home       HJEM
        when x"7D" => return 7*8+7;     -- Page Up    SIDEOPP
        when x"7A" => return 8*8+5;     -- Page Down  SIDENED
        when x"75" => return 8*8+4;     -- up
        when x"72" => return 8*8+7;     -- down
        when x"6B" => return 7*8+3;     -- left
        when x"74" => return 11*8+1;    -- right
        when others => return NONE;     -- also the "fake shifts" E0 12, E0 59
      end case;
    end if;
  end function;

  signal keys_r : std_logic_vector(95 downto 0) := (others => '0');
  signal f11_r  : std_logic := '0';
  signal f12_r  : std_logic := '0';
  signal ext    : std_logic := '0';
  signal rel    : std_logic := '0';
  signal skip   : natural range 0 to 7 := 0;
begin

  keys <= keys_r;
  f11  <= f11_r;
  f12  <= f12_r;

  process (clk)
    variable k : natural range 0 to 127;
  begin
    if rising_edge(clk) then
      if reset = '1' or err = '1' then
        keys_r <= (others => '0');
        f11_r  <= '0';
        f12_r  <= '0';
        ext    <= '0';
        rel    <= '0';
        skip   <= 0;
      elsif valid = '1' then
        if skip /= 0 then
          skip <= skip - 1;
        elsif code = x"E1" then
          skip <= 7;
        elsif code = x"E0" then
          ext <= '1';
        elsif code = x"F0" then
          rel <= '1';
        elsif rel = '0' and ext = '0' and
              (code = x"AA" or code = x"00" or code = x"FC" or code = x"FF") then
          keys_r <= (others => '0');
          f11_r  <= '0';
          f12_r  <= '0';
        else
          if ext = '0' and code = x"07" then
            f12_r <= not rel;
          end if;
          if ext = '0' and code = x"78" then
            f11_r <= not rel;
          end if;
          k := tiki_key(ext, code);
          if k < 96 then
            keys_r(k) <= not rel;
          end if;
          ext <= '0';
          rel <= '0';
        end if;
      end if;
    end if;
  end process;

end architecture;
