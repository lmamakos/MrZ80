-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- behav_vt_core.vhd -- SIMULATION-ONLY stand-in for Components/VT220/vt_core.vhd in
-- the long lanes that run Z80 programs and do not look at the screen: it takes
-- every byte at once, shows nothing and sends nothing.  The registers in front of
-- it (vt_acia) are the real ones.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_core is
    generic (COLS_MAX : natural := 132; ROWS_MAX : natural := 27; PAGES : natural := 2;
             FIXED_SIZE, ON_CHIP : boolean := false);
    port (
        clk, n_reset, cfg_wide : in std_logic;
        cfg_rows  : in  std_logic_vector(1 downto 0);
        cfg_vt220, cfg_bsdel, tx_valid : in std_logic;
        tx_data   : in  std_logic_vector(7 downto 0);
        tx_ready, rx_valid : out std_logic;
        rx_data   : out std_logic_vector(7 downto 0);
        rx_take, rx_flush, k_valid : in std_logic;
        k_kind    : in  std_logic_vector(2 downto 0);
        k_code    : in  std_logic_vector(7 downto 0);
        k_shift, k_alt, k_ctrl, k_num, k_repeat : in std_logic;
        bell      : out std_logic;
        r_req     : in  std_logic;
        r_addr    : in  unsigned(12 downto 0);
        r_cell    : out std_logic_vector(39 downto 0);
        r_row     : in  unsigned(4 downto 0);
        r_base    : out unsigned(12 downto 0);
        r_size    : out std_logic_vector(1 downto 0);
        d_wide    : out std_logic;
        d_rows    : out unsigned(4 downto 0);
        d_cx      : out unsigned(7 downto 0);
        d_cy      : out unsigned(4 downto 0);
        d_cursor, d_blink : out std_logic;
        d_shape   : out std_logic_vector(1 downto 0);
        d_reverse : out std_logic;
        d_view    : out unsigned(8 downto 0) := (others => '0');
        d_dead, late : out std_logic := '0';
        cfg_title : in  std_logic := '0';
        title     : out std_logic_vector(17 downto 0);
        tek_ok, tek_used, tek_shown, tek_req, tek_short, tek_gin : in std_logic := '0';
        tek_click : in  std_logic_vector(2 downto 0) := "000";
        tek_move  : out std_logic_vector(4 downto 0) := "00000";
        tek_reply : in  std_logic_vector(47 downto 0) := (others => '0');
        tek_enter, tek_home, tek_page, tek_take, tek_key : out std_logic := '0';
        m_ready, m_stuck, m_rtake, m_valid, m_last, m_wtake : in std_logic := '0';
        m_word    : in  std_logic_vector(7 downto 0) := (others => '0');
        m_rdata   : in  std_logic_vector(39 downto 0) := (others => '0');
        m_rreq, m_wreq : out std_logic := '0';
        m_raddr, m_waddr : out std_logic_vector(24 downto 0) := (others => '0');
        m_rlen    : out std_logic_vector(7 downto 0) := (others => '0');
        m_wdata   : out std_logic_vector(39 downto 0) := (others => '0')
    );
end entity vt_core;

architecture sim of vt_core is
begin
    tx_ready <= '1';
    rx_valid <= '0';
    rx_data  <= x"00";
    bell     <= '0';
    r_cell   <= (others => '0');
    r_base   <= (others => '0');
    r_size   <= "00";
    d_wide   <= '0';
    d_rows   <= to_unsigned(25, 5);
    d_cx     <= (others => '0');
    d_cy     <= (others => '0');
    d_cursor <= '0';
    d_blink  <= '0';
    d_shape  <= "00";
    d_reverse <= '0';
    title    <= (others => '0');
end architecture sim;
