-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- tiki_fdc.vhd  -  FD1767 floppy controller and two drives, at sector level
--
-- Written from the FD179x data sheet behaviour and the MAME FD1797 model.
-- There is no MFM or FM encoding: the sectors come straight from a disk image
-- in memory (a plain sector dump, as used by MAME), read and written through
-- a byte port.
--
-- Registers (A1..A0): 0 status / command, 1 track, 2 sector, 3 data.
-- The Tiki polls the status register; INTRQ and DRQ are not connected.
--
-- Commands
--   Type I    0x restore, 1x seek, 2x/3x step, 4x/5x step in, 6x/7x step out
--             bit 4 u (step: update the track register), bit 3 h (head load),
--             bit 2 V (verify), bits 1-0 step rate 6/12/20/30 ms (1 MHz clock)
--   Type II   8x/9x read sector, Ax/Bx write sector
--             bit 4 m (multiple sectors), bit 2 E (30 ms delay),
--             bit 1 U (side select, FD1797 style)
--   Type III  C0 read address, E0 read track, F0 write track (bits 2 E, 1 U)
--   Type IV   Dx force interrupt
--
-- Drives
--   Drive 0 or 1 is selected by sel(1:0) (system register bits 1-0; bit 1
--   wins, as in MAME). Each drive has an image: its size in bytes (0 = no
--   disk) and its start address in the image memory. The geometry follows
--   from the size:
--      92160  40 tracks 1 side 18 x 128 bytes, single density (FM)
--     204800  40 tracks 1 side 10 x 512
--     368640  40 tracks 2 sides 9 x 512
--     409600  40 tracks 2 sides 10 x 512
--     819200  80 tracks 2 sides 10 x 512
--   Image offset = ((track * sides + side) * sectors + sector - 1) * size.
--   The drive has as many tracks as the image (no double stepping); the head
--   can step 3 tracks past the last one.
--
-- Simplifications
--   * Data bytes come at the real rate (32 us double density, 64 us single),
--     but without waiting for the sector to come round under the head.
--   * No "lost data": the controller waits for the CPU.
--   * A sector or ID that is not there (wrong density, side 1 of a one-sided
--     disk, track register not matching the head position, sector number out
--     of range) gives "record not found" (seek error for type I verify) after
--     RNF_REVS index pulses, as on the chip.
--   * Write track fills the track's sectors with the first byte after a data
--     address mark (FB) in the format stream (normally E5). Read track ends at
--     once with no data.
--   * Not ready = no drive selected, no disk or motor off (no spin-up time).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tiki_fdc is
  generic (
    US_CLKS  : natural := 20;        -- clocks per microsecond
    RNF_REVS : natural := 5          -- index pulses before "record not found"
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- CPU interface. wr and rd are single-clock strobes at the end of the
    -- bus cycle; dout is valid during the whole read cycle.
    addr     : in  std_logic_vector(1 downto 0);
    wr       : in  std_logic;
    rd       : in  std_logic;
    din      : in  std_logic_vector(7 downto 0);
    dout     : out std_logic_vector(7 downto 0);

    -- from the system register
    sel      : in  std_logic_vector(1 downto 0);   -- drive select 1, 0
    motor    : in  std_logic;                      -- '1' = motor on
    sden     : in  std_logic;                      -- '1' = single density

    -- disk images
    size0    : in  std_logic_vector(19 downto 0);  -- bytes, 0 = no disk
    size1    : in  std_logic_vector(19 downto 0);
    base0    : in  std_logic_vector(21 downto 0);  -- start in image memory
    base1    : in  std_logic_vector(21 downto 0);
    wprot    : in  std_logic_vector(1 downto 0);   -- write protected

    -- image memory: mem_rd / mem_wr are held until mem_ack
    mem_addr : out std_logic_vector(21 downto 0);
    mem_rd   : out std_logic;
    mem_wr   : out std_logic;
    mem_dout : out std_logic_vector(7 downto 0);   -- to memory
    mem_din  : in  std_logic_vector(7 downto 0);   -- from memory
    mem_ack  : in  std_logic;

    busy_out : out std_logic;                      -- for a drive lamp
    step_out : out std_logic                       -- one clock per step pulse
                                                   -- to a selected drive
  );
end entity;

architecture rtl of tiki_fdc is

  -- geometry of an image
  type geom_t is record
    ok      : boolean;
    tracks  : natural range 0 to 80;
    sides   : natural range 1 to 2;
    spt     : natural range 1 to 18;
    big     : boolean;                      -- 512-byte sectors (else 128)
    fm      : boolean;                      -- single density
  end record;

  function geometry(s : std_logic_vector(19 downto 0)) return geom_t is
  begin
    case to_integer(unsigned(s)) is
      when 92160  => return (true, 40, 1, 18, false, true);
      when 204800 => return (true, 40, 1, 10, true,  false);
      when 368640 => return (true, 40, 2, 9,  true,  false);
      when 409600 => return (true, 40, 2, 10, true,  false);
      when 819200 => return (true, 80, 2, 10, true,  false);
      when others => return (false, 40, 1, 10, true, false);
    end case;
  end function;

  -- CRC-CCITT (x^16 + x^12 + x^5 + 1) of one byte
  function crc_byte(crc : std_logic_vector(15 downto 0); b : std_logic_vector(7 downto 0))
    return std_logic_vector is
    variable c : std_logic_vector(15 downto 0) := crc;
  begin
    for i in 7 downto 0 loop
      if (c(15) xor b(i)) = '1' then
        c := (c(14 downto 0) & '0') xor x"1021";
      else
        c := c(14 downto 0) & '0';
      end if;
    end loop;
    return c;
  end function;

  constant MAX_EXTRA : natural := 3;            -- head can go past the image

  type state_t is (
    S_IDLE,
    S_T1_STEP, S_T1_SETTLE, S_T1_VERIFY,
    S_T2_DELAY, S_T2_FIND, S_T2_RD_MEM, S_T2_RD_CPU, S_T2_WR_CPU, S_T2_WR_MEM,
    S_T2_NEXT,
    S_RA_SEND, S_WT_CPU, S_WT_FILL
  );
  signal state : state_t := S_IDLE;

  -- registers
  signal cmd     : std_logic_vector(7 downto 0) := (others => '0');
  signal trk_r   : unsigned(7 downto 0) := (others => '0');
  signal sec_r   : unsigned(7 downto 0) := x"01";
  signal dat_r   : std_logic_vector(7 downto 0) := (others => '0');

  -- status
  signal busy    : std_logic := '0';
  signal drq     : std_logic := '0';
  signal type1   : std_logic := '1';            -- status shows type I bits
  signal hld     : std_logic := '0';
  signal st_seek : std_logic := '0';            -- seek error / RNF (bit 4)
  signal st_wp   : std_logic := '0';            -- write protect (type II/III)
  signal st_nr   : std_logic := '0';            -- not ready (type II/III)

  -- drives
  type phys_arr is array (0 to 1) of natural range 0 to 83;
  signal phys    : phys_arr := (others => 0);
  signal dir_in  : std_logic := '1';            -- last step direction

  -- timing
  signal us_cnt  : natural range 0 to US_CLKS - 1 := 0;
  signal tick    : std_logic := '0';            -- one clock every microsecond
  signal dly     : natural range 0 to 255_000 := 0;
  signal rot     : natural range 0 to 199_999 := 0;
  signal index   : std_logic := '0';
  signal idx_ev  : std_logic := '0';            -- start of an index pulse
  signal revs    : natural range 0 to 15 := 0;

  -- transfer
  signal side    : natural range 0 to 1 := 0;
  signal cnt     : natural range 0 to 8191 := 0;
  signal len     : natural range 0 to 8191 := 0;
  signal offs    : unsigned(21 downto 0) := (others => '0');
  signal ra_buf  : std_logic_vector(47 downto 0) := (others => '0');
  signal ra_sec  : natural range 1 to 18 := 1;
  signal fill    : std_logic_vector(7 downto 0) := x"E5";
  signal fill_ok : std_logic := '0';
  signal last_fb : std_logic := '0';            -- previous byte was a data mark
  signal steps   : natural range 0 to 255 := 0;

  signal memrd, memwr : std_logic := '0';
  signal maddr   : unsigned(21 downto 0) := (others => '0');

  -- selected drive
  signal drv     : natural range 0 to 1;
  signal drv_on  : std_logic;                   -- a drive is selected
  signal step_p  : std_logic := '0';
  signal g       : geom_t;
  signal base    : unsigned(21 downto 0);
  signal ready   : std_logic;
  signal wp_now  : std_logic;
  signal tr00    : std_logic;
  signal status  : std_logic_vector(7 downto 0);

begin

  ---------------------------------------------------------------------------
  -- selected drive
  ---------------------------------------------------------------------------
  drv    <= 1 when sel(1) = '1' else 0;
  drv_on <= sel(1) or sel(0);
  g      <= geometry(size1) when drv = 1 else geometry(size0);
  base   <= unsigned(base1) when drv = 1 else unsigned(base0);
  ready  <= '1' when drv_on = '1' and motor = '1' and g.ok else '0';
  wp_now <= drv_on and wprot(drv);
  tr00   <= '1' when drv_on = '1' and phys(drv) = 0 else '0';

  ---------------------------------------------------------------------------
  -- registers seen by the CPU
  ---------------------------------------------------------------------------
  status <= (not ready) & wp_now & hld & st_seek & '0' & tr00 & index & busy
              when type1 = '1' else
            st_nr & st_wp & '0' & st_seek & '0' & '0' & drq & busy;

  with addr select dout <=
    status                        when "00",
    std_logic_vector(trk_r)       when "01",
    std_logic_vector(sec_r)       when "10",
    dat_r                         when others;

  busy_out <= busy;
  step_out <= step_p;
  mem_addr <= std_logic_vector(maddr);
  mem_rd   <= memrd;
  mem_wr   <= memwr;
  mem_dout <= dat_r;

  ---------------------------------------------------------------------------
  -- microsecond tick and disk rotation (300 rpm, 4 ms index pulse)
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      tick   <= '0';
      idx_ev <= '0';
      if us_cnt = US_CLKS - 1 then
        us_cnt <= 0;
        tick   <= '1';
      else
        us_cnt <= us_cnt + 1;
      end if;

      if ready = '0' then
        rot   <= 0;
        index <= '0';
      elsif tick = '1' then
        if rot = 199_999 then
          rot    <= 0;
          idx_ev <= '1';
        else
          rot <= rot + 1;
        end if;
        if rot < 4000 then index <= '1'; else index <= '0'; end if;
      end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- command execution
  ---------------------------------------------------------------------------
  process (clk)
    variable c      : std_logic_vector(7 downto 0);
    variable t      : natural range 0 to 255;
    variable found  : boolean;
    variable o      : natural range 0 to 2**21 - 1;
    variable crc    : std_logic_vector(15 downto 0);
    variable sz     : std_logic_vector(7 downto 0);

    -- does the wanted sector (or any ID, for sec = 0) exist under the head?
    impure function id_here(s : natural) return boolean is
    begin
      return ready = '1' and (sden = '1') = g.fm and side < g.sides and
             phys(drv) < g.tracks and
             (s = 0 or (s >= 1 and s <= g.spt));
    end function;

    -- byte offset of sector s on the current track and side
    impure function sector_offset(s : natural) return natural is
      variable n : natural;
    begin
      n := (phys(drv) * g.sides + side) * g.spt + s - 1;
      if g.big then return n * 512; else return n * 128; end if;
    end function;

    impure function sector_len return natural is
    begin
      if g.big then return 512; else return 128; end if;
    end function;

    impure function byte_us return natural is
    begin
      if g.fm then return 64; else return 32; end if;
    end function;

    -- a step pulse: the head moves, then waits the step rate
    procedure step_rate is
    begin
      step_p <= drv_on;
      case cmd(1 downto 0) is
        when "00"   => dly <= 6000;
        when "01"   => dly <= 12000;
        when "10"   => dly <= 20000;
        when others => dly <= 30000;
      end case;
    end procedure;

    procedure finish is
    begin
      busy  <= '0';
      drq   <= '0';
      state <= S_IDLE;
    end procedure;

  begin
    if rising_edge(clk) then
      step_p <= '0';
      if tick = '1' and dly /= 0 then
        dly <= dly - 1;
      end if;
      if idx_ev = '1' and revs /= 15 then
        revs <= revs + 1;
      end if;

      if reset = '1' then
        state   <= S_IDLE;
        cmd     <= (others => '0');
        trk_r   <= (others => '0');
        sec_r   <= x"01";
        dat_r   <= (others => '0');
        busy    <= '0';
        drq     <= '0';
        type1   <= '1';
        hld     <= '0';
        st_seek <= '0';
        st_wp   <= '0';
        st_nr   <= '0';
        memrd   <= '0';
        memwr   <= '0';
        dly     <= 0;
        phys    <= (others => 0);

      else
        -----------------------------------------------------------------------
        -- CPU accesses
        -----------------------------------------------------------------------
        if wr = '1' then
          case addr is
            when "00" =>
              c := din;
              if c(7 downto 4) = "1101" then
                -- force interrupt: stop whatever runs
                if busy = '0' then
                  type1 <= '1';
                end if;
                busy  <= '0';
                drq   <= '0';
                memrd <= '0';
                memwr <= '0';
                state <= S_IDLE;
              elsif busy = '0' then
                cmd     <= c;
                busy    <= '1';
                drq     <= '0';
                st_seek <= '0';
                st_wp   <= '0';
                st_nr   <= '0';
                revs    <= 0;
                if c(7) = '0' then
                  -- type I
                  type1 <= '1';
                  hld   <= c(3);
                  steps <= 0;
                  if c(6 downto 5) = "10" then dir_in <= '1'; end if;
                  if c(6 downto 5) = "11" then dir_in <= '0'; end if;
                  if c(6 downto 4) = "000" then
                    trk_r <= x"FF";        -- restore: step out until track 0
                    dat_r <= x"00";
                  end if;
                  dly   <= 0;
                  state <= S_T1_STEP;
                else
                  -- type II / III
                  type1 <= '0';
                  hld   <= '1';
                  if c(1) = '1' then side <= 1; else side <= 0; end if;
                  if c(2) = '1' then dly <= 30000; else dly <= 0; end if;
                  state <= S_T2_DELAY;
                end if;
              end if;
            when "01" =>
              trk_r <= unsigned(din);
            when "10" =>
              sec_r <= unsigned(din);
            when others =>
              dat_r <= din;
              if state = S_T2_WR_CPU or state = S_WT_CPU then
                drq <= '0';
              end if;
          end case;
        end if;

        if rd = '1' and addr = "11" then
          if state = S_T2_RD_CPU or state = S_RA_SEND then
            drq <= '0';
          end if;
        end if;

        -----------------------------------------------------------------------
        -- state machine
        -----------------------------------------------------------------------
        case state is
          when S_IDLE =>
            null;

          -------------------------------------------------------------------
          -- type I
          -------------------------------------------------------------------
          when S_T1_STEP =>
            if dly = 0 then
              if cmd(6 downto 5) = "00" then
                -- restore / seek: step until track register = data register
                if cmd(4) = '0' and tr00 = '1' then
                  trk_r <= x"00";            -- restore reached track 0
                  dat_r <= x"00";
                  state <= S_T1_SETTLE;
                  if cmd(2) = '1' then dly <= 30000; end if;
                elsif cmd(4) = '0' and steps = 255 then
                  st_seek <= '1';            -- no track 0 signal
                  finish;
                elsif trk_r = unsigned(dat_r) then
                  state <= S_T1_SETTLE;
                  if cmd(2) = '1' then dly <= 30000; end if;
                else
                  if trk_r < unsigned(dat_r) then
                    dir_in <= '1';
                    trk_r  <= trk_r + 1;
                    if drv_on = '1' and phys(drv) < g.tracks + MAX_EXTRA - 1 then
                      phys(drv) <= phys(drv) + 1;
                    end if;
                  else
                    dir_in <= '0';
                    trk_r  <= trk_r - 1;
                    if drv_on = '1' and phys(drv) > 0 then
                      phys(drv) <= phys(drv) - 1;
                    end if;
                  end if;
                  if steps /= 255 then steps <= steps + 1; end if;
                  step_rate;
                end if;
              else
                -- step / step in / step out: one step
                if steps = 0 then
                  if dir_in = '1' then
                    if cmd(4) = '1' then trk_r <= trk_r + 1; end if;
                    if drv_on = '1' and phys(drv) < g.tracks + MAX_EXTRA - 1 then
                      phys(drv) <= phys(drv) + 1;
                    end if;
                  else
                    if cmd(4) = '1' then trk_r <= trk_r - 1; end if;
                    if drv_on = '1' and phys(drv) > 0 then
                      phys(drv) <= phys(drv) - 1;
                    end if;
                  end if;
                  steps <= 1;
                  step_rate;
                else
                  state <= S_T1_SETTLE;
                  if cmd(2) = '1' then dly <= 30000; end if;
                end if;
              end if;
            end if;

          when S_T1_SETTLE =>
            if dly = 0 then
              if cmd(2) = '1' then
                revs  <= 0;
                state <= S_T1_VERIFY;
              else
                finish;
              end if;
            end if;

          when S_T1_VERIFY =>
            -- an ID with the track register's number must be under the head
            side <= 0;
            if ready = '1' and (sden = '1') = g.fm and phys(drv) < g.tracks and
               to_integer(trk_r) = phys(drv) then
              finish;
            elsif revs >= RNF_REVS then
              st_seek <= '1';
              finish;
            end if;

          -------------------------------------------------------------------
          -- type II / III
          -------------------------------------------------------------------
          when S_T2_DELAY =>
            if ready = '0' then
              st_nr <= '1';
              finish;
            elsif dly = 0 then
              if (cmd(7 downto 5) = "101" or cmd(7 downto 4) = "1111") and wp_now = '1' then
                st_wp <= '1';
                finish;
              elsif cmd(7 downto 4) = "1110" then
                finish;                      -- read track: not supported
              elsif cmd(7 downto 4) = "1111" then
                fill    <= x"E5";
                fill_ok <= '0';
                last_fb <= '0';
                cnt     <= 0;
                if g.fm then len <= 3125; else len <= 6250; end if;
                drq     <= '1';
                dly     <= byte_us;
                state   <= S_WT_CPU;
              else
                revs  <= 0;
                state <= S_T2_FIND;
              end if;
            end if;

          when S_T2_FIND =>
            if cmd(7 downto 4) = "1100" then
              -- read address: the next ID passing under the head
              if id_here(0) then
                if g.big then sz := x"02"; else sz := x"00"; end if;
                if g.fm then
                  crc := crc_byte(x"FFFF", x"FE");
                else
                  crc := crc_byte(crc_byte(crc_byte(crc_byte(x"FFFF", x"A1"), x"A1"), x"A1"), x"FE");
                end if;
                crc := crc_byte(crc, std_logic_vector(to_unsigned(phys(drv), 8)));
                crc := crc_byte(crc, std_logic_vector(to_unsigned(side, 8)));
                crc := crc_byte(crc, std_logic_vector(to_unsigned(ra_sec, 8)));
                crc := crc_byte(crc, sz);
                ra_buf <= std_logic_vector(to_unsigned(phys(drv), 8)) &
                          std_logic_vector(to_unsigned(side, 8)) &
                          std_logic_vector(to_unsigned(ra_sec, 8)) &
                          sz & crc;
                if ra_sec >= g.spt then ra_sec <= 1; else ra_sec <= ra_sec + 1; end if;
                sec_r <= to_unsigned(phys(drv), 8);    -- as on the chip
                cnt   <= 0;
                dly   <= 0;
                state <= S_RA_SEND;
              elsif revs >= RNF_REVS then
                st_seek <= '1';
                finish;
              end if;
            else
              -- read / write sector
              t := to_integer(sec_r);
              found := id_here(1) and t >= 1 and t <= g.spt and
                       to_integer(trk_r) = phys(drv);
              if found then
                o     := sector_offset(t);
                offs  <= to_unsigned(o, 22);
                len   <= sector_len;
                cnt   <= 0;
                dly   <= 0;
                if cmd(5) = '0' then
                  state <= S_T2_RD_MEM;
                else
                  drq   <= '1';
                  dly   <= byte_us;
                  state <= S_T2_WR_CPU;
                end if;
              elsif revs >= RNF_REVS then
                st_seek <= '1';               -- record not found
                finish;
              end if;
            end if;

          -- read sector: fetch a byte, hand it to the CPU
          when S_T2_RD_MEM =>
            if memrd = '0' then
              if drq = '0' and dly = 0 then
                maddr <= base + offs + to_unsigned(cnt, 22);
                memrd <= '1';
              end if;
            elsif mem_ack = '1' then
              memrd <= '0';
              dat_r <= mem_din;
              drq   <= '1';
              dly   <= byte_us;
              state <= S_T2_RD_CPU;
            end if;

          when S_T2_RD_CPU =>
            if drq = '0' then
              if cnt = len - 1 then
                state <= S_T2_NEXT;
              else
                cnt   <= cnt + 1;
                state <= S_T2_RD_MEM;
              end if;
            end if;

          -- write sector: take a byte from the CPU, store it
          when S_T2_WR_CPU =>
            if drq = '0' and dly = 0 then
              maddr <= base + offs + to_unsigned(cnt, 22);
              memwr <= '1';
              state <= S_T2_WR_MEM;
            end if;

          when S_T2_WR_MEM =>
            if mem_ack = '1' then
              memwr <= '0';
              if cnt = len - 1 then
                state <= S_T2_NEXT;
              else
                cnt   <= cnt + 1;
                drq   <= '1';
                dly   <= byte_us;
                state <= S_T2_WR_CPU;
              end if;
            end if;

          when S_T2_NEXT =>
            if cmd(4) = '1' then
              sec_r <= sec_r + 1;             -- multiple sectors
              revs  <= 0;
              state <= S_T2_FIND;
            else
              finish;
            end if;

          -- read address: six bytes
          when S_RA_SEND =>
            if drq = '0' and dly = 0 then
              if cnt = 6 then
                finish;
              else
                dat_r  <= ra_buf(47 downto 40);
                ra_buf <= ra_buf(39 downto 0) & x"00";
                cnt    <= cnt + 1;
                drq    <= '1';
                dly    <= byte_us;
              end if;
            end if;

          -- write track: take one revolution of bytes, note the fill byte
          when S_WT_CPU =>
            if drq = '0' and dly = 0 then
              if last_fb = '1' and fill_ok = '0' then
                fill    <= dat_r;
                fill_ok <= '1';
              end if;
              if dat_r = x"FB" then last_fb <= '1'; else last_fb <= '0'; end if;
              if cnt = len - 1 then
                -- fill the track's sectors
                if side < g.sides and phys(drv) < g.tracks then
                  offs  <= to_unsigned(sector_offset(1), 22);
                  len   <= sector_len * g.spt;
                  cnt   <= 0;
                  state <= S_WT_FILL;
                else
                  finish;
                end if;
              else
                cnt <= cnt + 1;
                drq <= '1';
                dly <= byte_us;
              end if;
            end if;

          when S_WT_FILL =>
            if memwr = '0' then
              maddr <= base + offs + to_unsigned(cnt, 22);
              dat_r <= fill;
              memwr <= '1';
            elsif mem_ack = '1' then
              memwr <= '0';
              if cnt = len - 1 then
                finish;
              else
                cnt <= cnt + 1;
              end if;
            end if;

        end case;
      end if;
    end if;
  end process;

end architecture;
