-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_esp_uart.vhd  -  UART to the Next's ESP Wi-Fi module
--
-- The UART to the Next's ESP module (esp_tx / esp_rx), 8N1 at BAUD, with
-- byte buffers on both sides. Used by ks3_modem, which sits between it and
-- the DART's channel A.
--
--   * Out: each byte written (tx_wr) goes into a 64-byte buffer (tx_full
--     when it is full) and out on esp_tx.
--   * In: characters from esp_rx go into a 32 KB buffer (8 block RAMs),
--     read with rx_valid / rx_ready. The ESP's old AT firmware (1.2 on the
--     board) sends everything at 115200 with no way to hold it back, while
--     the Tiki takes about 1 KB/s at 9600 baud; the buffer absorbs bursts of
--     up to 32 KB. esp_cts_n goes high (stop sending) when fewer than 256
--     bytes are free; this only helps if the ESP's hardware flow control is
--     on. When the buffer is full, further characters are lost.
--   * The block RAM is read on the clock edge, one address ahead (the next
--     read pointer), and "data waiting" uses the write pointer delayed by a
--     clock, so a byte just written is only shown once the RAM output holds
--     it.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_esp_uart is
  generic (
    CLK_HZ : natural := 20_000_000;
    BAUD   : natural := 115_200
  );
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- bytes to send (DART byte port or ks3_modem)
    tx_data  : in  std_logic_vector(7 downto 0);
    tx_wr    : in  std_logic;
    tx_full  : out std_logic;
    rx_data  : out std_logic_vector(7 downto 0);   -- for the Tiki
    rx_valid : out std_logic;
    rx_ready : in  std_logic;

    -- ESP pins
    esp_tx    : out std_logic;
    esp_rx    : in  std_logic;
    esp_cts_n : out std_logic
  );
end entity;

architecture rtl of ks3_esp_uart is

  -- one bit = DIV clocks (174 at 20 MHz: 114943 baud, 0.2 % slow)
  constant DIV  : natural := (CLK_HZ + BAUD / 2) / BAUD;

  type tx_mem_t is array (0 to 63) of std_logic_vector(7 downto 0);
  constant RX_BITS : natural := 15;           -- 32 KB
  constant RX_SIZE : natural := 2 ** RX_BITS;
  type rx_mem_t is array (0 to RX_SIZE - 1) of std_logic_vector(7 downto 0);
  signal tx_mem : tx_mem_t;
  signal rx_mem : rx_mem_t;
  attribute ram_style : string;
  attribute ram_style of rx_mem : signal is "block";
  signal tx_wp, tx_rp : unsigned(5 downto 0) := (others => '0');
  signal rx_wp, rx_rp, rx_wp_d : unsigned(RX_BITS - 1 downto 0) := (others => '0');
  signal rx_we   : std_logic;
  signal rx_wd   : std_logic_vector(7 downto 0);
  signal rx_ra   : unsigned(RX_BITS - 1 downto 0);
  signal rx_q    : std_logic_vector(7 downto 0) := (others => '0');

  -- transmitter
  signal t_busy : std_logic := '0';
  signal t_sh   : std_logic_vector(9 downto 0) := (others => '1');
  signal t_cnt  : natural range 0 to DIV - 1 := 0;
  signal t_bit  : natural range 0 to 9 := 0;

  -- receiver
  signal r_s    : std_logic_vector(2 downto 0) := (others => '1');
  signal r_busy : std_logic := '0';
  signal r_cnt  : natural range 0 to DIV := 0;
  signal r_bit  : natural range 0 to 9 := 0;
  signal r_sh   : std_logic_vector(7 downto 0) := (others => '0');

  signal rx_used : unsigned(RX_BITS - 1 downto 0);
  signal rx_have : std_logic;
  signal rx_pop  : std_logic;

begin

  rx_used  <= rx_wp - rx_rp;
  rx_have  <= '1' when rx_wp_d /= rx_rp else '0';
  rx_valid <= rx_have;
  rx_data  <= rx_q;
  rx_pop   <= rx_have and rx_ready;
  rx_ra    <= rx_rp + 1 when rx_pop = '1' else rx_rp;
  esp_cts_n <= '1' when rx_used >= RX_SIZE - 256 else '0';

  -- the receive buffer: block RAM, written by the receiver, read one
  -- address ahead
  process (clk)
  begin
    if rising_edge(clk) then
      if rx_we = '1' then
        rx_mem(to_integer(rx_wp)) <= rx_wd;
      end if;
      rx_q <= rx_mem(to_integer(rx_ra));
    end if;
  end process;
  esp_tx   <= t_sh(0);
  tx_full  <= '1' when tx_wp + 1 = tx_rp else '0';

  process (clk)
    variable rxd : std_logic;
  begin
    if rising_edge(clk) then
      rx_we   <= '0';
      rx_wp_d <= rx_wp;
      if reset = '1' then
        tx_wp  <= (others => '0');
        tx_rp  <= (others => '0');
        rx_wp  <= (others => '0');
        rx_rp  <= (others => '0');
        t_busy <= '0';
        t_sh   <= (others => '1');
        r_busy <= '0';
      else
        -- Tiki -> buffer
        if tx_wr = '1' and tx_wp + 1 /= tx_rp then
          tx_mem(to_integer(tx_wp)) <= tx_data;
          tx_wp <= tx_wp + 1;
        end if;

        -- buffer -> esp_tx: start bit, 8 data bits, stop bit
        if t_busy = '0' then
          if tx_rp /= tx_wp then
            t_sh   <= '1' & tx_mem(to_integer(tx_rp)) & '0';
            tx_rp  <= tx_rp + 1;
            t_busy <= '1';
            t_cnt  <= DIV - 1;
            t_bit  <= 0;
          end if;
        elsif t_cnt = 0 then
          t_cnt <= DIV - 1;
          t_sh  <= '1' & t_sh(9 downto 1);
          if t_bit = 9 then
            t_busy <= '0';
          else
            t_bit <= t_bit + 1;
          end if;
        else
          t_cnt <= t_cnt - 1;
        end if;

        -- esp_rx -> buffer: start bit checked in its middle, then every bit
        r_s <= r_s(1 downto 0) & esp_rx;
        rxd := r_s(2);
        if r_busy = '0' then
          if rxd = '0' then
            r_busy <= '1';
            r_cnt  <= DIV / 2;                 -- half a bit
            r_bit  <= 0;
          end if;
        elsif r_cnt = 0 then
          r_cnt <= DIV - 1;
          if r_bit = 0 then
            if rxd = '1' then
              r_busy <= '0';                   -- a glitch
            end if;
            r_bit <= 1;
          elsif r_bit < 9 then
            r_sh  <= rxd & r_sh(7 downto 1);
            r_bit <= r_bit + 1;
          else
            r_busy <= '0';                     -- the stop bit
            if rxd = '1' and rx_used /= RX_SIZE - 1 then
              rx_we <= '1';                    -- written next clock
              rx_wd <= r_sh;
            end if;
          end if;
        else
          r_cnt <= r_cnt - 1;
        end if;

        if rx_we = '1' then
          rx_wp <= rx_wp + 1;
        end if;

        -- buffer -> Tiki
        if rx_pop = '1' then
          rx_rp <= rx_rp + 1;
        end if;
      end if;
    end if;
  end process;

end architecture;
