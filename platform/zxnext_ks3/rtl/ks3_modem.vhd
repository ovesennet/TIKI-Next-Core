-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_modem.vhd  -  Hayes modem emulation between the DART and the ESP
--
-- A small CPU of its own (a T80 at 10 MHz with 16 KB of block RAM) runs the
-- modem firmware (firmware/modem, C, built with SDCC into the package
-- modem_rom_pkg, which fills the RAM at configuration). It sits between the
-- DART's channel A byte port and ks3_esp_uart: AT commands from the Tiki
-- are answered by the firmware, ATD opens a TCP connection through the
-- ESP's AT firmware, and online the data goes both ways.
--
-- Memory: 0000-3FFF RAM (program and data), mirrored above.
--
-- I/O ports (modem CPU)
--   00  read: bit 0 = a byte from the Tiki is waiting, bit 1 = a byte from
--       the ESP is waiting, bit 2 = room towards the Tiki, bit 3 = room
--       towards the ESP, bit 4 = DTR from the Tiki is active
--   01  read: the next byte from the Tiki (taken out); write: a byte to the
--       Tiki
--   02  read: the next byte from the ESP (taken out); write: a byte to the
--       ESP
--   03  write: bit 0 = DCD to the Tiki active
--   04  read: latches the 16-bit millisecond counter, returns the low byte
--   05  read: the latched high byte
--   FF  write: debug character (printed in simulation)
--
-- Buffers: 256 bytes from the Tiki (CTS to the DART goes inactive when more
-- than 192 are waiting), 256 bytes towards the Tiki (the DART takes them
-- at its own rate). The ESP side buffers are in ks3_esp_uart.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.modem_rom_pkg.all;

entity ks3_modem is
  generic (
    MS_DIV : natural := 20_000          -- clocks per millisecond (20 MHz)
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- DART channel A byte port and modem lines
    tiki_tx_data  : in  std_logic_vector(7 downto 0);   -- sent by the Tiki
    tiki_tx_done  : in  std_logic;
    tiki_rx_data  : out std_logic_vector(7 downto 0);   -- for the Tiki
    tiki_rx_valid : out std_logic;
    tiki_rx_ready : in  std_logic;
    tiki_dtr_n    : in  std_logic;
    tiki_dcd_n    : out std_logic;
    tiki_cts_n    : out std_logic;

    -- ks3_esp_uart
    esp_rx_data  : in  std_logic_vector(7 downto 0);
    esp_rx_valid : in  std_logic;
    esp_rx_ready : out std_logic;
    esp_tx_data  : out std_logic_vector(7 downto 0);
    esp_tx_wr    : out std_logic;
    esp_tx_full  : in  std_logic;

    dbg_wr   : out std_logic;
    dbg_char : out std_logic_vector(7 downto 0)
  );
end entity;

architecture rtl of ks3_modem is

  signal ce      : std_logic := '0';
  signal reset_n : std_logic;
  signal m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n : std_logic;
  signal a       : std_logic_vector(15 downto 0);
  signal di, dout : std_logic_vector(7 downto 0);

  signal ram     : modem_mem_t := MODEM_INIT;
  signal ram_q   : std_logic_vector(7 downto 0);

  signal io_rd, io_wr, io_rd_d, io_wr_d : std_logic := '0';
  signal io_a    : std_logic_vector(7 downto 0) := (others => '0');
  signal io_d    : std_logic_vector(7 downto 0) := (others => '0');
  signal io_q    : std_logic_vector(7 downto 0);

  -- from the Tiki
  type buf_t is array (0 to 255) of std_logic_vector(7 downto 0);
  signal fb      : buf_t;
  signal f_wp, f_rp : unsigned(7 downto 0) := (others => '0');
  signal f_used  : unsigned(7 downto 0);
  -- towards the Tiki
  signal tb      : buf_t;
  signal t_wp, t_rp : unsigned(7 downto 0) := (others => '0');

  signal dcd     : std_logic := '0';
  signal ms_cnt  : unsigned(15 downto 0) := (others => '0');
  signal ms_pre  : natural range 0 to MS_DIV - 1 := 0;
  signal ms_lat  : std_logic_vector(15 downto 0) := (others => '0');
  signal dtr_s   : std_logic_vector(1 downto 0) := "00";

  signal f_have, t_room, t_have : std_logic;

begin

  reset_n <= not reset;

  cpu : entity work.T80se
    generic map (Mode => 0, T2Write => 1, IOWait => 1)
    port map (
      RESET_n => reset_n, CLK_n => clk, CLKEN => ce,
      WAIT_n => '1', INT_n => '1', NMI_n => '1', BUSRQ_n => '1',
      M1_n => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
      RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
      HALT_n => open, BUSAK_n => open,
      A => a, DI => di, DO => dout);

  -- memory: the address is steady from T1, the RAM has the data a clock later
  process (clk)
  begin
    if rising_edge(clk) then
      if mreq_n = '0' and wr_n = '0' and rfsh_n = '1' then
        ram(to_integer(unsigned(a(13 downto 0)))) <= dout;
      end if;
      ram_q <= ram(to_integer(unsigned(a(13 downto 0))));
    end if;
  end process;

  f_used <= f_wp - f_rp;
  f_have <= '1' when f_wp /= f_rp else '0';
  t_have <= '1' when t_wp /= t_rp else '0';
  t_room <= '1' when t_wp + 1 /= t_rp else '0';

  io_rd <= '1' when iorq_n = '0' and m1_n = '1' and rd_n = '0' else '0';
  io_wr <= '1' when iorq_n = '0' and m1_n = '1' and wr_n = '0' else '0';

  with a(7 downto 0) select io_q <=
    "000" & (not dtr_s(1)) & (not esp_tx_full) & t_room & esp_rx_valid & f_have when x"00",
    fb(to_integer(f_rp))   when x"01",
    esp_rx_data            when x"02",
    ms_lat(7 downto 0)     when x"04",
    ms_lat(15 downto 8)    when x"05",
    x"FF"                  when others;

  di <= io_q when iorq_n = '0' else ram_q;

  tiki_rx_data  <= tb(to_integer(t_rp));
  tiki_rx_valid <= t_have;
  tiki_dcd_n    <= not dcd;
  tiki_cts_n    <= '1' when f_used > 192 else '0';
  esp_rx_ready  <= '1' when io_rd_d = '1' and io_rd = '0' and io_a = x"02" else '0';

  process (clk)
  begin
    if rising_edge(clk) then
      ce <= not ce;
      esp_tx_wr <= '0';
      dbg_wr    <= '0';
      dtr_s <= dtr_s(0) & tiki_dtr_n;
      io_rd_d <= io_rd;
      io_wr_d <= io_wr;
      if io_rd = '1' or io_wr = '1' then
        io_a <= a(7 downto 0);
        io_d <= dout;
      end if;

      if ms_pre = MS_DIV - 1 then
        ms_pre <= 0;
        ms_cnt <= ms_cnt + 1;
      else
        ms_pre <= ms_pre + 1;
      end if;

      if reset = '1' then
        f_wp <= (others => '0');
        f_rp <= (others => '0');
        t_wp <= (others => '0');
        t_rp <= (others => '0');
        dcd  <= '0';
      else
        -- from the Tiki (lost if the buffer is full; CTS warns before)
        if tiki_tx_done = '1' and f_wp + 1 /= f_rp then
          fb(to_integer(f_wp)) <= tiki_tx_data;
          f_wp <= f_wp + 1;
        end if;
        -- towards the Tiki
        if t_have = '1' and tiki_rx_ready = '1' then
          t_rp <= t_rp + 1;
        end if;

        -- at the end of an I/O read
        if io_rd_d = '1' and io_rd = '0' then
          case io_a is
            when x"01" => if f_have = '1' then f_rp <= f_rp + 1; end if;
            when others => null;
          end case;
        end if;
        if io_rd = '1' and io_rd_d = '0' and a(7 downto 0) = x"04" then
          ms_lat <= std_logic_vector(ms_cnt);
        end if;

        -- at the end of an I/O write
        if io_wr_d = '1' and io_wr = '0' then
          case io_a is
            when x"01" =>
              if t_room = '1' then
                tb(to_integer(t_wp)) <= io_d;
                t_wp <= t_wp + 1;
              end if;
            when x"02" =>
              esp_tx_data <= io_d;
              esp_tx_wr   <= '1';
            when x"03" =>
              dcd <= io_d(0);
            when x"FF" =>
              dbg_char <= io_d;
              dbg_wr   <= '1';
            when others => null;
          end case;
        end if;
      end if;
    end if;
  end process;

end architecture;
