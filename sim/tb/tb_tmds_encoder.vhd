-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
--
-- Self-checking testbench for rtl/common/tmds_encoder.vhd.
--
-- Feeds all 256 values, then 200,000 pseudo-random values with blanking
-- periods and all four control codes in between, and checks every symbol:
--   * decoding it (as a DVI receiver does) gives back the input byte
--   * control periods give the right control symbol
--   * the running disparity of the sent bits stays within -10..+10, and is
--     back within the bounds the algorithm guarantees after every symbol
--   * data symbols are never one of the four control symbols
--   * bit 8 (XOR or XNOR chain) is the choice the specification makes

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_tmds_encoder is
end entity;

architecture sim of tb_tmds_encoder is
  signal clk : std_logic := '0';
  signal de  : std_logic := '0';
  signal d   : std_logic_vector(7 downto 0) := (others => '0');
  signal c   : std_logic_vector(1 downto 0) := "00";
  signal q   : std_logic_vector(9 downto 0);

  function decode(s : std_logic_vector(9 downto 0)) return std_logic_vector is
    variable v : std_logic_vector(7 downto 0);
    variable o : std_logic_vector(7 downto 0);
  begin
    if s(9) = '1' then
      v := not s(7 downto 0);
    else
      v := s(7 downto 0);
    end if;
    o(0) := v(0);
    for i in 1 to 7 loop
      if s(8) = '1' then
        o(i) := v(i) xor v(i - 1);
      else
        o(i) := v(i) xnor v(i - 1);
      end if;
    end loop;
    return o;
  end function;

  function ctrl(cc : std_logic_vector(1 downto 0)) return std_logic_vector is
  begin
    case cc is
      when "00"   => return "1101010100";
      when "01"   => return "0010101011";
      when "10"   => return "0101010100";
      when others => return "1010101011";
    end case;
  end function;

begin

  clk <= not clk after 5 ns;

  dut : entity work.tmds_encoder port map (clk => clk, de => de, d => d, c => c, q => q);

  process
    variable lfsr      : unsigned(15 downto 0) := x"ACE1";
    variable errors    : natural := 0;
    variable disparity : integer := 0;
    variable max_disp  : integer := 0;
    variable exp_de    : std_logic;
    variable exp_d     : std_logic_vector(7 downto 0);
    variable exp_c     : std_logic_vector(1 downto 0);
    variable n         : natural := 0;

    procedure step(nde : std_logic; nd : std_logic_vector(7 downto 0);
                   nc : std_logic_vector(1 downto 0)) is
      variable ones : integer;
    begin
      de <= nde; d <= nd; c <= nc;
      wait until rising_edge(clk);
      wait for 1 ns;
      -- q now holds the symbol for the inputs given in this step
      if nde = '1' then
        if decode(q) /= nd then
          errors := errors + 1;
          if errors < 10 then
            report "decode error: in " & to_hstring(nd) & " got " & to_hstring(decode(q)) severity error;
          end if;
        end if;
        -- bit 8: XOR (1) or XNOR (0) chain, chosen as the spec says
        ones := 0;
        for i in 0 to 7 loop
          if nd(i) = '1' then
            ones := ones + 1;
          end if;
        end loop;
        if (ones > 4 or (ones = 4 and nd(0) = '0')) = (q(8) = '1') then
          errors := errors + 1;
          if errors < 10 then
            report "wrong XOR/XNOR choice for " & to_hstring(nd) severity error;
          end if;
        end if;
        for k in 0 to 3 loop
          if q = ctrl(std_logic_vector(to_unsigned(k, 2))) then
            errors := errors + 1;
            report "data symbol equals a control symbol" severity error;
          end if;
        end loop;
        ones := 0;
        for i in 0 to 9 loop
          if q(i) = '1' then
            ones := ones + 1;
          end if;
        end loop;
        disparity := disparity + ones - (10 - ones);
        if abs(disparity) > max_disp then
          max_disp := abs(disparity);
        end if;
        if abs(disparity) > 10 then
          errors := errors + 1;
          report "disparity out of range: " & integer'image(disparity) severity error;
        end if;
      else
        if q /= ctrl(nc) then
          errors := errors + 1;
          report "wrong control symbol" severity error;
        end if;
        disparity := 0;  -- the encoder restarts its count in blanking
      end if;
      n := n + 1;
    end procedure;

  begin
    wait until rising_edge(clk);
    -- every value, one blanking symbol between groups of 16
    for v in 0 to 255 loop
      step('1', std_logic_vector(to_unsigned(v, 8)), "00");
      if v mod 16 = 15 then
        step('0', x"00", std_logic_vector(to_unsigned((v / 16) mod 4, 2)));
      end if;
    end loop;
    -- random data in "lines" of 720 with blanking between
    for line in 0 to 277 loop
      for x in 0 to 719 loop
        lfsr := lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
        -- mix in long runs of the same value, like real pictures
        if line mod 3 = 0 then
          step('1', std_logic_vector(lfsr(7 downto 0)), "00");
        else
          step('1', std_logic_vector(lfsr(15 downto 12)) & std_logic_vector(to_unsigned(line mod 16, 4)), "00");
        end if;
      end loop;
      for b in 0 to 143 loop
        step('0', x"00", std_logic_vector(to_unsigned(b mod 4, 2)));
      end loop;
    end loop;

    report "symbols checked: " & integer'image(n) & ", max running disparity: " & integer'image(max_disp);
    if errors = 0 then
      report "TEST PASSED";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
