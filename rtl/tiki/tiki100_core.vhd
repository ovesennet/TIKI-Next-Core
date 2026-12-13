-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki100_core.vhd  -  Tiki-100 machine core (platform independent)
--
-- Contents:
--   * Z80 (T80se) at 4 MHz through the clock enable ce_cpu
--   * 64 KB main RAM, 8 KB monitor ROM (loaded through the rom_* port)
--   * Memory decoder (PROM U4 table) and system register (I/O 1C-1F)
--   * Graphics subsystem (tiki_video)
--   * Keyboard column reader (I/O 00-03) with the 4-bit column counter
--   * AY-3-8912 sound generator (I/O 16 address, 17 data; ay8912) at 2 MHz;
--     port A (register 14) is the vertical scroll. Mono audio out.
--   * Z80 CTC (I/O 18-1B, z80_ctc) on the 4 MHz CPU clock, as the technical
--     handbook says and the MiSTer core does (MAME uses 2 MHz; Darklite's
--     demos time their raster effects with a CTC timer and only fit in a
--     frame at 4 MHz). TRG0/TRG1 = a 2 MHz clock, TRG2 = ZC/TO0, TRG3 =
--     ZC/TO2, as in MAME. It is the interrupt
--     source (mode 2 vectors); the monitor reads the keyboard in its
--     interrupt routine, so without it no key is ever seen.
--   * FD1767 floppy controller and two drives (I/O 10-13, tiki_fdc) at sector
--     level. The disk images are in an external memory (fd_mem_* port); the
--     platform says where each image is and how big it is (fd_size*, 0 = no
--     disk). System register: bits 1-0 drive select, bit 4 single density,
--     bit 6 motor.
--   * Hard disk card: WD1010 controller (I/O 20-27, tiki_hdc). The sectors
--     come from a host on the platform (hd_* port), one at a time.
--
-- I/O decoding: the main board's devices are at 00-1F only (A7-A5 = 0), as
-- on the real board and in MAME; 20-FF is the expansion bus.
--
--   * Wait states as on the board (schematic 29095-1 U39, 29095-4 U127):
--     one on every M1 cycle, and graphics RAM accesses held until the
--     CPU's turn in SWCLK's 800 ns period has passed (VIWT). Off with
--     waits = '0'.
--
--   * Z80 DART (I/O 04-07, z80_dart), between the CTC and the PIO in the
--     interrupt daisy chain, clocked by CTC ZC/TO0 (channel A) and ZC/TO1
--     (channel B). Channel A comes out as the sera_* ports (pins or whole
--     characters); channel B has nothing connected.
--
--   * Z80 PIO (I/O 08-0B, z80_pio), after the DART in the interrupt daisy
--     chain. Port A is the printer port's data lines, port B the printer
--     status and cassette lines. With pr_on = '1' a printer is connected
--     (tiki_printer): each printed byte comes out on pr_data with a
--     one-clock pr_stb, and pr_busy makes the Tiki wait. With pr_sync = '1'
--     the "printer port sync" cable that the Darklite demos need is there
--     too: VSYNC on port A bit 0 (active high) and /HSYNC on bit 1 (active
--     low, delayed; see the PIO section). Both can be on: printing drives
--     port A as outputs, the demos read it as inputs. Unconnected lines
--     read 1.
--
-- All writes are level-sensitive while WR_n is low, which is harmless for
-- RAM and registers and avoids depending on exactly when the T80 drives its
-- data bus.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki100_core is
  generic (
    -- Add the external graphics read port (for tiki_video_hd)
    EXT_VIDEO : boolean := false;
    -- Printer port sync: HSYNC on PIO port A bit 1 active low (/HSYNC, as
    -- the video expansion port gives it) or, false, active high
    PR_HSYNC_LOW : boolean := true;
    -- ... and delayed by this many dots (see the PIO section)
    PR_HSYNC_DELAY : natural := 48
  );
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;                       -- active high
    ce_pix     : in  std_logic;                       -- 20 MHz dot clock enable
    ce_cpu     : in  std_logic;                       -- 4 MHz CPU clock enable
    waits      : in  std_logic := '1';                -- the board's wait states
    pr_sync    : in  std_logic := '0';                -- printer port sync cable
    pr_on      : in  std_logic := '0';                -- a printer is connected
    pr_data    : out std_logic_vector(7 downto 0);    -- printed byte
    pr_stb     : out std_logic;                       -- one clock per byte
    pr_busy    : in  std_logic := '0';                -- the printer is busy

    -- ROM loading (e.g. from SRAM on the Next, or from the testbench).
    -- Write while reset is held.
    rom_wr     : in  std_logic;
    rom_addr   : in  std_logic_vector(12 downto 0);
    rom_data   : in  std_logic_vector(7 downto 0);

    -- Keyboard matrix: keys(col*8 + row) = '1' when the key is pressed.
    -- Columns 0-11 correspond to Y1-Y12 in MAME.
    keys       : in  std_logic_vector(12*8-1 downto 0);

    -- Video (native 15 kHz timing)
    rgb        : out std_logic_vector(7 downto 0);    -- RRRGGGBB
    de         : out std_logic;
    hsync_n    : out std_logic;
    vsync_n    : out std_logic;

    -- Line buffer of the video output and its frame sync (EXT_VIDEO =
    -- true), for the locked line doubler tiki_video_hd
    ext_clk    : in  std_logic := '0';
    ext_addr   : in  std_logic_vector(10 downto 0) := (others => '0');
    ext_q      : out std_logic_vector(7 downto 0);
    ext_sync   : out std_logic;

    -- Sound: the AY's three channels added, 0-765 (unsigned)
    audio      : out unsigned(9 downto 0);

    -- Serial channel A (DART, the Tiki's RS-232 port A). Either the TxD /
    -- RxD pins, or with sera_ext = '1' whole characters (see z80_dart: the
    -- receiver takes at most one per character time at the programmed
    -- rate). sera_cts_n / sera_dcd_n: '1' = no cable (as on the board with
    -- nothing connected). sera_dtr_n: DTR from the DART (WR5 D7).
    sera_txd      : out std_logic;
    sera_rxd      : in  std_logic := '1';
    sera_cts_n    : in  std_logic := '1';
    sera_dcd_n    : in  std_logic := '1';
    sera_dtr_n    : out std_logic;
    sera_ext      : in  std_logic := '0';
    sera_rx_data  : in  std_logic_vector(7 downto 0) := (others => '0');
    sera_rx_valid : in  std_logic := '0';
    sera_rx_ready : out std_logic;
    sera_tx_data  : out std_logic_vector(7 downto 0);
    sera_tx_done  : out std_logic;

    -- Floppy disk images (see tiki_fdc). fd_size* = image size in bytes,
    -- 0 = no disk; fd_base* = where the image starts in the image memory.
    fd_size0    : in  std_logic_vector(19 downto 0) := (others => '0');
    fd_size1    : in  std_logic_vector(19 downto 0) := (others => '0');
    fd_base0    : in  std_logic_vector(21 downto 0) := (others => '0');
    fd_base1    : in  std_logic_vector(21 downto 0) := (others => '0');
    fd_wprot    : in  std_logic_vector(1 downto 0)  := "00";
    -- Image memory: rd/wr are held until ack
    fd_mem_addr : out std_logic_vector(21 downto 0);
    fd_mem_rd   : out std_logic;
    fd_mem_wr   : out std_logic;
    fd_mem_dout : out std_logic_vector(7 downto 0);
    fd_mem_din  : in  std_logic_vector(7 downto 0) := (others => '0');
    fd_mem_ack  : in  std_logic := '0';
    fd_busy     : out std_logic;                      -- for a drive lamp
    -- drive events, for drive sounds: a one-clock pulse per head step, the
    -- motor line, and whether the selected drive has a disk
    fd_step     : out std_logic;
    fd_motor    : out std_logic;
    fd_loaded   : out std_logic;

    -- Hard disk card (see tiki_hdc): drives with an image, and the host
    -- that serves the sectors
    hd_mounted   : in  std_logic_vector(1 downto 0) := "00";
    hd_req_rd    : out std_logic;
    hd_req_wr    : out std_logic;
    hd_req_drive : out std_logic;
    hd_req_block : out std_logic_vector(12 downto 0);
    hd_done      : in  std_logic := '0';
    hd_done_err  : in  std_logic := '0';
    hd_buf_rst   : in  std_logic := '0';
    hd_buf_rd    : in  std_logic := '0';
    hd_buf_wr    : in  std_logic := '0';
    hd_buf_din   : in  std_logic_vector(7 downto 0) := (others => '0');
    hd_buf_q     : out std_logic_vector(7 downto 0);
    hd_busy      : out std_logic;

    -- Lamps on the keyboard (1 = lit)
    led_grafikk : out std_logic;
    led_lock    : out std_logic;

    -- Debug
    sysreg_out : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of tiki100_core is

  -- CPU bus
  signal cpu_a       : std_logic_vector(15 downto 0);
  signal cpu_do      : std_logic_vector(7 downto 0);
  signal cpu_di      : std_logic_vector(7 downto 0);
  signal mreq_n      : std_logic;
  signal iorq_n      : std_logic;
  signal rd_n        : std_logic;
  signal wr_n        : std_logic;
  signal m1_n        : std_logic;
  signal reset_n     : std_logic;

  signal mem_wr, io_rd, io_wr : std_logic;
  signal io_rd_d     : std_logic := '0';

  -- Memory
  type ram_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  type rom_t is array (0 to 8191)  of std_logic_vector(7 downto 0);
  signal ram         : ram_t := (others => (others => '0'));
  signal rom         : rom_t := (others => (others => '1'));
  signal ram_q       : std_logic_vector(7 downto 0);
  signal rom_q       : std_logic_vector(7 downto 0);

  signal sel_rom0, sel_rom1, sel_vir, sel_ram0 : std_logic;

  -- System register (1C-1F)
  signal sysreg      : std_logic_vector(7 downto 0) := (others => '0');

  -- Graphics
  signal vid_dout    : std_logic_vector(7 downto 0);
  signal vid_we      : std_logic;

  -- AY-3-8912
  signal ay_addr_wr  : std_logic;
  signal ay_data_wr  : std_logic;
  signal ay_dout     : std_logic_vector(7 downto 0);
  signal ay_port_a   : std_logic_vector(7 downto 0);

  -- Keyboard
  signal key_col     : unsigned(3 downto 0) := (others => '0');
  signal key_data    : std_logic_vector(7 downto 0);

  -- I/O device select from A4..A2; the main board's devices are only at
  -- 00-1F (A7-A5 = 0), 20-FF is the expansion bus
  signal io_dev      : std_logic_vector(2 downto 0);
  signal io_lo       : std_logic;
  signal io_rd_lo, io_wr_lo : std_logic;

  -- CTC
  signal int_n       : std_logic;
  signal ctc_int_n   : std_logic;
  signal ctc_ieo     : std_logic;
  signal ctc_mine    : std_logic;
  -- PIO
  signal pio_wr      : std_logic;
  signal pio_a       : std_logic_vector(1 downto 0);
  signal pio_dout    : std_logic_vector(7 downto 0);
  signal pio_pa_in   : std_logic_vector(7 downto 0);
  signal pr_hs_dly   : std_logic_vector(PR_HSYNC_DELAY downto 0) := (others => '1');
  signal pio_int_n   : std_logic;
  signal pio_vector  : std_logic_vector(7 downto 0);
  signal pio_mine    : std_logic;
  signal pio_pa_out  : std_logic_vector(7 downto 0);
  signal pio_pb_out  : std_logic_vector(7 downto 0);
  signal pio_pb_dir  : std_logic_vector(7 downto 0);
  signal pio_pb_in   : std_logic_vector(7 downto 0);
  signal dart_wr, dart_rd : std_logic;
  signal dart_a      : std_logic_vector(1 downto 0);
  signal dart_dout   : std_logic_vector(7 downto 0);
  signal dart_int_n  : std_logic;
  signal dart_ieo    : std_logic;
  signal dart_vector : std_logic_vector(7 downto 0);
  signal dart_mine   : std_logic;
  signal iack        : std_logic;
  signal ce_ctc      : std_logic;
  signal ce_2m       : std_logic;
  signal trg_2m      : std_logic;
  signal ce_half     : std_logic := '0';
  signal io_wr_d     : std_logic := '0';
  signal wr_data     : std_logic_vector(7 downto 0) := (others => '0');
  signal wr_addr     : std_logic_vector(7 downto 0) := (others => '0');
  signal ctc_wr      : std_logic;
  signal ctc_ch      : std_logic_vector(1 downto 0);
  signal ctc_dout    : std_logic_vector(7 downto 0);
  signal ctc_vector  : std_logic_vector(7 downto 0);
  signal ctc_zc      : std_logic_vector(3 downto 0);
  signal fetch_act   : std_logic;
  signal fetch_act_d : std_logic := '0';
  signal fetch_data  : std_logic_vector(7 downto 0) := (others => '0');
  signal fetch_end   : std_logic;

  -- FDC
  signal rd_addr     : std_logic_vector(7 downto 0) := (others => '0');
  signal fdc_wr      : std_logic;
  signal fdc_rd      : std_logic;
  signal fdc_addr    : std_logic_vector(1 downto 0);
  signal fdc_dout    : std_logic_vector(7 downto 0);

  -- Wait states
  signal wait_n      : std_logic := '1';              -- as the T80 sees it
  signal u39a        : std_logic := '1';              -- WAIT on the board
  signal u39b        : std_logic := '1';
  signal u127a       : std_logic := '0';
  signal u127b       : std_logic := '0';
  signal swclk       : std_logic;
  signal swclk_d     : std_logic := '0';
  signal vir_acc     : std_logic;
  signal vir_req     : std_logic;
  signal viwt        : std_logic;                     -- VIWT active
  signal ph          : natural range 0 to 7 := 0;     -- clocks since ce_cpu

  -- Hard disk
  signal hdc_wr      : std_logic;
  signal hdc_rd      : std_logic;
  signal hdc_addr    : std_logic_vector(2 downto 0);
  signal hdc_dout    : std_logic_vector(7 downto 0);

begin

  reset_n <= not reset;

  ---------------------------------------------------------------------------
  -- CPU
  ---------------------------------------------------------------------------

  cpu : entity work.T80se
    generic map (
      Mode    => 0,
      T2Write => 1,
      IOWait  => 1
    )
    port map (
      RESET_n => reset_n,
      CLK_n   => clk,
      CLKEN   => ce_cpu,
      WAIT_n  => wait_n,
      INT_n   => int_n,
      NMI_n   => '1',
      BUSRQ_n => '1',
      M1_n    => m1_n,
      MREQ_n  => mreq_n,
      IORQ_n  => iorq_n,
      RD_n    => rd_n,
      WR_n    => wr_n,
      RFSH_n  => open,
      HALT_n  => open,
      BUSAK_n => open,
      A       => cpu_a,
      DI      => cpu_di,
      DO      => cpu_do
    );

  mem_wr <= not mreq_n and not wr_n;
  io_rd  <= not iorq_n and not rd_n and m1_n;   -- M1 + IORQ is an interrupt acknowledge
  io_wr  <= not iorq_n and not wr_n;

  ---------------------------------------------------------------------------
  -- Wait states, modelled gate by gate on the system clock. Each ce_cpu is
  -- a rising edge of the CPU clock.
  --
  -- U39 (two D flip-flops on the CPU clock): A samples M1 and drives WAIT;
  -- B samples A and, when low, presets A at once. So an M1 cycle gets one
  -- wait state: A goes low at the start of T2, B follows a clock later and
  -- sets A again.
  --
  -- U127 (two J-K flip-flops, held clear while there is no graphics RAM
  -- request): A sets when SWCLK falls (the CPU's turn begins), B when SWCLK
  -- rises after that (the turn has been used). VIWT = a graphics RAM
  -- access with B not yet set; it clears U39 A (WAIT low) and presets B.
  -- WAIT goes high again at the first CPU clock after VIWT ends.
  --
  -- A real Z80 samples WAIT at the falling clock edge in T2 (and Tw); the
  -- T80 looks at WAIT_n at the clock enable that ends T2. So WAIT is
  -- sampled half a CPU clock (two system clocks) after ce_cpu and given to
  -- the T80 for its next clock enable.
  ---------------------------------------------------------------------------
  vir_acc <= not mreq_n and sel_vir;
  vir_req <= vir_acc and (not rd_n or not wr_n);
  viwt    <= vir_acc and not u127b and waits;

  process (clk)
    variable a, b : std_logic;
  begin
    if rising_edge(clk) then
      swclk_d <= swclk;
      if vir_req = '0' then
        u127a <= '0';
        u127b <= '0';
      elsif swclk_d = '1' and swclk = '0' then
        u127a <= not u127b;
      elsif swclk_d = '0' and swclk = '1' then
        u127b <= u127b or u127a;
      end if;

      a := u39a;
      b := u39b;
      if ce_cpu = '1' then
        a := m1_n or not waits;
        b := u39a;
      end if;
      if viwt = '1' then
        a := '0';
        b := '1';
      elsif b = '0' then
        a := '1';
      end if;
      u39a <= a;
      u39b <= b;

      if ce_cpu = '1' then
        ph <= 0;
      elsif ph /= 7 then
        ph <= ph + 1;
      end if;
      if ph = 1 then                    -- the second clock after ce_cpu
        wait_n <= u39a;
      end if;
      if reset = '1' then
        wait_n <= '1';
      end if;
    end if;
  end process;

  io_dev   <= cpu_a(4 downto 2);
  io_lo    <= '1' when cpu_a(7 downto 5) = "000" else '0';
  io_rd_lo <= io_rd and io_lo;
  io_wr_lo <= io_wr and io_lo;

  ---------------------------------------------------------------------------
  -- CTC (18-1B) and interrupts
  ---------------------------------------------------------------------------

  -- 2 MHz: every other 4 MHz CPU clock enable (MAME: 8 MHz / 4)
  process (clk)
  begin
    if rising_edge(clk) then
      if ce_cpu = '1' then
        ce_half <= not ce_half;
      end if;
      -- end of an I/O write: the CTC takes each write once
      io_wr_d <= io_wr;
      if io_wr = '1' then
        wr_data <= cpu_do;
        wr_addr <= cpu_a(7 downto 0);
      end if;
      if io_rd = '1' then
        rd_addr <= cpu_a(7 downto 0);
      end if;
      -- opcode fetches, for RETI
      fetch_act_d <= fetch_act;
      if fetch_act = '1' then
        fetch_data <= cpu_di;
      end if;
    end if;
  end process;

  ce_2m     <= ce_cpu and ce_half;
  ce_ctc    <= ce_cpu;                 -- the CTC runs on the CPU clock
  trg_2m    <= ce_half;                -- TRG0/1: every other CTC clock = 2 MHz
  ctc_ch    <= wr_addr(1 downto 0) when ctc_wr = '1' else cpu_a(1 downto 0);
  ctc_wr    <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 2) = "000110" else '0';
  iack      <= not m1_n and not iorq_n;
  fetch_act <= not m1_n and not mreq_n and not rd_n;
  fetch_end <= fetch_act_d and not fetch_act;

  ctc : entity work.z80_ctc
    port map (
      clk     => clk,
      reset   => reset,
      ce      => ce_ctc,
      ch      => ctc_ch,
      wr      => ctc_wr,
      din     => wr_data,
      dout    => ctc_dout,
      int_n   => ctc_int_n,
      iack    => iack,
      vector  => ctc_vector,
      ieo     => ctc_ieo,
      ack_mine => ctc_mine,
      fetch   => fetch_end,
      fetch_d => fetch_data,
      trg     => ctc_zc(2) & ctc_zc(0) & trg_2m & trg_2m,
      zc      => ctc_zc
    );

  int_n <= ctc_int_n and dart_int_n and pio_int_n;

  ---------------------------------------------------------------------------
  -- DART (04-07): A0 = channel B, A1 = control (MAME: cd_ba). In the daisy
  -- chain between the CTC and the PIO. Clocks as in MAME: CTC ZC/TO0 (BAR0)
  -- is RxCA and TxCA (the board's switch ST can also give TxCA from ZC/TO2;
  -- not modelled), ZC/TO1 is RxTxCB. Channel B has nothing connected.
  ---------------------------------------------------------------------------

  dart_wr <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 2) = "000001" else '0';
  dart_rd <= '1' when io_rd_d = '1' and io_rd = '0' and rd_addr(7 downto 2) = "000001" else '0';
  dart_a  <= wr_addr(1 downto 0) when dart_wr = '1' else
             rd_addr(1 downto 0) when dart_rd = '1' else cpu_a(1 downto 0);

  dart : entity work.z80_dart
    port map (
      clk      => clk,
      reset    => reset,
      ba       => dart_a(0),
      cd       => dart_a(1),
      wr       => dart_wr,
      rd       => dart_rd,
      din      => wr_data,
      dout     => dart_dout,
      txca     => ctc_zc(0),
      rxca     => ctc_zc(0),
      txda     => sera_txd,
      rxda     => sera_rxd,
      rtsa_n   => open,
      dtra_n   => sera_dtr_n,
      ctsa_n   => sera_cts_n,
      dcda_n   => sera_dcd_n,
      txcb     => ctc_zc(1),
      rxcb     => ctc_zc(1),
      txdb     => open,
      rtsb_n   => open,
      dtrb_n   => open,
      exta          => sera_ext,
      exta_rx_data  => sera_rx_data,
      exta_rx_valid => sera_rx_valid,
      exta_rx_ready => sera_rx_ready,
      exta_tx_data  => sera_tx_data,
      exta_tx_done  => sera_tx_done,
      int_n    => dart_int_n,
      iei      => ctc_ieo,
      ieo      => dart_ieo,
      up_req   => not ctc_int_n,
      iack     => iack,
      vector   => dart_vector,
      ack_mine => dart_mine,
      fetch    => fetch_end,
      fetch_d  => fetch_data
    );

  ---------------------------------------------------------------------------
  -- PIO (08-0B): A0 = port B, A1 = control. Each write is passed on once,
  -- at the end of the I/O cycle.
  ---------------------------------------------------------------------------

  pio_wr <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 2) = "000010" else '0';
  pio_a  <= wr_addr(1 downto 0) when pio_wr = '1' else cpu_a(1 downto 0);
  -- Printer port sync: the cable from the video expansion port (sheet 5:
  -- pin 27 VSYNC, pin 16 /HSYNC) to the printer port. VSYNC is active high,
  -- HSYNC active low, so "The Hollow" (interrupt word 97, mask FD: bit 1
  -- low) interrupts at the START of HSYNC. (With HSYNC active high, as in
  -- the MiSTer core, the interrupt comes at the end of HSYNC, 96 dots late,
  -- and the demo's mode writes land in the picture.)
  --
  -- The HSYNC to the PIO is delayed by PR_HSYNC_DELAY dots, calibrated with
  -- "The Hollow": the demo switches the mode register to
  -- "hold" about 205 dots after its HSYNC interrupt, and on the real machine
  -- that write must land in the left border (dots 0 to about 110) both in
  -- the cube part (later: short lines at the left edge) and in the tunnel
  -- part (earlier: the held colour comes from the blanking, and the bands
  -- above and below flash). Without a delay it lands at dots 11-31 in the
  -- cube part and 1262-32 in the tunnel part, so the real path from HSYNC to
  -- the write is about 20-75 dots longer than in this model; 48 is the
  -- middle. Where the difference comes from (PIO, interrupt acknowledge or
  -- the expansion port's /HSYNC) is not known.
  pr_hs_dly(0) <= hsync_n;
  gen_hs_dly : for i in 1 to PR_HSYNC_DELAY generate
    process (clk)
    begin
      if rising_edge(clk) then
        if ce_pix = '1' then
          pr_hs_dly(i) <= pr_hs_dly(i - 1);
        end if;
      end if;
    end process;
  end generate;

  pio_pa_in <= x"FF" when pr_sync = '0' else
               "111111" & pr_hs_dly(PR_HSYNC_DELAY) & not vsync_n when PR_HSYNC_LOW else
               "111111" & not pr_hs_dly(PR_HSYNC_DELAY) & not vsync_n;

  pio : entity work.z80_pio
    port map (
      clk      => clk,
      reset    => reset,
      sel_b    => pio_a(0),
      cd       => pio_a(1),
      wr       => pio_wr,
      din      => wr_data,
      dout     => pio_dout,
      pa_in    => pio_pa_in,
      pa_out   => pio_pa_out,
      pa_dir   => open,
      pb_in    => pio_pb_in,
      pb_out   => pio_pb_out,
      pb_dir   => pio_pb_dir,
      int_n    => pio_int_n,
      iei      => dart_ieo,
      ieo      => open,
      up_req   => not (ctc_int_n and dart_int_n),
      iack     => iack,
      vector   => pio_vector,
      ack_mine => pio_mine,
      fetch    => fetch_end,
      fetch_d  => fetch_data
    );

  -- the printer on the printer port (see tiki_printer)
  printer : entity work.tiki_printer
    port map (
      clk    => clk,
      reset  => reset,
      enable => pr_on,
      pa_out => pio_pa_out,
      pb_out => pio_pb_out,
      pb_dir => pio_pb_dir,
      pb_in  => pio_pb_in,
      data   => pr_data,
      stb    => pr_stb,
      busy   => pr_busy
    );

  ---------------------------------------------------------------------------
  -- Floppy controller (10-13). Each register access is passed on once, at
  -- the end of the I/O cycle.
  ---------------------------------------------------------------------------

  fdc_wr   <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 2) = "000100" else '0';
  fdc_rd   <= '1' when io_rd_d = '1' and io_rd = '0' and rd_addr(7 downto 2) = "000100" else '0';
  fdc_addr <= wr_addr(1 downto 0) when fdc_wr = '1' else
              rd_addr(1 downto 0) when fdc_rd = '1' else
              cpu_a(1 downto 0);

  fdc : entity work.tiki_fdc
    port map (
      clk      => clk,
      reset    => reset,
      addr     => fdc_addr,
      wr       => fdc_wr,
      rd       => fdc_rd,
      din      => wr_data,
      dout     => fdc_dout,
      sel      => sysreg(1 downto 0),
      motor    => sysreg(6),
      sden     => sysreg(4),
      size0    => fd_size0,
      size1    => fd_size1,
      base0    => fd_base0,
      base1    => fd_base1,
      wprot    => fd_wprot,
      mem_addr => fd_mem_addr,
      mem_rd   => fd_mem_rd,
      mem_wr   => fd_mem_wr,
      mem_dout => fd_mem_dout,
      mem_din  => fd_mem_din,
      mem_ack  => fd_mem_ack,
      busy_out => fd_busy,
      step_out => fd_step
    );

  fd_motor  <= sysreg(6);
  fd_loaded <= '1' when (sysreg(0) = '1' and unsigned(fd_size0) /= 0) or
                        (sysreg(1) = '1' and unsigned(fd_size1) /= 0) else '0';

  ---------------------------------------------------------------------------
  -- Hard disk card (20-27), passed on once at the end of the I/O cycle
  ---------------------------------------------------------------------------

  hdc_wr   <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 3) = "00100" else '0';
  hdc_rd   <= '1' when io_rd_d = '1' and io_rd = '0' and rd_addr(7 downto 3) = "00100" else '0';
  hdc_addr <= wr_addr(2 downto 0) when hdc_wr = '1' else
              rd_addr(2 downto 0) when hdc_rd = '1' else
              cpu_a(2 downto 0);

  hdc : entity work.tiki_hdc
    port map (
      clk       => clk,
      reset     => reset,
      addr      => hdc_addr,
      wr        => hdc_wr,
      rd        => hdc_rd,
      din       => wr_data,
      dout      => hdc_dout,
      mounted   => hd_mounted,
      req_rd    => hd_req_rd,
      req_wr    => hd_req_wr,
      req_drive => hd_req_drive,
      req_block => hd_req_block,
      done      => hd_done,
      done_err  => hd_done_err,
      buf_rst   => hd_buf_rst,
      buf_rd    => hd_buf_rd,
      buf_wr    => hd_buf_wr,
      buf_din   => hd_buf_din,
      buf_q     => hd_buf_q,
      busy_out  => hd_busy
    );

  ---------------------------------------------------------------------------
  -- Memory
  ---------------------------------------------------------------------------

  memdec : entity work.tiki_memdec
    port map (
      mdis => '1',
      vire => sysreg(3),
      rome => sysreg(2),
      a    => cpu_a(15 downto 13),
      rom0 => sel_rom0,
      rom1 => sel_rom1,
      vir  => sel_vir,
      ram0 => sel_ram0
    );

  process (clk)
  begin
    if rising_edge(clk) then
      if mem_wr = '1' and sel_ram0 = '1' then
        ram(to_integer(unsigned(cpu_a))) <= cpu_do;
      end if;
      ram_q <= ram(to_integer(unsigned(cpu_a)));
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      if rom_wr = '1' then
        rom(to_integer(unsigned(rom_addr))) <= rom_data;
      end if;
      rom_q <= rom(to_integer(unsigned(cpu_a(12 downto 0))));
    end if;
  end process;

  vid_we <= mem_wr and sel_vir;

  ---------------------------------------------------------------------------
  -- Graphics
  ---------------------------------------------------------------------------

  video : entity work.tiki_video
    generic map (
      EXT_PORT => EXT_VIDEO
    )
    port map (
      clk      => clk,
      ce_pix   => ce_pix,
      reset    => reset,
      cpu_addr => cpu_a(14 downto 0),
      cpu_din  => cpu_do,
      cpu_dout => vid_dout,
      cpu_we   => vid_we,
      io_addr  => cpu_a(4 downto 0),
      io_din   => cpu_do,
      io_wr    => io_wr_lo,
      scroll   => ay_port_a,
      rgb      => rgb,
      de       => de,
      hsync_n  => hsync_n,
      vsync_n  => vsync_n,
      ext_clk  => ext_clk,
      ext_addr => ext_addr,
      ext_q    => ext_q,
      ext_sync => ext_sync,
      swclk    => swclk
    );


  ---------------------------------------------------------------------------
  -- AY-3-8912 (16 address, 17 data), each write passed on once
  ---------------------------------------------------------------------------
  ay_addr_wr <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 0) = x"16" else '0';
  ay_data_wr <= '1' when io_wr_d = '1' and io_wr = '0' and wr_addr(7 downto 0) = x"17" else '0';

  ay : entity work.ay8912
    port map (
      clk     => clk,
      reset   => reset,
      ce      => ce_2m,               -- 2 MHz (MAME: 8 MHz / 4)
      addr_wr => ay_addr_wr,
      data_wr => ay_data_wr,
      din     => wr_data,
      dout    => ay_dout,
      port_a  => ay_port_a,
      audio   => audio,
      ch_a    => open,
      ch_b    => open,
      ch_c    => open
    );

  ---------------------------------------------------------------------------
  -- I/O writes: system register, keyboard counter reset
  ---------------------------------------------------------------------------

  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        sysreg  <= (others => '0');
        key_col <= (others => '0');
      else
        io_rd_d <= io_rd;

        if io_wr_lo = '1' then
          case io_dev is
            when "000" =>                                   -- 00-03 KEYS
              key_col <= (others => '0');
            when "111" =>                                   -- 1C-1F SYL
              sysreg <= cpu_do;
            when others =>
              null;
          end case;
        end if;

        -- Keyboard: the column counter steps after each read of 00-03
        if io_rd_d = '1' and io_rd = '0' and rd_addr(7 downto 2) = "000000" then
          key_col <= key_col + 1;
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Read data multiplexer
  ---------------------------------------------------------------------------

  process (key_col, keys)
    variable c : integer;
  begin
    c := to_integer(key_col);
    if c < 12 then
      key_data <= not keys(c*8 + 7 downto c*8);     -- active low
    else
      key_data <= (others => '1');
    end if;
  end process;

  process (all)
  begin
    -- Memory data follows the address only (not the strobes), so it is valid
    -- whenever the T80 samples it.
    cpu_di <= (others => '1');
    if iorq_n = '1' then
      if sel_rom0 = '1' then
        cpu_di <= rom_q;
      elsif sel_rom1 = '1' then
        cpu_di <= (others => '1');                   -- empty socket U9
      elsif sel_vir = '1' then
        cpu_di <= vid_dout;
      elsif sel_ram0 = '1' then
        cpu_di <= ram_q;
      end if;
    elsif iack = '1' then
      if pio_mine = '1' then                         -- interrupt acknowledge
        cpu_di <= pio_vector;
      elsif dart_mine = '1' then
        cpu_di <= dart_vector;
      else
        cpu_di <= ctc_vector;
      end if;
    elsif io_rd = '1' and cpu_a(7 downto 3) = "00100" then
      cpu_di <= hdc_dout;                            -- 20-27 hard disk
    elsif io_rd_lo = '1' then
      case io_dev is
        when "110" =>
          cpu_di <= ctc_dout;
        when "010" =>
          cpu_di <= pio_dout;
        when "001" =>
          cpu_di <= dart_dout;
        when "100" =>
          cpu_di <= fdc_dout;
        when "000" =>
          cpu_di <= key_data;
        when "101" =>
          if cpu_a(1 downto 0) = "11" then
            cpu_di <= ay_dout;
          end if;
        when others =>
          null;                                      -- not implemented: FF
      end case;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Outputs
  ---------------------------------------------------------------------------

  -- MAME: bit 5 = _LMP0 (GRAFIKK), bit 7 = _LMP1 (LOCK). Active low.
  led_grafikk <= not sysreg(5);
  led_lock    <= not sysreg(7);
  sysreg_out  <= sysreg;

end architecture;
