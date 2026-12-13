-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tb_tiki100_core.vhd  -  Boot test for the whole Tiki-100 core
--
-- 1. Loads the monitor ROM (binary file, generic ROM_FILE) through the
--    rom_* port while reset is held.
-- 2. Releases reset and lets the Z80 run for RUN_MS milliseconds of
--    machine time, optionally pressing one key (generics KEY, KEY_AT_MS,
--    KEY_MS). Generic TRACE_IO reports every I/O write.
-- 4. Generic DISK0 names a disk image for drive 0 (empty = no disk). It is
--    read into a model of the image memory before the run; FDC commands are
--    reported (TRACE_FDC).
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
    TRACE_MS    : natural := 20;
    TRACE_IO    : boolean := false;  -- report every I/O write
    TRACE_WAITS : boolean := false;  -- wait states per machine cycle, per TRACE_MS
    -- Press one Tiki key (col*8 + bit, 127 = none) from KEY_AT_MS for KEY_MS
    KEY         : natural := 127;
    KEY_AT_MS   : natural := 0;
    KEY_MS      : natural := 100;
    KEY_REPEAT_MS : natural := 0;    -- > 0: press the key again this often
    KEY_COUNT   : natural := 1;      -- presses in all (with KEY_REPEAT_MS)
    TRACE_VID_MS  : natural := 0;    -- > 0: from this time, log video register
    TRACE_VID_LEN : natural := 2000; --   writes and interrupt acknowledges with
                                     --   the beam position to out/vidtrace.txt
    -- Disk image for drive 0 ("" = no disk) and FDC command trace
    DISK0       : string  := "";
    TRACE_FDC   : boolean := true;
    -- Printer port sync cable (VSYNC/HSYNC on PIO port A)
    PR_SYNC     : boolean := false;
    PR_HSYNC_LOW : boolean := true    -- printer port HSYNC polarity (core generic)
  );
end entity;

architecture sim of tb_tiki100_core is
  signal keys : std_logic_vector(95 downto 0) := (others => '0');
  signal pr_sync_s : std_logic;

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

  signal fd_size0    : std_logic_vector(19 downto 0) := (others => '0');
  signal fd_mem_addr : std_logic_vector(21 downto 0);
  signal fd_mem_rd, fd_mem_wr : std_logic;
  signal fd_mem_dout : std_logic_vector(7 downto 0);
  signal fd_mem_din  : std_logic_vector(7 downto 0) := (others => '0');
  signal fd_mem_ack  : std_logic := '0';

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

  pr_sync_s <= '1' when PR_SYNC else '0';

  dut : entity work.tiki100_core
    generic map (
      PR_HSYNC_LOW => PR_HSYNC_LOW
    )
    port map (
      pr_sync     => pr_sync_s,
      clk         => clk,
      reset       => reset,
      ce_pix      => '1',
      ce_cpu      => ce_cpu,
      rom_wr      => rom_wr,
      rom_addr    => rom_addr,
      rom_data    => rom_data,
      keys        => keys,
      rgb         => rgb,
      de          => de,
      hsync_n     => hsync_n,
      vsync_n     => vsync_n,
      fd_size0    => fd_size0,
      fd_mem_addr => fd_mem_addr,
      fd_mem_rd   => fd_mem_rd,
      fd_mem_wr   => fd_mem_wr,
      fd_mem_dout => fd_mem_dout,
      fd_mem_din  => fd_mem_din,
      fd_mem_ack  => fd_mem_ack,
      fd_busy     => open,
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

  -- Key press (generics KEY, KEY_AT_MS, KEY_MS)
  key_press : process
  begin
    keys <= (others => '0');
    if KEY < 96 then
      wait for KEY_AT_MS * 1 ms;
      report "Key " & integer'image(KEY) & " pressed" severity note;
      keys(KEY mod 96) <= '1';
      wait for KEY_MS * 1 ms;
      keys(KEY mod 96) <= '0';
      report "Key " & integer'image(KEY) & " released" severity note;
      for i in 2 to KEY_COUNT loop
        exit when KEY_REPEAT_MS <= KEY_MS;
        wait for (KEY_REPEAT_MS - KEY_MS) * 1 ms;
        keys(KEY mod 96) <= '1';
        wait for KEY_MS * 1 ms;
        keys(KEY mod 96) <= '0';
      end loop;
    end if;
    wait;
  end process;

  -- Video register writes and interrupt acknowledges with the beam position
  -- (generics TRACE_VID_MS, TRACE_VID_LEN). One line per event:
  --   <ms> v<line> h<dot> OUT <port> <data> | IACK <vector> | SCR <scroll>
  vid_trace : process
    file f : text;
    alias io_wr  is << signal .tb_tiki100_core.dut.io_wr  : std_logic >>;
    alias iack   is << signal .tb_tiki100_core.dut.iack   : std_logic >>;
    alias cpu_a  is << signal .tb_tiki100_core.dut.cpu_a  : std_logic_vector(15 downto 0) >>;
    alias cpu_do is << signal .tb_tiki100_core.dut.cpu_do : std_logic_vector(7 downto 0) >>;
    alias cpu_di is << signal .tb_tiki100_core.dut.cpu_di : std_logic_vector(7 downto 0) >>;
    alias scr    is << signal .tb_tiki100_core.dut.ay_port_a : std_logic_vector(7 downto 0) >>;
    alias hcnt   is << signal .tb_tiki100_core.dut.video.hcnt : unsigned(10 downto 0) >>;
    alias vcnt   is << signal .tb_tiki100_core.dut.video.vcnt : unsigned(8 downto 0) >>;
    alias pal    is << signal .tb_tiki100_core.dut.video.pal_flat : std_logic_vector(127 downto 0) >>;
    variable l : line;
    variable t_end : time;
    procedure pos is
    begin
      write(l, now / 1 us);
      write(l, string'(" v"));
      write(l, to_integer(vcnt));
      write(l, string'(" h"));
      write(l, to_integer(hcnt));
    end procedure;
  begin
    if TRACE_VID_MS = 0 then
      wait;
    end if;
    file_open(f, "vidtrace.txt", write_mode);
    wait for TRACE_VID_MS * 1 ms;
    t_end := now + TRACE_VID_LEN * 1 ms;
    while now < t_end loop
      wait until rising_edge(io_wr) or rising_edge(iack) or scr'event or
                 (vcnt'event and vcnt(5 downto 0) = 0 and vcnt(8) = '0');
      if vcnt'event then
        pos;                                       -- palette on lines 0, 64, 128, 192
        write(l, string'(" PAL"));
        for i in 0 to 15 loop
          write(l, string'(" " & hex(pal(i * 8 + 7 downto i * 8))));
        end loop;
        writeline(f, l);
      elsif rising_edge(io_wr) then
        wait for 1 ns;
        if cpu_a(7 downto 5) = "000" and cpu_a(4 downto 2) /= "000" and
           cpu_a(4 downto 2) /= "100" then         -- 08-0F, 14-1F
          pos;
          write(l, string'(" OUT " & hex(cpu_a(7 downto 0)) & " " & hex(cpu_do)));
          writeline(f, l);
        end if;
      elsif rising_edge(iack) then
        wait for 1 ns;
        pos;
        write(l, string'(" IACK " & hex(cpu_di)));
        writeline(f, l);
      else
        pos;
        write(l, string'(" SCR " & hex(scr)));
        writeline(f, l);
      end if;
    end loop;
    file_close(f);
    wait;
  end process;

  -- I/O writes (generic TRACE_IO)
  io_trace : process
    alias io_wr  is << signal .tb_tiki100_core.dut.io_wr  : std_logic >>;
    alias cpu_a  is << signal .tb_tiki100_core.dut.cpu_a  : std_logic_vector(15 downto 0) >>;
    alias cpu_do is << signal .tb_tiki100_core.dut.cpu_do : std_logic_vector(7 downto 0) >>;
  begin
    if not TRACE_IO then
      wait;
    end if;
    loop
      wait until rising_edge(io_wr);
      wait for 1 ns;
      report "OUT (" & hex(cpu_a(7 downto 0)) & "), " & hex(cpu_do) severity note;
    end loop;
  end process;

  -- Wait states (generic TRACE_WAITS): for every machine cycle, the number
  -- of wait states the T80 took in it, counted per kind (opcode fetch,
  -- other graphics RAM access, anything else) and reported per TRACE_MS as
  -- "kind: waits x cycles, ...".
  wait_trace : process
    alias tstate is << signal .tb_tiki100_core.dut.cpu.u0.TState : unsigned(2 downto 0) >>;
    alias wait_n is << signal .tb_tiki100_core.dut.wait_n : std_logic >>;
    alias m1_n   is << signal .tb_tiki100_core.dut.m1_n : std_logic >>;
    alias vir    is << signal .tb_tiki100_core.dut.vir_acc : std_logic >>;
    type hist_t is array (0 to 2, 0 to 15) of natural;
    variable h : hist_t;
    variable n, k : natural := 0;
    variable t_next : time;
    variable l : line;
    constant KIND : string(1 to 3) := "MVO";
  begin
    if not TRACE_WAITS then
      wait;
    end if;
    wait until reset = '0';
    h := (others => (others => 0));
    t_next := now + TRACE_MS * 1 ms;
    loop
      wait until rising_edge(clk) and ce_cpu = '1';
      if tstate = "010" then
        if wait_n = '0' then
          n := n + 1;
        else
          if vir = '1' then k := 1;          -- graphics RAM (also a fetch from it)
          elsif m1_n = '0' then k := 0;
          else k := 2;
          end if;
          h(k, minimum(n, 15)) := h(k, minimum(n, 15)) + 1;
          n := 0;
        end if;
      end if;
      if now >= t_next then
        for kk in 0 to 2 loop
          write(l, string'(" ") & KIND(kk + 1) & ":");
          for w in 0 to 15 loop
            if h(kk, w) > 0 then
              write(l, " " & integer'image(w) & "w x" & integer'image(h(kk, w)));
            end if;
          end loop;
        end loop;
        report "waits (M = fetch, V = graphics RAM, O = other):" & l.all severity note;
        deallocate(l);
        h := (others => (others => 0));
        t_next := t_next + TRACE_MS * 1 ms;
      end if;
    end loop;
  end process;

  -- Keyboard port reads (I/O 00-03), counted per TRACE_MS
  kbd_trace : process
    alias io_rd  is << signal .tb_tiki100_core.dut.io_rd  : std_logic >>;
    alias io_dev is << signal .tb_tiki100_core.dut.io_dev : std_logic_vector(2 downto 0) >>;
    variable n : natural := 0;
    variable t_next : time;
  begin
    wait until reset = '0';
    t_next := now + TRACE_MS * 1 ms;
    loop
      wait until rising_edge(io_rd) for t_next - now;
      if now >= t_next then
        report "keyboard reads in the last " & integer'image(TRACE_MS) & " ms: " &
               integer'image(n) severity note;
        n := 0;
        t_next := t_next + TRACE_MS * 1 ms;
      elsif io_dev = "000" then
        n := n + 1;
      end if;
    end loop;
  end process;

  -- Disk image memory: loaded from DISK0, answers after two clocks
  disk_mem : process
    type char_file is file of character;
    file f       : char_file;
    variable st  : file_open_status;
    variable ch  : character;
    type img_t is array (0 to 2**20 - 1) of natural range 0 to 255;
    variable img : img_t := (others => 16#E5#);
    variable n   : natural := 0;
    variable a   : natural;
  begin
    if DISK0'length > 0 then
      file_open(st, f, DISK0, read_mode);
      assert st = open_ok report "Cannot open disk image " & DISK0 severity failure;
      while not endfile(f) and n < 2**20 loop
        read(f, ch);
        img(n) := character'pos(ch);
        n := n + 1;
      end loop;
      file_close(f);
      fd_size0 <= std_logic_vector(to_unsigned(n, 20));
      report "Disk 0: " & integer'image(n) & " bytes from " & DISK0 severity note;
    end if;
    -- event driven (not woken on every clock), to keep the simulation fast
    loop
      if fd_mem_rd /= '1' and fd_mem_wr /= '1' then
        wait until fd_mem_rd = '1' or fd_mem_wr = '1';
      end if;
      wait until rising_edge(clk);
      wait until rising_edge(clk);
      a := to_integer(unsigned(fd_mem_addr)) mod 2**20;
      if fd_mem_wr = '1' then
        img(a) := to_integer(unsigned(fd_mem_dout));
      else
        fd_mem_din <= std_logic_vector(to_unsigned(img(a), 8));
      end if;
      fd_mem_ack <= '1';
      wait until rising_edge(clk);
      fd_mem_ack <= '0';
      wait until rising_edge(clk);
    end loop;
  end process;

  -- FDC commands and registers written (TRACE_FDC)
  fdc_trace : process
    alias fwr   is << signal .tb_tiki100_core.dut.fdc_wr   : std_logic >>;
    alias faddr is << signal .tb_tiki100_core.dut.fdc_addr : std_logic_vector(1 downto 0) >>;
    alias fdat  is << signal .tb_tiki100_core.dut.wr_data  : std_logic_vector(7 downto 0) >>;
  begin
    if not TRACE_FDC then
      wait;
    end if;
    loop
      wait until fwr = '1';
      if faddr /= "11" then
        report "FDC reg " & integer'image(to_integer(unsigned(faddr))) & " <= " & hex(fdat) &
               "  (sysreg " & hex(sysreg) & ")" severity note;
      end if;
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
