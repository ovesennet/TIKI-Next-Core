-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- z80_ctc.vhd  -  Z80 CTC (counter/timer circuit), written from the Z80 CTC
-- data sheet behaviour
--
-- Four channels. Each has a control register, an 8-bit time constant and an
-- 8-bit down counter.
--
--   * Writes to a channel:
--       time constant expected (bit 2 of the last control word): the byte
--         is the time constant (0 = 256)
--       else bit 0 = 1: control word
--         7 interrupt enable   6 mode (0 timer, 1 counter)
--         5 prescaler (0 = 16, 1 = 256)   4 trigger edge (not used, see trg)
--         3 timer start (0 = when the time constant is loaded, 1 = on a trg)
--         2 time constant follows   1 software reset   0 = 1
--       else bit 0 = 0 (channel 0 only): interrupt vector, bits 7-3
--   * Read: the current value of the down counter.
--   * Timer mode: the counter steps down once every 16 or 256 CTC clocks
--     (ce). Counter mode: once for every pulse on trg(n).
--   * At zero: zc(n) pulses for one ce, the counter is reloaded from the time
--     constant, and an interrupt is requested if enabled.
--   * Interrupts (Z80 mode 2), channel 0 = highest priority, as one device at
--     the head of the Z80 daisy chain (IEI tied high): int_n goes low when a
--     channel has a pending interrupt and no channel of the same or higher
--     priority is being served. During the acknowledge cycle (iack) the
--     vector is vector(7:3) & channel & '0' and the channel is "in service"
--     until the CPU fetches RETI (ED 4D), which the CTC sees on the bus.
--     ieo (daisy chain output) is low while a channel is in service.
--     ack_mine is high when the CTC answered the last acknowledge (it then
--     puts its vector on the bus) until the next one.
--
-- trg(n) is a pulse input: one pulse = one active edge (the edge bit in the
-- control word is ignored). zc(n) is a one-ce pulse. Channel 3 has a zc
-- output too, unlike the real chip; just leave it open.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity z80_ctc is
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;
    ce       : in  std_logic;                       -- CTC clock enable

    -- CPU interface. wr is a single-clock strobe (end of the write cycle).
    ch       : in  std_logic_vector(1 downto 0);    -- A1..A0
    wr       : in  std_logic;
    din      : in  std_logic_vector(7 downto 0);
    dout     : out std_logic_vector(7 downto 0);    -- counter of channel ch

    -- interrupts
    int_n    : out std_logic;
    iack     : in  std_logic;                       -- M1 + IORQ (level)
    vector   : out std_logic_vector(7 downto 0);    -- put on the bus during iack
    ieo      : out std_logic;                       -- daisy chain output
    ack_mine : out std_logic;                       -- answered the last iack
    fetch    : in  std_logic;                       -- single-clock strobe: an
    fetch_d  : in  std_logic_vector(7 downto 0);    -- M1 opcode byte was read

    -- channel trigger inputs and zero-count outputs
    trg      : in  std_logic_vector(3 downto 0);    -- pulses (one per edge)
    zc       : out std_logic_vector(3 downto 0)
  );
end entity;

architecture rtl of z80_ctc is

  type u8_arr is array (0 to 3) of unsigned(7 downto 0);
  type sl8_arr is array (0 to 3) of std_logic_vector(7 downto 0);

  signal ctrl     : sl8_arr := (others => x"03");   -- after reset: stopped
  signal tc       : u8_arr  := (others => (others => '0'));
  signal cnt      : u8_arr  := (others => (others => '0'));
  signal presc    : u8_arr  := (others => (others => '0'));
  signal tc_next  : std_logic_vector(3 downto 0) := (others => '0');  -- TC expected
  signal running  : std_logic_vector(3 downto 0) := (others => '0');
  signal waiting  : std_logic_vector(3 downto 0) := (others => '0');  -- for a trg
  signal pending  : std_logic_vector(3 downto 0) := (others => '0');
  signal inserv   : std_logic_vector(3 downto 0) := (others => '0');
  signal vec      : std_logic_vector(7 downto 3) := (others => '0');
  signal zc_r     : std_logic_vector(3 downto 0) := (others => '0');
  signal iack_d   : std_logic := '0';
  signal ack_ch   : natural range 0 to 3 := 0;
  signal last_ed  : std_logic := '0';
  signal mine     : std_logic := '0';

  -- channel that may interrupt now (or 4 = none)
  function winner(p, s : std_logic_vector(3 downto 0)) return natural is
  begin
    for i in 0 to 3 loop
      if s(i) = '1' then
        return 4;                -- this or a higher channel is being served
      end if;
      if p(i) = '1' then
        return i;
      end if;
    end loop;
    return 4;
  end function;

begin

  zc     <= zc_r;
  dout   <= std_logic_vector(cnt(to_integer(unsigned(ch))));
  int_n  <= '0' when winner(pending, inserv) /= 4 else '1';
  vector <= vec & std_logic_vector(to_unsigned(ack_ch, 2)) & '0';
  ieo    <= '1' when inserv = "0000" else '0';
  ack_mine <= mine;

  process (clk)
    variable c       : natural range 0 to 3;
    variable w       : natural range 0 to 4;
    variable dec     : boolean;
    variable p       : std_logic_vector(3 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        ctrl    <= (others => x"03");
        tc_next <= (others => '0');
        running <= (others => '0');
        waiting <= (others => '0');
        pending <= (others => '0');
        inserv  <= (others => '0');
        zc_r    <= (others => '0');
        vec     <= (others => '0');
        iack_d  <= '0';
        last_ed <= '0';
        ack_ch  <= 0;
        mine    <= '0';
      else
        p := pending;

        -- counting, on the CTC clock
        if ce = '1' then
          zc_r <= (others => '0');
          for i in 0 to 3 loop
            dec := false;
            if waiting(i) = '1' and trg(i) = '1' then
              waiting(i) <= '0';
              running(i) <= '1';
              presc(i)   <= (others => '0');
            elsif running(i) = '1' then
              if ctrl(i)(6) = '1' then                    -- counter mode
                dec := trg(i) = '1';
              else                                        -- timer mode
                if (ctrl(i)(5) = '0' and presc(i)(3 downto 0) = "1111") or
                   (ctrl(i)(5) = '1' and presc(i) = x"FF") then
                  dec := true;
                end if;
                presc(i) <= presc(i) + 1;
              end if;
            end if;
            if dec then
              if cnt(i) = 1 then
                cnt(i)  <= tc(i);
                zc_r(i) <= '1';
                if ctrl(i)(7) = '1' then
                  p(i) := '1';
                end if;
              else
                cnt(i) <= cnt(i) - 1;
              end if;
            end if;
          end loop;
        end if;

        -- CPU writes
        if wr = '1' then
          c := to_integer(unsigned(ch));
          if tc_next(c) = '1' then
            tc_next(c) <= '0';
            tc(c)      <= unsigned(din);
            if running(c) = '0' and waiting(c) = '0' then
              cnt(c)   <= unsigned(din);                  -- 0 counts as 256
              presc(c) <= (others => '0');
              if ctrl(c)(6) = '0' and ctrl(c)(3) = '1' then
                waiting(c) <= '1';                        -- timer: start on trg
              else
                running(c) <= '1';
              end if;
            end if;
          elsif din(0) = '1' then
            ctrl(c)    <= din;
            tc_next(c) <= din(2);
            if din(1) = '1' then                          -- software reset
              running(c) <= '0';
              waiting(c) <= '0';
            end if;
            if din(7) = '0' then
              p(c) := '0';
            end if;
          elsif c = 0 then
            vec <= din(7 downto 3);
          end if;
        end if;

        -- interrupt acknowledge: the winning channel goes in service
        iack_d <= iack;
        -- (decided on the registered state, the same that drives int_n, so
        -- the CTC and the devices after it agree on who answers)
        if iack = '1' and iack_d = '0' then
          w := winner(pending, inserv);
          mine <= '0';
          if w /= 4 then
            mine      <= '1';
            ack_ch    <= w;
            p(w)      := '0';
            inserv(w) <= '1';
          end if;
        end if;

        -- RETI (ED 4D): the highest-priority channel in service is done
        if fetch = '1' then
          if last_ed = '1' and fetch_d = x"4D" then
            for i in 0 to 3 loop
              if inserv(i) = '1' then
                inserv(i) <= '0';
                exit;
              end if;
            end loop;
          end if;
          if fetch_d = x"ED" then last_ed <= '1'; else last_ed <= '0'; end if;
        end if;

        pending <= p;
      end if;
    end if;
  end process;

end architecture;
