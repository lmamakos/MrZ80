-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_picture.vhd -- vt_core, vt_timing and vt_render together: sends the bytes in
-- SCRIPT (one number per line), then writes the next whole frame to DUMP, one
-- raster line per line, six hex digits per pixel.  Checked by test_picture.py.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_vt_picture is
    generic (
        SCRIPT : string := "";
        DUMP   : string := "";
        DEF_FG : natural := 7;
        BLINK  : natural := 30;
        MODE   : natural := 1;          -- see ddr3_client.vhd
        SKIP   : natural := 0           -- whole frames before the one that is recorded
    );
end entity;

architecture sim of tb_vt_picture is
    signal clk, n_reset : std_logic := '0';
    signal hpos : unsigned(10 downto 0);
    signal vpos : unsigned(9 downto 0);
    signal hs, vs, hb, vb, fr, hso, vso, hbo, vbo : std_logic;
    signal tx_valid, tx_ready : std_logic := '0';
    signal tx_data, red, green, blue : std_logic_vector(7 downto 0) := x"00";
    signal r_req, d_wide, d_cursor, d_blink, d_reverse : std_logic;
    signal r_addr, r_base : unsigned(12 downto 0);
    signal r_cell : std_logic_vector(39 downto 0);
    signal r_size : std_logic_vector(1 downto 0);
    signal r_row, d_rows, d_cy : unsigned(4 downto 0);
    signal d_cx : unsigned(7 downto 0);
    signal d_shape : std_logic_vector(1 downto 0);
    signal m_ready, m_stuck, m_rreq, m_rtake, m_valid, m_last, m_wreq, m_wtake, late : std_logic := '0';
    signal m_raddr, m_waddr : std_logic_vector(24 downto 0);
    signal m_rlen, m_word : std_logic_vector(7 downto 0);
    signal m_rdata, m_wdata : std_logic_vector(39 downto 0);
    signal done, shown : boolean := false;
begin
    clk <= not clk after 10 ns when not done;

    t : entity work.vt_timing
        generic map (START_LINE => 400)     -- nothing is checked before the next frame
        port map (clk, hpos, vpos, hs, vs, hb, vb, fr);
    c : entity work.vt_core
        port map (
            clk => clk, n_reset => n_reset, cfg_wide => '0', cfg_rows => "00",
            cfg_vt220 => '0', cfg_bsdel => '0',
            tx_valid => tx_valid, tx_data => tx_data, tx_ready => tx_ready, late => late,
            m_ready => m_ready, m_stuck => m_stuck, m_rreq => m_rreq, m_raddr => m_raddr,
            m_rlen => m_rlen, m_rtake => m_rtake, m_valid => m_valid, m_last => m_last, m_word => m_word,
            m_rdata => m_rdata, m_wreq => m_wreq, m_waddr => m_waddr, m_wdata => m_wdata, m_wtake => m_wtake,
            rx_valid => open, rx_data => open, rx_take => '0', rx_flush => '0',
            k_valid => '0', k_kind => "000", k_code => x"00", k_shift => '0',
            k_alt => '0', k_ctrl => '0', k_num => '0', k_repeat => '0', bell => open,
            r_req => r_req, r_addr => r_addr, r_cell => r_cell, r_row => r_row,
            r_base => r_base, r_size => r_size, d_wide => d_wide, d_rows => d_rows, d_cx => d_cx,
            d_cy => d_cy, d_cursor => d_cursor, d_blink => d_blink,
            d_shape => d_shape, d_reverse => d_reverse);
    r : entity work.vt_render
        generic map (BLINK_FRAMES => BLINK)
        port map (
            clk => clk, hpos => hpos, vpos => vpos, hsync => hs, vsync => vs,
            hblank => hb, vblank => vb,
            def_fg => std_logic_vector(to_unsigned(DEF_FG, 8)),
            r_req => r_req, r_addr => r_addr, r_cell => r_cell, r_row => r_row,
            r_base => r_base, r_size => r_size, d_wide => d_wide, d_rows => d_rows, d_cx => d_cx,
            d_cy => d_cy, d_cursor => d_cursor, d_blink => d_blink,
            d_shape => d_shape, d_reverse => d_reverse,
            r => red, g => green, b => blue,
            hsync_o => hso, vsync_o => vso, hblank_o => hbo, vblank_o => vbo);

    assert late = '0' or not shown report "a row is late" severity failure;

    memory : entity work.ddr3_client
        generic map (MODE => MODE)
        port map (clk => clk, ready => m_ready, stuck => m_stuck, rreq => m_rreq, raddr => m_raddr,
                  rlen => m_rlen, rtake => m_rtake, valid => m_valid, last => m_last, word => m_word,
                  rdata => m_rdata, wreq => m_wreq, waddr => m_waddr, wdata => m_wdata, wtake => m_wtake);

    -- vt_text reads rows 0 and 1 when the renderer's row changes to 0, at raster line 600.  On the machine it
    -- comes from the last row.  Here the raster begins in the middle of a frame with row 0, so until
    -- then the row is set to one that does not exist.
    start : process
    begin
        if SKIP = 0 then
            << signal .tb_vt_picture.r.row : unsigned(4 downto 0) >> <= force "11111";
            wait until rising_edge(clk) and vpos = 601;
            << signal .tb_vt_picture.r.row : unsigned(4 downto 0) >> <= release;
        end if;
        wait;
    end process;

    process
        file fi : text open read_mode is SCRIPT;
        file fo : text open write_mode is DUMP;
        variable li, lo : line;
        variable n, x, y : natural := 0;
        variable was : std_logic := '1';
    begin
        for i in 0 to 4 loop wait until falling_edge(clk); end loop;
        n_reset <= '1';
        while not endfile(fi) loop
            readline(fi, li);
            read(li, n);
            tx_data <= std_logic_vector(to_unsigned(n, 8));
            tx_valid <= '1';
            loop
                wait until rising_edge(clk);
                exit when tx_ready = '1';
            end loop;
            wait until falling_edge(clk);
            tx_valid <= '0';
        end loop;
        for i in 0 to 20000 loop            -- what the last byte started
            wait until falling_edge(clk);
        end loop;
        -- the renderer samples the size at line 600
        assert vpos < 590 or vpos > 610 report "script ends too late" severity failure;
        wait until falling_edge(clk) and vso = '1';
        for i in 1 to SKIP loop
            wait until falling_edge(clk) and vso = '0';
            wait until falling_edge(clk) and vso = '1';
        end loop;
        shown <= true;
        while y < 540 loop
            wait until falling_edge(clk);
            if hbo = '0' and vbo = '0' then
                hwrite(lo, red & green & blue);
                x := x + 1;
            elsif was = '0' then
                assert x = 960 report "line length" severity failure;
                writeline(fo, lo);
                x := 0;
                y := y + 1;
            else
                assert (red or green or blue) = x"00" report "colour while blanked" severity failure;
            end if;
            was := hbo or vbo;
        end loop;
        done <= true;
        wait;
    end process;
end architecture;
