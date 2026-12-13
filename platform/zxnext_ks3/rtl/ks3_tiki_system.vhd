-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_tiki_system.vhd  -  Everything on the 20 MHz system clock
--
-- The Tiki-100 core, the helper CPU (SD card and disk images), the SRAM
-- arbiter and the ROM loader. The top level adds clocks, video output and the
-- keyboards; testbenches use this entity directly with SRAM and SD card
-- models.
--
-- Start-up: the ROM loader copies the 8 KB monitor ROM from SRAM page
-- ROM_PAGE into the core while the Tiki and the helper are held in reset.
-- Then both start. The helper can pause the Tiki or hold it in reset.
--
-- SRAM map: see ks3_helper.vhd and docs/technical-reference.md.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_tiki_system is
  generic (
    ROM_PAGE : natural := 0;
    DRIVESND_PAGE : natural := 4;          -- resource=DRIVESND.BIN,4 (SRAM 010000)
    BASE_A   : natural := 16#100000#;
    BASE_B   : natural := 16#200000#
  );
  port (
    clk        : in    std_logic;                     -- 20 MHz
    reset      : in    std_logic;
    btn_reset  : in    std_logic;                     -- restart the Tiki (synchronous, 1 = pressed)

    keys       : in    std_logic_vector(12*8-1 downto 0);

    -- video
    rgb        : out   std_logic_vector(7 downto 0);
    de         : out   std_logic;
    hsync_n    : out   std_logic;
    vsync_n    : out   std_logic;
    ext_clk    : in    std_logic;
    ext_addr   : in    std_logic_vector(10 downto 0);
    ext_q      : out   std_logic_vector(7 downto 0);
    ext_sync   : out   std_logic;
    audio      : out   unsigned(9 downto 0);         -- AY, 0-765
    drive_snd  : out   signed(15 downto 0);          -- floppy drive sounds

    -- serial channel A, whole characters, and its modem lines (ks3_modem)
    sera_tx_data  : out std_logic_vector(7 downto 0);
    sera_tx_done  : out std_logic;
    sera_rx_data  : in  std_logic_vector(7 downto 0) := (others => '0');
    sera_rx_valid : in  std_logic := '0';
    sera_rx_ready : out std_logic;
    sera_dtr_n    : out std_logic;
    sera_dcd_n    : in  std_logic := '0';
    sera_cts_n    : in  std_logic := '0';

    -- SRAM
    ram_addr   : out   std_logic_vector(20 downto 0);
    ram_data   : inout std_logic_vector(15 downto 0);
    ram_cs_n   : out   std_logic;
    ram_oe_n   : out   std_logic;
    ram_we_n   : out   std_logic;
    ram_lb_n   : out   std_logic;
    ram_ub_n   : out   std_logic;

    -- SD card
    sd_cs0_n   : out   std_logic;
    sd_cs1_n   : out   std_logic;
    sd_sck     : out   std_logic;
    sd_mosi    : out   std_logic;
    sd_miso    : in    std_logic;

    fd_busy    : out   std_logic;
    hd_busy    : out   std_logic;

    -- menu
    menu_btn   : in    std_logic := '0';
    help_btn   : in    std_logic := '0';
    osd_we     : out   std_logic;
    osd_addr   : out   std_logic_vector(10 downto 0);
    osd_data   : out   std_logic_vector(7 downto 0);
    osd_show   : out   std_logic;

    dbg_wr     : out   std_logic;
    dbg_char   : out   std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of ks3_tiki_system is
  -- ROM loader
  signal load_idx  : unsigned(12 downto 0) := (others => '0');
  signal load_done : std_logic := '0';
  signal load_req  : std_logic := '0';
  signal load_ack  : std_logic;
  signal rom_wr    : std_logic := '0';
  signal rom_addr  : std_logic_vector(12 downto 0) := (others => '0');

  -- SRAM users
  signal rdata     : std_logic_vector(7 downto 0);
  signal h_req, h_we, h_ack : std_logic;
  signal h_addr    : std_logic_vector(21 downto 0);
  signal h_wdata   : std_logic_vector(7 downto 0);
  signal f_rd, f_wr, f_ack : std_logic;
  signal f_addr    : std_logic_vector(21 downto 0);
  signal f_wdata   : std_logic_vector(7 downto 0);
  signal f_wr_done : std_logic;

  -- control
  signal ce_div    : natural range 0 to 4 := 0;
  signal ce_cpu    : std_logic := '0';
  signal tiki_rst  : std_logic;
  signal h_rst     : std_logic;
  signal pause, hold : std_logic;
  signal size_a, size_b : std_logic_vector(19 downto 0);
  signal wprot     : std_logic_vector(1 downto 0);
  signal sd_cs_n   : std_logic_vector(1 downto 0);
  signal keys_block : std_logic;
  signal tiki_keys : std_logic_vector(12*8-1 downto 0);

  -- floppy drive sounds (samples in SRAM, read through port 0 after the
  -- ROM is loaded)
  signal fd_step, fd_motor, fd_loaded, snd_drive : std_logic;
  signal pr_sync : std_logic;
  signal pr_on, pr_stb, pr_busy : std_logic;
  signal pr_data : std_logic_vector(7 downto 0);
  signal ds_req, ds_ack, ds_rst : std_logic;
  signal ds_addr   : std_logic_vector(21 downto 0);
  signal p0_req    : std_logic;
  signal p0_addr   : std_logic_vector(21 downto 0);

  -- hard disk card <-> helper
  signal hd_mounted : std_logic_vector(1 downto 0);
  signal hd_req_rd, hd_req_wr, hd_drive : std_logic;
  signal hd_block   : std_logic_vector(12 downto 0);
  signal hd_done, hd_done_err, hd_buf_rst, hd_buf_rd, hd_buf_wr : std_logic;
  signal hd_buf_din, hd_buf_q : std_logic_vector(7 downto 0);
begin

  ---------------------------------------------------------------------------
  -- ROM loader: 8 KB from SRAM page ROM_PAGE into the core's ROM
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      rom_wr <= '0';
      if reset = '1' then
        load_idx  <= (others => '0');
        load_done <= '0';
        load_req  <= '0';
      elsif load_done = '0' then
        if load_req = '0' then
          load_req <= '1';
        elsif load_ack = '1' then
          load_req <= '0';
          rom_addr <= std_logic_vector(load_idx);
          rom_wr   <= '1';
          if load_idx = 8191 then
            load_done <= '1';
          else
            load_idx <= load_idx + 1;
          end if;
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- SRAM
  ---------------------------------------------------------------------------
  sram : entity work.ks3_sram
    port map (
      clk => clk, reset => reset,
      p0_req => p0_req,
      p0_addr => p0_addr,
      p0_ack => load_ack,
      p1_req => h_req, p1_we => h_we, p1_addr => h_addr, p1_wdata => h_wdata, p1_ack => h_ack,
      p2_req => f_rd or f_wr, p2_we => f_wr, p2_addr => f_addr, p2_wdata => f_wdata,
      p2_ack => f_ack,
      rdata => rdata,
      ram_addr => ram_addr, ram_data => ram_data, ram_cs_n => ram_cs_n,
      ram_oe_n => ram_oe_n, ram_we_n => ram_we_n, ram_lb_n => ram_lb_n,
      ram_ub_n => ram_ub_n);

  f_wr_done <= f_ack and f_wr;

  -- port 0: the ROM loader, then the drive sounds
  p0_req  <= load_req when load_done = '0' else ds_req;
  p0_addr <= std_logic_vector(to_unsigned(ROM_PAGE * 16384, 22) + resize(load_idx, 22))
             when load_done = '0' else ds_addr;
  ds_ack  <= load_ack and load_done;
  ds_rst  <= reset or not load_done;

  drive : entity work.drive_sound
    generic map (CLK_HZ => 20000000, BASE => DRIVESND_PAGE * 16384)
    port map (
      clk => clk, reset => ds_rst, enable => snd_drive,
      motor => fd_motor, loaded => fd_loaded, step => fd_step,
      mem_req => ds_req, mem_addr => ds_addr, mem_ack => ds_ack, mem_data => rdata,
      sample => drive_snd);

  ---------------------------------------------------------------------------
  -- The Tiki-100: 4 MHz (every 5th clock), stopped while paused
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      if ce_div = 4 then
        ce_div <= 0;
        ce_cpu <= not pause;
      else
        ce_div <= ce_div + 1;
        ce_cpu <= '0';
      end if;
    end if;
  end process;

  tiki_rst <= reset or not load_done or btn_reset or hold;

  core : entity work.tiki100_core
    generic map (EXT_VIDEO => true)
    port map (
      clk         => clk,
      pr_sync     => pr_sync,
      pr_on       => pr_on,
      pr_data     => pr_data,
      pr_stb      => pr_stb,
      pr_busy     => pr_busy,
      reset       => tiki_rst,
      ce_pix      => '1',
      ce_cpu      => ce_cpu,
      rom_wr      => rom_wr,
      rom_addr    => rom_addr,
      rom_data    => rdata,
      keys        => tiki_keys,
      rgb         => rgb,
      de          => de,
      hsync_n     => hsync_n,
      vsync_n     => vsync_n,
      ext_clk     => ext_clk,
      ext_addr    => ext_addr,
      ext_q       => ext_q,
      ext_sync    => ext_sync,
      audio       => audio,
      -- channel A: the modem (ks3_modem) on the ESP
      sera_txd      => open,
      sera_cts_n    => sera_cts_n,
      sera_dcd_n    => sera_dcd_n,
      sera_dtr_n    => sera_dtr_n,
      sera_ext      => '1',
      sera_rx_data  => sera_rx_data,
      sera_rx_valid => sera_rx_valid,
      sera_rx_ready => sera_rx_ready,
      sera_tx_data  => sera_tx_data,
      sera_tx_done  => sera_tx_done,
      fd_size0    => size_a,
      fd_size1    => size_b,
      fd_base0    => std_logic_vector(to_unsigned(BASE_A, 22)),
      fd_base1    => std_logic_vector(to_unsigned(BASE_B, 22)),
      fd_wprot    => wprot,
      fd_mem_addr => f_addr,
      fd_mem_rd   => f_rd,
      fd_mem_wr   => f_wr,
      fd_mem_dout => f_wdata,
      fd_mem_din  => rdata,
      fd_mem_ack  => f_ack,
      fd_busy     => fd_busy,
      fd_step     => fd_step,
      fd_motor    => fd_motor,
      fd_loaded   => fd_loaded,
      hd_mounted   => hd_mounted,
      hd_req_rd    => hd_req_rd,
      hd_req_wr    => hd_req_wr,
      hd_req_drive => hd_drive,
      hd_req_block => hd_block,
      hd_done      => hd_done,
      hd_done_err  => hd_done_err,
      hd_buf_rst   => hd_buf_rst,
      hd_buf_rd    => hd_buf_rd,
      hd_buf_wr    => hd_buf_wr,
      hd_buf_din   => hd_buf_din,
      hd_buf_q     => hd_buf_q,
      hd_busy      => hd_busy,
      led_grafikk => open,
      led_lock    => open,
      sysreg_out  => open
    );

  ---------------------------------------------------------------------------
  -- Helper CPU
  ---------------------------------------------------------------------------
  h_rst <= reset or not load_done;
  tiki_keys <= (others => '0') when keys_block = '1' else keys;

  helper : entity work.ks3_helper
    generic map (BASE_A => BASE_A, BASE_B => BASE_B)
    port map (
      clk => clk, reset => h_rst,
      mem_req => h_req, mem_we => h_we, mem_addr => h_addr, mem_wdata => h_wdata,
      mem_rdata => rdata, mem_ack => h_ack,
      sd_cs_n => sd_cs_n, sd_sck => sd_sck, sd_mosi => sd_mosi, sd_miso => sd_miso,
      size_a => size_a, size_b => size_b, wprot => wprot,
      fdc_wr => f_wr_done, fdc_addr => f_addr,
      hd_mounted => hd_mounted, hd_req_rd => hd_req_rd, hd_req_wr => hd_req_wr,
      hd_drive => hd_drive, hd_block => hd_block, hd_done => hd_done,
      hd_done_err => hd_done_err, hd_buf_rst => hd_buf_rst, hd_buf_rd => hd_buf_rd,
      hd_buf_wr => hd_buf_wr, hd_buf_din => hd_buf_din, hd_buf_q => hd_buf_q,
      tiki_pause => pause, tiki_reset => hold, keys_block => keys_block,
      snd_drive => snd_drive,
      pr_sync   => pr_sync,
      pr_on     => pr_on,
      pr_data   => pr_data,
      pr_stb    => pr_stb,
      pr_busy   => pr_busy,
      keys => keys, menu_btn => menu_btn, help_btn => help_btn,
      osd_we => osd_we, osd_addr => osd_addr, osd_data => osd_data, osd_show => osd_show,
      dbg_wr => dbg_wr, dbg_char => dbg_char);

  sd_cs0_n <= sd_cs_n(0);
  sd_cs1_n <= sd_cs_n(1);

end architecture;
