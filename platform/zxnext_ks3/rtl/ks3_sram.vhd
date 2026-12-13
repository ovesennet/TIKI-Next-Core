-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- ks3_sram.vhd  -  Byte access to the KS3 SRAM for three users
--
-- The SRAM (IS61WV204816, 2M x 16, 10 ns) is used as 4 MB of bytes: byte
-- address bit 0 picks the low or high byte (LB/UB). One access at a time:
--   read   clock 1 address, CS, OE      clock 2 data taken, ack     (100 ns)
--   write  clock 1 address, data out    clock 2 WE low
--          clock 3 WE high, ack                                     (150 ns)
-- WE goes high one clock before the address or data can change. A user is
-- not served again in the clock right after its ack (it drops req then).
--
-- Users (each holds req until its one-clock ack; rdata stays valid after):
--   p0  ROM loader (read only), first
--   p1  helper CPU
--   p2  floppy controller
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ks3_sram is
  port (
    clk      : in    std_logic;
    reset    : in    std_logic;

    p0_req   : in    std_logic;
    p0_addr  : in    std_logic_vector(21 downto 0);
    p0_ack   : out   std_logic;

    p1_req   : in    std_logic;
    p1_we    : in    std_logic;
    p1_addr  : in    std_logic_vector(21 downto 0);
    p1_wdata : in    std_logic_vector(7 downto 0);
    p1_ack   : out   std_logic;

    p2_req   : in    std_logic;
    p2_we    : in    std_logic;
    p2_addr  : in    std_logic_vector(21 downto 0);
    p2_wdata : in    std_logic_vector(7 downto 0);
    p2_ack   : out   std_logic;

    rdata    : out   std_logic_vector(7 downto 0);   -- for all users

    -- SRAM pins
    ram_addr : out   std_logic_vector(20 downto 0);
    ram_data : inout std_logic_vector(15 downto 0);
    ram_cs_n : out   std_logic;
    ram_oe_n : out   std_logic;
    ram_we_n : out   std_logic;
    ram_lb_n : out   std_logic;
    ram_ub_n : out   std_logic
  );
end entity;

architecture rtl of ks3_sram is
  type state_t is (S_IDLE, S_STROBE, S_END);
  signal state  : state_t := S_IDLE;
  signal who    : natural range 0 to 2 := 0;
  signal hi     : std_logic := '0';            -- high byte
  signal wr     : std_logic := '0';
  signal drive  : std_logic := '0';
  signal wbyte  : std_logic_vector(7 downto 0) := (others => '0');
  signal rd_r   : std_logic_vector(7 downto 0) := (others => '0');
  signal last   : natural range 0 to 3 := 3;   -- user acked in the last clock
  signal r0, r1, r2 : std_logic;
begin

  r0 <= p0_req when last /= 0 else '0';
  r1 <= p1_req when last /= 1 else '0';
  r2 <= p2_req when last /= 2 else '0';

  rdata    <= rd_r;
  ram_data <= wbyte & wbyte when drive = '1' else (others => 'Z');

  process (clk)
    variable a : std_logic_vector(21 downto 0);
  begin
    if rising_edge(clk) then
      p0_ack <= '0';
      p1_ack <= '0';
      p2_ack <= '0';
      if reset = '1' then
        state    <= S_IDLE;
        last     <= 3;
        drive    <= '0';
        ram_cs_n <= '1';
        ram_oe_n <= '1';
        ram_we_n <= '1';
        ram_lb_n <= '1';
        ram_ub_n <= '1';
      else
        case state is
          when S_IDLE =>
            last     <= 3;
            drive    <= '0';
            ram_oe_n <= '1';
            ram_cs_n <= '1';
            ram_lb_n <= '1';
            ram_ub_n <= '1';
            if r0 = '1' or r1 = '1' or r2 = '1' then
              if r0 = '1' then
                who <= 0; a := p0_addr; wr <= '0';
              elsif r1 = '1' then
                who <= 1; a := p1_addr; wr <= p1_we; wbyte <= p1_wdata;
              else
                who <= 2; a := p2_addr; wr <= p2_we; wbyte <= p2_wdata;
              end if;
              ram_addr <= a(21 downto 1);
              hi       <= a(0);
              ram_cs_n <= '0';
              ram_lb_n <= a(0);
              ram_ub_n <= not a(0);
              if (r0 = '0' and r1 = '1' and p1_we = '1') or
                 (r0 = '0' and r1 = '0' and p2_we = '1') then
                drive    <= '1';
                ram_oe_n <= '1';
                state    <= S_STROBE;
              else
                ram_oe_n <= '0';
                state    <= S_END;
              end if;
            end if;

          when S_STROBE =>
            ram_we_n <= '0';
            state    <= S_END;

          when S_END =>
            ram_we_n <= '1';
            if hi = '1' then
              rd_r <= ram_data(15 downto 8);
            else
              rd_r <= ram_data(7 downto 0);
            end if;
            case who is
              when 0      => p0_ack <= '1';
              when 1      => p1_ack <= '1';
              when others => p2_ack <= '1';
            end case;
            last  <= who;
            state <= S_IDLE;
        end case;
      end if;
    end if;
  end process;

end architecture;
