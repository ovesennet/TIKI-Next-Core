-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki100_core.vhd  -  Boot test for the whole Tiki-100 core
--
-- 1. Loads the monitor ROM (binary file, generic ROM_FILE) through the
--    rom_* port while reset is held.
-- 2. Releases reset and lets the Z80 run for RUN_MS milliseconds of
--    machine time with no keys pressed.
-- 3. Every SNAP_FRAMES frames the visible picture is written to
--    tiki_boot_<n>.ppm, and the CPU program counter is reported every
--    TRACE_MS milliseconds. System register writes are always reported.
--
-- This is an exploratory testbench, not a pass/fail test: the result is the
-- pictures and the trace. Run with sim/run_tb_core.ps1.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_tiki100_core is
  generic (
    ROM_FILE    : string  := "../../roms/tikirom-2.03w.u10";
    RUN_MS      : natural := 1000;
    SNAP_FRAMES : natural := 10;      -- 10 frames = 200 ms
    TRACE_MS    : natural := 20
  );
end entity;

architecture sim of tb_tiki100_core is

  constant CLK_PERIOD : time := 50 ns;   -- 20 MHz system clock

  signal clk      : std_logic := '0';
  signal running  : boolean := true;
  signal reset    : std_logic := '1';
  signal ce_cpu   : std_logic := '0';

  signal rom_wr   : std_logic := '0';
  signal rom_addr : std_logic_vector(12 downto 0) := (others => '0');
  signal rom_data : std_logic_vector(7 downto 0)  := (others => '0');

  signal rgb      : std_logic_vector(7 downto 0);
  signal de       : std_logic;
  signal hsync_n  : std_logic;
  signal vsync_n  : std_logic;
  signal sysreg   : std_logic_vector(7 downto 0);

  function hex(v : std_logic_vector) return string is
    constant digits : string(1 to 16) := "0123456789ABCDEF";
    variable s : string(1 to v'length / 4);
    variable n : natural;
  begin
    for i in s'range loop
      n := to_integer(unsigned(v(v'left - (i - 1) * 4 downto v'left - (i - 1) * 4 - 3)));
      s(i) := digits(n + 1);
    end loop;
    return s;
  end function;

begin

  clk <= not clk after CLK_PERIOD / 2 when running else '0';

  -- 4 MHz CPU clock enable: every 5th clock
  process (clk)
    variable n : natural range 0 to 4 := 0;
  begin
    if rising_edge(clk) then
      if n = 4 then
        n := 0;
        ce_cpu <= '1';
      else
        n := n + 1;
        ce_cpu <= '0';
      end if;
    end if;
  end process;

  dut : entity work.tiki100_core
    port map (
      clk         => clk,
      reset       => reset,
      ce_pix      => '1',
      ce_cpu      => ce_cpu,
      rom_wr      => rom_wr,
      rom_addr    => rom_addr,
      rom_data    => rom_data,
      keys        => (others => '0'),
      rgb         => rgb,
      de          => de,
      hsync_n     => hsync_n,
      vsync_n     => vsync_n,
      led_grafikk => open,
      led_lock    => open,
      sysreg_out  => sysreg
    );

  -- Load the ROM, release reset, run
  stim : process
    type char_file is file of character;
    file f      : char_file;
    variable ch : character;
    variable n  : natural := 0;
    variable st : file_open_status;
  begin
    file_open(st, f, ROM_FILE, read_mode);
    assert st = open_ok
      report "Cannot open ROM file " & ROM_FILE severity failure;
    while not endfile(f) and n < 8192 loop
      read(f, ch);
      wait until rising_edge(clk);
      rom_addr <= std_logic_vector(to_unsigned(n, 13));
      rom_data <= std_logic_vector(to_unsigned(character'pos(ch), 8));
      rom_wr   <= '1';
      n := n + 1;
    end loop;
    file_close(f);
    wait until rising_edge(clk);
    rom_wr <= '0';
    report "Loaded " & integer'image(n) & " bytes from " & ROM_FILE severity note;

    wait for 1 us;
    wait until rising_edge(clk);
    reset <= '0';

    wait for RUN_MS * 1 ms;
    running <= false;
    report "Simulation finished after " & integer'image(RUN_MS) & " ms" severity note;
    std.env.finish;
  end process;

  -- Report every system register change
  sysreg_mon : process
  begin
    wait on sysreg;
    report "SYSREG <= " & hex(sysreg) & "  (ROME=" & std_logic'image(sysreg(2)) &
           " VIRE=" & std_logic'image(sysreg(3)) & ")" severity note;
  end process;

  -- Program counter trace (VHDL-2008 external name into the T80)
  pc_trace : process
    alias pc is << signal .tb_tiki100_core.dut.cpu.u0.PC : unsigned(15 downto 0) >>;
  begin
    wait until reset = '0';
    loop
      wait for TRACE_MS * 1 ms;
      report "PC = " & hex(std_logic_vector(pc)) severity note;
    end loop;
  end process;

  -- Frame snapshots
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
        file_open(f, "tiki_boot_" & integer'image(snap) & ".ppm", write_mode);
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
        report "Wrote tiki_boot_" & integer'image(snap) & ".ppm (frame " &
               integer'image(frame) & ")" severity note;
      end if;
    end loop;
  end process;

end architecture;
