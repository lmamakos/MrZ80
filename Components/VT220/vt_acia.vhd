-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_acia.vhd -- the 6850 register model between the Z-80 and a terminal core
-- (doc/TERMINAL_DESIGN.md 4).  RomWBW's ACIA driver detects and drives it.
--
-- Status: 7 interrupt pending, 1 display buffer has room, 0 byte waiting; the
-- rest reads 0.  Control: 7 receive interrupt, 6:5 = 01 transmit interrupt,
-- 1:0 = 11 master reset, until the next control write.
--
-- An access counts once, at the start of its strobe, whatever its length; a
-- byte read is held in a register, so taking it from the buffer does not
-- disturb the read in progress.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_acia is
    port (
        clk      : in  std_logic;
        n_reset  : in  std_logic;
        -- Z-80 bus
        n_wr     : in  std_logic;
        n_rd     : in  std_logic;
        reg_sel  : in  std_logic;                       -- 0 status/control, 1 data
        data_in  : in  std_logic_vector(7 downto 0);
        data_out : out std_logic_vector(7 downto 0);
        n_int    : out std_logic;
        -- terminal core
        tx_valid : out std_logic;
        tx_data  : out std_logic_vector(7 downto 0);
        tx_ready : in  std_logic;
        rx_valid : in  std_logic;
        rx_data  : in  std_logic_vector(7 downto 0);
        rx_take  : out std_logic;
        rx_flush : out std_logic
    );
end entity vt_acia;

architecture rtl of vt_acia is
    type buf_t is array (0 to 1023) of std_logic_vector(7 downto 0);
    signal buf     : buf_t;
    attribute ramstyle : string;
    attribute ramstyle of buf : signal is "M10K, no_rw_check";
    signal wp, rp  : unsigned(9 downto 0) := (others => '0');
    signal level   : unsigned(10 downto 0) := (others => '0');  -- bytes in buf
    signal q       : std_logic_vector(7 downto 0) := x"00";
    signal loading : std_logic := '0';                  -- q valid at the next clock
    signal have    : std_logic := '0';                  -- q holds the next byte

    signal control : std_logic_vector(7 downto 0) := x"00";
    signal held    : std_logic_vector(7 downto 0) := x"00";
    signal held_v  : std_logic := '0';                  -- held is the next byte
    signal wr_q, rd_q, sel_q : std_logic := '0';
    signal wr_q2, rd_q2 : std_logic := '0';
    signal din_q   : std_logic_vector(7 downto 0) := x"00";
    signal reset_m : std_logic;                         -- master reset
    signal rdrf, tdre, irq : std_logic;
begin
    reset_m <= '1' when control(1 downto 0) = "11" else '0';
    rdrf    <= rx_valid and not reset_m;
    -- level counts the byte in q as well: 1024 in all
    tdre    <= not level(10) and not reset_m;
    irq     <= (rdrf and control(7))
               or (tdre and not control(6) and control(5));
    n_int    <= not irq;
    rx_flush <= reset_m;
    data_out <= held when reg_sel = '1' else irq & "00000" & tdre & rdrf;

    tx_valid <= have;
    tx_data  <= q;

    process (clk)
    begin
        if rising_edge(clk) then
            q <= buf(to_integer(rp));
        end if;
    end process;

    process (clk)
        variable push, pop : std_logic;
    begin
        if rising_edge(clk) then
            push := '0';
            pop  := '0';
            rx_take <= '0';

            wr_q  <= not n_wr;
            rd_q  <= not n_rd;
            sel_q <= reg_sel;
            din_q <= data_in;
            wr_q2 <= wr_q;
            rd_q2 <= rd_q;

            if wr_q = '1' and wr_q2 = '0' then
                if sel_q = '0' then
                    control <= din_q;
                elsif tdre = '1' then
                    push := '1';
                end if;
            end if;
            -- the data register follows the buffer between reads
            if rd_q = '0' then
                held_v <= rdrf;
                if rdrf = '1' then held <= rx_data; end if;
            end if;
            if rd_q = '1' and rd_q2 = '0' and sel_q = '1' and held_v = '1' then
                rx_take <= '1';
            end if;

            if push = '1' then
                buf(to_integer(wp)) <= din_q;
                wp <= wp + 1;
            end if;
            if have = '1' then
                if tx_ready = '1' then
                    pop  := '1';
                    have <= '0';
                    rp   <= rp + 1;
                end if;
                loading <= '0';
            elsif loading = '1' then
                have    <= '1';
                loading <= '0';
            elsif level /= 0 then
                loading <= '1';         -- q <= buf(rp) at this clock
            end if;
            if push = '1' and pop = '0' then
                level <= level + 1;
            elsif push = '0' and pop = '1' then
                level <= level - 1;
            end if;

            if n_reset = '0' then
                control <= x"00";
                wp <= (others => '0'); rp <= (others => '0');
                level <= (others => '0');
                have <= '0'; loading <= '0'; rx_take <= '0'; held_v <= '0';
            end if;
        end if;
    end process;
end architecture rtl;
