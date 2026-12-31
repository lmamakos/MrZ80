-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_display.vhd -- the two terminals and vt_display together: sends the bytes in
-- SCRIPT (one number per line; from 256 they are for the SSP monitor's screen, 512 is
-- Shift Page Up for the terminal shown), then
-- writes the next whole frame to DUMP as tb_vt_picture does.  The Dazzler and
-- the bitmap are plain colours, indicator n has level 17 n, and 5 and 14 are not assigned.  Checked by
-- test_picture.py.  To save time, the terminals' clocks stop after the script, until the
-- frame begins, and for good for the one that is not shown.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_vt_display is
    generic (
        SCRIPT : string := "";
        DUMP   : string := "";
        PAGE   : natural := 0;          -- 0 Z-80, 1 Dazzler, 2 SSP monitor, 3 bitmap, 4 full bitmap, 5 TMS9918A,
                                        -- 6 Tektronix 4014
        TITLE  : natural := 1;
        ROWS   : natural := 0           -- as the OSD's
    );
end entity;

architecture sim of tb_vt_display is
    function bit_if(b : boolean) return std_logic is
    begin if b then return '1'; else return '0'; end if; end function;

    constant TITLE_ON : std_logic := bit_if(TITLE = 1);
    constant SSP_SHOW : std_logic := bit_if(PAGE = 2);
    constant BM_SHOW  : std_logic := bit_if(PAGE >= 2 and PAGE <= 5);   -- the monitor comes first,
    constant BM_FULL  : std_logic := bit_if(PAGE = 2 or PAGE = 4);
    constant BM_TMS   : std_logic := bit_if(PAGE = 5);
    constant DZ_SHOW  : std_logic := bit_if(PAGE /= 0 and PAGE /= 6);   -- the Dazzler after the bitmap,
    constant TK_SHOW  : std_logic := bit_if(PAGE /= 0);                 -- then the 4014

    signal clk, z_clk, s_clk, n_reset : std_logic := '0';
    signal sent, frame : boolean := false;
    signal vpos : std_logic_vector(9 downto 0);
    signal hso, vso, hbo, vbo : std_logic;
    signal z_valid, z_ready, s_valid, s_ready : std_logic := '0';
    signal tx_data, red, green, blue : std_logic_vector(7 downto 0) := x"00";
    signal z_req, s_req : std_logic;
    signal addr : std_logic_vector(12 downto 0);
    signal row : std_logic_vector(4 downto 0);
    signal z_cell, s_cell : std_logic_vector(39 downto 0);
    signal z_base, s_base : std_logic_vector(14 downto 0);
    signal z_disp, s_disp : std_logic_vector(29 downto 0);
    signal z_title, s_title : std_logic_vector(17 downto 0);
    signal ind_sel : std_logic_vector(3 downto 0);
    signal ind_level : std_logic_vector(7 downto 0);
    signal ind_used : std_logic;
    signal key : std_logic_vector(16 downto 0) := (others => '0');
    signal z_key : std_logic;
    signal done : boolean := false;
begin
    z_key <= key(16) and not SSP_SHOW;

    process         -- all three from one process, to change together
        variable z, s : boolean := true;
    begin
        while not done loop
            clk <= '1';
            if z then z_clk <= '1'; end if;
            if s then s_clk <= '1'; end if;
            wait for 10 ns;
            clk <= '0'; z_clk <= '0'; s_clk <= '0';
            wait for 10 ns;
            z := not sent or (PAGE /= 2 and (unsigned(vpos) >= 580 or frame));
            s := not sent or (PAGE = 2 and (unsigned(vpos) >= 580 or frame));
        end loop;
        wait;
    end process;

    process (clk) begin
        if rising_edge(clk) then
            ind_level <= std_logic_vector(to_unsigned(17 * to_integer(unsigned(ind_sel)), 8));
            ind_used  <= bit_if(unsigned(ind_sel) /= 5 and unsigned(ind_sel) /= 14);
        end if;
    end process;

    term : entity work.vt_core
        port map (
            clk => z_clk, n_reset => n_reset, cfg_wide => '0',
            cfg_rows => std_logic_vector(to_unsigned(ROWS, 2)),
            cfg_vt220 => '0', cfg_bsdel => '0', cfg_title => TITLE_ON,
            tx_valid => z_valid, tx_data => tx_data, tx_ready => z_ready,
            rx_valid => open, rx_data => open, rx_take => '0', rx_flush => '0',
            k_valid => z_key, k_kind => key(15 downto 13), k_code => key(12 downto 5), k_shift => key(4),
            k_alt => '0', k_ctrl => '0', k_num => '0', k_repeat => '0', bell => open,
            r_req => z_req, r_addr => unsigned(addr), r_cell => z_cell, r_row => unsigned(row),
            std_logic_vector(r_base) => z_base(12 downto 0), r_size => z_base(14 downto 13),
            d_wide => z_disp(0), std_logic_vector(d_rows) => z_disp(5 downto 1),
            std_logic_vector(d_cx) => z_disp(13 downto 6), std_logic_vector(d_cy) => z_disp(18 downto 14),
            d_cursor => z_disp(19), d_blink => z_disp(20), d_shape => z_disp(22 downto 21),
            d_reverse => z_disp(23), std_logic_vector(d_view) => z_disp(29 downto 24),
            title => z_title);
    monitor : entity work.ssp_vdu
        port map (
            clk => s_clk, n_reset => n_reset, show => SSP_SHOW,
            tx_valid => s_valid, tx_data => tx_data, tx_ready => s_ready,
            rx_valid => open, rx_data => open, rx_take => '0', bsdel => '0', bell => open,
            key => key, r_req => s_req, r_addr => addr, r_cell => s_cell,
            r_row => row, r_base => s_base, disp => s_disp, title => s_title);
    d : entity work.vt_display
        generic map (START_LINE => 400)     -- nothing is checked before the next frame
        port map (
            clk => clk, hpos => open, vpos => vpos,
            z80_req => z_req, z80_cell => z_cell, z80_base => z_base, z80_disp => z_disp,
            ssp_show => SSP_SHOW, ssp_req => s_req, ssp_cell => s_cell, ssp_base => s_base,
            ssp_disp => s_disp,
            title => TITLE_ON, z80_title => z_title, ssp_title => s_title,
            ind_sel => ind_sel, ind_level => ind_level, ind_used => ind_used,
            addr => addr, row => row,
            dz_show => DZ_SHOW, dz_r => x"12", dz_g => x"34", dz_b => x"56",
            bm_show => BM_SHOW, bm_full => BM_FULL, bm_tms => BM_TMS, bm_r => x"9A", bm_g => x"BC", bm_b => x"DE",
            tk_show => TK_SHOW, tk_r => x"21", tk_g => x"43", tk_b => x"65",
            r => red, g => green, b => blue,
            hsync => hso, vsync => vso, hblank => hbo, vblank => vbo);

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
            tx_data <= std_logic_vector(to_unsigned(n mod 256, 8));
            z_valid <= bit_if(n < 256);
            s_valid <= bit_if(n >= 256 and n < 512);
            if n = 512 then key <= '1' & "101" & x"05" & "10000"; end if;
            loop
                wait until rising_edge(clk);
                exit when n = 512 or (n < 256 and z_ready = '1') or (n >= 256 and s_ready = '1');
            end loop;
            wait until falling_edge(clk);
            z_valid <= '0'; s_valid <= '0'; key <= (others => '0');
            if n = 512 then for i in 0 to 30 loop wait until falling_edge(clk); end loop; end if;
        end loop;
        assert unsigned(vpos) < 580 report "script ends too late" severity failure;
        for i in 0 to 20000 loop            -- what the last byte started
            wait until falling_edge(clk);
        end loop;
        sent <= true;
        wait until falling_edge(clk) and vso = '1';
        frame <= true;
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
            end if;
            was := hbo or vbo;
        end loop;
        done <= true;
        wait;
    end process;
end architecture;
