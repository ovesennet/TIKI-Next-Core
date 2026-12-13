-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_hdmi_tx.vhd  -  Self-checking testbench for hdmi_tx
--
-- A small video timing (200 x 60 clocks, 100 x 40 active) and a low pixel
-- clock (PIX_HZ = 5 MHz, so about 1.9 audio samples per line). The symbol
-- stream is decoded like a sink would:
--   * every active pixel decodes (TMDS) to the input pixel, DLY + 2 clocks
--     later; every active line is preceded by 8 video preamble pixels
--     (channel 1 CTL0 = 1, channel 2 CTL = 0) and the 2-pixel video guard
--     band
--   * blanking pixels outside islands are control symbols with vsync/hsync
--     on channel 0
--   * every data island: 8 preamble pixels (CTL0 = CTL2 = 1), 2 guard pixels,
--     2 packets of 32 TERC4 pixels with hsync/vsync on channel 0, 2 guard
--     pixels
--   * every packet: header and subpacket BCH parity correct; InfoFrame
--     checksums correct; ACR has N = 12288, CTS = 10000
--   * the audio samples (left = k, right = -k for sample k) come out in order,
--     none lost, at 48 kHz
--   * AVI and audio InfoFrames once per frame
-- Run with sim/run_tb_hdmi.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_hdmi_tx is
end entity;

architecture sim of tb_hdmi_tx is
  constant H_TOTAL : natural := 200;
  constant H_ACT   : natural := 100;
  constant V_TOTAL : natural := 60;
  constant V_ACT   : natural := 40;
  constant PIX_HZ  : natural := 5000000;
  constant LAT     : natural := 14;          -- DLY + 2
  constant FRAMES  : natural := 8;

  signal clk     : std_logic := '0';
  signal running : boolean := true;
  signal r8, g8, b8 : std_logic_vector(7 downto 0) := (others => '0');
  signal de, hs, vs : std_logic := '0';
  signal tick, valid : std_logic := '0';
  signal al, ar : signed(15 downto 0) := (others => '0');
  signal s0, s1, s2 : std_logic_vector(9 downto 0);

  type terc_t is array (0 to 15) of std_logic_vector(9 downto 0);
  constant TERC4 : terc_t := (
    "1010011100", "1001100011", "1011100100", "1011100010",
    "0101110001", "0100011110", "0110001110", "0100111100",
    "1011001100", "0100111001", "0110011100", "1011000110",
    "1010001110", "1001110001", "0101100011", "1011000011");
  type ctl_t is array (0 to 3) of std_logic_vector(9 downto 0);
  constant CTL : ctl_t := ("1101010100", "0010101011", "0101010100", "1010101011");

  function terc_dec(s : std_logic_vector(9 downto 0)) return integer is
  begin
    for i in 0 to 15 loop
      if TERC4(i) = s then return i; end if;
    end loop;
    return -1;
  end function;

  function ctl_dec(s : std_logic_vector(9 downto 0)) return integer is
  begin
    for i in 0 to 3 loop
      if CTL(i) = s then return i; end if;
    end loop;
    return -1;
  end function;

  -- TMDS video symbol to 8 bits
  function tmds_dec(s : std_logic_vector(9 downto 0)) return std_logic_vector is
    variable d : std_logic_vector(7 downto 0);
    variable q : std_logic_vector(7 downto 0);
  begin
    q := s(7 downto 0);
    if s(9) = '1' then q := not q; end if;
    d(0) := q(0);
    for i in 1 to 7 loop
      if s(8) = '1' then
        d(i) := q(i) xor q(i - 1);
      else
        d(i) := not (q(i) xor q(i - 1));
      end if;
    end loop;
    return d;
  end function;

  function bch(d : std_logic_vector; n : natural) return std_logic_vector is
    variable e  : std_logic_vector(7 downto 0) := (others => '0');
    variable fb : std_logic;
  begin
    for i in 0 to n - 1 loop
      fb := e(0) xor d(d'low + i);
      e  := '0' & e(7 downto 1);
      if fb = '1' then e := e xor x"83"; end if;
    end loop;
    return e;
  end function;
begin

  clk <= not clk after 10 ns when running else '0';

  dut : entity work.hdmi_tx
    generic map (H_TOTAL => H_TOTAL, PIX_HZ => PIX_HZ, VIC => 29, ASPECT => 1)
    port map (clk => clk, r8 => r8, g8 => g8, b8 => b8, de => de, hsync => hs,
              vsync => vs, aud_tick => tick, aud_valid => valid, aud_l => al,
              aud_r => ar, sym0 => s0, sym1 => s1, sym2 => s2);

  -- video source: pixel values from a counter
  video : process
    variable n : natural := 0;
  begin
    for f in 1 to FRAMES loop
      for y in 0 to V_TOTAL - 1 loop
        for x in 0 to H_TOTAL - 1 loop
          wait until rising_edge(clk);
          de <= '1' when y < V_ACT and x < H_ACT else '0';
          hs <= '1' when x >= 120 and x < 140 else '0';
          vs <= '1' when y >= 50 and y < 53 else '0';
          n  := (n + 7) mod 256;
          r8 <= std_logic_vector(to_unsigned(n, 8));
          g8 <= std_logic_vector(to_unsigned((n * 3) mod 256, 8));
          b8 <= std_logic_vector(to_unsigned((n * 5 + 1) mod 256, 8));
        end loop;
      end loop;
    end loop;
    running <= false;
    wait;
  end process;

  -- audio source: answers each tick two clocks later
  audio : process
    variable k : natural := 0;
  begin
    wait until rising_edge(clk) and tick = '1';
    wait until rising_edge(clk);
    al <= to_signed(k, 16);
    ar <= to_signed(-k, 16);
    valid <= '1';
    wait until rising_edge(clk);
    valid <= '0';
    k := k + 1;
  end process;

  -- the sink
  sink : process
    type hist_t is array (0 to 31) of std_logic_vector(26 downto 0);
    variable h : hist_t;
    variable hp : natural := 0;
    variable inp : std_logic_vector(26 downto 0);
    variable errors : natural := 0;
    variable t : natural := 0;
    variable c0i, c1i, c2i, t0, t1, t2 : integer;
    variable state : natural := 0;      -- 0 idle, 1 island preamble, 2 guard, 3 data, 4 trailing guard
    variable cnt, vpre, dpre : natural := 0;
    variable px : natural;
    variable hdr : std_logic_vector(31 downto 0);
    type sub_t is array (0 to 3) of std_logic_vector(63 downto 0);
    variable sub : sub_t;
    variable npk, nacr, navi, naif, nnull, naud, nsamp, islands : natural := 0;
    variable next_k : integer := 0;
    variable sum : unsigned(7 downto 0);
    variable l, r : integer;
    variable first_err : boolean := true;
    variable t_first, t_last : natural := 0;

    procedure fail(msg : string) is
    begin
      errors := errors + 1;
      if errors <= 10 then
        report "t=" & integer'image(t) & ": " & msg severity error;
      end if;
    end procedure;
  begin
    loop
      wait until rising_edge(clk) or not running;
      exit when not running;
      t := t + 1;
      -- input history: what went in LAT clocks ago
      h(hp) := vs & hs & de & b8 & g8 & r8;
      inp := h((hp + 32 - LAT) mod 32);
      hp := (hp + 1) mod 32;
      next when t < 2 * H_TOTAL;           -- the first line starts unannounced

      c0i := ctl_dec(s0); c1i := ctl_dec(s1); c2i := ctl_dec(s2);
      t0 := terc_dec(s0); t1 := terc_dec(s1); t2 := terc_dec(s2);

      if inp(24) = '1' then
        -- video
        if state /= 0 then fail("video during an island"); state := 0; end if;
        if vpre /= 10 and vpre /= 11 then
          fail("active video without preamble + guard (" & integer'image(vpre) & ")");
        end if;
        vpre := 11;
        if tmds_dec(s0) /= inp(23 downto 16) or tmds_dec(s1) /= inp(15 downto 8) or
           tmds_dec(s2) /= inp(7 downto 0) then
          fail("video pixel decodes wrong");
        end if;
      elsif s0 = "1011001100" and s1 = "0100110011" and s2 = "1011001100" then
        -- video guard band
        if vpre >= 8 and vpre < 10 then vpre := vpre + 1;
        else fail("video guard band out of place"); end if;
      elsif state = 0 and c1i = 1 and c2i = 0 then
        -- video preamble
        if vpre >= 11 then vpre := 0; end if;
        vpre := vpre + 1;
        if c0i /= to_integer(unsigned(inp(26 downto 25))) then fail("sync wrong in video preamble"); end if;
      elsif c1i = 1 and c2i = 1 then
        -- island preamble
        if state = 0 then state := 1; cnt := 0; end if;
        cnt := cnt + 1;
        if c0i /= to_integer(unsigned(inp(26 downto 25))) then fail("sync wrong in island preamble"); end if;
      elsif s1 = "0100110011" and s2 = "0100110011" then
        -- data island guard band
        if t0 /= 12 + to_integer(unsigned(inp(26 downto 25))) then fail("island guard: channel 0 wrong"); end if;
        if state = 1 then
          if cnt /= 8 then fail("island preamble of " & integer'image(cnt) & " pixels"); end if;
          state := 2; cnt := 1;
        elsif state = 2 then
          cnt := cnt + 1;
          state := 3; cnt := 0; px := 0;
        elsif state = 3 then
          if px /= 0 or npk mod 2 /= 0 then fail("island ends inside a packet or after an odd count"); end if;
          state := 4; cnt := 1;
        elsif state = 4 then
          state := 0;
          islands := islands + 1;
        else
          fail("island guard band out of place");
        end if;
      elsif state = 3 and t0 >= 0 and t1 >= 0 and t2 >= 0 then
        -- packet data
        if t0 mod 4 /= to_integer(unsigned(inp(26 downto 25))) then fail("sync wrong in island"); end if;
        if t0 / 8 /= 1 then fail("channel 0 bit 3 not 1"); end if;
        hdr(px) := std_logic(to_unsigned(t0, 4)(2));
        for k in 0 to 3 loop
          sub(k)(2 * px)     := std_logic(to_unsigned(t1, 4)(k));
          sub(k)(2 * px + 1) := std_logic(to_unsigned(t2, 4)(k));
        end loop;
        px := px + 1;
        if px = 32 then
          px := 0;
          npk := npk + 1;
          if bch(hdr(23 downto 0), 24) /= hdr(31 downto 24) then fail("header BCH wrong"); end if;
          for k in 0 to 3 loop
            if bch(sub(k)(55 downto 0), 56) /= sub(k)(63 downto 56) then
              fail("subpacket " & integer'image(k) & " BCH wrong");
            end if;
          end loop;
          case hdr(7 downto 0) is
            when x"00" => nnull := nnull + 1;
            when x"01" =>
              nacr := nacr + 1;
              -- N = 12288 (0x03000), CTS = 10000 (0x02710)
              if sub(0)(31 downto 8) /= x"102700" or sub(0)(55 downto 32) /= x"003000" then
                fail("ACR N/CTS wrong: " & to_hstring(sub(0)(55 downto 0)));
              end if;
            when x"82" | x"84" =>
              if hdr(7 downto 0) = x"82" then navi := navi + 1; else naif := naif + 1; end if;
              sum := unsigned(hdr(7 downto 0)) + unsigned(hdr(15 downto 8)) + unsigned(hdr(23 downto 16));
              for k in 0 to 3 loop
                for b in 0 to 6 loop
                  sum := sum + unsigned(sub(k)(8 * b + 7 downto 8 * b));
                end loop;
              end loop;
              if sum /= 0 then fail("InfoFrame checksum wrong"); end if;
              if hdr(7 downto 0) = x"82" and sub(0)(39 downto 32) /= x"1D" then fail("AVI VIC not 29"); end if;
            when x"02" =>
              naud := naud + 1;
              for k in 0 to 3 loop
                if hdr(8 + k) = '1' then
                  l := to_integer(signed(sub(k)(23 downto 8)));
                  r := to_integer(signed(sub(k)(47 downto 32)));
                  if nsamp = 0 then
                    next_k := l;                -- samples before the first line are dropped
                  end if;
                  if l /= next_k or r /= -next_k then
                    fail("audio sample " & integer'image(next_k) & " came as " &
                         integer'image(l) & "/" & integer'image(r));
                    next_k := l;
                  end if;
                  if nsamp = 0 then t_first := t; end if;
                  t_last := t;
                  next_k := next_k + 1;
                  nsamp := nsamp + 1;
                end if;
              end loop;
            when others => fail("unknown packet type " & to_hstring(hdr(7 downto 0)));
          end case;
        end if;
      else
        -- plain control period
        if state /= 0 then fail("unexpected symbol in island state " & integer'image(state)); state := 0; end if;
        if c0i /= to_integer(unsigned(inp(26 downto 25))) or c1i /= 0 or c2i /= 0 then
          fail("control symbol wrong");
        end if;
        if vpre < 11 then vpre := 0; end if;
        if vpre = 11 then vpre := 0; end if;
      end if;
    end loop;

    report "islands " & integer'image(islands) & ", packets " & integer'image(npk) &
           ": null " & integer'image(nnull) & ", ACR " & integer'image(nacr) &
           ", AVI " & integer'image(navi) & ", audio InfoFrame " & integer'image(naif) &
           ", audio " & integer'image(naud) & " with " & integer'image(nsamp) & " samples";
    if islands < (FRAMES - 1) * V_TOTAL then fail("too few islands"); end if;
    if navi < FRAMES - 1 or navi > FRAMES + 1 or naif < FRAMES - 1 or naif > FRAMES + 1 then
      fail("InfoFrames not once per frame");
    end if;
    -- 48 kHz: samples / time
    if nsamp < 100 or abs (real(nsamp - 1) * real(PIX_HZ) / real(t_last - t_first) - 48000.0) > 1500.0 then
      fail("audio rate wrong: " & integer'image(nsamp) & " samples in " &
           integer'image(t_last - t_first) & " clocks");
    end if;
    if errors = 0 then
      report "TEST PASSED: hdmi_tx";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
