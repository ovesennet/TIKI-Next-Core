-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_video_hd.vhd  -  Tiki-100 picture for HDMI / VGA monitors
--
-- A line doubler locked to the Tiki's frame. tiki_video keeps the last two
-- lines of its own output (the dots as the real machine's beam draws them,
-- after the palette) in a line buffer; this module shows each Tiki line
-- twice, one Tiki line (64 us) after it was drawn, at 1440 x 576, 50 Hz
-- (CEA-861 mode 29 timing; the sync is negative on the wire, so the top
-- level inverts hsync/vsync). The design runs on clk = the pixel clock.
--
--   * The Tiki picture (1024 x 256) sits in the middle, every line twice:
--     X0 = 208 border pixels left and right, Y0 = 32 lines above and below.
--   * Locked frame: a line of H_TOTAL pixels must last exactly half a Tiki
--     line (32 us) and the frame V_TOTAL = 624 lines (2 x 312), so the
--     output frame lasts exactly one Tiki frame. On the KS3 the pixel clock
--     is 54.0625 MHz and H_TOTAL = 1730 (both clocks come from the same
--     oscillator, so they never drift). sync is a toggle from the Tiki
--     side at the first dot of Tiki line 0; when it comes, the output must
--     be at the start of line Y0 - 2, so that line Y0 starts one Tiki line
--     after Tiki line 0 did. If it is not (start-up, or the Tiki was
--     reset), the counters jump there; once locked they stay locked, and the
--     check allows +-3 pixels for the clock crossing.
--   * Because the dots come from the Tiki's own output, everything the real
--     machine shows comes out the same: palette changes per line or in the
--     middle of a line, mode changes, scroll, and programs that draw or
--     clear graphics RAM right behind the beam. (A picture drawn from a copy
--     of graphics RAM on its own timing would drift against the beam, and
--     such a demo would show a black band moving across its picture.)
--   * FRAME = true draws a white 1-pixel outline over the outermost pixels
--     of the picture area, to check size and position on a monitor.
--   * Line buffer address: Tiki line bit 0 & dot (0-1023), 1 clock latency.
--     Before lock, or without a Tiki, it shows whatever the buffer holds.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_video_hd is
  generic (
    H_VIS   : natural := 1440;
    H_FP    : natural := 24;
    H_SYNC  : natural := 128;
    H_TOTAL : natural := 1730;    -- 32 us at 54.0625 MHz
    V_VIS   : natural := 576;
    V_FP    : natural := 5;
    V_SYNC  : natural := 5;
    V_TOTAL : natural := 624;     -- 2 x 312 Tiki lines
    X0      : natural := 208;     -- left edge of the Tiki picture
    FRAME   : boolean := false    -- white 1-pixel outline on the picture edge
  );
  port (
    clk       : in  std_logic;                      -- pixel clock
    reset     : in  std_logic;

    -- tiki_video's line buffer and frame sync (toggle, other clock domain)
    buf_addr  : out std_logic_vector(10 downto 0);
    buf_q     : in  std_logic_vector(7 downto 0);
    sync      : in  std_logic;

    -- video out
    rgb       : out std_logic_vector(7 downto 0);   -- RRRGGGBB
    de        : out std_logic;
    hsync     : out std_logic;                      -- '1' during sync
    vsync     : out std_logic;                      -- '1' during sync
    locked    : out std_logic                       -- the last check was in place
  );
end entity;

architecture rtl of tiki_video_hd is

  constant Y0     : natural := (V_VIS - 512) / 2;    -- top edge of the picture
  constant LOCK_Y : natural := Y0 - 2;

  signal hx : unsigned(10 downto 0) := (others => '0');   -- 0..H_TOTAL-1
  signal vy : unsigned(9 downto 0)  := (others => '0');   -- 0..V_TOTAL-1

  signal sync_s : std_logic_vector(2 downto 0) := (others => '0');
  signal lock_r : std_logic := '0';

  signal act1, frm1 : std_logic := '0';
  signal hs1, vs1, de1 : std_logic := '0';

begin

  locked <= lock_r;

  -- line buffer address: bit 1 of (vy - Y0) is bit 0 of the Tiki line
  process (hx, vy)
    variable dy : unsigned(9 downto 0);
    variable dx : unsigned(10 downto 0);
  begin
    dy := vy - Y0;
    dx := hx - X0;
    buf_addr <= dy(1) & std_logic_vector(dx(9 downto 0));
  end process;

  process (clk)
    variable in_pic : boolean;
    variable near   : boolean;
  begin
    if rising_edge(clk) then
      sync_s <= sync_s(1 downto 0) & sync;
      if reset = '1' then
        hx <= (others => '0');
        vy <= (others => '0');
        act1 <= '0';
        frm1 <= '0';
        de1  <= '0';
        hs1  <= '0';
        vs1  <= '0';
        rgb  <= (others => '0');
        de   <= '0';
        hsync <= '0';
        vsync <= '0';
        lock_r <= '0';
      else
        -- counters, with the frame lock
        near := (vy = LOCK_Y and hx <= 3) or
                (vy = LOCK_Y - 1 and hx >= H_TOTAL - 3);
        if sync_s(2) /= sync_s(1) and not near then
          hx <= to_unsigned(1, hx'length);
          vy <= to_unsigned(LOCK_Y, vy'length);
          lock_r <= '0';
        else
          if sync_s(2) /= sync_s(1) then
            lock_r <= '1';
          end if;
          if hx = H_TOTAL - 1 then
            hx <= (others => '0');
            if vy = V_TOTAL - 1 then
              vy <= (others => '0');
            else
              vy <= vy + 1;
            end if;
          else
            hx <= hx + 1;
          end if;
        end if;

        -- stage 1: the buffer is read; flags and sync
        in_pic := vy >= Y0 and vy < Y0 + 512 and hx >= X0 and hx < X0 + 1024;
        if in_pic then act1 <= '1'; else act1 <= '0'; end if;
        if FRAME and in_pic and (hx = X0 or hx = X0 + 1023 or
                                 vy = Y0 or vy = Y0 + 511) then
          frm1 <= '1';
        else
          frm1 <= '0';
        end if;
        if hx < H_VIS and vy < V_VIS then de1 <= '1'; else de1 <= '0'; end if;
        if hx >= H_VIS + H_FP and hx < H_VIS + H_FP + H_SYNC then hs1 <= '1'; else hs1 <= '0'; end if;
        if vy >= V_VIS + V_FP and vy < V_VIS + V_FP + V_SYNC then vs1 <= '1'; else vs1 <= '0'; end if;

        -- stage 2: out
        if frm1 = '1' then
          rgb <= (others => '1');
        elsif act1 = '1' then
          rgb <= buf_q;
        else
          rgb <= (others => '0');
        end if;
        de    <= de1;
        hsync <= hs1;
        vsync <= vs1;
      end if;
    end if;
  end process;

end architecture;
