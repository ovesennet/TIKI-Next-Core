-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki_video_hd.vhd  -  Self-checking testbench for tiki_video_hd
--
-- tiki_video (20 MHz, with the external read port) holds graphics RAM and the
-- registers. tiki_video_hd draws from it on its own pixel clock.
--
-- Generic FMT picks the output format: 576 = 1440 x 576 (54 MHz, the KS3
-- setting) or 720 = 1280 x 720 (74.25 MHz).
--
-- Same set-up as tb_tiki_video (test palette loaded through the registers,
-- colour bars + pseudo-random bytes in graphics RAM). Then whole 1280 x 720
-- frames are captured in each mode, and every pixel is compared with the
-- MAME-based reference model:
--   * inside the picture (X0..X0+1023, Y0..Y0+PIC_LINES-1): the Tiki dot
--     (x - X0, floor((y - Y0) * 256 / PIC_LINES))
--   * outside: black
-- The generic PIC_LINES (e.g. 512 = every line twice, 720 = fill a 720p
-- frame) is passed on to the DUT; run_tb_video_hd.ps1 runs several set-ups. With FRAME = true
-- the outermost picture pixels must be white (x"FF") instead.
-- Modes 11, 01 and 10, mode 11 again with scroll = 37, and mode 00 (hold,
-- the whole picture a single colour). The 16-colour frame is also written to
-- tiki<FMT>_<PIC_LINES>[_frame]_16c.ppm.
-- Last, raster bars: in mode 11 a process writes the colour register on
-- every Tiki line (at HSYNC, palette entry 0 rewritten at each line end),
-- so entry 0 has another colour on each line; the output must show each
-- line with its own colour (tiki_video's line registers).
--
-- Run with sim/run_tb_video_hd.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_tiki_video_hd is
  generic (
    FMT       : natural := 576;   -- 576 or 720
    PIC_LINES : natural := 512;
    FRAME     : boolean := false
  );
end entity;

architecture sim of tb_tiki_video_hd is

  function sel(a576, a720 : natural) return natural is
  begin
    if FMT = 720 then return a720; else return a576; end if;
  end function;

  constant W       : natural := sel(1440, 1280);
  constant H       : natural := sel(576, 720);
  constant X0      : natural := sel(208, 128);
  constant Y0      : natural := (H - PIC_LINES) / 2;
  constant HD_HALF : time    := sel(9259, 6734) * 1 ps;   -- 54 / 74.25 MHz

  signal clk      : std_logic := '0';    -- Tiki, 20 MHz
  signal clk_hd   : std_logic := '0';    -- pixel clock
  signal running  : boolean := true;
  signal reset    : std_logic := '1';

  signal cpu_addr : std_logic_vector(14 downto 0) := (others => '0');
  signal cpu_din  : std_logic_vector(7 downto 0)  := (others => '0');
  signal cpu_dout : std_logic_vector(7 downto 0);
  signal cpu_we   : std_logic := '0';
  signal io_addr  : std_logic_vector(4 downto 0);
  signal io_din   : std_logic_vector(7 downto 0);
  signal io_wr    : std_logic;
  signal s_addr   : std_logic_vector(4 downto 0) := (others => '0');
  signal s_din    : std_logic_vector(7 downto 0) := (others => '0');
  signal s_wr     : std_logic := '0';
  signal r_din    : std_logic_vector(7 downto 0) := (others => '0');
  signal r_wr     : std_logic := '0';
  signal raster   : std_logic := '0';
  signal t_hsync_n : std_logic;
  signal scroll   : std_logic_vector(7 downto 0) := (others => '0');

  signal ext_addr : std_logic_vector(13 downto 0);
  signal ext_q    : std_logic_vector(15 downto 0);
  signal ext_line : std_logic_vector(7 downto 0);
  signal ext_regs : std_logic_vector(143 downto 0);

  signal rgb      : std_logic_vector(7 downto 0);
  signal de       : std_logic;
  signal hsync    : std_logic;
  signal vsync    : std_logic;

  type pal_t is array (0 to 15) of std_logic_vector(7 downto 0);
  constant TEST_PAL : pal_t := (
    x"00", x"02", x"10", x"12", x"80", x"82", x"90", x"92",
    x"49", x"03", x"1C", x"1F", x"E0", x"E3", x"FC", x"FF");

  function ram_byte(a : natural) return natural is
    variable ln, col, n : natural;
    variable x : unsigned(15 downto 0);
  begin
    ln  := a / 128;
    col := a mod 128;
    if ln < 128 then
      if ln mod 32 = 0 then
        return 16#FF#;
      else
        n := col / 8;
        return n * 16 + n;
      end if;
    else
      x := to_unsigned(a, 16) xor x"A5C3";
      x := x xor shift_left(x, 7);
      x := x xor shift_right(x, 9);
      x := x xor shift_left(x, 8);
      return to_integer(x(7 downto 0));
    end if;
  end function;

  type line_t is array (0 to 1023) of std_logic_vector(7 downto 0);

  -- Reference model (MAME screen_update) for one Tiki line
  function ref_line(row : natural; mode : natural; c0 : integer := -1) return line_t is
    variable res  : line_t;
    variable a    : natural;
    variable data : unsigned(15 downto 0);
    variable cur  : natural := 0;
    variable latch : boolean;
  begin
    for h in 0 to 63 loop
      a    := row * 128 + h * 2;
      data := to_unsigned(ram_byte(a + 1) * 256 + ram_byte(a), 16);
      for dot in 0 to 15 loop
        case mode is
          when 1      => latch := true;
          when 2      => latch := (dot mod 2) = 0;
          when 3      => latch := (dot mod 4) = 0;
          when others => latch := false;
        end case;
        if latch then
          cur := to_integer(data(3 downto 0));
        end if;
        if cur = 0 and c0 >= 0 then
          res(h * 16 + dot) := std_logic_vector(to_unsigned(c0, 8));
        else
          res(h * 16 + dot) := TEST_PAL(cur);
        end if;
        data := shift_right(data, 1);
        if (h / 2) mod 2 = 1 then data(15) := '1'; end if;
      end loop;
    end loop;
    return res;
  end function;

begin

  clk    <= not clk    after 25 ns    when running else '0';
  clk_hd <= not clk_hd after HD_HALF when running else '0';

  tiki : entity work.tiki_video
    generic map (EXT_PORT => true)
    port map (
      clk => clk, ce_pix => '1', reset => reset,
      cpu_addr => cpu_addr, cpu_din => cpu_din, cpu_dout => cpu_dout, cpu_we => cpu_we,
      io_addr => io_addr, io_din => io_din, io_wr => io_wr,
      scroll => scroll,
      rgb => open, de => open, hsync_n => t_hsync_n, vsync_n => open,
      ext_clk => clk_hd, ext_addr => ext_addr, ext_q => ext_q,
      ext_line => ext_line, ext_regs => ext_regs);

  io_addr <= "10100" when raster = '1' else s_addr;
  io_din  <= r_din   when raster = '1' else s_din;
  io_wr   <= r_wr    when raster = '1' else s_wr;

  -- raster bars: at HSYNC of line L, the colour for line L + 1 (stored
  -- inverted, so entry 0 becomes the line number)
  rast : process
    alias vcnt is << signal .tb_tiki_video_hd.tiki.vcnt : unsigned(8 downto 0) >>;
    variable n : natural;
  begin
    wait until falling_edge(t_hsync_n);
    if raster = '1' then
      n := (to_integer(vcnt) + 1) mod 312;
      wait until rising_edge(clk);
      r_din <= not std_logic_vector(to_unsigned(n mod 256, 8));
      r_wr  <= '1';
      wait until rising_edge(clk);
      r_wr  <= '0';
    end if;
  end process;

  dut : entity work.tiki_video_hd
    generic map (
      H_VIS   => W,
      H_FP    => sel(24, 440),
      H_SYNC  => sel(128, 40),
      H_TOTAL => sel(1728, 1980),
      V_VIS   => H,
      V_FP    => 5,
      V_SYNC  => 5,
      V_TOTAL => sel(625, 750),
      X0 => X0, PIC_LINES => PIC_LINES, FRAME => FRAME)
    port map (
      clk => clk_hd, reset => reset,
      ram_addr => ext_addr, ram_q => ext_q,
      line_addr => ext_line, line_regs => ext_regs,
      rgb => rgb, de => de, hsync => hsync, vsync => vsync);

  stim : process
    procedure io_write(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      s_addr <= std_logic_vector(to_unsigned(a, 5));
      s_din  <= std_logic_vector(to_unsigned(d, 8));
      s_wr   <= '1';
      wait until rising_edge(clk);
      s_wr   <= '0';
    end procedure;

    procedure mem_write(a : natural; d : natural) is
    begin
      wait until rising_edge(clk);
      cpu_addr <= std_logic_vector(to_unsigned(a, 15));
      cpu_din  <= std_logic_vector(to_unsigned(d, 8));
      cpu_we   <= '1';
      wait until rising_edge(clk);
      cpu_we   <= '0';
    end procedure;

    procedure capture(mode : natural; scr : natural; name : string;
                      ppm : boolean; errors : inout natural;
                      rast : boolean := false) is
      file f        : text;
      variable l    : line;
      variable exp_line : line_t;
      variable expect, first : std_logic_vector(7 downto 0);
      variable have_first : boolean := false;
      variable errs : natural := 0;
      variable px, py : natural;
      variable tl, last_tl : integer := -1;
    begin
      if rast then
        io_write(16#0C#, 16#80# + mode * 16);   -- entry 0, rewritten every line
        raster <= '1';
      else
        io_write(16#0C#, mode * 16);
      end if;
      scroll <= std_logic_vector(to_unsigned(scr, 8));
      -- let the change settle, then start at the next whole frame
      wait until falling_edge(vsync);
      wait until falling_edge(vsync);

      if ppm then
        if FRAME then
          file_open(f, "tiki" & integer'image(FMT) & "_" & integer'image(PIC_LINES) & "_frame_" & name & ".ppm", write_mode);
        else
          file_open(f, "tiki" & integer'image(FMT) & "_" & integer'image(PIC_LINES) & "_" & name & ".ppm", write_mode);
        end if;
        write(l, string'("P3")); writeline(f, l);
        write(l, integer'image(W) & " " & integer'image(H)); writeline(f, l);
        write(l, string'("255")); writeline(f, l);
      end if;

      for y in 0 to H - 1 loop
        if y >= Y0 and y < Y0 + PIC_LINES then
          tl := (y - Y0) * 256 / PIC_LINES;
          if tl /= last_tl then
            if rast then
              exp_line := ref_line((tl + scr) mod 256, mode, tl);
            else
              exp_line := ref_line((tl + scr) mod 256, mode);
            end if;
            last_tl := tl;
          end if;
        end if;
        for x in 0 to W - 1 loop
          loop
            wait until rising_edge(clk_hd);
            exit when de = '1';
          end loop;
          if y >= Y0 and y < Y0 + PIC_LINES and x >= X0 and x < X0 + 1024 then
            if FRAME and (x = X0 or x = X0 + 1023 or y = Y0 or y = Y0 + PIC_LINES - 1) then
              expect := x"FF";
            elsif mode = 0 then
              if not have_first then first := rgb; have_first := true; end if;
              expect := first;
            else
              expect := exp_line(x - X0);
            end if;
          else
            expect := x"00";
          end if;
          if rgb /= expect then
            errs := errs + 1;
            if errs <= 10 then
              report name & ": wrong pixel (" & integer'image(x) & "," & integer'image(y) &
                     "): got " & to_hstring(rgb) & ", expected " & to_hstring(expect) severity error;
            end if;
          end if;
          if ppm then
            write(l, to_integer(unsigned(rgb(7 downto 5))) * 255 / 7); write(l, string'(" "));
            write(l, to_integer(unsigned(rgb(4 downto 2))) * 255 / 7); write(l, string'(" "));
            write(l, to_integer(unsigned(rgb(1 downto 0))) * 255 / 3);
            writeline(f, l);
          end if;
        end loop;
      end loop;
      if ppm then file_close(f); end if;
      report integer'image(W) & "x" & integer'image(H) & ", PIC_LINES " & integer'image(PIC_LINES) & ", " & name & ": " & integer'image(errs) & " errors";
      errors := errors + errs;
    end procedure;

    variable errors : natural := 0;
  begin
    wait for 200 ns;
    wait until rising_edge(clk);
    reset <= '0';

    for i in 0 to 15 loop
      io_write(16#0C#, 16#30#);
      io_write(16#14#, to_integer(unsigned(not TEST_PAL(i))));
      io_write(16#0C#, 16#80# + 16#30# + i);
      wait for 130 us;
    end loop;
    io_write(16#0C#, 16#30#);

    for a in 0 to 32767 loop
      mem_write(a, ram_byte(a));
    end loop;

    capture(3, 0,  "16c",        true,  errors);
    capture(1, 0,  "2c",         false, errors);
    capture(2, 0,  "4c",         false, errors);
    capture(3, 37, "16c_scroll", false, errors);
    capture(0, 0,  "hold",       false, errors);
    capture(3, 0,  "raster",     false, errors, true);

    running <= false;
    if errors = 0 then
      report "TEST PASSED: output matches the reference model in all modes";
    else
      report "TEST FAILED: " & integer'image(errors) & " errors in total" severity failure;
    end if;
    std.env.finish;
  end process;

end architecture;
