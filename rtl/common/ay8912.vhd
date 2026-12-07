-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ay8912.vhd  -  AY-3-8912 sound generator, written from the AY-3-8910/8912
-- data sheet behaviour
--
-- Registers (address written with addr_wr, then data with data_wr):
--   R0/R1, R2/R3, R4/R5   tone period A, B, C (12 bits: fine, coarse 4 bits)
--   R6                    noise period (5 bits)
--   R7                    mixer: bits 0-2 tone off A/B/C, bits 3-5 noise off,
--                         bit 6 port A is an output (bit 7 port B, not here)
--   R8, R9, R10           amplitude A, B, C: bits 0-3 level, bit 4 = use the
--                         envelope
--   R11/R12               envelope period (16 bits)
--   R13                   envelope shape (bits 3-0: CONT ATT ALT HOLD);
--                         writing it restarts the envelope
--   R14                   port A (on port_a, whatever the direction bit)
--   R15                   port B (not on an AY-3-8912; reads as written)
-- Reads give the register at the address, unused bits as 0.
--
-- Timing, all from ce (the chip clock, 2 MHz in the Tiki-100):
--   tone   the counter steps every 8 clocks; the output toggles every
--          "period" steps, so f = clock / (16 * period)
--   noise  a 17-bit shift register (taps 0 and 3) steps every "period"
--          steps of a clock / 16 counter, f = clock / (16 * period)
--   envelope one of 16 levels per step, a step every "period" counts of a
--          clock / 16 counter, so a whole ramp lasts 256 * period clocks
-- A period of 0 acts as 1.
--
-- Channel output: (tone or tone off) and (noise or noise off) gives the
-- level, else 0; with both off the level is steady (used to play samples).
-- Levels in 3 dB steps (level 15 = 255, 0 = 0). audio = sum of the three
-- channels (0-765). ch_a/b/c are the channel outputs, for testbenches.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ay8912 is
  port (
    clk     : in  std_logic;
    reset   : in  std_logic;
    ce      : in  std_logic;                        -- chip clock enable

    addr_wr : in  std_logic;                        -- one-clock strobes
    data_wr : in  std_logic;
    din     : in  std_logic_vector(7 downto 0);
    dout    : out std_logic_vector(7 downto 0);     -- register at the address

    port_a  : out std_logic_vector(7 downto 0);
    audio   : out unsigned(9 downto 0);
    ch_a    : out unsigned(7 downto 0);
    ch_b    : out unsigned(7 downto 0);
    ch_c    : out unsigned(7 downto 0)
  );
end entity;

architecture rtl of ay8912 is
  type regs_t is array (0 to 15) of std_logic_vector(7 downto 0);
  signal regs : regs_t := (others => (others => '0'));
  signal addr : unsigned(3 downto 0) := (others => '0');

  -- used bits per register
  type mask_t is array (0 to 15) of std_logic_vector(7 downto 0);
  constant MASK : mask_t := (x"FF", x"0F", x"FF", x"0F", x"FF", x"0F", x"1F", x"FF",
                             x"1F", x"1F", x"1F", x"FF", x"FF", x"0F", x"FF", x"FF");

  -- 3 dB steps, 15 = 255
  type vol_t is array (0 to 15) of unsigned(7 downto 0);
  constant VOL : vol_t := (to_unsigned(0, 8),   to_unsigned(2, 8),   to_unsigned(3, 8),
                           to_unsigned(4, 8),   to_unsigned(6, 8),   to_unsigned(8, 8),
                           to_unsigned(11, 8),  to_unsigned(16, 8),  to_unsigned(23, 8),
                           to_unsigned(32, 8),  to_unsigned(45, 8),  to_unsigned(64, 8),
                           to_unsigned(90, 8),  to_unsigned(128, 8), to_unsigned(180, 8),
                           to_unsigned(255, 8));

  signal pre      : unsigned(3 downto 0) := (others => '0');   -- clock / 8, / 16

  type cnt12_t is array (0 to 2) of unsigned(11 downto 0);
  signal tcnt     : cnt12_t := (others => (others => '0'));
  signal tone     : std_logic_vector(2 downto 0) := "000";

  signal ncnt     : unsigned(4 downto 0) := (others => '0');
  signal lfsr     : std_logic_vector(16 downto 0) := (0 => '1', others => '0');

  signal ecnt     : unsigned(15 downto 0) := (others => '0');
  signal estep    : unsigned(3 downto 0) := (others => '0');
  signal eatt     : std_logic := '0';
  signal ehold    : std_logic := '0';
  signal erestart : std_logic := '0';
  signal elevel   : unsigned(3 downto 0);

  type lvl_t is array (0 to 2) of unsigned(7 downto 0);
  signal lvl      : lvl_t := (others => (others => '0'));

  function period(v : unsigned) return unsigned is
  begin
    if v = 0 then
      return to_unsigned(1, v'length);
    end if;
    return v;
  end function;
begin

  dout   <= regs(to_integer(addr)) and MASK(to_integer(addr));
  port_a <= regs(14);
  elevel <= estep when eatt = '1' else 15 - estep;

  ch_a  <= lvl(0);
  ch_b  <= lvl(1);
  ch_c  <= lvl(2);
  audio <= resize(lvl(0), 10) + resize(lvl(1), 10) + resize(lvl(2), 10);

  process (clk)
    variable tp  : unsigned(11 downto 0);
    variable v12 : std_logic_vector(11 downto 0);
    variable v16 : std_logic_vector(15 downto 0);
    variable en  : std_logic;
    variable amp : unsigned(3 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        regs     <= (others => (others => '0'));
        addr     <= (others => '0');
        pre      <= (others => '0');
        tcnt     <= (others => (others => '0'));
        tone     <= "000";
        ncnt     <= (others => '0');
        lfsr     <= (0 => '1', others => '0');
        ecnt     <= (others => '0');
        estep    <= (others => '0');
        eatt     <= '0';
        ehold    <= '1';
        erestart <= '0';
        lvl      <= (others => (others => '0'));
      else
        -- CPU writes
        if addr_wr = '1' then
          addr <= unsigned(din(3 downto 0));
        end if;
        if data_wr = '1' then
          regs(to_integer(addr)) <= din and MASK(to_integer(addr));
          if addr = 13 then
            erestart <= '1';
          end if;
        end if;

        if ce = '1' then
          pre <= pre + 1;

          -- tone: every 8 clocks
          if pre(2 downto 0) = "111" then
            for i in 0 to 2 loop
              v12 := regs(2 * i + 1)(3 downto 0) & regs(2 * i);
              tp  := period(unsigned(v12));
              if tcnt(i) + 1 >= tp then
                tcnt(i) <= (others => '0');
                tone(i) <= not tone(i);
              else
                tcnt(i) <= tcnt(i) + 1;
              end if;
            end loop;
          end if;

          -- noise and envelope: every 16 clocks
          if pre = "1111" then
            if ncnt + 1 >= period(unsigned(regs(6)(4 downto 0))) then
              ncnt <= (others => '0');
              lfsr <= (lfsr(0) xor lfsr(3)) & lfsr(16 downto 1);
            else
              ncnt <= ncnt + 1;
            end if;

            v16 := regs(12) & regs(11);
            if erestart = '1' then
              erestart <= '0';
              ecnt  <= (others => '0');
              estep <= (others => '0');
              eatt  <= regs(13)(2);
              ehold <= '0';
            elsif ecnt + 1 >= period(unsigned(v16)) then
              ecnt <= (others => '0');
              if ehold = '0' then
                if estep = 15 then
                  if regs(13)(3) = '0' then             -- CONT = 0: then 0
                    ehold <= '1';
                    eatt  <= '0';
                  elsif regs(13)(0) = '1' then          -- HOLD
                    ehold <= '1';
                    if regs(13)(1) = '1' then           -- ALT: hold the other end
                      eatt <= not eatt;
                    end if;
                  else                                  -- repeat
                    estep <= (others => '0');
                    if regs(13)(1) = '1' then
                      eatt <= not eatt;
                    end if;
                  end if;
                else
                  estep <= estep + 1;
                end if;
              end if;
            else
              ecnt <= ecnt + 1;
            end if;
          end if;

          -- channel levels
          for i in 0 to 2 loop
            en := (tone(i) or regs(7)(i)) and (lfsr(0) or regs(7)(i + 3));
            if regs(8 + i)(4) = '1' then
              amp := elevel;
            else
              amp := unsigned(regs(8 + i)(3 downto 0));
            end if;
            if en = '1' then
              lvl(i) <= VOL(to_integer(amp));
            else
              lvl(i) <= (others => '0');
            end if;
          end loop;
        end if;
      end if;
    end if;
  end process;

end architecture;
