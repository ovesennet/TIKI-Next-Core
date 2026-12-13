-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ks3_keyboard.vhd  -  Self-checking testbench for ks3_membrane +
-- ks3_tiki_keymap
--
-- A model of the Next membrane answers the scanner: a column reads '0' while
-- its row is pulled low and the key at (row, col) is held. For each case a
-- set of Next keys is held, and the Tiki matrix that comes out must be
-- exactly the expected set of Tiki keys (no more, no less). Also checks that
-- a press shorter than the debounce time is ignored, and that all keys are
-- released afterwards.
--
-- Run with sim/run_tb_keyboard.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ks3_keyboard is
end entity;

architecture sim of tb_ks3_keyboard is

  constant TICK   : positive := 8;
  constant SAMPLE : positive := 2;
  -- time for a change to reach the output for sure: up to 3 samples
  constant SETTLE : time := 3 * SAMPLE * 8 * TICK * 50 ns + 2 us;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal reset   : std_logic := '1';
  signal row_o   : std_logic_vector(7 downto 0);
  signal col_i   : std_logic_vector(6 downto 0);
  signal next_keys : std_logic_vector(55 downto 0);
  signal tiki    : std_logic_vector(95 downto 0);

  -- keys held on the model membrane: held(row*7 + col)
  signal held    : std_logic_vector(55 downto 0) := (others => '0');

  type list_t is array (natural range <>) of natural;

  -- Next keys
  constant CAPS : natural := 0;   constant kZ : natural := 1;  constant kX : natural := 2;
  constant kC : natural := 3;     constant kV : natural := 4;
  constant EXT : natural := 5;    constant UP : natural := 6;
  constant kA : natural := 7;     constant kS : natural := 8;  constant kD : natural := 9;
  constant CLOCK : natural := 12; constant GRAPH : natural := 13;
  constant kQ : natural := 14;    constant kR : natural := 17; constant kT : natural := 18;
  constant TRUEV : natural := 19; constant INVV : natural := 20;
  constant K1 : natural := 21;    constant K2 : natural := 22; constant K6 : natural := 32;
  constant BRK : natural := 26;   constant EDIT : natural := 27;
  constant K0 : natural := 28;    constant K7 : natural := 31; constant K9 : natural := 29;
  constant SEMI : natural := 33;  constant QUOTE : natural := 34;
  constant kP : natural := 35;    constant kO : natural := 36;
  constant COMMA : natural := 40; constant DOT : natural := 41;
  constant ENTER : natural := 42; constant kL : natural := 43; constant kH : natural := 46;
  constant DEL : natural := 47;   constant RIGHT : natural := 48;
  constant SPACE : natural := 49; constant SYM : natural := 50; constant kM : natural := 51;
  constant kB : natural := 53;    constant LEFT : natural := 54; constant DOWN : natural := 55;

  -- Tiki keys (col*8 + bit, col 0 = Y1)
  constant tCTRL : natural := 0;  constant tSHIFT : natural := 1; constant tBRYT : natural := 2;
  constant tRETUR : natural := 3; constant tSPACE : natural := 4; constant tSLETT : natural := 6;
  constant tGRAF : natural := 8;  constant t1 : natural := 9;     constant tANGRE : natural := 10;
  constant tA : natural := 11;    constant tLT : natural := 12;   constant tZ : natural := 13;
  constant tQ : natural := 14;    constant tLOCK : natural := 15;
  constant t2 : natural := 16;    constant tC : natural := 23;    constant t3 : natural := 20;
  constant tV : natural := 27;    constant t6 : natural := 32;    constant tH : natural := 34;
  constant t7 : natural := 36;    constant tM : natural := 39;
  constant tCOMMA : natural := 43; constant tDOT : natural := 47;
  constant t0 : natural := 48;    constant tP : natural := 49;    constant tOE : natural := 50;
  constant tMINUS : natural := 51; constant tPLUS : natural := 52;
  constant tAA : natural := 53;   constant tAE : natural := 54;   constant tHJELP : natural := 55;
  constant tAT : natural := 56;   constant tCARET : natural := 57; constant tAPOS : natural := 58;
  constant tLEFT : natural := 59; constant tUTVID : natural := 60; constant tF1 : natural := 61;
  constant tPGUP : natural := 63; constant tF2 : natural := 64;   constant tF6 : natural := 67;
  constant tUP : natural := 68;   constant tPGDN : natural := 69; constant tVTAB : natural := 70;
  constant tDOWN : natural := 71; constant tHTAB : natural := 83; constant tRIGHT : natural := 89;

begin

  clk <= not clk after 25 ns when running else '0';

  -- model membrane: a held key connects its row to its column
  process (row_o, held)
    variable c : std_logic_vector(6 downto 0);
  begin
    c := (others => '1');
    for r in 0 to 7 loop
      if row_o(r) = '0' then
        for k in 0 to 6 loop
          if held(r * 7 + k) = '1' then
            c(k) := '0';
          end if;
        end loop;
      end if;
    end loop;
    col_i <= c;
  end process;

  scan : entity work.ks3_membrane
    generic map (TICK => TICK, SAMPLE => SAMPLE)
    port map (clk => clk, reset => reset, row_o => row_o, col_i => col_i, keys => next_keys);

  keymap : entity work.ks3_tiki_keymap
    port map (next_keys => next_keys, tiki_keys => tiki);

  stim : process
    variable errors : natural := 0;

    procedure check(name : string; nk : list_t; tk : list_t) is
      variable h, e : std_logic_vector(95 downto 0);
    begin
      h := (others => '0');
      for i in nk'range loop h(nk(i)) := '1'; end loop;
      held <= h(55 downto 0);
      wait for SETTLE;
      e := (others => '0');
      for i in tk'range loop e(tk(i)) := '1'; end loop;
      if tiki /= e then
        errors := errors + 1;
        report name & ": got " & to_hstring(tiki) & ", expected " & to_hstring(e) severity error;
      else
        report name & ": ok";
      end if;
      -- release everything; nothing may stay pressed
      held <= (others => '0');
      wait for SETTLE;
      if tiki /= (95 downto 0 => '0') then
        errors := errors + 1;
        report name & ": keys still pressed after release: " & to_hstring(tiki) severity error;
      end if;
    end procedure;

  begin
    wait for 1 us;
    reset <= '0';
    wait for 2 us;

    -- plain keys
    check("A",              (0 => kA),            (0 => tA));
    check("CAPS+A",         (CAPS, kA),           (tA, tSHIFT));
    check("1",              (0 => K1),            (0 => t1));
    check("CAPS+1 (!)",     (CAPS, K1),           (t1, tSHIFT));
    check("ENTER",          (0 => ENTER),         (0 => tRETUR));
    check("SPACE",          (0 => SPACE),         (0 => tSPACE));
    check("Z and M",        (kZ, kM),             (tZ, tM));
    -- symbols
    check("SYM+P (quote)",  (SYM, kP),            (t2, tSHIFT));
    check("SYM+2 (@)",      (SYM, K2),            (0 => tAT));
    check("SYM+7 (apos)",   (SYM, K7),            (0 => tAPOS));
    check("SYM+0 (_)",      (SYM, K0),            (tMINUS, tSHIFT));
    check("SYM+R (<)",      (SYM, kR),            (0 => tLT));
    check("SYM+T (>)",      (SYM, kT),            (tLT, tSHIFT));
    check("SYM+O (;)",      (SYM, kO),            (tCOMMA, tSHIFT));
    check("SYM+H (^)",      (SYM, kH),            (0 => tCARET));
    check("SYM+L (=)",      (SYM, kL),            (t0, tSHIFT));
    check("SYM+Z (:)",      (SYM, kZ),            (tDOT, tSHIFT));
    check("SYM+C (?)",      (SYM, kC),            (tPLUS, tSHIFT));
    check("SYM+V (/)",      (SYM, kV),            (t7, tSHIFT));
    check("SYM+B (*)",      (SYM, kB),            (tAPOS, tSHIFT));
    check("SYM+M (.)",      (SYM, kM),            (0 => tDOT));
    check("SYM+Q (nothing)",(SYM, kQ),            (1 to 0 => 0));
    check("CAPS+SYM+Q (nothing)", (CAPS, SYM, kQ), (1 to 0 => 0));
    -- æ ø å
    check("SYM+A (ae)",     (SYM, kA),            (0 => tAE));
    check("SYM+S (oe)",     (SYM, kS),            (0 => tOE));
    check("SYM+D (aa)",     (SYM, kD),            (0 => tAA));
    check("CAPS+SYM+D (AA)",(CAPS, SYM, kD),      (tAA, tSHIFT));
    -- the Next's extra keys
    check("UP",             (0 => UP),            (0 => tUP));
    check("DOWN",           (0 => DOWN),          (0 => tDOWN));
    check("LEFT",           (0 => LEFT),          (0 => tLEFT));
    check("RIGHT",          (0 => RIGHT),         (0 => tRIGHT));
    check("SYM+UP",         (SYM, UP),            (0 => tUP));
    check("DELETE",         (0 => DEL),           (0 => tSLETT));
    check("BREAK",          (0 => BRK),           (0 => tBRYT));
    check("EDIT",           (0 => EDIT),          (0 => tANGRE));
    check("GRAPH",          (0 => GRAPH),         (0 => tGRAF));
    check("CAPS LOCK",      (0 => CLOCK),         (0 => tLOCK));
    check("TRUE VIDEO",     (0 => TRUEV),         (0 => tHTAB));
    check("INV VIDEO",      (0 => INVV),          (0 => tUTVID));
    check("; key",          (0 => SEMI),          (tCOMMA, tSHIFT));
    check("quote key",      (0 => QUOTE),         (t2, tSHIFT));
    check(", key",          (0 => COMMA),         (0 => tCOMMA));
    check(". key",          (0 => DOT),           (0 => tDOT));
    -- EXTEND
    check("EXTEND+C (CTRL-C)", (EXT, kC),         (tC, tCTRL));
    check("EXTEND+1 (F1)",  (EXT, K1),            (0 => tF1));
    check("EXTEND+2 (F2)",  (EXT, K2),            (0 => tF2));
    check("EXTEND+6 (F6)",  (EXT, K6),            (0 => tF6));
    check("EXTEND+7 (HJELP)", (EXT, K7),          (0 => tHJELP));
    check("EXTEND+9 (VTAB)",(EXT, K9),            (0 => tVTAB));
    check("EXTEND+UP (SIDEOPP)",   (EXT, UP),     (0 => tPGUP));
    check("EXTEND+DOWN (SIDENED)", (EXT, DOWN),   (0 => tPGDN));
    check("EXTEND alone",   (0 => EXT),           (1 to 0 => 0));
    check("CAPS alone",     (0 => CAPS),          (0 => tSHIFT));

    -- debounce: a press shorter than one sample period is ignored
    held(kA) <= '1';
    wait for 8 * TICK * 50 ns;           -- one scan, less than SAMPLE scans
    held(kA) <= '0';
    wait for SETTLE;
    if tiki /= (95 downto 0 => '0') then
      errors := errors + 1;
      report "short press was not filtered out" severity error;
    else
      report "debounce: short press ignored: ok";
    end if;

    running <= false;
    if errors = 0 then
      report "TEST PASSED: keyboard scanner and key map";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
