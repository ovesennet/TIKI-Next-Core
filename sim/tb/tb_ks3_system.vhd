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
    CARD_IMAGE  : string  := "";
    CARD_BLOCKS : natural := 32768;          -- 16 MB
    DUMP_FILE   : string  := "";             -- card image written here at the end
    RUN_MS      : natural := 1000;
    SNAP_FRAMES : natural := 50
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
begin

  clk <= not clk after 25 ns when running else '0';   -- 20 MHz

  dut : entity work.ks3_tiki_system
    port map (
      clk => clk, reset => reset, btn_reset => '0',
      keys => (others => '0'),
      rgb => rgb, de => de, hsync_n => hsync_n, vsync_n => vsync_n,
      ext_clk => '0', ext_addr => (others => '0'), ext_q => open,
      pal_out => open, mode_out => open, scroll_out => open,
      ram_addr => ram_addr, ram_data => ram_data, ram_cs_n => ram_cs_n,
      ram_oe_n => ram_oe_n, ram_we_n => ram_we_n, ram_lb_n => ram_lb_n,
      ram_ub_n => ram_ub_n,
      sd_cs0_n => sd_cs0_n, sd_cs1_n => sd_cs1_n, sd_sck => sd_sck,
      sd_mosi => sd_mosi, sd_miso => sd_miso,
      fd_busy => open, dbg_wr => dbg_wr, dbg_char => dbg_char);

  sram : entity work.sram_model
    generic map (FILE0 => ROM_FILE, ADDR0 => 0, FILE1 => HELP_FILE, ADDR1 => 16#4000#)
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
    else
      write(l, character'val(to_integer(unsigned(dbg_char))));
    end if;
  end process;

  -- the helper's Tiki control and drive sizes
  watch : process
    alias ctrl is << signal .tb_ks3_system.dut.helper.ctrl : std_logic_vector(1 downto 0) >>;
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
