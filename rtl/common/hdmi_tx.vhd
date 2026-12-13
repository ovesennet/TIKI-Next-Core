-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- hdmi_tx.vhd  -  HDMI symbols: video with data islands carrying audio
--
-- Makes the three 10-bit TMDS channel symbols (0 = blue, 1 = green, 2 = red)
-- for an HDMI sink, written from the HDMI 1.4 rules:
--   * video data periods (tmds_encoder), preceded by an 8-pixel video
--     preamble (CTL0 = 1) and a 2-pixel video guard band
--   * after each line's active video, one data island of two packets:
--     4 control pixels, 8-pixel preamble (CTL0 = CTL2 = 1), 2-pixel guard
--     band, 2 x 32 packet pixels (TERC4 coded), 2-pixel guard band
--   * packets: slot 0 carries the waiting audio samples (an audio sample
--     packet, up to 4 stereo samples) or a null packet; slot 1 carries the
--     AVI InfoFrame and the audio InfoFrame once per frame, else an audio
--     clock regeneration packet
--   * each packet: header (3 bytes + BCH parity) on channel 0 bit 2, four
--     subpackets (7 bytes + BCH parity) two bits per pixel on channels 1 and
--     2; channel 0 bits 1-0 keep carrying vsync and hsync
--
-- Audio: 48 kHz two-channel L-PCM, 16 bits. aud_tick is a one-clock strobe
-- at 48 kHz (from PIX_HZ); answer it (now or a few clocks later) with
-- aud_valid and a sample pair. Up to 4 samples wait for the next line.
-- Audio clock regeneration: N = 12288, CTS = PIX_HZ / 500 (exact when PIX_HZ
-- is a multiple of 500; 108125 at 54.0625 MHz).
--
-- AVI InfoFrame: RGB, full range (Q = 2), picture aspect ASPECT, video code
-- VIC, no pixel repetition.
--
-- The input video is delayed DLY pixels inside, so the preamble can be sent
-- before active video starts. The data island starts 4 pixels after active
-- video ends; the blanking must be at least 92 pixels wide. hsync / vsync
-- are the levels as they should appear on the wire. The line length H_TOTAL
-- is needed for the lines without active video (vertical blanking); islands
-- start after the first active line has been seen.
--
-- Bit 3 of channel 0 in a data island is always 1, as in hdl-util/hdmi
-- (which works with many sinks). Symbol bit 0 is sent first. Total
-- latency: DLY + 2 clocks from the input to the symbols.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity hdmi_tx is
  generic (
    H_TOTAL : natural := 1728;
    PIX_HZ  : natural := 54062500;
    VIC     : natural := 29;
    ASPECT  : natural := 1             -- 1 = 4:3, 2 = 16:9
  );
  port (
    clk       : in  std_logic;         -- pixel clock
    r8, g8, b8 : in  std_logic_vector(7 downto 0);
    de        : in  std_logic;
    hsync     : in  std_logic;
    vsync     : in  std_logic;

    aud_tick  : out std_logic;         -- 48 kHz
    aud_valid : in  std_logic;
    aud_l     : in  signed(15 downto 0);
    aud_r     : in  signed(15 downto 0);

    sym0, sym1, sym2 : out std_logic_vector(9 downto 0)
  );
end entity;

architecture rtl of hdmi_tx is

  constant DLY : natural := 12;

  type byte_array is array (natural range <>) of std_logic_vector(7 downto 0);
  type sub_array  is array (0 to 3) of std_logic_vector(63 downto 0);

  -----------------------------------------------------------------------------
  -- BCH parity, as HDMI uses it: bits in LSB first;
  -- e = (e >> 1) xor (83 when e(0) xor bit)
  -----------------------------------------------------------------------------
  function bch(d : std_logic_vector; n : natural) return std_logic_vector is
    variable e  : std_logic_vector(7 downto 0) := (others => '0');
    variable fb : std_logic;
  begin
    for i in 0 to n - 1 loop
      fb := e(0) xor d(d'low + i);
      e  := '0' & e(7 downto 1);
      if fb = '1' then
        e := e xor x"83";
      end if;
    end loop;
    return e;
  end function;

  function header_word(h : byte_array(0 to 2)) return std_logic_vector is
    variable v : std_logic_vector(23 downto 0);
  begin
    v := h(2) & h(1) & h(0);
    return bch(v, 24) & v;
  end function;

  function sub_word(b : byte_array(0 to 6)) return std_logic_vector is
    variable v : std_logic_vector(55 downto 0);
  begin
    v := b(6) & b(5) & b(4) & b(3) & b(2) & b(1) & b(0);
    return bch(v, 56) & v;
  end function;

  -- InfoFrame: checksum in PB0 so that header + all bytes add up to 0
  function infoframe(h : byte_array(0 to 2); pb : byte_array) return byte_array is
    variable r : byte_array(0 to 27) := (others => x"00");
    variable s : unsigned(7 downto 0) := (others => '0');
  begin
    for i in 0 to 2 loop
      s := s + unsigned(h(i));
    end loop;
    for i in pb'range loop
      r(i - pb'low + 1) := pb(i);
      s := s + unsigned(pb(i));
    end loop;
    r(0) := std_logic_vector(0 - s);
    return r;
  end function;

  constant AVI_H : byte_array(0 to 2) := (x"82", x"02", x"0D");
  constant AVI_PB : byte_array(1 to 13) := (
    x"10",                                          -- RGB, active format present
    std_logic_vector(to_unsigned(ASPECT * 16 + 8, 8)), -- aspect, active = picture
    x"08",                                          -- full range RGB
    std_logic_vector(to_unsigned(VIC, 8)),
    x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00");
  constant AIF_H : byte_array(0 to 2) := (x"84", x"01", x"0A");
  constant AIF_PB : byte_array(1 to 10) := (
    x"01",                                          -- 2 channels, coding from the stream
    x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00", x"00");
  constant AVI_B : byte_array(0 to 27) := infoframe(AVI_H, AVI_PB);
  constant AIF_B : byte_array(0 to 27) := infoframe(AIF_H, AIF_PB);

  constant N_ACR : natural := 12288;
  constant CTS   : natural := PIX_HZ / 500;
  constant N_V   : std_logic_vector(19 downto 0) := std_logic_vector(to_unsigned(N_ACR, 20));
  constant CTS_V : std_logic_vector(19 downto 0) := std_logic_vector(to_unsigned(CTS, 20));
  constant CTS_HI : std_logic_vector(7 downto 0) := "0000" & CTS_V(19 downto 16);
  constant N_HI   : std_logic_vector(7 downto 0) := "0000" & N_V(19 downto 16);
  constant ACR_SUB : byte_array(0 to 6) := (
    x"00", CTS_HI, CTS_V(15 downto 8), CTS_V(7 downto 0),
    N_HI, N_V(15 downto 8), N_V(7 downto 0));

  function infoframe_sub(b : byte_array(0 to 27); k : natural) return std_logic_vector is
  begin
    return sub_word(b(7 * k to 7 * k + 6));
  end function;

  constant AVI_HDR : std_logic_vector(31 downto 0) := header_word(AVI_H);
  constant AIF_HDR : std_logic_vector(31 downto 0) := header_word(AIF_H);
  constant ACR_HDR : std_logic_vector(31 downto 0) := header_word((x"01", x"00", x"00"));
  constant ACR_SW  : std_logic_vector(63 downto 0) := sub_word(ACR_SUB);
  constant AVI_SW  : sub_array := (infoframe_sub(AVI_B, 0), infoframe_sub(AVI_B, 1),
                                   infoframe_sub(AVI_B, 2), infoframe_sub(AVI_B, 3));
  constant AIF_SW  : sub_array := (infoframe_sub(AIF_B, 0), infoframe_sub(AIF_B, 1),
                                   infoframe_sub(AIF_B, 2), infoframe_sub(AIF_B, 3));

  -- TERC4 (data island) symbols
  type terc_t is array (0 to 15) of std_logic_vector(9 downto 0);
  constant TERC4 : terc_t := (
    "1010011100", "1001100011", "1011100100", "1011100010",
    "0101110001", "0100011110", "0110001110", "0100111100",
    "1011001100", "0100111001", "0110011100", "1011000110",
    "1010001110", "1001110001", "0101100011", "1011000011");
  constant VGUARD_02 : std_logic_vector(9 downto 0) := "1011001100";
  constant GUARD_1   : std_logic_vector(9 downto 0) := "0100110011";  -- also data guard, ch 1 and 2

  -- the delayed video
  type dly_t is array (0 to DLY - 1) of std_logic_vector(26 downto 0);
  signal dline : dly_t := (others => (others => '0'));
  signal vd  : std_logic_vector(26 downto 0);
  signal d_r, d_g, d_b : std_logic_vector(7 downto 0);
  signal d_de, d_hs, d_vs : std_logic;
  signal d_de_prev : std_logic := '0';
  signal de_prev   : std_logic := '0';
  signal vs_prev   : std_logic := '0';

  signal rise_cnt : natural range 0 to 15 := 15;   -- clocks since de (not delayed) rose
  signal hc       : natural range 0 to H_TOTAL - 1 := 0;  -- since the delayed de fell
  signal locked   : std_logic := '0';

  -- modes
  constant M_CTRL   : natural := 0;
  constant M_VIDEO  : natural := 1;
  constant M_VPRE   : natural := 2;
  constant M_VGUARD : natural := 3;
  constant M_DPRE   : natural := 4;
  constant M_DGUARD : natural := 5;
  constant M_DATA   : natural := 6;

  -- packet being sent
  signal p_hdr : std_logic_vector(31 downto 0) := (others => '0');
  signal p_sub : sub_array := (others => (others => '0'));

  -- InfoFrames due this frame
  signal avi_due, aif_due : std_logic := '0';

  -- audio
  signal acc      : natural range 0 to PIX_HZ + 48000 := 0;
  type samp_t is array (0 to 3) of signed(15 downto 0);
  signal f_l, f_r : samp_t := (others => (others => '0'));
  signal f_n      : natural range 0 to 4 := 0;
  signal frame    : natural range 0 to 191 := 0;    -- IEC 60958 frame number

  -- encoder inputs and outputs
  signal c0, c1, c2   : std_logic_vector(1 downto 0);
  signal enc_de       : std_logic;
  signal e0, e1, e2   : std_logic_vector(9 downto 0);
  signal mode_q, mode_q2 : natural range 0 to 6 := M_CTRL;
  signal o0, o1, o2   : std_logic_vector(9 downto 0) := (others => '0');
  signal o0q, o1q, o2q : std_logic_vector(9 downto 0) := (others => '0');
  signal d_r_q, d_g_q, d_b_q : std_logic_vector(7 downto 0) := (others => '0');

  -- subpacket for an audio sample, with V = U = 0 and the channel status bit
  function sample_sub(l, r : signed(15 downto 0); fr : natural) return std_logic_vector is
    variable sl, sr : std_logic_vector(23 downto 0);
    variable cl, cr, pl, pr : std_logic;
    variable v : std_logic_vector(55 downto 0);
  begin
    sl := std_logic_vector(l) & x"00";
    sr := std_logic_vector(r) & x"00";
    -- channel status: bits 20/21 channel 1/2 (left/right), bit 25 48 kHz
    cl := '0';
    cr := '0';
    if fr = 20 then cl := '1'; end if;
    if fr = 21 then cr := '1'; end if;
    if fr = 25 then cl := '1'; cr := '1'; end if;
    pl := cl;
    pr := cr;
    for i in 0 to 23 loop
      pl := pl xor sl(i);
      pr := pr xor sr(i);
    end loop;
    v := pr & cr & '0' & '0' & pl & cl & '0' & '0' & sr & sl;
    return bch(v, 56) & v;
  end function;

begin

  ---------------------------------------------------------------------------
  -- 48 kHz
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      aud_tick <= '0';
      if acc + 48000 >= PIX_HZ then
        acc      <= acc + 48000 - PIX_HZ;
        aud_tick <= '1';
      else
        acc <= acc + 48000;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- delay line and counters
  ---------------------------------------------------------------------------
  vd   <= dline(DLY - 1);
  d_r  <= vd(7 downto 0);
  d_g  <= vd(15 downto 8);
  d_b  <= vd(23 downto 16);
  d_de <= vd(24);
  d_hs <= vd(25);
  d_vs <= vd(26);

  process (clk)
    variable mode : natural range 0 to 6;
    variable k, px : natural;
    variable hdr_b : byte_array(0 to 2);
    variable n : natural range 0 to 4;
  begin
    if rising_edge(clk) then
      dline(0) <= vsync & hsync & de & b8 & g8 & r8;
      for i in 1 to DLY - 1 loop
        dline(i) <= dline(i - 1);
      end loop;

      -- lookahead for the video preamble
      de_prev <= de;
      if de = '1' and de_prev = '0' then
        rise_cnt <= 0;
      elsif rise_cnt /= 15 then
        rise_cnt <= rise_cnt + 1;
      end if;

      -- line position, from the end of active video (delayed)
      d_de_prev <= d_de;
      if d_de = '0' and d_de_prev = '1' then
        hc     <= 1;
        locked <= '1';
      elsif hc = H_TOTAL - 1 then
        hc <= 0;
      else
        hc <= hc + 1;
      end if;

      -- the mode of this pixel (hc is the pixel count since the delayed de
      -- fell, counting this pixel as 0 on the first blank one)
      if d_de = '1' then
        mode := M_VIDEO;
      elsif rise_cnt >= 9 and rise_cnt <= 10 then   -- the delayed de rises at 11
        mode := M_VGUARD;
      elsif rise_cnt >= 1 and rise_cnt <= 8 then
        mode := M_VPRE;
      elsif locked = '0' or (d_de_prev = '1') then
        mode := M_CTRL;
      elsif hc >= 4 and hc <= 11 then
        mode := M_DPRE;
      elsif hc = 12 or hc = 13 or hc = 78 or hc = 79 then
        mode := M_DGUARD;
      elsif hc >= 14 and hc <= 77 then
        mode := M_DATA;
      else
        mode := M_CTRL;
      end if;

      -- control symbols through the encoders (they also reset the disparity)
      c0 <= d_vs & d_hs;
      c1 <= "00";
      c2 <= "00";
      if mode = M_VPRE then
        c1 <= "01";
      elsif mode = M_DPRE then
        c1 <= "01";
        c2 <= "01";
      end if;
      enc_de <= '0';
      if mode = M_VIDEO then
        enc_de <= '1';
      end if;
      mode_q  <= mode;
      d_r_q   <= d_r;
      d_g_q   <= d_g;
      d_b_q   <= d_b;
      -- the encoders take one more clock: line the island symbols up
      mode_q2 <= mode_q;
      o0q     <= o0;
      o1q     <= o1;
      o2q     <= o2;

      -- island symbols for this pixel
      if mode = M_DATA then
        px := (hc - 14) mod 32;
        o0 <= TERC4(to_integer(unsigned'('1' & p_hdr(px) & d_vs & d_hs)));
        o1 <= TERC4(to_integer(unsigned'(p_sub(3)(2 * px) & p_sub(2)(2 * px) &
                                        p_sub(1)(2 * px) & p_sub(0)(2 * px))));
        o2 <= TERC4(to_integer(unsigned'(p_sub(3)(2 * px + 1) & p_sub(2)(2 * px + 1) &
                                        p_sub(1)(2 * px + 1) & p_sub(0)(2 * px + 1))));
      elsif mode = M_DGUARD then
        o0 <= TERC4(to_integer(unsigned'("11" & d_vs & d_hs)));
        o1 <= GUARD_1;
        o2 <= GUARD_1;
      elsif mode = M_VGUARD then
        o0 <= VGUARD_02;
        o1 <= GUARD_1;
        o2 <= VGUARD_02;
      end if;

      -- InfoFrames once per frame, from a rising vsync edge (either
      -- polarity: one edge per frame is all that matters)
      vs_prev <= d_vs;
      if d_vs = '1' and vs_prev = '0' then
        avi_due <= '1';
        aif_due <= '1';
      end if;

      -- audio samples in
      n := f_n;

      -- the next packet, loaded on the pixel before its slot
      if hc = 13 then                                -- slot 0: audio or null
        if n = 0 then
          p_hdr <= header_word((x"00", x"00", x"00"));
          p_sub <= (others => (others => '0'));
        else
          hdr_b(0) := x"02";
          hdr_b(1) := (others => '0');
          hdr_b(2) := (others => '0');
          for i in 0 to 3 loop
            if i < n then
              hdr_b(1)(i) := '1';
              if (frame + i) mod 192 = 0 then
                hdr_b(2)(4 + i) := '1';             -- start of a channel status block
              end if;
              p_sub(i) <= sample_sub(f_l(i), f_r(i), (frame + i) mod 192);
            else
              p_sub(i) <= (others => '0');
            end if;
          end loop;
          p_hdr <= header_word(hdr_b);
          frame <= (frame + n) mod 192;
          n := 0;
        end if;
      elsif hc = 45 then                             -- slot 1
        if avi_due = '1' then
          avi_due <= '0';
          p_hdr <= AVI_HDR;
          p_sub <= AVI_SW;
        elsif aif_due = '1' then
          aif_due <= '0';
          p_hdr <= AIF_HDR;
          p_sub <= AIF_SW;
        else
          p_hdr <= ACR_HDR;
          p_sub <= (others => ACR_SW);
        end if;
      end if;

      if aud_valid = '1' and n < 4 then
        f_l(n) <= aud_l;
        f_r(n) <= aud_r;
        n := n + 1;
      end if;
      f_n <= n;
    end if;
  end process;

  enc_b : entity work.tmds_encoder
    port map (clk => clk, de => enc_de, d => d_b_q, c => c0, q => e0);
  enc_g : entity work.tmds_encoder
    port map (clk => clk, de => enc_de, d => d_g_q, c => c1, q => e1);
  enc_r : entity work.tmds_encoder
    port map (clk => clk, de => enc_de, d => d_r_q, c => c2, q => e2);

  with mode_q2 select sym0 <=
    o0q when M_DATA | M_DGUARD | M_VGUARD,
    e0  when others;
  with mode_q2 select sym1 <=
    o1q when M_DATA | M_DGUARD | M_VGUARD,
    e1  when others;
  with mode_q2 select sym2 <=
    o2q when M_DATA | M_DGUARD | M_VGUARD,
    e2  when others;

end architecture;
