-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_ks3_system.vhd  -  The Tiki-100 with the helper CPU and an SD card
--
-- ks3_tiki_system with models of the SRAM and of an SD card:
--   * the SRAM is preloaded as the Next firmware would: the monitor ROM at
--     000000 (resource=TIKI203W.ROM,0) and the helper firmware at 004000
--     (resource=TIKIHELP.BIN,1)
--   * the SD card holds CARD_IMAGE (made with tools/mkfatimg.py)
-- The helper's debug text is printed line by line, the Tiki screen is saved
-- every SNAP_FRAMES frames (sys_<n>.ppm), and the helper's Tiki control
-- register and the drive sizes are reported when they change.
--
-- MENU_TEST: a scripted visit to the disk menu, starting at MENU_AT_MS:
-- menu button, RETUR (choose an image for drive A, browser starts in the
-- folder of A's image), RETUR on ".." (card root), down twice and RETUR (the
-- third entry, the Disks folder), down MENU_DOWNS times and RETUR (its first
-- image with the default 1), BRYT
-- (close). The menu's text window is printed after every step.
--
-- TRACE_HD: every access of the Tiki to the hard disk ports 21-27 is
-- reported with the Tiki's program counter; data port (20) accesses are
-- counted in between.
--
-- Exploratory, like tb_tiki100_core. Run with sim/run_tb_system.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_ks3_system is
  generic (
    ROM_FILE    : string  := "";
    HELP_FILE   : string  := "";
    DRIVESND_FILE : string := "";             -- resource=DRIVESND.BIN,4
    CARD_IMAGE  : string  := "";
    CARD_BLOCKS : natural := 32768;          -- 16 MB
    DUMP_FILE   : string  := "";             -- card image written here at the end
    RUN_MS      : natural := 1000;
    SNAP_FRAMES : natural := 50;
    MENU_TEST   : boolean := false;
    MENU_AT_MS  : natural := 2000;
    HELP_TRACE_MS : natural := 0;
    MENU_DOWNS  : natural := 1;      -- MENU_TEST: downs in the image folder
    HOLD_KEY    : natural := 127;    -- Tiki key held from the start (127 = none)
    HELP_TEST   : boolean := false;  -- at MENU_AT_MS: help button, then a key
    TRACE_HD    : boolean := false   -- report the Tiki's hard disk port accesses
  );
end entity;

architecture sim of tb_ks3_system is
  signal clk      : std_logic := '0';
  signal running  : boolean := true;
  signal reset    : std_logic := '1';

  signal rgb      : std_logic_vector(7 downto 0);
  signal de, hsync_n, vsync_n : std_logic;

  signal ram_addr : std_logic_vector(20 downto 0);
  signal ram_data : std_logic_vector(15 downto 0);
  signal ram_cs_n, ram_oe_n, ram_we_n, ram_lb_n, ram_ub_n : std_logic;

  signal sd_cs0_n, sd_cs1_n, sd_sck, sd_mosi, sd_miso : std_logic;
  signal dbg_wr   : std_logic;
  signal dbg_char : std_logic_vector(7 downto 0);
  signal dump     : std_logic := '0';
  signal nreads, nwrites : natural;

  signal keys     : std_logic_vector(95 downto 0) := (others => '0');
  signal menu_btn : std_logic := '0';
  signal help_btn : std_logic := '0';
  signal osd_we, osd_show : std_logic;
  signal osd_addr : std_logic_vector(10 downto 0);
  signal osd_data : std_logic_vector(7 downto 0);
  signal print_osd : boolean := false;
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  dut : entity work.ks3_tiki_system
    port map (
      clk => clk, reset => reset, btn_reset => '0',
      keys => keys,
      rgb => rgb, de => de, hsync_n => hsync_n, vsync_n => vsync_n,
      ext_clk => '0', ext_addr => (others => '0'), ext_q => open,
      pal_out => open, mode_out => open, scroll_out => open,
      ram_addr => ram_addr, ram_data => ram_data, ram_cs_n => ram_cs_n,
      ram_oe_n => ram_oe_n, ram_we_n => ram_we_n, ram_lb_n => ram_lb_n,
      ram_ub_n => ram_ub_n,
      sd_cs0_n => sd_cs0_n, sd_cs1_n => sd_cs1_n, sd_sck => sd_sck,
      sd_mosi => sd_mosi, sd_miso => sd_miso,
      fd_busy => open, hd_busy => open, dbg_wr => dbg_wr, dbg_char => dbg_char,
      menu_btn => menu_btn, help_btn => help_btn, osd_we => osd_we, osd_addr => osd_addr,
      osd_data => osd_data, osd_show => osd_show);

  -- scripted menu visit (MENU_TEST)
  menu_script : process
    constant K_RETUR : natural := 0 * 8 + 3;
    constant K_BRYT  : natural := 0 * 8 + 2;
    constant K_DOWN  : natural := 8 * 8 + 7;

    procedure tap(k : natural; name : string) is
    begin
      report "menu test: " & name severity note;
      keys(k) <= '1';
      wait for 60 ms;
      keys(k) <= '0';
      wait for 400 ms;
      wait until rising_edge(clk);
      print_osd <= true;                       -- one clock: printed once
      wait until rising_edge(clk);
      print_osd <= false;
    end procedure;
  begin
    if HOLD_KEY < 96 then
      keys(HOLD_KEY mod 96) <= '1';
    end if;
    if HELP_TEST then
      wait for MENU_AT_MS * 1 ms;
      report "help test: help button" severity note;
      help_btn <= '1';
      wait for 100 ms;
      help_btn <= '0';
      wait for 300 ms;
      wait until rising_edge(clk); print_osd <= true; wait until rising_edge(clk); print_osd <= false;
      tap(0 * 8 + 4, "SPACE (close the help page)");
      wait;
    end if;
    if not MENU_TEST then
      wait;
    end if;
    wait for MENU_AT_MS * 1 ms;
    report "menu test: menu button" severity note;
    menu_btn <= '1';
    wait for 100 ms;
    menu_btn <= '0';
    wait for 300 ms;
    wait until rising_edge(clk); print_osd <= true; wait until rising_edge(clk); print_osd <= false;
    tap(K_RETUR, "RETUR (choose an image for drive A)");
    tap(K_RETUR, "RETUR on .. (card root)");
    tap(K_DOWN,  "down");
    tap(K_DOWN,  "down");
    tap(K_RETUR, "RETUR (open the third entry)");
    for i in 1 to MENU_DOWNS loop
      tap(K_DOWN,  "down");
    end loop;
    tap(K_RETUR, "RETUR (choose the image)");
    wait for 1000 ms;                          -- loading
    wait until rising_edge(clk); print_osd <= true; wait until rising_edge(clk); print_osd <= false;
    tap(K_BRYT,  "BRYT (close the menu)");
    wait;
  end process;

  -- keep a copy of the menu's text buffer, print it on request
  osd_copy : process
    type text_t is array (0 to 2047) of character;
    variable txt : text_t := (others => ' ');
    type inv_t is array (0 to 2047) of boolean;
    variable inv : inv_t := (others => false);
    variable bar : boolean;
    variable l   : line;
    variable c   : natural;
  begin
    wait until rising_edge(clk) and (osd_we = '1' or print_osd);
    if osd_we = '1' then
      c := to_integer(unsigned(osd_data(6 downto 0)));
      if c < 32 then c := character'pos('#'); end if;   -- ae oe aa: shown as #
      txt(to_integer(unsigned(osd_addr))) := character'val(c);
      inv(to_integer(unsigned(osd_addr))) := osd_data(7) = '1';
    end if;
    if print_osd then
      report "menu window (shown = " & std_logic'image(osd_show) & "):" severity note;
      for r in 0 to 23 loop
        bar := inv(r * 64 + 10);               -- a highlighted (inverted) row
        if bar then write(l, string'(" >|")); else write(l, string'("  |")); end if;
        for col in 0 to 47 loop
          write(l, txt(r * 64 + col));
        end loop;
        write(l, string'("|"));
        report l.all severity note;
        deallocate(l);
      end loop;
    end if;
  end process;

  sram : entity work.sram_model
    generic map (FILE0 => ROM_FILE, ADDR0 => 0, FILE1 => HELP_FILE, ADDR1 => 16#4000#,
                 FILE2 => DRIVESND_FILE, ADDR2 => 16#010000#)
    port map (addr => ram_addr, data => ram_data, cs_n => ram_cs_n, oe_n => ram_oe_n,
              we_n => ram_we_n, lb_n => ram_lb_n, ub_n => ram_ub_n);

  card : entity work.sd_card_model
    generic map (IMAGE_FILE => CARD_IMAGE, DUMP_FILE => DUMP_FILE,
                 BLOCKS => CARD_BLOCKS, SDHC => true, INIT_TRIES => 3)
    port map (cs_n => sd_cs0_n, sck => sd_sck, mosi => sd_mosi, miso => sd_miso,
              dump => dump, nreads => nreads, nwrites => nwrites);

  stim : process
  begin
    wait for 1 us;
    wait until rising_edge(clk);
    reset <= '0';
    wait for RUN_MS * 1 ms;
    report "SD card: " & integer'image(nreads) & " block reads, " &
           integer'image(nwrites) & " block writes" severity note;
    dump <= '1';
    wait for 1 ns;
    running <= false;
    report "Simulation finished after " & integer'image(RUN_MS) & " ms" severity note;
    std.env.finish;
  end process;

  -- helper debug text, line by line
  debug : process
    variable l : line;
  begin
    wait until dbg_wr = '1';
    wait until rising_edge(clk);
    if dbg_char = x"0A" then
      report "helper: " & l.all severity note;
      deallocate(l);
    elsif unsigned(dbg_char) < 32 or unsigned(dbg_char) > 126 then
      write(l, "<" & to_hstring(dbg_char) & ">");
    else
      write(l, character'val(to_integer(unsigned(dbg_char))));
    end if;
  end process;

  -- the helper's program counter, every HELP_TRACE_MS (0 = off)
  help_trace : process
    alias pc is << signal .tb_ks3_system.dut.helper.cpu.u0.PC : unsigned(15 downto 0) >>;
    alias sp is << signal .tb_ks3_system.dut.helper.cpu.u0.SP : unsigned(15 downto 0) >>;
  begin
    if HELP_TRACE_MS = 0 then
      wait;
    end if;
    loop
      wait for HELP_TRACE_MS * 1 ms;
      report "helper PC " & to_hstring(pc) & " SP " & to_hstring(sp) &
             ", SD reads " & integer'image(nreads) severity note;
    end loop;
  end process;

  -- the Tiki's hard disk port accesses (data port 20 only counted)
  hd_trace : process
    alias hwr  is << signal .tb_ks3_system.dut.core.hdc_wr : std_logic >>;
    alias hrd  is << signal .tb_ks3_system.dut.core.hdc_rd : std_logic >>;
    alias ha   is << signal .tb_ks3_system.dut.core.hdc_addr : std_logic_vector(2 downto 0) >>;
    alias hd   is << signal .tb_ks3_system.dut.core.wr_data : std_logic_vector(7 downto 0) >>;
    alias hq   is << signal .tb_ks3_system.dut.core.hdc_dout : std_logic_vector(7 downto 0) >>;
    alias tpc  is << signal .tb_ks3_system.dut.core.cpu.u0.PC : unsigned(15 downto 0) >>;
    variable ndata : natural := 0;
  begin
    if not TRACE_HD then
      wait;
    end if;
    loop
      wait until rising_edge(clk) and (hwr = '1' or hrd = '1');
      if ha = "000" then
        ndata := ndata + 1;
      else
        if ndata > 0 then
          report "HD: " & integer'image(ndata) & " data port accesses" severity note;
          ndata := 0;
        end if;
        if hwr = '1' then
          report "HD: OUT (2" & to_hstring(ha) & ")," & to_hstring(hd) & "  PC " & to_hstring(tpc) severity note;
        else
          report "HD: IN (2" & to_hstring(ha) & ") = " & to_hstring(hq) & "  PC " & to_hstring(tpc) severity note;
        end if;
      end if;
    end loop;
  end process;

  -- floppy drive sound: motor changes and steps, and the loudest sample,
  -- reported every 500 ms
  drive_trace : process
    alias motor is << signal .tb_ks3_system.dut.fd_motor : std_logic >>;
    alias stp   is << signal .tb_ks3_system.dut.fd_step : std_logic >>;
    alias snd   is << signal .tb_ks3_system.dut.drive_snd : signed(15 downto 0) >>;
    variable steps, peak : natural := 0;
    variable t_next : time := 500 ms;
    variable m : std_logic := '0';
  begin
    wait until rising_edge(clk);
    if stp = '1' then steps := steps + 1; end if;
    if abs (to_integer(snd)) > peak then peak := abs (to_integer(snd)); end if;
    if motor /= m then
      m := motor;
      report "drive motor " & std_logic'image(motor) severity note;
    end if;
    if now >= t_next then
      if steps > 0 or peak > 0 then
        report "drive sound: " & integer'image(steps) & " steps, peak " &
               integer'image(peak) severity note;
      end if;
      steps := 0;
      peak  := 0;
      t_next := t_next + 500 ms;
    end if;
  end process;

  -- the helper's Tiki control and drive sizes
  watch : process
    alias ctrl is << signal .tb_ks3_system.dut.helper.ctrl : std_logic_vector(2 downto 0) >>;
    alias sz_a is << signal .tb_ks3_system.dut.size_a : std_logic_vector(19 downto 0) >>;
    alias sz_b is << signal .tb_ks3_system.dut.size_b : std_logic_vector(19 downto 0) >>;
  begin
    wait on ctrl, sz_a, sz_b;
    report "Tiki control " & to_string(ctrl) & ", drive A " &
           integer'image(to_integer(unsigned(sz_a))) & ", drive B " &
           integer'image(to_integer(unsigned(sz_b))) severity note;
  end process;

  -- frame snapshots of the native picture
  capture : process
    file f        : text;
    variable l    : line;
    variable r, g, b : integer;
    variable frame, snap, count : natural := 0;
  begin
    wait until reset = '0';
    loop
      wait until rising_edge(vsync_n);
      frame := frame + 1;
      if frame mod SNAP_FRAMES = 0 then
        snap := snap + 1;
        file_open(f, "sys_" & integer'image(snap) & ".ppm", write_mode);
        write(l, string'("P3"));       writeline(f, l);
        write(l, string'("1024 256")); writeline(f, l);
        write(l, string'("255"));      writeline(f, l);
        count := 0;
        while count < 1024 * 256 loop
          wait until rising_edge(clk);
          if de = '1' then
            r := to_integer(unsigned(rgb(7 downto 5))) * 255 / 7;
            g := to_integer(unsigned(rgb(4 downto 2))) * 255 / 7;
            b := to_integer(unsigned(rgb(1 downto 0))) * 255 / 3;
            write(l, r); write(l, string'(" "));
            write(l, g); write(l, string'(" "));
            write(l, b);
            writeline(f, l);
            count := count + 1;
          end if;
        end loop;
        file_close(f);
        report "Wrote sys_" & integer'image(snap) & ".ppm (frame " &
               integer'image(frame) & ")" severity note;
      end if;
    end loop;
  end process;

end architecture;
