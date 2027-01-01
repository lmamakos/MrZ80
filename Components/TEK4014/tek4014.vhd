-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek4014.vhd -- a Tektronix 4014 storage-tube terminal, the other face of the Z-80's
-- video terminal, with its picture in the board's DDR3 (doc/TEK4014_DESIGN.md).
--
--   vt_core -> enter       CSI ? 38 h: the host's bytes come here while "active" is high
--              home, page  the keys that show the other picture, and erase this one
--              gin, key, move, click   GIN mode: see vt_core and tek_gin
--   mouse                  hps_io's ps2_mouse
--   show                   this picture is on the screen: "wanted", and "covered" is low
--   r, g, b                follow hpos and vpos by 9 clocks, as vt_display expects
--   fast, flash            the OSD's Tektronix Speed (1 = Full) and Erase Flash (0 = Tube,
--                          1 = Explosion, others = Off)
--
-- "ok" is low while the memory cannot be used; then the mode cannot be entered.  If the
-- memory stops answering in the mode, bytes are taken and understood as before, but nothing
-- is drawn or shown until the machine is reset.
-- There is no access to the memory before the mode is used for the first time after a reset.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek4014 is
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
end entity tek4014;

architecture rtl of tek4014 is
    signal ready, stuck, live : std_logic;
    signal dead     : std_logic := '0';
    signal off      : std_logic;
    signal used_r   : std_logic := '0';
    signal wanted_r : std_logic := '0';
    signal active_i, active_q : std_logic := '0';
    signal vis      : std_logic;
    signal erase_key : std_logic;

    signal op_valid, op_ready, op_small : std_logic;
    signal op       : std_logic_vector(1 downto 0);
    signal op_x0, op_y0, op_x1, op_y1 : unsigned(9 downto 0);
    signal op_line  : std_logic_vector(2 downto 0);
    signal op_beam  : std_logic_vector(1 downto 0);
    signal op_char  : std_logic_vector(6 downto 0);

    signal tick     : std_logic := '0';             -- a frame begins, with this number:
    signal now      : unsigned(6 downto 0) := (others => '0');

    signal e_req, e_plain, e_done : std_logic;
    signal m_erase, m_empty, m_valid, m_thru, m_ready : std_logic;
    signal m_row    : unsigned(9 downto 0);
    signal m_word   : unsigned(7 downto 0);
    signal m_be     : std_logic_vector(7 downto 0);

    signal alpha, small : std_logic;
    signal c_on, gin_on, gin_i : std_logic;
    signal beam_x, beam_y, gin_x, gin_y, c_x, c_y : unsigned(9 downto 0);
    signal light    : unsigned(8 downto 0);
    signal hide     : std_logic;
    signal top      : unsigned(9 downto 0);

    -- readers: tek_show, tek_mem
    signal r_req, r_take, r_valid : std_logic_vector(1 downto 0);
    signal r_last   : std_logic;
    signal r_word   : std_logic_vector(7 downto 0);
    signal r_data   : std_logic_vector(63 downto 0);
    signal r_addr   : std_logic_vector(49 downto 0);
    signal r_len    : std_logic_vector(15 downto 0);
    signal s_row    : unsigned(9 downto 0);
    signal w_req, w_take : std_logic_vector(0 downto 0);
    signal w_addr   : std_logic_vector(24 downto 0);
    signal w_data   : std_logic_vector(63 downto 0);
    signal w_be     : std_logic_vector(7 downto 0);
begin
    ok     <= ready and not stuck and not dead;
    active <= active_i;
    used   <= used_r;
    wanted <= wanted_r;
    vis    <= wanted_r and not covered and not dead;
    show   <= vis;
    off    <= dead;
    live   <= ready and not dead;
    erase_key <= page and vis;

    process (clk)
    begin
        if rising_edge(clk) then
            active_q <= active_i;
            if home = '1' then wanted_r <= not wanted_r; end if;
            if active_q = '1' and active_i = '0' then wanted_r <= '0'; end if;
            if enter = '1' then
                wanted_r <= '1';
                used_r   <= '1';
            end if;
            if stuck = '1' and used_r = '1' then dead <= '1'; end if;
            if n_reset = '0' then
                wanted_r <= '0';
                used_r   <= '0';
                dead     <= '0';
            end if;
        end if;
    end process;

    -- A frame begins when the picture of the one before is over
    process (clk)
    begin
        if rising_edge(clk) then
            tick <= '0';
            if unsigned(hpos) = 0 and unsigned(vpos) = 590 then
                tick <= '1';
                now  <= now + 1;
            end if;
        end if;
    end process;

    parse : entity work.tek_parse
        port map (clk => clk, n_reset => n_reset, enter => enter, active => active_i,
                  page_key => erase_key, b_valid => b_valid, b_data => b_data, b_ready => b_ready,
                  bell => bell, q_req => q_req, q_data => q_data, q_short => q_short, q_take => q_take,
                  gin => gin_on, key => key, gin_x => gin_x, gin_y => gin_y,
                  op_valid => op_valid, op_ready => op_ready, op => op, op_x0 => op_x0, op_y0 => op_y0,
                  op_x1 => op_x1, op_y1 => op_y1, op_line => op_line, op_beam => op_beam, op_char => op_char,
                  op_small => op_small, alpha => alpha, x_dot => beam_x, y_dot => beam_y,
                  small => small);
    gin_i <= gin_on and vis;
    gin   <= gin_i;

    hair : entity work.tek_gin
        port map (clk => clk, n_reset => n_reset, active => gin_i, move => move, mouse => mouse,
                  click => click, x => gin_x, y => gin_y);

    c_on <= gin_on or (alpha and not e_req and not now(5));
    c_x  <= gin_x when gin_on = '1' else beam_x;
    c_y  <= gin_y when gin_on = '1' else beam_y;

    draw : entity work.tek_draw
        port map (clk => clk, n_reset => n_reset, fast => fast, op_valid => op_valid,
                  op_ready => op_ready, op => op, op_x0 => op_x0, op_y0 => op_y0, op_x1 => op_x1, op_y1 => op_y1,
                  op_line => op_line, op_beam => op_beam, op_char => op_char, op_small => op_small, e_req => e_req,
                  e_plain => e_plain, e_done => e_done, m_valid => m_valid, m_row => m_row, m_word => m_word, m_be => m_be,
                  m_thru => m_thru, m_ready => m_ready);

    light_1 : entity work.tek_flash
        port map (clk => clk, n_reset => n_reset, tick => tick, vis => vis, fast => fast, kind => flash,
                  req => e_req, plain => e_plain, done => e_done, m_erase => m_erase, m_ready => m_empty,
                  top => top, hpos => unsigned(hpos), vpos => unsigned(vpos), light => light, hide => hide);

    mem : entity work.tek_mem
        port map (clk => clk, off => off, ready => ready, keep => used_r, tick => tick, now => now,
                  m_erase => m_erase, m_empty => m_empty, m_valid => m_valid, m_row => m_row,
                  m_word => m_word, m_be => m_be, m_thru => m_thru, m_ready => m_ready, r_req => r_req(1),
                  r_addr => r_addr(49 downto 25), r_len => r_len(15 downto 8), r_take => r_take(1),
                  r_valid => r_valid(1), r_last => r_last, r_word => r_word, r_data => r_data, w_req => w_req(0),
                  w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take(0));

    picture : entity work.tek_show
        port map (clk => clk, enable => vis, title => title, now => now, hpos => unsigned(hpos),
                  vpos => unsigned(vpos), ready => live, req => r_req(0), row => s_row,
                  take => r_take(0), valid => r_valid(0), last => r_last, word => r_word,
                  data => r_data, busy => open, late => late, c_on => c_on, c_x => c_x, c_y => c_y,
                  c_small => small, c_cross => gin_on, light => light, hide => hide, top => top, show => open, r => r, g => g, b => b);
    r_addr(24 downto 0) <= "0000000" & std_logic_vector(s_row) & x"00";
    r_len(7 downto 0)   <= x"82";

    port_1 : entity work.ddr3_port
        generic map (READERS => 2, WRITERS => 1, SETTLE => SETTLE, TIMEOUT => TIMEOUT)
        port map (clk => clk, reset => reset, long_ok => '1', ready => ready, stuck => stuck,
                  r_req => r_req, r_addr => r_addr, r_len => r_len, r_take => r_take,
                  r_valid => r_valid, r_last => r_last, r_word => r_word, r_data => r_data,
                  w_req => w_req, w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take,
                  waiting => open, extra => open,
                  ddr_busy => ddr_busy, ddr_burstcnt => ddr_burstcnt, ddr_addr => ddr_addr,
                  ddr_dout => ddr_dout, ddr_dout_ready => ddr_dout_ready, ddr_rd => ddr_rd,
                  ddr_din => ddr_din, ddr_be => ddr_be, ddr_we => ddr_we);
end architecture rtl;
