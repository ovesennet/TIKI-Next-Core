-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_tiki_keymap.vhd  -  Next keyboard -> Tiki-100 keyboard matrix
--
-- Input: the Next membrane (ks3_membrane, keys(row*7 + col), '1' = pressed).
-- Output: the Tiki matrix for tiki100_core, tiki(col*8 + bit), '1' = pressed,
-- columns 0-11 = Y1-Y12 in MAME's tiki100 driver.
--
-- Rule: what is printed on the Next key is what the Tiki gets.
--
--   Letters, digits, ENTER, SPACE   the same Tiki key
--   CAPS SHIFT                      SHIFT (capital letters, ! " # ... on digits)
--   SYMBOL SHIFT + key              the symbol printed on the Spectrum key, made
--                                   with the Tiki key (and SHIFT if needed) that
--                                   gives it on the Tiki's Norwegian layout:
--       1 !   2 @   3 #   4 $   5 %   6 &   7 '   8 (   9 )   0 _
--       R <   T >   O ;   P "   H ^   J -   K +   L =
--       Z :   C ?   V /   B *   N ,   M .
--       A æ   S ø   D å   (not on the Spectrum; CAPS SHIFT too gives Æ Ø Å)
--   The Next's extra keys:
--       ;  "  ,  .                   the same characters
--       cursor keys                 the Tiki cursor keys
--       DELETE                      SLETT (delete left)
--       BREAK                       BRYT
--       EDIT                        ANGRE
--       GRAPH                       GRAFIKK
--       CAPS LOCK                   LOCK
--       TRUE VIDEO                  HTAB (tab)
--       INV VIDEO                   UTVID
--   EXTEND (held) works as CTRL:    EXTEND + C = CTRL-C, etc.
--     except with these keys, which give Tiki keys the Next does not have:
--       EXTEND + 1..6               F1..F6
--       EXTEND + 7 / 8 / 9          HJELP / HJEM / VTAB
--       EXTEND + UP / DOWN          SIDEOPP / SIDENED (page up / down)
--
-- Not mapped: the numeric keypad, and the Spectrum symbols the Tiki keyboard
-- does not have (the Norwegian layout has æ ø å instead of [ \ ] { | }).
--
-- KEYTEST = true (diagnosis only): every Next key position types its own
-- character, with no SHIFT / SYMBOL / EXTEND logic: position row*7 + col
-- 0-24 = a-y, 25-34 = 0-9, 35-55 = A-U (letter + SHIFT). 'z' and '.' are not
-- used, so a fault on the Tiki side can not hide a key. ENTER stays ENTER
-- (TIKO's menu needs it).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_tiki_keymap is
  generic (
    KEYTEST : boolean := false
  );
  port (
    next_keys : in  std_logic_vector(55 downto 0);    -- Next: row*7 + col
    tiki_keys : out std_logic_vector(12*8-1 downto 0)  -- Tiki: col*8 + bit
  );
end entity;

architecture rtl of ks3_tiki_keymap is

  -- Next keys: row*7 + col
  constant N_CAPS   : natural := 0*7+0;
  constant N_EXTEND : natural := 0*7+5;
  constant N_UP     : natural := 0*7+6;
  constant N_CLOCK  : natural := 1*7+5;
  constant N_GRAPH  : natural := 1*7+6;
  constant N_TRUEV  : natural := 2*7+5;
  constant N_INVV   : natural := 2*7+6;
  constant N_BREAK  : natural := 3*7+5;
  constant N_EDIT   : natural := 3*7+6;
  constant N_SEMI   : natural := 4*7+5;
  constant N_QUOTE  : natural := 4*7+6;
  constant N_COMMA  : natural := 5*7+5;
  constant N_DOT    : natural := 5*7+6;
  constant N_DELETE : natural := 6*7+5;
  constant N_RIGHT  : natural := 6*7+6;
  constant N_SYM    : natural := 7*7+1;
  constant N_LEFT   : natural := 7*7+5;
  constant N_DOWN   : natural := 7*7+6;

  -- Tiki keys: col*8 + bit (col 0 = Y1)
  constant NONE     : natural := 127;
  constant T_CTRL   : natural := 0*8+0;
  constant T_SHIFT  : natural := 0*8+1;
  constant T_BRYT   : natural := 0*8+2;
  constant T_RETUR  : natural := 0*8+3;
  constant T_SPACE  : natural := 0*8+4;
  constant T_SLETT  : natural := 0*8+6;
  constant T_GRAF   : natural := 1*8+0;
  constant T_1      : natural := 1*8+1;
  constant T_ANGRE  : natural := 1*8+2;
  constant T_A      : natural := 1*8+3;
  constant T_LT     : natural := 1*8+4;    -- < >
  constant T_Z      : natural := 1*8+5;
  constant T_Q      : natural := 1*8+6;
  constant T_LOCK   : natural := 1*8+7;
  constant T_2      : natural := 2*8+0;
  constant T_W      : natural := 2*8+1;
  constant T_S      : natural := 2*8+2;
  constant T_X      : natural := 2*8+3;
  constant T_3      : natural := 2*8+4;
  constant T_E      : natural := 2*8+5;
  constant T_D      : natural := 2*8+6;
  constant T_C      : natural := 2*8+7;
  constant T_4      : natural := 3*8+0;
  constant T_R      : natural := 3*8+1;
  constant T_F      : natural := 3*8+2;
  constant T_V      : natural := 3*8+3;
  constant T_5      : natural := 3*8+4;
  constant T_T      : natural := 3*8+5;
  constant T_G      : natural := 3*8+6;
  constant T_B      : natural := 3*8+7;
  constant T_6      : natural := 4*8+0;
  constant T_Y      : natural := 4*8+1;
  constant T_H      : natural := 4*8+2;
  constant T_N      : natural := 4*8+3;
  constant T_7      : natural := 4*8+4;
  constant T_U      : natural := 4*8+5;
  constant T_J      : natural := 4*8+6;
  constant T_M      : natural := 4*8+7;
  constant T_8      : natural := 5*8+0;
  constant T_I      : natural := 5*8+1;
  constant T_K      : natural := 5*8+2;
  constant T_COMMA  : natural := 5*8+3;    -- , ;
  constant T_9      : natural := 5*8+4;
  constant T_O      : natural := 5*8+5;
  constant T_L      : natural := 5*8+6;
  constant T_DOT    : natural := 5*8+7;    -- . :
  constant T_0      : natural := 6*8+0;    -- 0 =
  constant T_P      : natural := 6*8+1;
  constant T_OE     : natural := 6*8+2;    -- ø Ø
  constant T_MINUS  : natural := 6*8+3;    -- - _
  constant T_PLUS   : natural := 6*8+4;    -- + ?
  constant T_AA     : natural := 6*8+5;    -- å Å
  constant T_AE     : natural := 6*8+6;    -- æ Æ
  constant T_HJELP  : natural := 6*8+7;
  constant T_AT     : natural := 7*8+0;    -- @ `
  constant T_CARET  : natural := 7*8+1;    -- ^ |
  constant T_APOS   : natural := 7*8+2;    -- ' *
  constant T_LEFT   : natural := 7*8+3;
  constant T_UTVID  : natural := 7*8+4;
  constant T_F1     : natural := 7*8+5;
  constant T_F4     : natural := 7*8+6;
  constant T_PGUP   : natural := 7*8+7;    -- SIDEOPP
  constant T_F2     : natural := 8*8+0;
  constant T_F3     : natural := 8*8+1;
  constant T_F5     : natural := 8*8+2;
  constant T_F6     : natural := 8*8+3;
  constant T_UP     : natural := 8*8+4;
  constant T_PGDN   : natural := 8*8+5;    -- SIDENED
  constant T_VTAB   : natural := 8*8+6;
  constant T_DOWN   : natural := 8*8+7;
  constant T_HTAB   : natural := 10*8+3;
  constant T_HJEM   : natural := 11*8+0;
  constant T_RIGHT  : natural := 11*8+1;

  -- One entry per Next key (row*7 + col), 56 entries.
  --   plain : Tiki key without SYMBOL SHIFT (NONE = modifier / handled apart)
  --   sym   : Tiki key with SYMBOL SHIFT (NONE = nothing; the extra keys
  --           have their own key here, so they work with SYMBOL SHIFT held)
  --   sshift: SHIFT needed for the symbol
  --   ext   : Tiki key with EXTEND instead of CTRL + plain (NONE = CTRL + plain)
  type entry_t is record
    plain  : natural;
    sym    : natural;
    sshift : boolean;
    ext    : natural;
  end record;
  type table_t is array (0 to 55) of entry_t;

  constant F : boolean := false;
  constant S : boolean := true;

  constant KEYMAP : table_t := (
    -- row 0: CAPS Z X C V | EXTEND UP
    (NONE, NONE, F, NONE), (T_Z, T_DOT, S, NONE), (T_X, NONE, F, NONE),
    (T_C, T_PLUS, S, NONE), (T_V, T_7, S, NONE),
    (NONE, NONE, F, NONE), (T_UP, T_UP, F, T_PGUP),
    -- row 1: A S D F G | CAPS LOCK, GRAPH
    (T_A, T_AE, F, NONE), (T_S, T_OE, F, NONE), (T_D, T_AA, F, NONE),
    (T_F, NONE, F, NONE), (T_G, NONE, F, NONE),
    (T_LOCK, T_LOCK, F, NONE), (T_GRAF, T_GRAF, F, NONE),
    -- row 2: Q W E R T | TRUE VIDEO, INV VIDEO
    (T_Q, NONE, F, NONE), (T_W, NONE, F, NONE), (T_E, NONE, F, NONE),
    (T_R, T_LT, F, NONE), (T_T, T_LT, S, NONE),
    (T_HTAB, T_HTAB, F, NONE), (T_UTVID, T_UTVID, F, NONE),
    -- row 3: 1 2 3 4 5 | BREAK, EDIT
    (T_1, T_1, S, T_F1), (T_2, T_AT, F, T_F2), (T_3, T_3, S, T_F3),
    (T_4, T_4, S, T_F4), (T_5, T_5, S, T_F5),
    (T_BRYT, T_BRYT, F, NONE), (T_ANGRE, T_ANGRE, F, NONE),
    -- row 4: 0 9 8 7 6 | ; "
    (T_0, T_MINUS, S, NONE), (T_9, T_9, S, T_VTAB), (T_8, T_8, S, T_HJEM),
    (T_7, T_APOS, F, T_HJELP), (T_6, T_6, S, T_F6),
    (NONE, NONE, F, NONE), (NONE, NONE, F, NONE),
    -- row 5: P O I U Y | , .
    (T_P, T_2, S, NONE), (T_O, T_COMMA, S, NONE), (T_I, NONE, F, NONE),
    (T_U, NONE, F, NONE), (T_Y, NONE, F, NONE),
    (NONE, NONE, F, NONE), (NONE, NONE, F, NONE),
    -- row 6: ENTER L K J H | DELETE, RIGHT
    (T_RETUR, T_RETUR, F, NONE), (T_L, T_0, S, NONE), (T_K, T_PLUS, F, NONE),
    (T_J, T_MINUS, F, NONE), (T_H, T_CARET, F, NONE),
    (T_SLETT, T_SLETT, F, NONE), (T_RIGHT, T_RIGHT, F, NONE),
    -- row 7: SPACE SYM M N B | LEFT, DOWN
    (T_SPACE, T_SPACE, F, NONE), (NONE, NONE, F, NONE), (T_M, T_DOT, F, NONE),
    (T_N, T_COMMA, F, NONE), (T_B, T_APOS, S, NONE),
    (T_LEFT, T_LEFT, F, NONE), (T_DOWN, T_DOWN, F, T_PGDN)
  );

  -- KEYTEST: Tiki key and SHIFT for each Next key position
  type test_t is array (0 to 55) of natural;
  constant TEST_KEY : test_t := (
    T_A, T_B, T_C, T_D, T_E, T_F, T_G, T_H, T_I, T_J, T_K, T_L, T_M, T_N,
    T_O, T_P, T_Q, T_R, T_S, T_T, T_U, T_V, T_W, T_X, T_Y,
    T_0, T_1, T_2, T_3, T_4, T_5, T_6, T_7, T_8, T_9,
    T_A, T_B, T_C, T_D, T_E, T_F, T_G, T_H, T_I, T_J, T_K, T_L, T_M, T_N,
    T_O, T_P, T_Q, T_R, T_S, T_T, T_U);

begin

  -- Written without a procedure or record variables inside the process:
  -- Vivado 2026.1 built the earlier form with Z and '.' stuck pressed
  -- (found by simulating its netlist). Indices are kept in range with mod 96.
  process (next_keys)
    variable t        : std_logic_vector(12*8-1 downto 0);
    variable caps, sym, ext : boolean;
    variable shift    : boolean;   -- SHIFT asked for by a symbol
    variable ctrl     : boolean;   -- CTRL from EXTEND + an ordinary key
    variable pk       : boolean;   -- an ordinary key is pressed
  begin
    t     := (others => '0');
    caps  := next_keys(N_CAPS) = '1';
    sym   := next_keys(N_SYM) = '1';
    ext   := next_keys(N_EXTEND) = '1';
    shift := false;
    ctrl  := false;

    for k in 0 to 55 loop
      pk := next_keys(k) = '1' and KEYMAP(k).plain < 96;
      if pk and ext and KEYMAP(k).ext < 96 then
        t(KEYMAP(k).ext mod 96) := '1';           -- F-keys etc.
      elsif pk and sym and KEYMAP(k).sym < 96 then
        t(KEYMAP(k).sym mod 96) := '1';           -- symbol
        if KEYMAP(k).sshift then
          shift := true;
        end if;
      elsif pk and not sym then
        t(KEYMAP(k).plain mod 96) := '1';
        if ext then
          ctrl := true;                           -- EXTEND + key = CTRL + key
        end if;
      end if;
    end loop;

    -- the Next's own ; " , . keys
    if next_keys(N_SEMI) = '1' then
      t(T_COMMA) := '1'; shift := true;
    end if;
    if next_keys(N_QUOTE) = '1' then
      t(T_2) := '1'; shift := true;
    end if;
    if next_keys(N_COMMA) = '1' then
      t(T_COMMA) := '1';
    end if;
    if next_keys(N_DOT) = '1' then
      t(T_DOT) := '1';
    end if;

    -- SHIFT: CAPS SHIFT, or a symbol that needs it. With SYMBOL SHIFT held,
    -- CAPS SHIFT only counts for æ ø å (capital Æ Ø Å).
    if shift or (caps and (not sym or
                            next_keys(1*7+0) = '1' or next_keys(1*7+1) = '1' or
                            next_keys(1*7+2) = '1')) then
      t(T_SHIFT) := '1';
    end if;
    if ctrl then
      t(T_CTRL) := '1';
    end if;

    if KEYTEST then
      t := (others => '0');
      for k in 0 to 55 loop
        if next_keys(k) = '1' then
          if k = 6*7+0 then
            t(T_RETUR) := '1';               -- ENTER stays ENTER
          else
            t(TEST_KEY(k)) := '1';
            if k >= 35 then
              t(T_SHIFT) := '1';
            end if;
          end if;
        end if;
      end loop;
    end if;

    tiki_keys <= t;
  end process;

end architecture;
