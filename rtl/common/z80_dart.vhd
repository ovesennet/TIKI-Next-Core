-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Tommy Ovesen
-- ============================================================================
-- z80_dart.vhd  -  Z80 DART (dual asynchronous receiver/transmitter),
-- written from the Z80 SIO/DART data sheet behaviour (asynchronous mode)
--
-- Two channels, A and B. Address: ba (A0) = 0 channel A, 1 channel B;
-- cd (A1) = 0 data, 1 control (the Tiki-100's order, as MAME's cd_ba).
--
--   * Write registers (control writes; WR0 holds the pointer for the next
--     control write, which then goes back to WR0):
--       WR0  D2-D0 pointer, D5-D3 command: 010 reset ext/status interrupts,
--            011 channel reset, 100 enable interrupt on next Rx character,
--            101 reset Tx interrupt pending, 110 error reset, 111 return
--            from interrupt (channel A only, as RETI)
--       WR1  D0 ext/status interrupt enable, D1 Tx interrupt enable,
--            D2 status affects vector (channel B only), D4-D3 Rx interrupt:
--            00 off, 01 on first character, 10 all characters (parity
--            errors are special conditions), 11 all characters (parity
--            errors are not)
--       WR2  interrupt vector (channel B only)
--       WR3  D0 Rx enable, D5 auto enables (DCD gates Rx, CTS gates Tx),
--            D7-D6 Rx bits: 00 5, 01 7, 10 6, 11 8
--       WR4  D0 parity enable, D1 even parity, D3-D2 stop bits: 01 1,
--            10 1.5, 11 2; D7-D6 clock mode: 00 x1, 01 x16, 10 x32, 11 x64
--       WR5  D1 RTS, D3 Tx enable, D4 send break, D6-D5 Tx bits: 00 5,
--            01 7, 10 6, 11 8; D7 DTR
--   * Read registers: RR0 D0 Rx character available, D1 interrupt pending
--     (channel A only), D2 Tx buffer empty, D3 DCD, D4 RI, D5 CTS, D7 break;
--     RR1 D0 all sent, D4 parity error, D5 Rx overrun, D6 framing error;
--     RR2 (channel B only) the vector, modified as in an acknowledge when
--     "status affects vector" is on (V3-V1 = 011 if nothing is pending).
--   * Receiver: three-character FIFO. x1: a start bit is taken on the first
--     clock with RxD low; x16/x32/x64: it is checked again half a bit later,
--     then each bit is sampled in its middle. Overrun replaces the newest
--     character. Characters of fewer than 8 bits read with the unused high
--     bits set to 1. Break: a character of zeros without a stop bit.
--   * Transmitter: buffer and shift register; Tx buffer empty when the
--     buffer moves into the shift register.
--   * Clocks: txc and rxc are single-clock strobes (the rising edges of the
--     TxC/RxC pins).
--   * Byte port (ext = '1'): instead of the RxD pin, the receiver takes
--     whole characters from ext_rx_data (valid/ready handshake), at most one
--     per character time at the programmed rate, so software sees the same
--     timing as on a serial line. Every character the transmitter has sent
--     comes out on ext_tx_data with a one-clock ext_tx_done (both modes).
--     Unlike a serial line, the byte port never overruns: it takes nothing
--     while the FIFO is full, so the sender's own buffer holds the rest.
--   * Interrupts (Z80 mode 2) in the daisy chain, highest first: A receive
--     (character or special condition), A transmit, A ext/status, B receive,
--     B transmit, B ext/status. As on the SIO, an acknowledge only puts the
--     source in service; its pending flag is cleared by the software (read
--     the character, write the next one, or the reset commands). iei, ieo,
--     up_req, ack_mine and RETI work as in z80_pio.
--   * Not implemented: the synchronous modes of the SIO (the DART has none)
--     and the W/RDY pins (WR1 D7-D5 are stored but have no effect).
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity z80_dart is
  port (
    clk      : in  std_logic;
    reset    : in  std_logic;

    -- CPU interface. wr / rd are single-clock strobes at the end of the cycle
    -- (rd only matters for data reads: it takes the character out).
    ba       : in  std_logic;                       -- A0: 0 channel A, 1 B
    cd       : in  std_logic;                       -- A1: 0 data, 1 control
    wr       : in  std_logic;
    rd       : in  std_logic;
    din      : in  std_logic_vector(7 downto 0);
    dout     : out std_logic_vector(7 downto 0);

    -- channel A
    txca     : in  std_logic;
    rxca     : in  std_logic;
    txda     : out std_logic;
    rxda     : in  std_logic := '1';
    rtsa_n   : out std_logic;
    dtra_n   : out std_logic;
    ctsa_n   : in  std_logic := '1';
    dcda_n   : in  std_logic := '1';
    ria_n    : in  std_logic := '1';
    -- channel B
    txcb     : in  std_logic;
    rxcb     : in  std_logic;
    txdb     : out std_logic;
    rxdb     : in  std_logic := '1';
    rtsb_n   : out std_logic;
    dtrb_n   : out std_logic;
    ctsb_n   : in  std_logic := '1';
    dcdb_n   : in  std_logic := '1';
    rib_n    : in  std_logic := '1';

    -- channel A byte port (see above)
    exta          : in  std_logic := '0';
    exta_rx_data  : in  std_logic_vector(7 downto 0) := (others => '0');
    exta_rx_valid : in  std_logic := '0';
    exta_rx_ready : out std_logic;
    exta_tx_data  : out std_logic_vector(7 downto 0);
    exta_tx_done  : out std_logic;

    -- interrupts
    int_n    : out std_logic;
    iei      : in  std_logic;
    ieo      : out std_logic;
    up_req   : in  std_logic := '0';                -- a device above requests
    iack     : in  std_logic;                       -- M1 + IORQ (level)
    vector   : out std_logic_vector(7 downto 0);
    ack_mine : out std_logic;
    fetch    : in  std_logic;                       -- single-clock strobe: an
    fetch_d  : in  std_logic_vector(7 downto 0)     -- M1 opcode byte was read
  );
end entity;

architecture rtl of z80_dart is

  type sl8_arr  is array (0 to 1) of std_logic_vector(7 downto 0);
  type sl_arr   is array (0 to 1) of std_logic;
  type u3_arr   is array (0 to 1) of unsigned(2 downto 0);
  type u2_arr   is array (0 to 1) of unsigned(1 downto 0);
  type u4_arr   is array (0 to 1) of unsigned(3 downto 0);
  type u8_arr   is array (0 to 1) of unsigned(7 downto 0);
  type u11_arr  is array (0 to 1) of unsigned(10 downto 0);
  type fifo_t   is array (0 to 2) of std_logic_vector(9 downto 0);  -- FE, PE, data
  type fifo_arr is array (0 to 1) of fifo_t;
  type rxs_t    is (R_IDLE, R_START, R_DATA, R_PAR, R_STOP);
  type rxs_arr  is array (0 to 1) of rxs_t;
  type txs_t    is (T_IDLE, T_START, T_DATA, T_PAR, T_STOP);
  type txs_arr  is array (0 to 1) of txs_t;

  -- registers
  signal ptr   : u3_arr := (others => "000");
  signal wr1   : sl8_arr := (others => (others => '0'));
  signal wr3   : sl8_arr := (others => (others => '0'));
  signal wr4   : sl8_arr := (others => (others => '0'));
  signal wr5   : sl8_arr := (others => (others => '0'));
  signal wr2   : std_logic_vector(7 downto 0) := (others => '0');

  -- receiver
  signal fifo    : fifo_arr := (others => (others => (others => '0')));
  signal fcnt    : u2_arr := (others => "00");
  signal rxs     : rxs_arr := (others => R_IDLE);
  signal rcnt    : u8_arr := (others => (others => '0'));
  signal rbit    : u4_arr := (others => (others => '0'));
  signal rsh     : sl8_arr := (others => (others => '1'));
  signal rpar    : sl_arr := (others => '0');
  signal rx_s    : std_logic_vector(3 downto 0) := (others => '1');  -- 2 flops x 2
  signal ext_cnt : u11_arr := (others => (others => '0'));
  signal brk     : sl_arr := (others => '0');
  signal e_par, e_ovr, e_fr : sl_arr := (others => '0');

  -- transmitter
  signal tbuf    : sl8_arr := (others => (others => '0'));
  signal tfull   : sl_arr := (others => '0');
  signal txs     : txs_arr := (others => T_IDLE);
  signal tsh     : sl8_arr := (others => (others => '0'));
  signal tdat    : sl8_arr := (others => (others => '0'));
  signal tcnt    : u8_arr := (others => (others => '0'));
  signal tbit    : u4_arr := (others => (others => '0'));
  signal tpar    : sl_arr := (others => '0');
  signal txd     : sl_arr := (others => '1');
  signal tx_done : std_logic := '0';

  -- modem inputs (synchronised, active high: 1 = line active)
  signal dcd, cts, ri : sl_arr := (others => '0');
  signal dcd_s, cts_s, ri_s : std_logic_vector(3 downto 0) := (others => '0');

  -- ext/status latches
  signal ext_lat  : sl_arr := (others => '0');
  signal lat_dcd, lat_cts, lat_ri, lat_brk : sl_arr := (others => '0');
  signal prev_dcd, prev_cts, prev_ri, prev_brk : sl_arr := (others => '0');

  -- interrupts: 0 A rx, 1 A tx, 2 A ext, 3 B rx, 4 B tx, 5 B ext
  signal ip_first : sl_arr := (others => '0');
  signal armed    : sl_arr := (others => '0');
  signal spec     : sl_arr := (others => '0');
  signal ip_tx    : sl_arr := (others => '0');
  signal ip_ext   : sl_arr := (others => '0');
  signal ip       : std_logic_vector(5 downto 0);
  signal ius      : std_logic_vector(5 downto 0) := (others => '0');
  signal req      : std_logic_vector(5 downto 0);
  signal iack_d   : std_logic := '0';
  signal mine     : std_logic := '0';
  signal last_ed  : std_logic := '0';
  signal vec_ack  : std_logic_vector(7 downto 0) := (others => '0');

  function divisor(w4 : std_logic_vector(7 downto 0)) return unsigned is
  begin
    case w4(7 downto 6) is
      when "00"   => return to_unsigned(1, 8);
      when "01"   => return to_unsigned(16, 8);
      when "10"   => return to_unsigned(32, 8);
      when others => return to_unsigned(64, 8);
    end case;
  end function;

  function nbits(code : std_logic_vector(1 downto 0)) return unsigned is
  begin
    case code is
      when "00"   => return to_unsigned(5, 4);
      when "01"   => return to_unsigned(7, 4);
      when "10"   => return to_unsigned(6, 4);
      when others => return to_unsigned(8, 4);
    end case;
  end function;

  -- the vector's bits 3-1 for interrupt source s (0-5); special: Rx special
  function vcode(s : natural; special : std_logic) return std_logic_vector is
  begin
    case s is
      when 0      => if special = '1' then return "111"; else return "110"; end if;
      when 1      => return "100";
      when 2      => return "101";
      when 3      => if special = '1' then return "011"; else return "010"; end if;
      when 4      => return "000";
      when others => return "001";
    end case;
  end function;

  -- highest pending request (6 = none)
  function first_set(v : std_logic_vector(5 downto 0)) return natural is
  begin
    for i in 0 to 5 loop
      if v(i) = '1' then return i; end if;
    end loop;
    return 6;
  end function;

  signal rr0, rr1 : sl8_arr;
  signal rr2      : std_logic_vector(7 downto 0);

begin

  -- outputs
  txda   <= txd(0);
  txdb   <= txd(1);
  rtsa_n <= not wr5(0)(1);
  rtsb_n <= not wr5(1)(1);
  dtra_n <= not wr5(0)(7);
  dtrb_n <= not wr5(1)(7);
  exta_tx_done <= tx_done;
  exta_tx_data <= tdat(0);
  exta_rx_ready <= '1' when exta = '1' and ext_cnt(0) = 0 and wr3(0)(0) = '1' and fcnt(0) /= 3 and
                            (wr3(0)(5) = '0' or dcd(0) = '1') else '0';

  -- interrupt requests
  gen_ip : for c in 0 to 1 generate
    ip(3 * c) <= ip_first(c) or (spec(c) and (wr1(c)(4) or wr1(c)(3))) or
                 (wr1(c)(4) and (fcnt(c)(1) or fcnt(c)(0)));
    ip(3 * c + 1) <= ip_tx(c);
    ip(3 * c + 2) <= ip_ext(c);
  end generate;

  gen_req : for i in 0 to 5 generate
    req(i) <= ip(i) when ius(i downto 0) = (i downto 0 => '0') else '0';
  end generate;
  int_n    <= '0' when iei = '1' and req /= "000000" else '1';
  ieo      <= iei when ius = "000000" else '0';
  vector   <= vec_ack;
  ack_mine <= mine;

  -- read registers
  process (all)
  begin
    for c in 0 to 1 loop
      rr0(c) <= (others => '0');
      if ext_lat(c) = '1' then
        rr0(c)(7) <= lat_brk(c);
        rr0(c)(5) <= lat_cts(c);
        rr0(c)(4) <= lat_ri(c);
        rr0(c)(3) <= lat_dcd(c);
      else
        rr0(c)(7) <= brk(c);
        rr0(c)(5) <= cts(c);
        rr0(c)(4) <= ri(c);
        rr0(c)(3) <= dcd(c);
      end if;
      rr0(c)(2) <= not tfull(c);
      if c = 0 and ip /= "000000" then
        rr0(c)(1) <= '1';
      end if;
      rr0(c)(0) <= fcnt(c)(1) or fcnt(c)(0);

      rr1(c) <= '0' & e_fr(c) & e_ovr(c) & e_par(c) & "0000";
      if tfull(c) = '0' and txs(c) = T_IDLE then
        rr1(c)(0) <= '1';
      end if;
    end loop;
  end process;

  process (all)
    variable s : natural;
  begin
    rr2 <= wr2;
    if wr1(1)(2) = '1' then
      s := first_set(ip);
      if s = 6 then
        rr2(3 downto 1) <= "011";
      else
        rr2(3 downto 1) <= vcode(s, spec(s / 3));
      end if;
    end if;
  end process;

  process (all)
    variable c : natural;
  begin
    if ba = '1' then c := 1; else c := 0; end if;
    if cd = '0' then
      dout <= fifo(c)(0)(7 downto 0);        -- empty: the last character again
    else
      case ptr(c) is
        when "001"  => dout <= rr1(c);
        when "010"  => if c = 1 then dout <= rr2; else dout <= rr0(c); end if;
        when others => dout <= rr0(c);
      end case;
    end if;
  end process;

  process (clk)
    variable c     : natural range 0 to 1;
    variable n     : unsigned(7 downto 0);
    variable nb    : unsigned(3 downto 0);
    variable tick  : std_logic;
    variable rxd   : std_logic;
    variable push  : boolean;
    variable pdata : std_logic_vector(7 downto 0);
    variable pfe, ppe : std_logic;
    variable s     : natural;
    variable fc    : unsigned(1 downto 0);
    variable ff    : fifo_t;
  begin
    if rising_edge(clk) then
      tx_done <= '0';
      if reset = '1' then
        ptr <= (others => "000");
        wr1 <= (others => (others => '0'));
        wr3 <= (others => (others => '0'));
        wr4 <= (others => (others => '0'));
        wr5 <= (others => (others => '0'));
        wr2 <= (others => '0');
        fcnt <= (others => "00");
        rxs <= (others => R_IDLE);
        txs <= (others => T_IDLE);
        tfull <= (others => '0');
        txd <= (others => '1');
        e_par <= (others => '0');
        e_ovr <= (others => '0');
        e_fr  <= (others => '0');
        spec  <= (others => '0');
        ip_first <= (others => '0');
        armed <= (others => '0');
        ip_tx <= (others => '0');
        ip_ext <= (others => '0');
        ext_lat <= (others => '0');
        ius <= (others => '0');
        mine <= '0';
        iack_d <= '0';
        last_ed <= '0';
        brk <= (others => '0');
        ext_cnt <= (others => (others => '0'));
      else
        -- synchronise the pins
        rx_s  <= rx_s(1 downto 0)  & rxdb & rxda;
        dcd_s <= dcd_s(1 downto 0) & (not dcdb_n) & (not dcda_n);
        cts_s <= cts_s(1 downto 0) & (not ctsb_n) & (not ctsa_n);
        ri_s  <= ri_s(1 downto 0)  & (not rib_n)  & (not ria_n);
        for k in 0 to 1 loop
          dcd(k) <= dcd_s(2 + k);
          cts(k) <= cts_s(2 + k);
          ri(k)  <= ri_s(2 + k);
        end loop;

        for k in 0 to 1 loop
          c := k;
          n := divisor(wr4(c));

          -- ext/status: a change of DCD, CTS, RI or break latches RR0
          prev_dcd(c) <= dcd(c);
          prev_cts(c) <= cts(c);
          prev_ri(c)  <= ri(c);
          prev_brk(c) <= brk(c);
          if wr1(c)(0) = '1' and ext_lat(c) = '0' and
             (dcd(c) /= prev_dcd(c) or cts(c) /= prev_cts(c) or
              ri(c) /= prev_ri(c) or brk(c) /= prev_brk(c)) then
            ext_lat(c) <= '1';
            lat_dcd(c) <= dcd(c);
            lat_cts(c) <= cts(c);
            lat_ri(c)  <= ri(c);
            lat_brk(c) <= brk(c);
            ip_ext(c)  <= '1';
          end if;

          ---------------------------------------------------------------
          -- receiver
          ---------------------------------------------------------------
          push := false;
          pdata := (others => '1');
          pfe := '0';
          ppe := '0';
          nb := nbits(wr3(c)(7 downto 6));
          if c = 0 then tick := rxca; rxd := rx_s(2); else tick := rxcb; rxd := rx_s(3); end if;

          if wr3(c)(0) = '0' or (wr3(c)(5) = '1' and dcd(c) = '0') then
            rxs(c) <= R_IDLE;
          elsif c = 0 and exta = '1' then
            -- (exta_rx_ready, above, also waits while the FIFO is full)
            -- byte port: one character per character time
            if tick = '1' and ext_cnt(c) /= 0 then
              ext_cnt(c) <= ext_cnt(c) - 1;
            end if;
            if exta_rx_valid = '1' and ext_cnt(c) = 0 and fcnt(c) /= 3 then
              push  := true;
              pdata := exta_rx_data;
              for b in 0 to 7 loop
                if b >= to_integer(nb) then pdata(b) := '1'; end if;
              end loop;
              -- start + data + parity + stop bits, in clock ticks
              if wr4(c)(0) = '1' then
                ext_cnt(c) <= resize(n * resize(nb + 3, 8), 11);
              else
                ext_cnt(c) <= resize(n * resize(nb + 2, 8), 11);
              end if;
            end if;
          elsif tick = '1' then
            case rxs(c) is
              when R_IDLE =>
                if rxd = '0' then
                  if n = 1 then
                    rxs(c)  <= R_DATA;
                    rcnt(c) <= to_unsigned(1, 8);
                  else
                    rxs(c)  <= R_START;
                    rcnt(c) <= shift_right(n, 1);
                  end if;
                  rbit(c) <= (others => '0');
                  rsh(c)  <= (others => '1');
                  rpar(c) <= '0';
                else
                  brk(c) <= '0';
                end if;
              when R_START =>
                if rcnt(c) = 1 then
                  if rxd = '0' then
                    rxs(c)  <= R_DATA;
                    rcnt(c) <= n;
                  else
                    rxs(c)  <= R_IDLE;       -- a glitch, not a start bit
                  end if;
                else
                  rcnt(c) <= rcnt(c) - 1;
                end if;
              when R_DATA =>
                if rcnt(c) = 1 then
                  rcnt(c) <= n;
                  rsh(c)  <= rxd & rsh(c)(7 downto 1);
                  rpar(c) <= rpar(c) xor rxd;
                  rbit(c) <= rbit(c) + 1;
                  if rbit(c) + 1 = nb then
                    if wr4(c)(0) = '1' then rxs(c) <= R_PAR; else rxs(c) <= R_STOP; end if;
                  end if;
                else
                  rcnt(c) <= rcnt(c) - 1;
                end if;
              when R_PAR =>
                if rcnt(c) = 1 then
                  rcnt(c) <= n;
                  rpar(c) <= rpar(c) xor rxd;
                  rxs(c)  <= R_STOP;
                else
                  rcnt(c) <= rcnt(c) - 1;
                end if;
              when R_STOP =>
                if rcnt(c) = 1 then
                  rxs(c) <= R_IDLE;
                  push   := true;
                  -- right-align: the bits came in at the top
                  pdata  := std_logic_vector(shift_right(unsigned(rsh(c)), 8 - to_integer(nb)));
                  for b in 0 to 7 loop
                    if b >= to_integer(nb) then pdata(b) := '1'; end if;
                  end loop;
                  if rxd = '0' then
                    pfe := '1';
                    if unsigned(pdata) = shift_left(to_unsigned(255, 8), to_integer(nb)) then
                      brk(c) <= '1';
                    end if;
                  end if;
                  -- parity: the received bits including the parity bit
                  -- must give 0 (even) or 1 (odd)
                  if wr4(c)(0) = '1' and rpar(c) /= not wr4(c)(1) then
                    ppe := '1';
                  end if;
                else
                  rcnt(c) <= rcnt(c) - 1;
                end if;
            end case;
          end if;

          -- the FIFO: push a character, pop on a data read
          ff := fifo(c);
          fc := fcnt(c);
          if rd = '1' and cd = '0' and ((ba = '0' and c = 0) or (ba = '1' and c = 1)) and fc /= 0 then
            ff(0) := ff(1);
            ff(1) := ff(2);
            fc := fc - 1;
          end if;
          if push and not (pfe = '1' and brk(c) = '1') then
            if fc = 3 then
              ff(2) := pfe & ppe & pdata;      -- overrun: the newest is lost
              e_ovr(c) <= '1';
              spec(c)  <= '1';
            else
              ff(to_integer(fc)) := pfe & ppe & pdata;
              fc := fc + 1;
            end if;
            if pfe = '1' then
              e_fr(c) <= '1';
              spec(c) <= '1';
            end if;
            if ppe = '1' then
              e_par(c) <= '1';
              if wr1(c)(4 downto 3) /= "11" then
                spec(c) <= '1';
              end if;
            end if;
            if armed(c) = '1' and wr1(c)(4 downto 3) = "01" then
              ip_first(c) <= '1';
              armed(c)    <= '0';
            end if;
          end if;
          fifo(c) <= ff;
          fcnt(c) <= fc;

          ---------------------------------------------------------------
          -- transmitter
          ---------------------------------------------------------------
          if c = 0 then tick := txca; else tick := txcb; end if;
          nb := nbits(wr5(c)(6 downto 5));
          if wr5(c)(3) = '0' then
            txs(c) <= T_IDLE;
            txd(c) <= '1';
          elsif tick = '1' then
            case txs(c) is
              when T_IDLE =>
                txd(c) <= '1';
                if tfull(c) = '1' and (wr3(c)(5) = '0' or cts(c) = '1') then
                  tsh(c)  <= tbuf(c);
                  tdat(c) <= tbuf(c);
                  tfull(c) <= '0';
                  if wr1(c)(1) = '1' then ip_tx(c) <= '1'; end if;
                  txs(c)  <= T_START;
                  txd(c)  <= '0';
                  tcnt(c) <= n;
                  tbit(c) <= (others => '0');
                  tpar(c) <= '0';
                end if;
              when T_START =>
                if tcnt(c) = 1 then
                  tcnt(c) <= n;
                  txd(c)  <= tsh(c)(0);
                  tpar(c) <= tsh(c)(0);
                  tsh(c)  <= '1' & tsh(c)(7 downto 1);
                  tbit(c) <= to_unsigned(1, 4);
                  txs(c)  <= T_DATA;
                else
                  tcnt(c) <= tcnt(c) - 1;
                end if;
              when T_DATA =>
                if tcnt(c) = 1 then
                  tcnt(c) <= n;
                  if tbit(c) = nb then
                    if wr4(c)(0) = '1' then
                      txd(c) <= tpar(c) xor not wr4(c)(1);
                      txs(c) <= T_PAR;
                    else
                      txd(c) <= '1';
                      txs(c) <= T_STOP;
                      case wr4(c)(3 downto 2) is
                        when "10"   => tcnt(c) <= n + shift_right(n, 1);
                        when "11"   => tcnt(c) <= shift_left(n, 1);
                        when others => tcnt(c) <= n;
                      end case;
                    end if;
                  else
                    txd(c)  <= tsh(c)(0);
                    tpar(c) <= tpar(c) xor tsh(c)(0);
                    tsh(c)  <= '1' & tsh(c)(7 downto 1);
                    tbit(c) <= tbit(c) + 1;
                  end if;
                else
                  tcnt(c) <= tcnt(c) - 1;
                end if;
              when T_PAR =>
                if tcnt(c) = 1 then
                  txd(c) <= '1';
                  txs(c) <= T_STOP;
                  case wr4(c)(3 downto 2) is
                    when "10"   => tcnt(c) <= n + shift_right(n, 1);
                    when "11"   => tcnt(c) <= shift_left(n, 1);
                    when others => tcnt(c) <= n;
                  end case;
                else
                  tcnt(c) <= tcnt(c) - 1;
                end if;
              when T_STOP =>
                if tcnt(c) = 1 then
                  txs(c) <= T_IDLE;
                  if c = 0 then tx_done <= '1'; end if;
                else
                  tcnt(c) <= tcnt(c) - 1;
                end if;
            end case;
          end if;
          if wr5(c)(4) = '1' then
            txd(c) <= '0';                       -- send break
          end if;
        end loop;

        -- CPU writes
        if wr = '1' then
          if ba = '1' then c := 1; else c := 0; end if;
          if cd = '0' then
            tbuf(c)  <= din;
            tfull(c) <= '1';
            ip_tx(c) <= '0';
          elsif ptr(c) = 0 then
            ptr(c) <= unsigned(din(2 downto 0));
            case din(5 downto 3) is
              when "010" =>                      -- reset ext/status interrupts
                ext_lat(c) <= '0';
                ip_ext(c)  <= '0';
              when "011" =>                      -- channel reset
                wr1(c) <= (others => '0');
                wr3(c) <= (others => '0');
                wr4(c) <= (others => '0');
                wr5(c) <= (others => '0');
                fcnt(c) <= "00";
                rxs(c) <= R_IDLE;
                txs(c) <= T_IDLE;
                txd(c) <= '1';
                tfull(c) <= '0';
                e_par(c) <= '0';
                e_ovr(c) <= '0';
                e_fr(c)  <= '0';
                spec(c)  <= '0';
                ip_first(c) <= '0';
                armed(c) <= '1';
                ip_tx(c) <= '0';
                ip_ext(c) <= '0';
                ext_lat(c) <= '0';
              when "100" =>                      -- interrupt on next Rx character
                armed(c) <= '1';
              when "101" =>                      -- reset Tx interrupt pending
                ip_tx(c) <= '0';
              when "110" =>                      -- error reset
                e_par(c) <= '0';
                e_ovr(c) <= '0';
                e_fr(c)  <= '0';
                spec(c)  <= '0';
              when "111" =>                      -- return from interrupt
                if c = 0 then
                  s := first_set(ius);
                  if s < 6 then ius(s) <= '0'; end if;
                end if;
              when others =>
                null;
            end case;
          else
            case ptr(c) is
              when "001"  => wr1(c) <= din;
              when "010"  => if c = 1 then wr2 <= din; end if;
              when "011"  => wr3(c) <= din;
              when "100"  => wr4(c) <= din;
              when "101"  => wr5(c) <= din;
              when others => null;
            end case;
            ptr(c) <= "000";
          end if;
        end if;

        -- a control read also returns the pointer to WR0; a data read
        -- clears the first-character interrupt
        if rd = '1' then
          if ba = '1' then c := 1; else c := 0; end if;
          if cd = '1' then
            ptr(c) <= "000";
          else
            ip_first(c) <= '0';
          end if;
        end if;

        -- interrupt acknowledge
        iack_d <= iack;
        if iack = '1' and iack_d = '0' then
          mine <= '0';
          if iei = '1' and up_req = '0' then
            s := first_set(req);
            if s < 6 then
              ius(s) <= '1';
              mine   <= '1';
              vec_ack <= wr2;
              if wr1(1)(2) = '1' then
                vec_ack(3 downto 1) <= vcode(s, spec(s / 3));
              end if;
            end if;
          end if;
        end if;

        -- RETI
        if fetch = '1' then
          if last_ed = '1' and fetch_d = x"4D" and iei = '1' then
            s := first_set(ius);
            if s < 6 then ius(s) <= '0'; end if;
          end if;
          if fetch_d = x"ED" then last_ed <= '1'; else last_ed <= '0'; end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
