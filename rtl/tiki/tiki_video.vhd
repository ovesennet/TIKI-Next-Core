-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_video.vhd  -  Tiki-100 (Kontiki-100) graphics subsystem
--
-- Based on schematics 29095-3 / 29095-4 and "Teknisk beskrivelse rev. C",
-- chapter 4 (pp. 1.28 - 1.34).
--
-- Implemented:
--   * 32 kB graphics RAM, organised as 16K x 16 bit (two 8-bit block RAMs)
--   * CPU access to graphics RAM (read/write), with scroll added to the
--     line address for the CPU as well, as the hardware does (fig. 4.2)
--   * Mode register (I/O 0C-0F) and colour register (I/O 14-15)
--   * 16 x 8 bit palette (RRRGGGBB), written at the end of every line
--     while bit 7 of the mode register is 1. The value is stored inverted.
--   * Native timing: 20 MHz dot clock, 64 us line, 256 active lines
--   * Mode (bits 5-4): 00 = hold, 01 = 2 colours/1024, 10 = 4 colours/512,
--     11 = 16 colours/256 dots per line
--
-- Corrected against MAME tiki100.cpp (see docs/research/mame-tiki100.md):
--   * The word is shifted out LSB first, and the byte with A0=0 is the
--     left half.
--   * The palette address is the 4 lowest bits of the shift register.
--   * A TEST pattern (bit 1 of the word number) is shifted in at bit 15.
--
-- Assumptions that still MUST be verified (marked ASSUMPTION in the code):
--   1. Placement of HSYNC and VSYNC within the blanking period.
--
-- Everything runs on a single system clock (clk) with clock enable
-- ce_pix = 20 MHz. The output has 15 kHz PAL timing.
--
-- External read port (generic EXT_PORT = true): a second copy of the
-- graphics RAM, written together with the first, that another module can
-- read on its own clock (ext_clk), and the line registers: for each of the
-- 256 visible lines, the palette, mode register and scroll as they were
-- when the line was drawn (taken at the start of the line, just after the
-- palette write). With them tiki_video_hd draws the same picture at another
-- timing for VGA/HDMI, including palette changes from line to line (raster
-- bars). The copy costs 8 more block RAMs (36 Kbit each), the line
-- registers 2.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_video is
  generic (
    H_SYNC_START : natural := 66;   -- ASSUMPTION: words (16 dots) from line start
    H_SYNC_LEN   : natural := 6;    -- 6 words = 96 dots = 4.8 us (fig. 4.3)
    V_TOTAL      : natural := 312;  -- 256 active + approx. 3.6 ms VBLANK (56 lines)
    V_SYNC_START : natural := 275;  -- ASSUMPTION (as the MiSTer core)
    V_SYNC_LEN   : natural := 4;    -- ASSUMPTION (as the MiSTer core)
    EXT_PORT     : boolean := false -- add the external read port
  );
  port (
    clk      : in  std_logic;
    ce_pix   : in  std_logic;                     -- 20 MHz clock enable
    reset    : in  std_logic;

    -- CPU to graphics RAM. Decoding (VIRE, address window, MREQ) is done
    -- outside. cpu_dout is valid one clock after the address is set.
    cpu_addr : in  std_logic_vector(14 downto 0);
    cpu_din  : in  std_logic_vector(7 downto 0);
    cpu_dout : out std_logic_vector(7 downto 0);
    cpu_we   : in  std_logic;                     -- one clock pulse per write

    -- I/O writes. The Tiki only decodes A0-A4 (ports 00-1F).
    io_addr  : in  std_logic_vector(4 downto 0);
    io_din   : in  std_logic_vector(7 downto 0);
    io_wr    : in  std_logic;                     -- one clock pulse per write

    -- The scroll register is the I/O port of the AY-3-8912 (U121, SCR0-7)
    scroll   : in  std_logic_vector(7 downto 0);

    -- Video out
    rgb      : out std_logic_vector(7 downto 0);  -- RRRGGGBB
    de       : out std_logic;                     -- 1 = visible dot
    hsync_n  : out std_logic;
    vsync_n  : out std_logic;

    -- External read port (EXT_PORT = true). ext_q is the 16-bit word at
    -- ext_addr (line & word, scroll NOT added), one ext_clk after the address.
    ext_clk  : in  std_logic := '0';
    ext_addr : in  std_logic_vector(13 downto 0) := (others => '0');
    ext_q    : out std_logic_vector(15 downto 0);

    -- Line registers (EXT_PORT = true), read on ext_clk one clock after
    -- ext_line: bits 8n+7..8n palette entry n, 135..128 mode register,
    -- 143..136 scroll
    ext_line : in  std_logic_vector(7 downto 0) := (others => '0');
    ext_regs : out std_logic_vector(143 downto 0);

    -- SWCLK (U101 QD on the board): bit 3 of the dot counter, 800 ns period,
    -- high in the second half of each 16-dot word. The CPU's graphics RAM
    -- wait states follow it (see tiki100_core).
    swclk    : out std_logic
  );
end entity;

architecture rtl of tiki_video is

  constant H_WORDS_ACTIVE : natural := 64;              -- 64 x 16 = 1024 dots
  constant H_WORDS_TOTAL  : natural := 80;              -- 80 x 16 = 1280 = 64 us
  constant H_TOTAL        : natural := H_WORDS_TOTAL * 16;
  constant V_ACTIVE       : natural := 256;

  -- Graphics RAM: low and high byte of each 16-bit word
  type ram_t is array (0 to 16383) of std_logic_vector(7 downto 0);
  signal ram_lo : ram_t := (others => (others => '0'));
  signal ram_hi : ram_t := (others => (others => '0'));

  type pal_t is array (0 to 15) of std_logic_vector(7 downto 0);
  signal palette : pal_t := (others => (others => '0'));

  signal hcnt : unsigned(10 downto 0) := (others => '0');  -- 0..1279
  signal vcnt : unsigned(8 downto 0)  := (others => '0');  -- 0..V_TOTAL-1

  signal mode_reg  : std_logic_vector(7 downto 0) := (others => '0');
  signal color_reg : std_logic_vector(7 downto 0) := (others => '0');

  signal vid_addr     : unsigned(13 downto 0);
  signal vid_q        : std_logic_vector(15 downto 0);
  signal cpu_ram_addr : unsigned(13 downto 0);
  signal cpu_q_lo     : std_logic_vector(7 downto 0);
  signal cpu_q_hi     : std_logic_vector(7 downto 0);
  signal cpu_a0_d     : std_logic := '0';

  signal sr     : std_logic_vector(15 downto 0) := (others => '0');  -- U102-U104
  signal idx    : std_logic_vector(3 downto 0)  := (others => '0');  -- U106
  signal act1   : std_logic := '0';
  signal hs1    : std_logic := '1';
  signal vs1    : std_logic := '1';

begin

  ---------------------------------------------------------------------------
  -- Addresses
  ---------------------------------------------------------------------------

  -- CPU: A1-A6 = horizontal (64 words), A7-A14 = line. Scroll is added to
  -- the line (U157/U158 sit after the SWCLK mux, so the CPU is affected too).
  cpu_ram_addr <= (unsigned(cpu_addr(14 downto 7)) + unsigned(scroll))
                  & unsigned(cpu_addr(6 downto 1));

  -- Video: fetch the word for the NEXT word period, so it is ready when the
  -- shift register is loaded at the end of the current word period.
  process (hcnt, vcnt, scroll)
    variable s   : unsigned(6 downto 0);
    variable l   : unsigned(8 downto 0);
    variable row : unsigned(7 downto 0);
  begin
    s := hcnt(10 downto 4);
    l := vcnt;
    if s = H_WORDS_TOTAL - 1 then
      s := (others => '0');
      if l = V_TOTAL - 1 then
        l := (others => '0');
      else
        l := l + 1;
      end if;
    else
      s := s + 1;
    end if;
    row := l(7 downto 0) + unsigned(scroll);
    vid_addr <= row & s(5 downto 0);
  end process;

  ---------------------------------------------------------------------------
  -- Graphics RAM (port A: CPU read/write, port B: video read)
  ---------------------------------------------------------------------------

  ram_lo_p : process (clk)
  begin
    if rising_edge(clk) then
      if cpu_we = '1' and cpu_addr(0) = '0' then
        ram_lo(to_integer(cpu_ram_addr)) <= cpu_din;
      end if;
      cpu_q_lo <= ram_lo(to_integer(cpu_ram_addr));
      vid_q(7 downto 0) <= ram_lo(to_integer(vid_addr));
    end if;
  end process;

  ram_hi_p : process (clk)
  begin
    if rising_edge(clk) then
      if cpu_we = '1' and cpu_addr(0) = '1' then
        ram_hi(to_integer(cpu_ram_addr)) <= cpu_din;
      end if;
      cpu_q_hi <= ram_hi(to_integer(cpu_ram_addr));
      vid_q(15 downto 8) <= ram_hi(to_integer(vid_addr));
    end if;
  end process;

  process (clk)
  begin
    if rising_edge(clk) then
      cpu_a0_d <= cpu_addr(0);
    end if;
  end process;

  -- Second copy for the external read port: written like the first one,
  -- read on ext_clk (simple dual-port block RAM).
  gen_ext : if EXT_PORT generate
    signal ram2_lo : ram_t := (others => (others => '0'));
    signal ram2_hi : ram_t := (others => (others => '0'));
  begin
    -- one process per RAM and port, so synthesis infers block RAM
    ram2_lo_wr : process (clk)
    begin
      if rising_edge(clk) then
        if cpu_we = '1' and cpu_addr(0) = '0' then
          ram2_lo(to_integer(cpu_ram_addr)) <= cpu_din;
        end if;
      end if;
    end process;

    ram2_hi_wr : process (clk)
    begin
      if rising_edge(clk) then
        if cpu_we = '1' and cpu_addr(0) = '1' then
          ram2_hi(to_integer(cpu_ram_addr)) <= cpu_din;
        end if;
      end if;
    end process;

    ram2_lo_rd : process (ext_clk)
    begin
      if rising_edge(ext_clk) then
        ext_q(7 downto 0) <= ram2_lo(to_integer(unsigned(ext_addr)));
      end if;
    end process;

    ram2_hi_rd : process (ext_clk)
    begin
      if rising_edge(ext_clk) then
        ext_q(15 downto 8) <= ram2_hi(to_integer(unsigned(ext_addr)));
      end if;
    end process;
  end generate;

  -- line registers: written at dot 1 of each visible line
  gen_lregs : if EXT_PORT generate
    type lregs_t is array (0 to 255) of std_logic_vector(143 downto 0);
    signal lregs : lregs_t := (others => (others => '0'));
    signal lr_d  : std_logic_vector(143 downto 0);
  begin
    gen_d : for i in 0 to 15 generate
      lr_d(8 * i + 7 downto 8 * i) <= palette(i);
    end generate;
    lr_d(135 downto 128) <= mode_reg;
    lr_d(143 downto 136) <= scroll;

    lregs_wr : process (clk)
    begin
      if rising_edge(clk) then
        if ce_pix = '1' and hcnt = 1 and vcnt < V_ACTIVE then
          lregs(to_integer(vcnt(7 downto 0))) <= lr_d;
        end if;
      end if;
    end process;

    lregs_rd : process (ext_clk)
    begin
      if rising_edge(ext_clk) then
        ext_regs <= lregs(to_integer(unsigned(ext_line)));
      end if;
    end process;
  end generate;

  gen_no_ext : if not EXT_PORT generate
    ext_q    <= (others => '0');
    ext_regs <= (others => '0');
  end generate;

  cpu_dout <= cpu_q_lo when cpu_a0_d = '0' else cpu_q_hi;  -- A0=0 -> low byte (confirmed by MAME)

  ---------------------------------------------------------------------------
  -- I/O registers
  ---------------------------------------------------------------------------

  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        mode_reg  <= (others => '0');
        color_reg <= (others => '0');
      elsif io_wr = '1' then
        if io_addr(4 downto 2) = "011" then        -- 0C-0F: mode register
          mode_reg <= io_din;
        elsif io_addr(4 downto 1) = "1010" then    -- 14-15: colour register
          color_reg <= io_din;
        end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- Counters, palette write and dot output
  ---------------------------------------------------------------------------

  process (clk)
    variable step    : boolean;
    variable shifted : std_logic_vector(15 downto 0);
    variable slot    : unsigned(6 downto 0);
    variable act0    : boolean;
    variable m       : std_logic_vector(1 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        hcnt <= (others => '0');
        vcnt <= (others => '0');
      elsif ce_pix = '1' then

        -- Horizontal and vertical counters
        if hcnt = H_TOTAL - 1 then
          hcnt <= (others => '0');
          if vcnt = V_TOTAL - 1 then
            vcnt <= (others => '0');
          else
            vcnt <= vcnt + 1;
          end if;
          -- MRAMW: palette write at the end of HBLANK. Repeated every line
          -- while bit 7 of the mode register is set (p. 1.33).
          -- The S189 inverts: the colour register value is stored inverted
          -- (MAME: colordata = ~m_palette_val). The palette holds RRRGGGBB.
          if mode_reg(7) = '1' then
            palette(to_integer(unsigned(mode_reg(3 downto 0)))) <= not color_reg;
          end if;
        else
          hcnt <= hcnt + 1;
        end if;

        -- When does hold register U106 latch a new pixel? (as in MAME)
        --   00: never, the previous colour is held
        --   01: every dot           = 2 colours / 1024 dots
        --   10: every 2nd dot       = 4 colours / 512 dots
        --   11: every 4th dot       = 16 colours / 256 dots
        m := mode_reg(5 downto 4);
        case m is
          when "00"   => step := false;
          when "01"   => step := true;
          when "10"   => step := (hcnt(0) = '0');
          when others => step := (hcnt(1 downto 0) = "00");
        end case;

        -- The palette address is always the 4 lowest bits of the shift
        -- register. In 2- and 4-colour mode the high bits are therefore the
        -- NEXT dots.
        if step then
          idx <= sr(3 downto 0);
        end if;

        -- The shift register shifts one dot every dot clock in all modes.
        -- The TEST pattern enters at bit 15: bit 1 of the word number.
        shifted := hcnt(5) & sr(15 downto 1);

        -- Load a new word on the last dot of the word period, else shift
        if hcnt(3 downto 0) = "1111" then
          sr <= vid_q;
        else
          sr <= shifted;
        end if;

        -- Visible area and sync, delayed to line up with idx
        slot := hcnt(10 downto 4);
        act0 := (slot < H_WORDS_ACTIVE) and (vcnt < V_ACTIVE);
        if act0 then act1 <= '1'; else act1 <= '0'; end if;

        if slot >= H_SYNC_START and slot < H_SYNC_START + H_SYNC_LEN then
          hs1 <= '0';
        else
          hs1 <= '1';
        end if;

        -- VSYNC changes at the start of the line's blanking (dot 1024), as
        -- in the MiSTer core, whose position the Darklite demos were tested
        -- with (they count lines from VSYNC through the printer port)
        if hcnt = H_WORDS_ACTIVE * 16 then
          if vcnt >= V_SYNC_START and vcnt < V_SYNC_START + V_SYNC_LEN then
            vs1 <= '0';
          else
            vs1 <= '1';
          end if;
        end if;

        -- Output stage: palette lookup
        if act1 = '1' then
          rgb <= palette(to_integer(unsigned(idx)));
        else
          rgb <= (others => '0');
        end if;
        de      <= act1;
        hsync_n <= hs1;
        vsync_n <= vs1;

      end if;
    end if;
  end process;

  swclk <= hcnt(3);

end architecture;
