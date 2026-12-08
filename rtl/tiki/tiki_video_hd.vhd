-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_video_hd.vhd  -  Tiki-100 picture for HDMI / VGA monitors
--
-- Draws the Tiki-100 graphics straight from graphics RAM (the external read
-- port of tiki_video) at a modern video timing, instead of converting the
-- 15 kHz signal. Graphics RAM works as the frame buffer. The design runs on
-- clk = the pixel clock. The timing is set by generics:
--
--   * Default: 1440 x 576 at 50 Hz (CEA-861 mode 29, 54 MHz; the sync is
--     negative on the wire, so the top level inverts hsync/vsync). This is
--     the 576-line timing the Next itself and its other cores use on HDMI,
--     with twice as many pixels per line, so monitors scale it to the whole
--     screen. The Tiki picture (1024 x 256) sits in the middle, every line
--     exactly twice (PIC_LINES = 512): 208 border pixels left and right,
--     32 lines above and below.
--   * 1280 x 720 at 50 Hz (CEA-861 mode 19, 74.25 MHz, positive sync):
--     H_VIS 1280, H_FP 440, H_SYNC 40, H_TOTAL 1980, V_VIS 720, V_FP 5,
--     V_SYNC 5, V_TOTAL 750, X0 128. Tested on the Next first, but some
--     monitors show 720p pixel for pixel in the middle of a 1080p panel
--     instead of scaling it up, so the picture came out small.
--   * The Tiki picture is shown 1:1 horizontally from X0 and stretched to
--     PIC_LINES output lines, centred vertically. The border is black.
--     PIC_LINES need not be a multiple of 256: the Tiki line is
--     floor((y - Y0) * 256 / PIC_LINES), so e.g. 720 gives 2 or 3 output
--     lines per Tiki line with no drift.
--   * FRAME = true draws a white 1-pixel outline over the outermost pixels
--     of the picture area, to check size and position on a monitor (a
--     monitor that overscans cuts the outline off at those edges).
--   * The dots are made exactly as in tiki_video: 16-bit word shifted out LSB
--     first, TEST bit at bit 15, hold register latching the 4 lowest bits at
--     the mode's rate, palette lookup. tb_tiki_video_hd checks this dot for
--     dot against tiki_video.
--   * Palette, mode register and scroll come from tiki_video's line
--     registers: for each Tiki line the values it was drawn with. So palette
--     changes from line to line (raster bars), mode changes and split
--     scrolling show on the right lines, although the output frame is not
--     locked to the Tiki frame. A change made in the middle of a line shows
--     from the next line. Where the output passes the Tiki's drawing
--     position, the lines below come from the previous Tiki frame (as the
--     graphics RAM does).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_video_hd is
  generic (
    H_VIS   : natural := 1440;
    H_FP    : natural := 24;
    H_SYNC  : natural := 128;
    H_TOTAL : natural := 1728;
    V_VIS   : natural := 576;
    V_FP    : natural := 5;
    V_SYNC  : natural := 5;
    V_TOTAL : natural := 625;
    X0        : natural := 208;   -- left edge of the Tiki picture
    PIC_LINES : natural := 512;   -- output lines for the 256 Tiki lines (256..V_VIS)
    FRAME     : boolean := false  -- white 1-pixel outline on the picture edge
  );
  port (
    clk       : in  std_logic;                      -- pixel clock
    reset     : in  std_logic;

    -- graphics RAM (tiki_video external port): line & word, 1 clock latency
    ram_addr  : out std_logic_vector(13 downto 0);
    ram_q     : in  std_logic_vector(15 downto 0);

    -- line registers (tiki_video ext_line / ext_regs), 1 clock latency
    line_addr : out std_logic_vector(7 downto 0);
    line_regs : in  std_logic_vector(143 downto 0);

    -- video out
    rgb       : out std_logic_vector(7 downto 0);   -- RRRGGGBB
    de        : out std_logic;
    hsync     : out std_logic;                      -- '1' during sync
    vsync     : out std_logic                       -- '1' during sync
  );
end entity;

architecture rtl of tiki_video_hd is

  type pal_t is array (0 to 15) of std_logic_vector(7 downto 0);

  signal pal_s2    : std_logic_vector(127 downto 0);
  signal mode_s2   : std_logic_vector(7 downto 0);
  signal scroll_s2 : std_logic_vector(7 downto 0);

  constant Y0 : natural := (V_VIS - PIC_LINES) / 2;      -- top edge of the picture

  signal hx : unsigned(10 downto 0) := (others => '0');   -- 0..H_TOTAL-1
  signal vy : unsigned(9 downto 0)  := (others => '0');   -- 0..V_TOTAL-1

  -- Tiki line for the current output line: tline = floor((vy - Y0) * 256 /
  -- PIC_LINES), kept as a counter with remainder frac (no division).
  signal tline : unsigned(7 downto 0) := (others => '0');
  signal frac  : unsigned(10 downto 0) := (others => '0');

  signal sr   : std_logic_vector(15 downto 0) := (others => '0');
  signal idx  : std_logic_vector(3 downto 0)  := (others => '0');
  signal act1 : std_logic := '0';
  signal frm1 : std_logic := '0';
  signal hs1, vs1, de1 : std_logic := '0';

  -- Dot counter d = hx - (X0 - 16): the slot d(9:4) = k is spent loading
  -- word k, which is shown while d(9:4) = k + 1. The Tiki dot number is
  -- t = d - 16, the same as hcnt in tiki_video during the visible part.
  constant D_START : natural := X0 - 16;

begin

  -- the registers of the Tiki line being drawn (tline changes at the end
  -- of the output line before, so they are there long before the picture)
  line_addr <= std_logic_vector(tline);
  pal_s2    <= line_regs(127 downto 0);
  mode_s2   <= line_regs(135 downto 128);
  scroll_s2 <= line_regs(143 downto 136);

  -- RAM address for the word being loaded in this slot
  process (hx, tline, scroll_s2)
    variable d    : unsigned(10 downto 0);
    variable row  : unsigned(7 downto 0);
  begin
    d    := hx - D_START;
    row  := tline + unsigned(scroll_s2);
    ram_addr <= std_logic_vector(row) & std_logic_vector(d(9 downto 4));
  end process;

  process (clk)
    variable d       : unsigned(10 downto 0);
    variable t       : unsigned(10 downto 0);
    variable pic_row : boolean;
    variable in_pic  : boolean;
    variable step    : boolean;
    variable m       : std_logic_vector(1 downto 0);
    variable pal     : pal_t;
    variable nvy     : unsigned(9 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        hx <= (others => '0');
        vy <= (others => '0');
        act1 <= '0';
        de1  <= '0';
        hs1  <= '0';
        vs1  <= '0';
        rgb  <= (others => '0');
        de   <= '0';
        hsync <= '0';
        vsync <= '0';
      else
        -- counters
        if hx = H_TOTAL - 1 then
          hx <= (others => '0');
          if vy = V_TOTAL - 1 then
            nvy := (others => '0');
          else
            nvy := vy + 1;
          end if;
          vy <= nvy;
          -- Tiki line for the next output line
          if nvy = Y0 then
            tline <= (others => '0');
            frac  <= (others => '0');
          elsif nvy > Y0 and nvy < Y0 + PIC_LINES then
            if frac + 256 >= PIC_LINES then
              frac  <= frac + 256 - PIC_LINES;
              tline <= tline + 1;
            else
              frac  <= frac + 256;
            end if;
          end if;
        else
          hx <= hx + 1;
        end if;

        d := hx - D_START;
        t := d - 16;
        pic_row := vy >= Y0 and vy < Y0 + PIC_LINES;

        -- shift register: load at the end of each slot, else shift
        -- (TEST bit = bit 1 of the Tiki word number = t(5))
        if pic_row and hx >= D_START and hx < D_START + 16 + 1024 then
          if d(3 downto 0) = "1111" then
            sr <= ram_q;
          else
            sr <= t(5) & sr(15 downto 1);
          end if;
        end if;

        -- hold register, as in tiki_video
        m := mode_s2(5 downto 4);
        case m is
          when "00"   => step := false;
          when "01"   => step := true;
          when "10"   => step := (t(0) = '0');
          when others => step := (t(1 downto 0) = "00");
        end case;
        in_pic := pic_row and hx >= X0 and hx < X0 + 1024;
        if step and in_pic then
          idx <= sr(3 downto 0);
        end if;

        -- stage 1: visible flags and sync
        if in_pic then act1 <= '1'; else act1 <= '0'; end if;
        -- outline: the outermost pixels of the picture area (drawn over it)
        if FRAME and in_pic and (hx = X0 or hx = X0 + 1023 or
                                 vy = Y0 or vy = Y0 + PIC_LINES - 1) then
          frm1 <= '1';
        else
          frm1 <= '0';
        end if;
        if hx < H_VIS and vy < V_VIS then de1 <= '1'; else de1 <= '0'; end if;
        if hx >= H_VIS + H_FP and hx < H_VIS + H_FP + H_SYNC then hs1 <= '1'; else hs1 <= '0'; end if;
        if vy >= V_VIS + V_FP and vy < V_VIS + V_FP + V_SYNC then vs1 <= '1'; else vs1 <= '0'; end if;

        -- stage 2: palette lookup
        for i in 0 to 15 loop
          pal(i) := pal_s2(8 * i + 7 downto 8 * i);
        end loop;
        if frm1 = '1' then
          rgb <= (others => '1');
        elsif act1 = '1' then
          rgb <= pal(to_integer(unsigned(idx)));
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
