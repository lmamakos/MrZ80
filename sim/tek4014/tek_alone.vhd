-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_alone.vhd -- SIMULATION-ONLY: tek4014 with a ddr3_port of its own, for tb_age.cpp.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_alone is
    generic (
        SETTLE  : natural := 65535;                 -- see ddr3_port
        TIMEOUT : natural := 5000000
    );
    port (
        clk     : in  std_logic;
        reset   : in  std_logic;                    -- the framework's RESET, synchronized to clk
        n_reset : in  std_logic;                    -- the machine's
        fast    : in  std_logic;
        flash   : in  std_logic_vector(1 downto 0);
        -- the terminal
        ok      : out std_logic;
        enter   : in  std_logic;
        active  : out std_logic;
        used    : out std_logic;                    -- since the last reset
        wanted  : out std_logic;                    -- the terminal's picture is this one
        home    : in  std_logic;
        page    : in  std_logic;
        b_valid : in  std_logic;
        b_data  : in  std_logic_vector(7 downto 0);
        b_ready : out std_logic;
        q_req   : out std_logic;                    -- a reply, see tek_parse
        q_data  : out std_logic_vector(47 downto 0);
        q_short : out std_logic;
        q_take  : in  std_logic;
        gin     : out std_logic;                    -- the crosshair is on the screen
        key     : in  std_logic;
        move    : in  std_logic_vector(4 downto 0);
        click   : out std_logic_vector(2 downto 0);
        mouse   : in  std_logic_vector(24 downto 0);
        bell    : out std_logic;
        -- picture
        covered : in  std_logic;                    -- another page is shown
        title   : in  std_logic;
        hpos    : in  std_logic_vector(10 downto 0);
        vpos    : in  std_logic_vector(9 downto 0);
        show    : out std_logic;
        r, g, b : out std_logic_vector(7 downto 0);
        late    : out std_logic;                    -- a raster line whose rows were not here
        -- DDRAM_*
        ddr_busy       : in  std_logic;
        ddr_burstcnt   : out std_logic_vector(7 downto 0);
        ddr_addr       : out std_logic_vector(28 downto 0);
        ddr_dout       : in  std_logic_vector(63 downto 0);
        ddr_dout_ready : in  std_logic;
        ddr_rd         : out std_logic;
        ddr_din        : out std_logic_vector(63 downto 0);
        ddr_be         : out std_logic_vector(7 downto 0);
        ddr_we         : out std_logic
    );
end entity tek_alone;

architecture sim of tek_alone is
    signal m_ready, m_stuck, r_last : std_logic;
    signal r_req, r_take, r_valid : std_logic_vector(1 downto 0);
    signal r_addr : std_logic_vector(49 downto 0);
    signal r_len  : std_logic_vector(15 downto 0);
    signal r_word, w_be : std_logic_vector(7 downto 0);
    signal r_data, w_data : std_logic_vector(63 downto 0);
    signal w_req, w_take : std_logic_vector(0 downto 0);
    signal w_addr : std_logic_vector(24 downto 0);
begin
    tek : entity work.tek4014
        port map (clk => clk, n_reset => n_reset, fast => fast, flash => flash, ok => ok, enter => enter,
                  active => active, used => used, wanted => wanted, home => home, page => page,
                  b_valid => b_valid, b_data => b_data, b_ready => b_ready, q_req => q_req, q_data => q_data,
                  q_short => q_short, q_take => q_take, gin => gin, key => key, move => move, click => click,
                  mouse => mouse, bell => bell, covered => covered, title => title, hpos => hpos, vpos => vpos,
                  show => show, r => r, g => g, b => b, late => late,
                  p_ready => m_ready, p_stuck => m_stuck, r_req => r_req, r_addr => r_addr, r_len => r_len,
                  r_take => r_take, r_valid => r_valid, r_last => r_last, r_word => r_word, r_data => r_data,
                  w_req => w_req(0), w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take(0));
    port_1 : entity work.ddr3_port
        generic map (READERS => 2, WRITERS => 1, SETTLE => SETTLE, TIMEOUT => TIMEOUT)
        port map (clk => clk, reset => reset, long_ok => '1', ready => m_ready, stuck => m_stuck,
                  r_req => r_req, r_addr => r_addr, r_len => r_len, r_take => r_take,
                  r_valid => r_valid, r_last => r_last, r_word => r_word, r_data => r_data,
                  w_req => w_req, w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take,
                  waiting => open, extra => open,
                  ddr_busy => ddr_busy, ddr_burstcnt => ddr_burstcnt, ddr_addr => ddr_addr,
                  ddr_dout => ddr_dout, ddr_dout_ready => ddr_dout_ready, ddr_rd => ddr_rd,
                  ddr_din => ddr_din, ddr_be => ddr_be, ddr_we => ddr_we);
end architecture sim;
