-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- ssp_vdu.vhd -- the SSP monitor's own screen and keyboard: a second terminal
-- core (Components/VT220/vt_core.vhd), fixed at 80x25 and one page, so that the
-- Z80's terminal (screen, cursor, parser state, unread keys) is never touched.
-- vt_display draws it instead of the Z80's while `show` is high; it gets the
-- keyboard for as long.
--
-- Byte port (clk_sys):
--   tx_valid/tx_data/tx_ready  monitor output; a byte moves on a clock where
--                              tx_valid and tx_ready are both high
--   rx_valid/rx_data/rx_take   keyboard input; rx_take (one clock, only while
--                              rx_valid) consumes rx_data
--
-- key: the outputs of vt_keys, packed as in MicrocomputerZ80CPM.vhd; r_* and
-- disp: see vt_display.vhd.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ssp_vdu is
    port (
        clk      : in  std_logic;
        n_reset  : in  std_logic;
        show     : in  std_logic;   -- SSP screen displayed, keys kept here
        tx_valid : in  std_logic;
        tx_data  : in  std_logic_vector(7 downto 0);
        tx_ready : out std_logic;
        rx_valid : out std_logic;
        rx_data  : out std_logic_vector(7 downto 0);
        rx_take  : in  std_logic;
        bsdel    : in  std_logic;   -- OSD: Backspace sends 7F
        bell     : out std_logic;   -- one clock for each BEL
        key      : in  std_logic_vector(16 downto 0);
        r_req    : in  std_logic;
        r_addr   : in  std_logic_vector(12 downto 0);
        r_cell   : out std_logic_vector(39 downto 0);
        r_row    : in  std_logic_vector(4 downto 0);
        r_base   : out std_logic_vector(14 downto 0);
        disp     : out std_logic_vector(33 downto 0);
        title    : out std_logic_vector(17 downto 0)    -- to vt_title
    );
end entity ssp_vdu;

architecture rtl of ssp_vdu is
    signal k_valid : std_logic;
begin
    k_valid <= key(16) and show;

    term : entity work.vt_core
    generic map (COLS_MAX => 80, ROWS_MAX => 25, PAGES => 1, FIXED_SIZE => true,
                 ON_CHIP => true, HIST => 48)
    port map (
        clk => clk, n_reset => n_reset,
        cfg_wide => '0', cfg_rows => "00", cfg_vt220 => '0', cfg_bsdel => bsdel,
        tx_valid => tx_valid, tx_data => tx_data, tx_ready => tx_ready,
        rx_valid => rx_valid, rx_data => rx_data, rx_take => rx_take, rx_flush => '0',
        k_valid => k_valid, k_kind => key(15 downto 13), k_code => key(12 downto 5),
        k_shift => key(4), k_alt => key(3), k_ctrl => key(2), k_num => key(1),
        k_repeat => key(0), bell => bell,
        r_req => r_req, r_addr => unsigned(r_addr), r_cell => r_cell,
        r_row => unsigned(r_row), std_logic_vector(r_base) => r_base(12 downto 0),
        r_size => r_base(14 downto 13),
        d_wide => disp(0), std_logic_vector(d_rows) => disp(5 downto 1),
        std_logic_vector(d_cx) => disp(13 downto 6),
        std_logic_vector(d_cy) => disp(18 downto 14),
        d_cursor => disp(19), d_blink => disp(20), d_shape => disp(22 downto 21),
        d_reverse => disp(23), std_logic_vector(d_view) => disp(32 downto 24),
        d_dead => disp(33), late => open, title => title,
        tek_enter => open, tek_home => open, tek_page => open, tek_take => open, tek_key => open,
        tek_move => open, m_rreq => open, m_raddr => open, m_rlen => open, m_wreq => open,
        m_waddr => open, m_wdata => open
    );
end architecture rtl;
