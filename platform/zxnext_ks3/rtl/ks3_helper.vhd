-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_helper.vhd  -  Helper CPU for the SD card and the disk images
--
-- A T80 (Z80) on the 20 MHz system clock, separate from the Tiki. Its program
-- and data are in the SRAM (machines/tiki100/TIKIHELP.BIN, loaded by the Next
-- firmware with resource=TIKIHELP.BIN,1). Every memory access goes through
-- the SRAM arbiter; the CPU waits (WAIT_n) until it is done.
--
-- Memory
--   0000-BFFF  SRAM 004000-00FFFF (program and data, 48K)
--   C000-FFFF  window: SRAM page "bank" (16K pages, 0-255)
--
-- I/O ports
--   00     SPI data: write = send a byte (and receive one; the CPU waits
--          if the last transfer is still running), read = last byte
--   01     read: bit 0 = SPI busy. write: bit 0 = select card 0, bit 1 = card 1
--   02     SPI clock divider (SCK = 10 MHz / (div + 1))
--   03     SPI streaming, for INIR / OTIR: the CPU waits until the SPI is
--          free; a read returns the last byte received and starts the next
--          transfer (sending FF), a write starts a transfer with the byte
--   08     window page (r/w)
--   10-12  drive A image size in bytes (low, middle, high 4 bits); 0 = no disk
--   13     drive A: bit 0 = write protect
--   14-17  drive B, the same
--   18     FDC write counter (read): +1 for every byte the FDC writes
--   20, 21 dirty bitmap index (bits 7-0, bit 8)
--   22     read: dirty bitmap byte at the index, cleared, index + 1 (the CPU
--          waits a few clocks; the bitmap is a block RAM)
--          Bitmap bit n of byte i: 512-byte block (i mod 256) * 8 + n of
--          drive A (i < 256) or drive B (i >= 256), counted from the start of
--          the image.
--   30, 31 millisecond timer: reading 30 latches the 16-bit count and
--          returns the low byte; 31 returns the high byte
--   50, 51 on-screen text address (bits 7-0, bits 10-8): row * 64 + column
--   52     write: character at the text address, address + 1
--   53     bit 0 = show the text window (r/w)
--   60-6B  read: Tiki key matrix column 0-11 (1 = pressed), Next and PS/2
--          keyboards together
--   6C     read: bit 0 = menu button (DRIVE side button or F12 on PS/2),
--          bit 1 = help button (NMI side button or F11 on PS/2)
--   70     read: hard disk request: bit 0 = read a sector into the buffer,
--          bit 1 = write the buffer to a sector, bit 2 = drive (0 or 1).
--          write: the request is done, bit 0 = it failed
--   71, 72 read: the request's block number (512-byte blocks from the start
--          of the image; bits 7-0, bits 12-8)
--   73     write: hard disk buffer index to 0
--   74     hard disk buffer byte at the index (r/w), index + 1 (for INIR,
--          OTIR)
--   75     bits 1-0: hard disk 0/1 has an image (r/w)
--   41     bit 0 = floppy drive sounds on, bit 1 = printer port sync
--          (VSYNC/HSYNC on PIO port A, for the Darklite demos), bit 2 =
--          printer connected (r/w; bits 0 and 1 are 1 after reset, bit 2
--          is 0, so with no helper program the Tiki sees no printer and
--          does not wait for one)
--   42     read: bit 0 = a printed byte is waiting
--   43     read: the next printed byte (taken at the end of the read).
--          The Tiki's printed bytes wait in a 256-byte buffer; while it is
--          full the printer is busy and the Tiki waits.
--   40     bit 0 = pause the Tiki, bit 1 = hold the Tiki in reset, bit 2 =
--          the Tiki sees no keys (r/w);
--          0 after reset, so the Tiki runs even without the helper program
--   FE     read: hardware version (HW_VERSION)
--   FF     write: debug character (printed by the testbench)
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_helper is
  generic (
    HW_VERSION : natural := 5;           -- 2: hard disk ports 70-75, 3: port 41,
                                         -- 4: port 41 bit 1, 5: printer (41 bit 2,
                                         -- 42, 43)
    PROG_BASE  : natural := 16#004000#;
    BASE_A     : natural := 16#100000#;
    BASE_B     : natural := 16#200000#
  );
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;

    -- SRAM arbiter
    mem_req    : out std_logic;
    mem_we     : out std_logic;
    mem_addr   : out std_logic_vector(21 downto 0);
    mem_wdata  : out std_logic_vector(7 downto 0);
    mem_rdata  : in  std_logic_vector(7 downto 0);
    mem_ack    : in  std_logic;

    -- SD card
    sd_cs_n    : out std_logic_vector(1 downto 0);
    sd_sck     : out std_logic;
    sd_mosi    : out std_logic;
    sd_miso    : in  std_logic;

    -- drives (to the FDC)
    size_a     : out std_logic_vector(19 downto 0);
    size_b     : out std_logic_vector(19 downto 0);
    wprot      : out std_logic_vector(1 downto 0);
    -- FDC writes into the SRAM (one-clock strobe with the address)
    fdc_wr     : in  std_logic;
    fdc_addr   : in  std_logic_vector(21 downto 0);

    -- hard disk card (to tiki_hdc)
    hd_mounted : out std_logic_vector(1 downto 0);
    hd_req_rd  : in  std_logic;
    hd_req_wr  : in  std_logic;
    hd_drive   : in  std_logic;
    hd_block   : in  std_logic_vector(12 downto 0);
    hd_done    : out std_logic;
    hd_done_err : out std_logic;
    hd_buf_rst : out std_logic;
    hd_buf_rd  : out std_logic;
    hd_buf_wr  : out std_logic;
    hd_buf_din : out std_logic_vector(7 downto 0);
    hd_buf_q   : in  std_logic_vector(7 downto 0);

    -- Tiki control
    tiki_pause : out std_logic;
    tiki_reset : out std_logic;
    keys_block : out std_logic;                 -- the Tiki sees no keys
    snd_drive  : out std_logic;                 -- floppy drive sounds on
    pr_sync    : out std_logic;                 -- printer port sync on
    -- the Tiki's printer
    pr_on      : out std_logic;                 -- a printer is connected
    pr_data    : in  std_logic_vector(7 downto 0) := (others => '0');
    pr_stb     : in  std_logic := '0';          -- one clock per printed byte
    pr_busy    : out std_logic;                 -- the buffer is full

    -- menu: keys, button and the on-screen text window
    keys       : in  std_logic_vector(95 downto 0);
    menu_btn   : in  std_logic;
    help_btn   : in  std_logic;
    osd_we     : out std_logic;
    osd_addr   : out std_logic_vector(10 downto 0);
    osd_data   : out std_logic_vector(7 downto 0);
    osd_show   : out std_logic;

    -- debug characters
    dbg_wr     : out std_logic;
    dbg_char   : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of ks3_helper is
  signal reset_n  : std_logic;
  signal a        : std_logic_vector(15 downto 0);
  signal di, dout  : std_logic_vector(7 downto 0);
  signal mreq_n, iorq_n, rd_n, wr_n, rfsh_n, m1_n : std_logic;
  signal wait_n   : std_logic;

  -- memory access
  signal acc      : std_logic;
  signal served   : std_logic := '0';
  signal pending  : std_logic := '0';
  signal mem_q    : std_logic_vector(7 downto 0) := (others => '0');
  signal bank     : std_logic_vector(7 downto 0) := (others => '0');

  -- I/O
  signal io_rd, io_wr : std_logic;
  signal io_rd_d, io_wr_d : std_logic := '0';
  signal io_q     : std_logic_vector(7 downto 0);

  -- SPI
  signal spi_start : std_logic := '0';
  signal spi_tx    : std_logic_vector(7 downto 0) := x"FF";
  signal spi_rx    : std_logic_vector(7 downto 0);
  signal spi_busy  : std_logic;
  signal spi_div   : std_logic_vector(7 downto 0) := x"18";
  signal cs_sel    : std_logic_vector(1 downto 0) := "00";
  signal spi_any   : std_logic;                 -- busy or about to start
  signal spi_io    : std_logic;                 -- I/O cycle that must wait
  signal io_done   : std_logic := '0';          -- this I/O cycle is done
  signal p3_q      : std_logic_vector(7 downto 0) := x"FF";

  -- drives
  signal sz_a, sz_b : std_logic_vector(19 downto 0) := (others => '0');
  signal wp         : std_logic_vector(1 downto 0) := "00";
  signal wcount     : unsigned(7 downto 0) := (others => '0');

  -- dirty bitmap: 512 bytes in a block RAM, one read-modify-write at a time
  type bitmap_t is array (0 to 511) of std_logic_vector(7 downto 0);
  signal bitmap    : bitmap_t := (others => (others => '0'));
  signal bm_addr   : unsigned(8 downto 0) := (others => '0');
  signal bm_we     : std_logic := '0';
  signal bm_wd     : std_logic_vector(7 downto 0) := (others => '0');
  signal bm_q      : std_logic_vector(7 downto 0);
  type bm_state_t is (B_IDLE, B_WAIT, B_GOT);
  signal bm_st     : bm_state_t := B_IDLE;
  signal bm_rc     : std_logic := '0';          -- the operation is read-and-clear
  signal bm_bit    : natural range 0 to 7 := 0;
  signal rc_io     : std_logic;                 -- CPU reads port 22
  signal bm_done   : std_logic := '0';          -- port 22 byte is ready
  signal d_idx     : unsigned(8 downto 0) := (others => '0');
  signal d_q       : std_logic_vector(7 downto 0) := (others => '0');
  signal set_pend  : std_logic := '0';
  signal set_idx   : unsigned(8 downto 0) := (others => '0');
  signal set_bit   : natural range 0 to 7 := 0;

  -- timer
  signal us_div    : natural range 0 to 19999 := 0;
  signal ms        : unsigned(15 downto 0) := (others => '0');
  signal ms_hi     : std_logic_vector(7 downto 0) := (others => '0');

  signal ctrl      : std_logic_vector(2 downto 0) := "000";  -- Tiki runs
  signal t_addr    : unsigned(10 downto 0) := (others => '0');
  signal show_r    : std_logic := '0';
  signal keys_s1, keys_s2 : std_logic_vector(95 downto 0) := (others => '0');
  signal btn_s     : std_logic_vector(1 downto 0) := "00";
  signal hbtn_s    : std_logic_vector(1 downto 0) := "00";
  signal key_col   : std_logic_vector(7 downto 0);
  signal hd_mnt    : std_logic_vector(1 downto 0) := "00";
  signal snd_on    : std_logic := '1';
  signal psync_on  : std_logic := '1';
  signal prn_on    : std_logic := '0';
  -- printed bytes: 256-byte buffer (distributed RAM)
  type prn_mem_t is array (0 to 255) of std_logic_vector(7 downto 0);
  signal prn_mem   : prn_mem_t;
  signal prn_wp, prn_rp : unsigned(7 downto 0) := (others => '0');
  signal prn_have, prn_full, prn_pop : std_logic;
  signal rd_port   : std_logic_vector(7 downto 0) := (others => '0');
  signal wr_once   : std_logic;
begin

  reset_n <= not reset;

  cpu : entity work.T80se
    generic map (Mode => 0, T2Write => 1, IOWait => 1)
    port map (
      RESET_n => reset_n, CLK_n => clk, CLKEN => '1',
      WAIT_n => wait_n, INT_n => '1', NMI_n => '1', BUSRQ_n => '1',
      M1_n => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
      RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
      HALT_n => open, BUSAK_n => open,
      A => a, DI => di, DO => dout);

  ---------------------------------------------------------------------------
  -- memory: every access waits for the SRAM arbiter
  ---------------------------------------------------------------------------
  acc    <= '1' when mreq_n = '0' and rfsh_n = '1' and (rd_n = '0' or wr_n = '0') else '0';
  spi_any <= spi_busy or spi_start;
  spi_io  <= '1' when iorq_n = '0' and m1_n = '1' and (rd_n = '0' or wr_n = '0') and
                      (a(7 downto 0) = x"03" or (a(7 downto 0) = x"00" and wr_n = '0'))
             else '0';
  rc_io   <= '1' when iorq_n = '0' and m1_n = '1' and rd_n = '0' and a(7 downto 0) = x"22"
             else '0';
  wait_n <= '0' when (acc = '1' and served = '0') or
                     ((spi_io = '1' or rc_io = '1') and io_done = '0') else '1';

  mem_req   <= pending;
  mem_wdata <= dout;

  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        served  <= '0';
        pending <= '0';
      elsif acc = '0' then
        served <= '0';
      elsif served = '0' and pending = '0' then
        pending <= '1';
        mem_we  <= not wr_n;
        if a(15 downto 14) = "11" then
          mem_addr <= bank & a(13 downto 0);
        else
          mem_addr <= std_logic_vector(to_unsigned(PROG_BASE, 22) +
                                       resize(unsigned(a), 22));
        end if;
      elsif pending = '1' and mem_ack = '1' then
        pending <= '0';
        served  <= '1';
        mem_q   <= mem_rdata;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- I/O
  ---------------------------------------------------------------------------
  io_rd <= '1' when iorq_n = '0' and rd_n = '0' and m1_n = '1' else '0';
  io_wr <= '1' when iorq_n = '0' and wr_n = '0' else '0';

  with a(7 downto 0) select io_q <=
    spi_rx                               when x"00",
    p3_q                                 when x"03",
    "0000000" & spi_busy                 when x"01",
    spi_div                              when x"02",
    bank                                 when x"08",
    sz_a(7 downto 0)                     when x"10",
    sz_a(15 downto 8)                    when x"11",
    "0000" & sz_a(19 downto 16)          when x"12",
    "0000000" & wp(0)                    when x"13",
    sz_b(7 downto 0)                     when x"14",
    sz_b(15 downto 8)                    when x"15",
    "0000" & sz_b(19 downto 16)          when x"16",
    "0000000" & wp(1)                    when x"17",
    std_logic_vector(wcount)             when x"18",
    std_logic_vector(d_idx(7 downto 0))  when x"20",
    "0000000" & d_idx(8)                 when x"21",
    d_q                                  when x"22",
    std_logic_vector(ms(7 downto 0))     when x"30",
    ms_hi                                when x"31",
    "00000" & ctrl                       when x"40",
    "00000" & prn_on & psync_on & snd_on when x"41",
    "0000000" & prn_have                 when x"42",
    prn_mem(to_integer(prn_rp))          when x"43",
    "00000" & hd_drive & hd_req_wr & hd_req_rd when x"70",
    hd_block(7 downto 0)                 when x"71",
    "000" & hd_block(12 downto 8)        when x"72",
    hd_buf_q                             when x"74",
    "000000" & hd_mnt                    when x"75",
    std_logic_vector(t_addr(7 downto 0)) when x"50",
    "00000" & std_logic_vector(t_addr(10 downto 8)) when x"51",
    "0000000" & show_r                   when x"53",
    key_col                              when x"60" | x"61" | x"62" | x"63" |
                                              x"64" | x"65" | x"66" | x"67" |
                                              x"68" | x"69" | x"6A" | x"6B",
    "000000" & hbtn_s(1) & btn_s(1)     when x"6C",
    std_logic_vector(to_unsigned(HW_VERSION, 8)) when x"FE",
    x"FF"                                when others;

  di <= mem_q when mreq_n = '0' else io_q;

  process (clk)
  begin
    if rising_edge(clk) then
      spi_start <= '0';
      dbg_wr    <= '0';
      io_rd_d   <= io_rd;
      io_wr_d   <= io_wr;
      if iorq_n = '1' then
        io_done <= '0';
      elsif bm_done = '1' then
        io_done <= '1';
      end if;

      -- millisecond timer
      if us_div = 19999 then
        us_div <= 0;
        ms     <= ms + 1;
      else
        us_div <= us_div + 1;
      end if;

      -- FDC writes are counted
      if fdc_wr = '1' then
        wcount <= wcount + 1;
      end if;

      if reset = '1' then
        cs_sel  <= "00";
        spi_div <= x"18";
        bank    <= (others => '0');
        sz_a    <= (others => '0');
        sz_b    <= (others => '0');
        wp      <= "00";
        ctrl    <= "000";
        hd_mnt  <= "00";
        snd_on  <= '1';
        psync_on <= '1';
        prn_on  <= '0';
        t_addr  <= (others => '0');
        show_r  <= '0';
      else
        -- start of an I/O read: latch the timer
        if io_rd = '1' and io_rd_d = '0' and a(7 downto 0) = x"30" then
          ms_hi <= std_logic_vector(ms(15 downto 8));
        end if;

        -- SPI ports: wait until the SPI is free, then act once
        if spi_io = '1' and io_done = '0' and spi_any = '0' then
          io_done   <= '1';
          spi_start <= '1';
          if wr_n = '0' then
            spi_tx <= dout;
          else
            spi_tx <= x"FF";
            p3_q   <= spi_rx;
          end if;
        end if;

        -- other I/O writes, once per cycle
        if io_wr = '1' and io_wr_d = '0' then
          case a(7 downto 0) is
            when x"01" => cs_sel <= dout(1 downto 0);
            when x"02" => spi_div <= dout;
            when x"08" => bank <= dout;
            when x"10" => sz_a(7 downto 0) <= dout;
            when x"11" => sz_a(15 downto 8) <= dout;
            when x"12" => sz_a(19 downto 16) <= dout(3 downto 0);
            when x"13" => wp(0) <= dout(0);
            when x"14" => sz_b(7 downto 0) <= dout;
            when x"15" => sz_b(15 downto 8) <= dout;
            when x"16" => sz_b(19 downto 16) <= dout(3 downto 0);
            when x"17" => wp(1) <= dout(0);
            when x"40" => ctrl <= dout(2 downto 0);
            when x"75" => hd_mnt <= dout(1 downto 0);
            when x"41" => snd_on <= dout(0); psync_on <= dout(1); prn_on <= dout(2);
            when x"50" => t_addr(7 downto 0) <= unsigned(dout);
            when x"51" => t_addr(10 downto 8) <= unsigned(dout(2 downto 0));
            when x"52" => t_addr <= t_addr + 1;
            when x"53" => show_r <= dout(0);
            when x"FF" => dbg_char <= dout; dbg_wr <= '1';
            when others => null;
          end case;
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Dirty bitmap. One operation at a time, three clocks each: address,
  -- read, write back. An FDC write sets the bit of its 512-byte block; a
  -- CPU read of port 22 gets the byte at d_idx and clears it. A mark that
  -- comes during a clear is done after it, so it is never lost.
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      if bm_we = '1' then
        bitmap(to_integer(bm_addr)) <= bm_wd;
      end if;
      bm_q <= bitmap(to_integer(bm_addr));
    end if;
  end process;

  process (clk)
    variable blk : unsigned(10 downto 0);
    variable v   : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      bm_we <= '0';
      -- a new mark from the FDC
      if fdc_wr = '1' then
        blk := unsigned(fdc_addr(19 downto 9));
        if unsigned(fdc_addr(21 downto 20)) = to_unsigned(BASE_A / 2**20, 2) then
          set_idx  <= '0' & blk(10 downto 3);
          set_bit  <= to_integer(blk(2 downto 0));
          set_pend <= '1';
        elsif unsigned(fdc_addr(21 downto 20)) = to_unsigned(BASE_B / 2**20, 2) then
          set_idx  <= '1' & blk(10 downto 3);
          set_bit  <= to_integer(blk(2 downto 0));
          set_pend <= '1';
        end if;
      end if;

      if reset = '1' then
        bm_st    <= B_IDLE;
        set_pend <= '0';
        d_idx    <= (others => '0');
        bm_done  <= '0';
      else
        bm_done <= '0';
        if io_wr = '1' and io_wr_d = '0' then
          if a(7 downto 0) = x"20" then d_idx(7 downto 0) <= unsigned(dout); end if;
          if a(7 downto 0) = x"21" then d_idx(8) <= dout(0); end if;
        end if;
        case bm_st is
          when B_IDLE =>
            if rc_io = '1' and io_done = '0' and bm_done = '0' then
              bm_addr <= d_idx;
              bm_rc   <= '1';
              bm_st   <= B_WAIT;
            elsif set_pend = '1' and fdc_wr = '0' then
              bm_addr  <= set_idx;
              bm_bit   <= set_bit;
              bm_rc    <= '0';
              set_pend <= '0';
              bm_st    <= B_WAIT;
            end if;
          when B_WAIT =>
            bm_st <= B_GOT;
          when B_GOT =>
            if bm_rc = '1' then
              d_q     <= bm_q;
              bm_wd   <= (others => '0');
              d_idx   <= d_idx + 1;
              bm_done <= '1';
            else
              v := bm_q;
              v(bm_bit) := '1';
              bm_wd <= v;
            end if;
            bm_we <= '1';
            bm_st <= B_IDLE;
        end case;
      end if;
    end if;
  end process;

  spi : entity work.spi_master
    port map (clk => clk, reset => reset, div => spi_div, start => spi_start,
              tx => spi_tx, rx => spi_rx, busy => spi_busy,
              sck => sd_sck, mosi => sd_mosi, miso => sd_miso);

  sd_cs_n    <= not cs_sel;
  size_a     <= sz_a;
  size_b     <= sz_b;
  wprot      <= wp;
  tiki_pause <= ctrl(0);
  tiki_reset <= ctrl(1);
  keys_block <= ctrl(2);
  snd_drive  <= snd_on;
  pr_sync    <= psync_on;
  pr_on      <= prn_on;

  ---------------------------------------------------------------------------
  -- Printed bytes: the Tiki's printer port writes, port 43 reads. One byte
  -- is kept free, so full = one more byte would meet the read pointer.
  ---------------------------------------------------------------------------
  prn_have <= '1' when prn_wp /= prn_rp else '0';
  prn_full <= '1' when prn_wp + 1 = prn_rp else '0';
  pr_busy  <= prn_full;
  prn_pop  <= '1' when io_rd_d = '1' and io_rd = '0' and rd_port = x"43" and prn_have = '1'
              else '0';

  process (clk)
  begin
    if rising_edge(clk) then
      if pr_stb = '1' and prn_full = '0' then
        prn_mem(to_integer(prn_wp)) <= pr_data;
      end if;
      if reset = '1' then
        prn_wp <= (others => '0');
        prn_rp <= (others => '0');
      else
        if pr_stb = '1' and prn_full = '0' then
          prn_wp <= prn_wp + 1;
        end if;
        if prn_pop = '1' then
          prn_rp <= prn_rp + 1;
        end if;
      end if;
    end if;
  end process;

  -- keys and menu button, synchronised
  process (clk)
  begin
    if rising_edge(clk) then
      keys_s1 <= keys;
      keys_s2 <= keys_s1;
      btn_s   <= btn_s(0) & menu_btn;
      hbtn_s  <= hbtn_s(0) & help_btn;
    end if;
  end process;

  key_col <= keys_s2(to_integer(unsigned(a(3 downto 0))) * 8 + 7 downto
                     to_integer(unsigned(a(3 downto 0))) * 8)
             when unsigned(a(3 downto 0)) < 12 else x"00";

  -- hard disk: strobes once per I/O cycle; a buffer read steps the index at
  -- the end of the cycle, after the CPU has taken the byte
  process (clk)
  begin
    if rising_edge(clk) then
      if io_rd = '1' then
        rd_port <= a(7 downto 0);
      end if;
    end if;
  end process;

  wr_once     <= '1' when io_wr = '1' and io_wr_d = '0' and reset = '0' else '0';
  hd_done     <= '1' when wr_once = '1' and a(7 downto 0) = x"70" else '0';
  hd_done_err <= dout(0);
  hd_buf_rst  <= '1' when wr_once = '1' and a(7 downto 0) = x"73" else '0';
  hd_buf_wr   <= '1' when wr_once = '1' and a(7 downto 0) = x"74" else '0';
  hd_buf_din  <= dout;
  hd_buf_rd   <= '1' when io_rd_d = '1' and io_rd = '0' and rd_port = x"74" else '0';
  hd_mounted  <= hd_mnt;

  -- text buffer writes: port 52, once per I/O cycle
  osd_we   <= '1' when io_wr = '1' and io_wr_d = '0' and a(7 downto 0) = x"52" else '0';
  osd_addr <= std_logic_vector(t_addr);
  osd_data <= dout;
  osd_show <= show_r;

end architecture;
