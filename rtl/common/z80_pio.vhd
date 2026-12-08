-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- z80_pio.vhd  -  Z80 PIO (parallel I/O), written from the Z80 PIO data
-- sheet behaviour, with the bit-mode interrupt timing of MAME's z80pio
--
-- Two 8-bit ports, A and B. Address: cd (A1) = 0 data, 1 control; sel_b
-- (A0) = 0 port A, 1 port B.
--
--   * Control words (per port):
--       D0 = 0                 interrupt vector (D7-D1)
--       mm00 1111              mode: 0 output, 1 input, 2 bidirectional
--                              (port A only), 3 bit mode; in mode 3 the next
--                              word is the I/O register (1 = input)
--       eahm 0111              interrupt control: e enable, a AND (else
--                              OR), h active high (else low), m the mask
--                              word follows (1 = bit not monitored)
--       e--- 0011              interrupt enable flip-flop only
--   * Data read: mode 0 the output register, modes 1 and 2 the pins, mode 3
--     the pins for input bits and the output register for output bits.
--     Control reads return FF.
--   * Data write: the output register (all modes).
--   * Interrupts in mode 3: the monitored bits (mask 0) are compared with
--     the AND / OR, high / low rule each time a monitored bit changes; an
--     interrupt is requested when the rule becomes true. As in MAME, a new
--     interrupt control word clears the rule's state, so the next interrupt
--     comes at the next change of the port that makes the rule true, even
--     if the rule is already true when the word is written (the Darklite
--     demo "The Hollow" needs this).
--   * Not implemented: the strobe/ready handshake (ASTB, ARDY, BSTB, BRDY)
--     and so the mode 0-2 interrupts, which come from the strobes. The
--     Tiki-100 does not use them (the printer is driven by software through
--     port B).
--   * Interrupts (Z80 mode 2) in the daisy chain: iei is the chain input,
--     ieo the output (low while a port of this PIO is in service, or iei is
--     low). Port A has priority over port B. int_n goes low when a port has
--     a pending interrupt, iei is high and no port of the same or higher
--     priority is in service. up_req is high when a device further up the
--     chain has an interrupt request (its int_n low): then it, not this PIO,
--     answers the acknowledge. At the rising edge of iack the winning
--     port goes in service and its vector is on the vector output, and
--     ack_mine is high until the next acknowledge. RETI (ED 4D, seen on the
--     opcode fetches) ends the service of the highest port in service, if
--     iei is high.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity z80_pio is
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- CPU interface. wr is a single-clock strobe (end of the write cycle).
    sel_b    : in  std_logic;                       -- A0: 0 port A, 1 port B
    cd       : in  std_logic;                       -- A1: 0 data, 1 control
    wr       : in  std_logic;
    din      : in  std_logic_vector(7 downto 0);
    dout     : out std_logic_vector(7 downto 0);

    -- ports: pins in, output register out, direction (1 = input)
    pa_in    : in  std_logic_vector(7 downto 0);
    pa_out   : out std_logic_vector(7 downto 0);
    pa_dir   : out std_logic_vector(7 downto 0);
    pb_in    : in  std_logic_vector(7 downto 0);
    pb_out   : out std_logic_vector(7 downto 0);
    pb_dir   : out std_logic_vector(7 downto 0);

    -- interrupts
    int_n    : out std_logic;
    iei      : in  std_logic;
    ieo      : out std_logic;
    up_req   : in  std_logic := '0';                -- a device above requests
    iack     : in  std_logic;                       -- M1 + IORQ (level)
    vector   : out std_logic_vector(7 downto 0);
    ack_mine : out std_logic;
    fetch    : in  std_logic;                       -- single-clock strobe: an
    fetch_d  : in  std_logic_vector(7 downto 0)     -- M1 opcode byte was read
  );
end entity;

architecture rtl of z80_pio is

  type sl8_arr is array (0 to 1) of std_logic_vector(7 downto 0);
  type sl2_arr is array (0 to 1) of std_logic_vector(1 downto 0);
  type next_t is (W_CTRL, W_IOR, W_MASK);
  type next_arr is array (0 to 1) of next_t;

  signal mode    : sl2_arr := (others => "01");
  signal outr    : sl8_arr := (others => (others => '0'));
  signal ior     : sl8_arr := (others => (others => '1'));
  signal mask    : sl8_arr := (others => (others => '1'));
  signal icw     : sl8_arr := (others => (others => '0'));  -- bits 6-5 used
  signal vec     : sl8_arr := (others => (others => '0'));
  signal nxt     : next_arr := (others => W_CTRL);
  signal ie      : std_logic_vector(1 downto 0) := "00";
  signal ip      : std_logic_vector(1 downto 0) := "00";
  signal ius     : std_logic_vector(1 downto 0) := "00";
  signal match_r : std_logic_vector(1 downto 0) := "00";
  signal last_v  : sl8_arr := (others => (others => '1'));
  signal iack_d  : std_logic := '0';
  signal ack_p   : natural range 0 to 1 := 0;
  signal mine    : std_logic := '0';
  signal last_ed : std_logic := '0';

  signal pins    : sl8_arr;
  signal value   : sl8_arr;                         -- what a data read sees
  signal req     : std_logic_vector(1 downto 0);

  -- the bit-mode rule: hl = active high, an = AND
  function rule(v, m : std_logic_vector(7 downto 0); hl, an : std_logic) return boolean is
    variable mon, act : std_logic_vector(7 downto 0);
  begin
    mon := not m;                                   -- mask 0 = monitored
    if hl = '1' then act := v and mon; else act := (not v) and mon; end if;
    if mon = x"00" then
      return false;
    elsif an = '1' then
      return act = mon;
    else
      return act /= x"00";
    end if;
  end function;

begin

  pins(0) <= pa_in;
  pins(1) <= pb_in;

  gen_val : for p in 0 to 1 generate
    with mode(p) select value(p) <=
      outr(p)                                      when "00",
      (pins(p) and ior(p)) or (outr(p) and not ior(p)) when "11",
      pins(p)                                      when others;
  end generate;

  dout <= x"FF" when cd = '1' else
          value(1) when sel_b = '1' else value(0);

  pa_out <= outr(0);
  pb_out <= outr(1);
  with mode(0) select pa_dir <= x"00" when "00", ior(0) when "11", x"FF" when others;
  with mode(1) select pb_dir <= x"00" when "00", ior(1) when "11", x"FF" when others;

  -- requests: port A blocks B while A is in service
  req(0) <= ip(0) and not ius(0);
  req(1) <= ip(1) and not ius(0) and not ius(1);
  int_n  <= '0' when iei = '1' and (req(0) = '1' or req(1) = '1') else '1';
  ieo    <= iei and not ius(0) and not ius(1);
  vector <= vec(ack_p);
  ack_mine <= mine;

  process (clk)
    variable p   : natural range 0 to 1;
    variable np  : std_logic_vector(1 downto 0);
    variable m   : boolean;
  begin
    if rising_edge(clk) then
      if reset = '1' then
        mode    <= (others => "01");
        ior     <= (others => (others => '1'));
        mask    <= (others => (others => '1'));
        icw     <= (others => (others => '0'));
        nxt     <= (others => W_CTRL);
        ie      <= "00";
        ip      <= "00";
        ius     <= "00";
        match_r <= "00";
        iack_d  <= '0';
        mine    <= '0';
        last_ed <= '0';
      else
        np := ip;

        -- bit mode: the rule, each time a monitored bit changes
        for i in 0 to 1 loop
          last_v(i) <= value(i);
          if mode(i) = "11" and ((value(i) xor last_v(i)) and not mask(i)) /= x"00" then
            m := rule(value(i), mask(i), icw(i)(5), icw(i)(6));
            if m and match_r(i) = '0' and ie(i) = '1' and ius(i) = '0' then
              np(i) := '1';
            end if;
            if m then match_r(i) <= '1'; else match_r(i) <= '0'; end if;
          end if;
        end loop;

        -- CPU writes
        if wr = '1' then
          if sel_b = '1' then p := 1; else p := 0; end if;
          if cd = '0' then
            outr(p) <= din;
          else
            case nxt(p) is
              when W_IOR =>
                ior(p) <= din;
                nxt(p) <= W_CTRL;
                match_r(p) <= '0';
              when W_MASK =>
                mask(p) <= din;
                nxt(p)  <= W_CTRL;
                match_r(p) <= '0';
              when W_CTRL =>
                if din(0) = '0' then
                  vec(p) <= din;
                elsif din(3 downto 0) = "1111" then
                  if p = 0 or din(7 downto 6) /= "10" then
                    mode(p) <= din(7 downto 6);
                  end if;
                  if din(7 downto 6) = "11" then
                    nxt(p) <= W_IOR;
                  end if;
                  match_r(p) <= '0';
                elsif din(3 downto 0) = "0111" then
                  icw(p) <= din;
                  ie(p)  <= din(7);
                  match_r(p) <= '0';
                  if din(4) = '1' then
                    nxt(p) <= W_MASK;
                    np(p)  := '0';
                  end if;
                elsif din(3 downto 0) = "0011" then
                  ie(p) <= din(7);
                end if;
            end case;
          end if;
        end if;

        -- interrupt acknowledge
        iack_d <= iack;
        if iack = '1' and iack_d = '0' then
          mine <= '0';
          if iei = '1' and up_req = '0' then
            if req(0) = '1' then
              ack_p <= 0;
              np(0) := '0';
              ius(0) <= '1';
              mine <= '1';
            elsif req(1) = '1' then
              ack_p <= 1;
              np(1) := '0';
              ius(1) <= '1';
              mine <= '1';
            end if;
          end if;
        end if;

        -- RETI
        if fetch = '1' then
          if last_ed = '1' and fetch_d = x"4D" and iei = '1' then
            if ius(0) = '1' then
              ius(0) <= '0';
            else
              ius(1) <= '0';
            end if;
          end if;
          if fetch_d = x"ED" then last_ed <= '1'; else last_ed <= '0'; end if;
        end if;

        ip <= np;
      end if;
    end if;
  end process;

end architecture;
