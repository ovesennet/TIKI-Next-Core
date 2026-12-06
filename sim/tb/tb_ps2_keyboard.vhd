-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ps2_keyboard.vhd  -  Self-checking testbench for ps2_rx + tiki_ps2_keymap
--
-- A PS/2 keyboard model sends real frames (start, 8 data bits LSB first, odd
-- parity, stop) at about 16.7 kHz, with a 1 us clock glitch in every frame.
--
-- Checks: every mapped PC key presses exactly its Tiki key and releasing it
-- leaves nothing pressed (the table below, written from the MAME key table),
-- unmapped keys, several keys held at once, a frame with bad parity
-- (dropped, all keys released), a frame broken off in the middle (the
-- timeout recovers), Pause (E1 ...) ignored, and the power-on code AA.
--
-- Run with sim/run_tb_ps2.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_ps2_keyboard is
end entity;

architecture sim of tb_ps2_keyboard is
  signal clk      : std_logic := '0';
  signal running  : boolean := true;
  signal reset    : std_logic := '1';
  signal ps2_clk  : std_logic := '1';
  signal ps2_data : std_logic := '1';
  signal code     : std_logic_vector(7 downto 0);
  signal valid    : std_logic;
  signal err      : std_logic;
  signal keys     : std_logic_vector(95 downto 0);
  signal f11, f12 : std_logic;

  -- expected mapping: extended?, scan code, Tiki column (Y1 = 0) and bit
  type entry is record
    ext  : boolean;
    sc   : natural;
    col  : natural;
    bit_n : natural;
  end record;
  type entry_arr is array (natural range <>) of entry;

  constant TABLE : entry_arr := (
    -- Y1: CTRL SHIFT BRYT RETUR SPACE keypad/ SLETT
    (false, 16#14#, 0, 0), (true, 16#14#, 0, 0),
    (false, 16#12#, 0, 1), (false, 16#59#, 0, 1),
    (false, 16#76#, 0, 2), (false, 16#5A#, 0, 3), (false, 16#29#, 0, 4),
    (true,  16#4A#, 0, 5), (false, 16#66#, 0, 6),
    -- Y2: GRAFIKK 1 ANGRE A <> Z Q LOCK
    (false, 16#11#, 1, 0), (true, 16#11#, 1, 0),
    (false, 16#16#, 1, 1), (true,  16#71#, 1, 2), (false, 16#1C#, 1, 3),
    (false, 16#61#, 1, 4), (false, 16#1A#, 1, 5), (false, 16#15#, 1, 6),
    (false, 16#58#, 1, 7),
    -- Y3: 2 W S X 3 E D C
    (false, 16#1E#, 2, 0), (false, 16#1D#, 2, 1), (false, 16#1B#, 2, 2),
    (false, 16#22#, 2, 3), (false, 16#26#, 2, 4), (false, 16#24#, 2, 5),
    (false, 16#23#, 2, 6), (false, 16#21#, 2, 7),
    -- Y4: 4 R F V 5 T G B
    (false, 16#25#, 3, 0), (false, 16#2D#, 3, 1), (false, 16#2B#, 3, 2),
    (false, 16#2A#, 3, 3), (false, 16#2E#, 3, 4), (false, 16#2C#, 3, 5),
    (false, 16#34#, 3, 6), (false, 16#32#, 3, 7),
    -- Y5: 6 Y H N 7 U J M
    (false, 16#36#, 4, 0), (false, 16#35#, 4, 1), (false, 16#33#, 4, 2),
    (false, 16#31#, 4, 3), (false, 16#3D#, 4, 4), (false, 16#3C#, 4, 5),
    (false, 16#3B#, 4, 6), (false, 16#3A#, 4, 7),
    -- Y6: 8 I K , 9 O L .
    (false, 16#3E#, 5, 0), (false, 16#43#, 5, 1), (false, 16#42#, 5, 2),
    (false, 16#41#, 5, 3), (false, 16#46#, 5, 4), (false, 16#44#, 5, 5),
    (false, 16#4B#, 5, 6), (false, 16#49#, 5, 7),
    -- Y7: 0 P ø - + å æ HJELP(F7)
    (false, 16#45#, 6, 0), (false, 16#4D#, 6, 1), (false, 16#4C#, 6, 2),
    (false, 16#4A#, 6, 3), (false, 16#4E#, 6, 4), (false, 16#54#, 6, 5),
    (false, 16#52#, 6, 6), (false, 16#83#, 6, 7),
    -- Y8: @ ^ ' left UTVID F1 F4 SIDEOPP
    (false, 16#55#, 7, 0), (false, 16#5B#, 7, 1), (false, 16#5D#, 7, 2),
    (true,  16#6B#, 7, 3), (true,  16#70#, 7, 4), (false, 16#05#, 7, 5),
    (false, 16#0C#, 7, 6), (true,  16#7D#, 7, 7),
    -- Y9: F2 F3 F5 F6 up SIDENED VTAB(F8) down
    (false, 16#06#, 8, 0), (false, 16#04#, 8, 1), (false, 16#03#, 8, 2),
    (false, 16#0B#, 8, 3), (true,  16#75#, 8, 4), (true,  16#7A#, 8, 5),
    (false, 16#0A#, 8, 6), (true,  16#72#, 8, 7),
    -- Y10: keypad + - * 7 8 9 %(F9) =(F10)
    (false, 16#79#, 9, 0), (false, 16#7B#, 9, 1), (false, 16#7C#, 9, 2),
    (false, 16#6C#, 9, 3), (false, 16#75#, 9, 4), (false, 16#7D#, 9, 5),
    (false, 16#01#, 9, 6), (false, 16#09#, 9, 7),
    -- Y11: keypad 4 5 6, HTAB, keypad 1 0 .
    (false, 16#6B#, 10, 0), (false, 16#73#, 10, 1), (false, 16#74#, 10, 2),
    (false, 16#0D#, 10, 3), (false, 16#69#, 10, 4), (false, 16#70#, 10, 5),
    (false, 16#71#, 10, 6),
    -- Y12: HJEM right, keypad 2 3 Enter
    (true,  16#6C#, 11, 0), (true,  16#74#, 11, 1), (false, 16#72#, 11, 2),
    (false, 16#7A#, 11, 3), (true,  16#5A#, 11, 4)
  );

  constant NO_KEYS : std_logic_vector(95 downto 0) := (others => '0');

  function only(n : natural) return std_logic_vector is
    variable v : std_logic_vector(95 downto 0) := (others => '0');
  begin
    v(n) := '1';
    return v;
  end function;
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  rx : entity work.ps2_rx
    port map (clk => clk, reset => reset, ps2_clk => ps2_clk, ps2_data => ps2_data,
              code => code, valid => valid, err => err);

  km : entity work.tiki_ps2_keymap
    port map (clk => clk, reset => reset, code => code, valid => valid,
              err => err, keys => keys, f11 => f11, f12 => f12);

  stim : process
    variable errors : natural := 0;

    constant HALF : time := 30 us;       -- about 16.7 kHz

    -- send one frame; nbits < 11 breaks it off; bad_parity flips the parity
    procedure send(b : natural; bad_parity : boolean := false; nbits : natural := 11) is
      variable d   : std_logic_vector(7 downto 0) := std_logic_vector(to_unsigned(b, 8));
      variable fr  : std_logic_vector(10 downto 0);
      variable par : std_logic;
    begin
      par := not (xor d);
      if bad_parity then par := not par; end if;
      fr := '1' & par & d & '0';
      for i in 0 to nbits - 1 loop
        ps2_data <= fr(i);
        wait for HALF / 2;
        ps2_clk <= '0';
        wait for HALF;
        ps2_clk <= '1';
        if i = 3 then                     -- a short glitch on the clock
          wait for 5 us;
          ps2_clk <= '0';
          wait for 200 ns;
          ps2_clk <= '1';
          wait for HALF / 2 - 5 us - 200 ns;
        else
          wait for HALF / 2;
        end if;
      end loop;
      ps2_data <= '1';
      wait for 100 us;                    -- gap between bytes
    end procedure;

    procedure press(ext : boolean; sc : natural) is
    begin
      if ext then send(16#E0#); end if;
      send(sc);
    end procedure;

    procedure let_go(ext : boolean; sc : natural) is
    begin
      if ext then send(16#E0#); end if;
      send(16#F0#);
      send(sc);
    end procedure;

    procedure expect(name : string; ok : boolean) is
    begin
      if not ok then
        errors := errors + 1;
        report name & ": FAILED" severity error;
      end if;
    end procedure;

    variable n : natural;
  begin
    wait for 1 us;
    wait until rising_edge(clk);
    reset <= '0';
    wait for 10 us;

    -- the whole table, one key at a time
    for i in TABLE'range loop
      n := TABLE(i).col * 8 + TABLE(i).bit_n;
      press(TABLE(i).ext, TABLE(i).sc);
      expect("key " & integer'image(i) & " (scan " & to_hstring(to_unsigned(TABLE(i).sc, 8)) &
             ", Y" & integer'image(TABLE(i).col + 1) & " bit " & integer'image(TABLE(i).bit_n) &
             ") pressed", keys = only(n));
      let_go(TABLE(i).ext, TABLE(i).sc);
      expect("key " & integer'image(i) & " released", keys = NO_KEYS);
    end loop;
    report "Table: " & integer'image(TABLE'length) & " keys checked";

    -- unmapped keys: End (E0 69), F11 (78), the fake shift E0 12, Num Lock (77)
    press(true, 16#69#);  press(false, 16#78#); press(true, 16#12#); press(false, 16#77#);
    expect("unmapped keys press nothing", keys = NO_KEYS);
    let_go(true, 16#69#); let_go(false, 16#78#); let_go(true, 16#12#); let_go(false, 16#77#);

    -- several keys held: Shift + B, then Ctrl
    press(false, 16#12#); press(false, 16#32#); press(false, 16#14#);
    expect("Shift + B + Ctrl held", keys = (only(1) or only(31) or only(0)));
    let_go(false, 16#32#);
    expect("B released, Shift and Ctrl still held", keys = (only(1) or only(0)));
    let_go(false, 16#12#); let_go(false, 16#14#);
    expect("all released", keys = NO_KEYS);

    -- bad parity: frame dropped and all keys released
    press(false, 16#1C#);
    send(16#1B#, bad_parity => true);
    expect("bad parity: frame dropped, keys released", keys = NO_KEYS);
    press(false, 16#1B#);
    expect("next good frame after bad parity", keys = only(18));
    let_go(false, 16#1B#);

    -- a frame broken off after 5 bits, then a good one
    send(16#2C#, nbits => 5);
    wait for 500 us;
    press(false, 16#2C#);
    expect("after a broken frame: T", keys = only(29));
    let_go(false, 16#2C#);
    expect("T released", keys = NO_KEYS);

    -- Pause: E1 14 77 E1 F0 14 F0 77 does nothing
    send(16#E1#); send(16#14#); send(16#77#);
    expect("Pause (first part) presses nothing", keys = NO_KEYS);
    send(16#E1#); send(16#F0#); send(16#14#); send(16#F0#); send(16#77#);
    expect("Pause ignored", keys = NO_KEYS);
    press(false, 16#1C#);
    expect("A after Pause", keys = only(11));

    -- F12: its own output, no Tiki key
    let_go(false, 16#1C#);
    press(false, 16#07#);
    expect("F12 held: f12 = 1, no Tiki key", f12 = '1' and keys = NO_KEYS);
    let_go(false, 16#07#);
    expect("F12 released: f12 = 0", f12 = '0');
    press(false, 16#78#);
    expect("F11 held: f11 = 1, f12 = 0, no Tiki key", f11 = '1' and f12 = '0' and keys = NO_KEYS);
    let_go(false, 16#78#);
    expect("F11 released: f11 = 0", f11 = '0');
    press(false, 16#1C#);

    -- power-on code AA releases everything
    send(16#AA#);
    expect("AA releases all keys", keys = NO_KEYS);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: ps2_rx + tiki_ps2_keymap";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
