-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- drive_sound.vhd  -  Floppy drive sounds from recorded samples
--
-- Plays MAME's 5.25" drive samples (made into DRIVESND.BIN by
-- tools/mkdrivesnd.py) from a byte memory, following MAME's floppy sound
-- rules (src/devices/sound/drivesound.cpp, as a behaviour reference):
--
-- Spindle: when the motor turns on, the start sample (empty or with a disk)
--   plays 10 ms later; then the run sample loops while the motor is on.
--   When the motor turns off, the end sample plays at once; if the motor
--   comes back during it, the start sample plays again.
-- Head: a step plays the step sample. A step while the step or seek sound
--   still plays is a seek: the seek sample is chosen by the time since the
--   previous step (up to 9 ms: 6 ms sample, up to 15 ms: 12 ms, up to 50 ms:
--   20 ms; slower steps stay single steps) and loops until no step has come
--   for twice the step interval (at least 20 ms); then the step sample plays
--   on from 10 ms in (the head stopping).
-- Output: spindle + head, signed 16 bits, clipped.
--
-- Memory layout (from BASE, 16-bit little-endian words): "TK" "DS", count,
-- then start and length of each sample (in words from byte 64), then the
-- samples. The header is read after reset; without the magic word the
-- player stays silent. Sample order: 0/1 spin start empty/loaded, 2/3 spin
-- run empty/loaded, 4 spin end, 5 step, 6/7/8 seek 6/12/20 ms.
--
-- 25 kHz: a tick every CLK_HZ / 25000 clocks; at each tick one word is read
-- per sounding voice (two byte reads each). The memory port holds mem_req
-- until a one-clock mem_ack, with mem_data valid in that clock.
--
-- enable = '0': the motor counts as off and steps are ignored (an end sound
-- that has begun plays out).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity drive_sound is
  generic (
    CLK_HZ : natural := 20000000;
    BASE   : natural := 16#010000#
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;
    enable   : in  std_logic;
    motor    : in  std_logic;
    loaded   : in  std_logic;              -- the selected drive has a disk
    step     : in  std_logic;              -- one clock per head step

    mem_req  : out std_logic;
    mem_addr : out std_logic_vector(21 downto 0);
    mem_ack  : in  std_logic;
    mem_data : in  std_logic_vector(7 downto 0);

    sample   : out signed(15 downto 0)
  );
end entity;

architecture rtl of drive_sound is
  constant DIV   : natural := CLK_HZ / 25000;
  constant NSAMP : natural := 9;

  constant S_START_E : natural := 0;
  constant S_RUN_E   : natural := 2;
  constant S_END     : natural := 4;
  constant S_STEP    : natural := 5;
  constant S_SEEK6   : natural := 6;

  type u16_array is array (0 to NSAMP - 1) of unsigned(15 downto 0);
  signal t_start, t_len : u16_array := (others => (others => '0'));
  signal valid : std_logic := '0';

  -- 25 kHz
  signal div_cnt : natural range 0 to DIV - 1 := 0;
  signal tick    : std_logic := '0';

  -- spindle
  type spin_t is (SP_QUIET, SP_DELAY, SP_START, SP_RUN, SP_END);
  signal spin     : spin_t := SP_QUIET;
  signal spin_id  : natural range 0 to NSAMP - 1 := 0;
  signal spin_pos : unsigned(15 downto 0) := (others => '0');
  signal spin_ld  : std_logic := '0';
  signal delay    : natural range 0 to 255 := 0;

  -- head
  type head_t is (HD_NONE, HD_STEP, HD_SEEK);
  signal head     : head_t := HD_NONE;
  signal head_id  : natural range 0 to NSAMP - 1 := S_STEP;
  signal head_pos : unsigned(15 downto 0) := (others => '0');
  signal since    : natural range 0 to 4095 := 4095;   -- ticks since the last step
  signal timeout  : natural range 0 to 8191 := 0;
  signal step_pend : std_logic := '0';

  -- memory reads
  type mst_t is (M_HDR, M_IDLE, M_SPIN, M_HEAD, M_OUT);
  signal mst      : mst_t := M_HDR;
  signal hidx     : natural range 0 to 63 := 0;        -- header byte
  signal byte_hi  : std_logic := '0';
  signal req      : std_logic := '0';
  signal addr     : unsigned(21 downto 0) := (others => '0');
  signal lo       : std_logic_vector(7 downto 0) := (others => '0');
  signal hw       : std_logic_vector(15 downto 0) := (others => '0');
  signal v_spin, v_head : signed(15 downto 0) := (others => '0');
  signal want_spin, want_head : std_logic := '0';
  signal a_spin, a_head : unsigned(21 downto 0) := (others => '0');

  function b2n(b : std_logic) return natural is
  begin
    if b = '1' then return 1; end if;
    return 0;
  end function;

  function word_addr(start, pos : unsigned(15 downto 0)) return unsigned is
  begin
    return to_unsigned(BASE + 64, 22) + shift_left(resize(start, 22) + resize(pos, 22), 1);
  end function;
begin

  mem_req  <= req;
  mem_addr <= std_logic_vector(addr);

  process (clk)
    variable mot : std_logic;
    variable s   : signed(16 downto 0);
    variable id  : natural range 0 to NSAMP - 1;
  begin
    if rising_edge(clk) then
      tick <= '0';
      if div_cnt = DIV - 1 then
        div_cnt <= 0;
        tick    <= '1';
      else
        div_cnt <= div_cnt + 1;
      end if;

      if step = '1' and enable = '1' then
        step_pend <= '1';
      end if;

      if reset = '1' then
        mst      <= M_HDR;
        hidx     <= 0;
        byte_hi  <= '0';
        req      <= '0';
        valid    <= '0';
        spin     <= SP_QUIET;
        head     <= HD_NONE;
        step_pend <= '0';
        since    <= 4095;
        v_spin   <= (others => '0');
        v_head   <= (others => '0');
        sample   <= (others => '0');
      else
        -----------------------------------------------------------------------
        -- sound state, once per tick
        -----------------------------------------------------------------------
        if tick = '1' and valid = '1' then
          mot := motor and enable;

          -- spindle
          case spin is
            when SP_QUIET =>
              if mot = '1' then
                spin  <= SP_DELAY;
                delay <= 250;                   -- 10 ms
              end if;
            when SP_DELAY =>
              if mot = '0' then
                spin <= SP_QUIET;
              elsif delay = 0 then
                spin     <= SP_START;
                spin_ld  <= loaded;
                spin_id  <= S_START_E + b2n(loaded);
                spin_pos <= (others => '0');
              else
                delay <= delay - 1;
              end if;
            when SP_START =>
              if spin_pos + 1 >= t_len(spin_id) then
                spin_pos <= (others => '0');
                if mot = '1' then
                  spin    <= SP_RUN;
                  spin_id <= S_RUN_E + b2n(spin_ld);
                else
                  spin    <= SP_END;
                  spin_id <= S_END;
                end if;
              else
                spin_pos <= spin_pos + 1;
              end if;
            when SP_RUN =>
              if mot = '0' then
                spin     <= SP_END;
                spin_id  <= S_END;
                spin_pos <= (others => '0');
              elsif spin_pos + 1 >= t_len(spin_id) then
                spin_pos <= (others => '0');    -- loop
              else
                spin_pos <= spin_pos + 1;
              end if;
            when SP_END =>
              if spin_pos + 1 >= t_len(spin_id) then
                spin_pos <= (others => '0');
                if mot = '1' then
                  spin    <= SP_START;
                  spin_ld <= loaded;
                  spin_id <= S_START_E + b2n(loaded);
                else
                  spin <= SP_QUIET;
                end if;
              else
                spin_pos <= spin_pos + 1;
              end if;
          end case;

          -- head
          if step_pend = '1' then
            step_pend <= '0';
            since     <= 0;
            if head /= HD_NONE and since <= 1250 then
              -- a seek: the sample for this step rate
              if since <= 225 then
                id := S_SEEK6;
              elsif since <= 375 then
                id := S_SEEK6 + 1;
              else
                id := S_SEEK6 + 2;
              end if;
              if head /= HD_SEEK or head_id /= id then
                head_pos <= (others => '0');
              end if;
              head    <= HD_SEEK;
              head_id <= id;
              if since < 250 then
                timeout <= 500;
              else
                timeout <= 2 * since;
              end if;
            else
              head     <= HD_STEP;
              head_id  <= S_STEP;
              head_pos <= (others => '0');
            end if;
          else
            if since /= 4095 then
              since <= since + 1;
            end if;
            case head is
              when HD_NONE =>
                null;
              when HD_STEP =>
                if head_pos + 1 >= t_len(head_id) then
                  head <= HD_NONE;
                else
                  head_pos <= head_pos + 1;
                end if;
              when HD_SEEK =>
                if timeout = 0 then
                  head     <= HD_STEP;      -- the head stops: rest of a step
                  head_id  <= S_STEP;
                  head_pos <= to_unsigned(250, 16);
                else
                  timeout <= timeout - 1;
                  if head_pos + 1 >= t_len(head_id) then
                    head_pos <= (others => '0');
                  else
                    head_pos <= head_pos + 1;
                  end if;
                end if;
            end case;
          end if;
        end if;

        -----------------------------------------------------------------------
        -- memory: the header after reset, then one word per voice per tick
        -----------------------------------------------------------------------
        case mst is
          when M_HDR =>
            if req = '0' then
              req  <= '1';
              addr <= to_unsigned(BASE + hidx, 22);
            elsif mem_ack = '1' then
              req <= '0';
              if hidx mod 2 = 0 then
                lo <= mem_data;
              else
                -- word hidx / 2 complete
                case hidx / 2 is
                  when 0 =>
                    if mem_data & lo /= x"4B54" then mst <= M_IDLE; end if;
                  when 1 =>
                    if mem_data & lo /= x"5344" then mst <= M_IDLE; end if;
                  when 2 =>
                    null;
                  when others =>
                    if (hidx / 2 - 3) mod 2 = 0 then
                      t_start((hidx / 2 - 3) / 2) <= unsigned(mem_data & lo);
                    else
                      t_len((hidx / 2 - 3) / 2) <= unsigned(mem_data & lo);
                    end if;
                end case;
              end if;
              if hidx = 2 * (3 + 2 * NSAMP) - 1 then
                valid <= '1';
                mst   <= M_IDLE;
              else
                hidx <= hidx + 1;
              end if;
            end if;

          when M_IDLE =>
            -- one tick after the state changed: fetch the current words
            if tick = '1' and valid = '1' then
              want_spin <= '0';
              want_head <= '0';
              if spin = SP_START or spin = SP_RUN or spin = SP_END then
                want_spin <= '1';
                a_spin    <= word_addr(t_start(spin_id), spin_pos);
              end if;
              if head /= HD_NONE then
                want_head <= '1';
                a_head    <= word_addr(t_start(head_id), head_pos);
              end if;
              mst <= M_SPIN;
            end if;

          when M_SPIN | M_HEAD =>
            if (mst = M_SPIN and want_spin = '0') or (mst = M_HEAD and want_head = '0') then
              if mst = M_SPIN then
                v_spin <= (others => '0');
                mst    <= M_HEAD;
              else
                v_head <= (others => '0');
                mst    <= M_OUT;
              end if;
            elsif req = '0' then
              req <= '1';
              if mst = M_SPIN then
                addr <= a_spin + b2n(byte_hi);
              else
                addr <= a_head + b2n(byte_hi);
              end if;
            elsif mem_ack = '1' then
              req <= '0';
              if byte_hi = '0' then
                lo      <= mem_data;
                byte_hi <= '1';
              else
                byte_hi <= '0';
                if mst = M_SPIN then
                  v_spin <= signed(mem_data & lo);
                  mst    <= M_HEAD;
                else
                  v_head <= signed(mem_data & lo);
                  mst    <= M_OUT;
                end if;
              end if;
            end if;

          when M_OUT =>
            s := resize(v_spin, 17) + resize(v_head, 17);
            if s > 32767 then
              sample <= to_signed(32767, 16);
            elsif s < -32768 then
              sample <= to_signed(-32768, 16);
            else
              sample <= s(15 downto 0);
            end if;
            mst <= M_IDLE;
        end case;
      end if;
    end if;
  end process;

end architecture;
