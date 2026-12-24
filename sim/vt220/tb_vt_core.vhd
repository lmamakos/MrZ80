-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_core.vhd -- runs a script of bytes, keys and settings through vt_core and
-- dumps the screen through the renderer's port (sim/vt220/test_core.py writes
-- the script and checks the dumps).  Script lines:
--   b n                          byte from the host
--   c wide rows vt220 bsdel title    OSD settings
--   k kind code shift alt ctrl num repeat     key event
--   r                            machine reset
--   d                            dump
-- A dump ends with the titles as vt_title delivers them, glyphs of columns 0 to 79:
-- the terminal's own and the Dazzler's, or the SSP monitor's twice.
-- Between dumps a stand-in for the renderer takes the memory's read port every
-- 7th clock.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_vt_core is
    generic (
        SCRIPT : string := "";
        DUMP   : string := "";
        SSP    : boolean := false       -- as the SSP monitor's screen
    );
end entity;

architecture sim of tb_vt_core is
    function pick(a, b : natural) return natural is
    begin if SSP then return a; else return b; end if; end function;

    signal clk : std_logic := '0';
    signal n_reset : std_logic := '0';
    signal cfg_wide, cfg_vt220, cfg_bsdel : std_logic := '0';
    signal cfg_rows : std_logic_vector(1 downto 0) := "00";
    signal tx_valid, tx_ready, rx_valid, rx_take : std_logic := '0';
    signal tx_data, rx_data, k_code : std_logic_vector(7 downto 0) := x"00";
    signal k_valid, k_shift, k_alt, k_ctrl, k_num, k_repeat : std_logic := '0';
    signal k_kind : std_logic_vector(2 downto 0) := "000";
    signal bell : std_logic;
    signal r_req, busy_req, dump_req : std_logic := '0';
    signal r_addr, r_base : unsigned(12 downto 0);
    signal dump_addr : unsigned(12 downto 0) := (others => '0');
    signal r_row : unsigned(4 downto 0) := (others => '0');
    signal r_cell : std_logic_vector(39 downto 0);
    signal r_size : std_logic_vector(1 downto 0);
    signal d_wide, d_cursor, d_blink, d_reverse : std_logic;
    signal d_rows, d_cy : unsigned(4 downto 0);
    signal d_cx : unsigned(7 downto 0);
    signal d_shape : std_logic_vector(1 downto 0);
    signal d_view : unsigned(5 downto 0);
    signal cfg_title : std_logic := '0';
    signal title, t_z80, t_ssp : std_logic_vector(17 downto 0);
    signal t_page : natural range 0 to 2 := 0;
    signal t_col : unsigned(6 downto 0) := (others => '0');
    signal t_glyph : std_logic_vector(8 downto 0);
    signal done : boolean := false;
    signal phase : natural range 0 to 6 := 0;
begin
    clk <= not clk after 10 ns when not done;

    process (clk) begin
        if rising_edge(clk) then
            if phase = 6 then phase <= 0; else phase <= phase + 1; end if;
        end if;
    end process;
    busy_req <= '1' when phase = 0 else '0';
    r_req  <= busy_req or dump_req;
    r_addr <= dump_addr when dump_req = '1' else (others => '0');

    dut : entity work.vt_core
        generic map (COLS_MAX => pick(80, 132), ROWS_MAX => pick(25, 27),
                     PAGES => pick(1, 2), FIXED_SIZE => SSP)
        port map (
            clk => clk, n_reset => n_reset, cfg_wide => cfg_wide, cfg_rows => cfg_rows,
            cfg_vt220 => cfg_vt220, cfg_bsdel => cfg_bsdel,
            tx_valid => tx_valid, tx_data => tx_data, tx_ready => tx_ready,
            rx_valid => rx_valid, rx_data => rx_data, rx_take => rx_take, rx_flush => '0',
            k_valid => k_valid, k_kind => k_kind, k_code => k_code, k_shift => k_shift,
            k_alt => k_alt, k_ctrl => k_ctrl, k_num => k_num, k_repeat => k_repeat,
            bell => bell, r_req => r_req, r_addr => r_addr, r_cell => r_cell,
            r_row => r_row, r_base => r_base, r_size => r_size, d_wide => d_wide, d_rows => d_rows,
            d_cx => d_cx, d_cy => d_cy, d_cursor => d_cursor, d_blink => d_blink,
            d_shape => d_shape, d_reverse => d_reverse, d_view => d_view,
            cfg_title => cfg_title, title => title);

    t_z80 <= title when not SSP else (others => '0');
    t_ssp <= title when SSP else (others => '0');
    titles : entity work.vt_title
        port map (clk => clk, z80 => t_z80, ssp => t_ssp, page => t_page, back => d_view, col => t_col, glyph => t_glyph);

    process
        file fi : text open read_mode is SCRIPT;
        file fo : text open write_mode is DUMP;
        variable li, lo : line;
        variable cmd : character;
        type ints_t is array (0 to 6) of integer;
        variable a : ints_t;
        variable t, tmax, bells, w : natural := 0;

        function bit_of(n : integer) return std_logic is
        begin if n = 0 then return '0'; else return '1'; end if; end function;
        function num(s : std_logic) return integer is
        begin if s = '1' then return 1; else return 0; end if; end function;
        procedure args(n : natural) is
        begin for i in 0 to n-1 loop read(li, a(i)); end loop; end procedure;

        -- wait until the terminal takes another byte; count the clocks
        procedure settle is
        begin
            t := 0;
            loop
                wait until falling_edge(clk);
                if bell = '1' then bells := bells + 1; end if;
                exit when tx_ready = '1';
                t := t + 1;
                assert t < 100000 report "vt_core hangs" severity failure;
            end loop;
            if t > tmax then tmax := t; end if;
        end procedure;
    begin
        for i in 0 to 4 loop wait until falling_edge(clk); end loop;
        n_reset <= '1';
        settle;
        tmax := 0;
        while not endfile(fi) loop
            readline(fi, li);
            read(li, cmd);
            case cmd is
            when 'b' =>
                args(1);
                tx_data <= std_logic_vector(to_unsigned(a(0), 8));
                tx_valid <= '1';
                wait until falling_edge(clk);
                tx_valid <= '0';
                settle;
            when 'c' =>
                args(5);
                cfg_title <= bit_of(a(4));
                cfg_wide <= bit_of(a(0));
                cfg_rows <= std_logic_vector(to_unsigned(a(1), 2));
                cfg_vt220 <= bit_of(a(2)); cfg_bsdel <= bit_of(a(3));
                wait until falling_edge(clk);
                settle;
            when 'k' =>
                args(7);
                k_kind <= std_logic_vector(to_unsigned(a(0), 3));
                k_code <= std_logic_vector(to_unsigned(a(1), 8));
                k_shift <= bit_of(a(2)); k_alt <= bit_of(a(3)); k_ctrl <= bit_of(a(4));
                k_num <= bit_of(a(5)); k_repeat <= bit_of(a(6));
                k_valid <= '1';
                wait until falling_edge(clk);
                k_valid <= '0';
                for i in 0 to 30 loop wait until falling_edge(clk); end loop;
            when 'r' =>
                n_reset <= '0';
                for i in 0 to 9 loop wait until falling_edge(clk); end loop;
                n_reset <= '1';
                for i in 0 to 4 loop wait until falling_edge(clk); end loop;
                settle;
                tmax := 0; bells := 0;
            when 'd' =>
                for i in 0 to 40 loop wait until falling_edge(clk); end loop;
                w := 80; if d_wide = '1' then w := 132; end if;
                write(lo, string'("S ") & integer'image(w)
                    & " " & integer'image(to_integer(d_rows))
                    & " " & integer'image(to_integer(d_cx)) & " " & integer'image(to_integer(d_cy))
                    & " " & integer'image(num(d_cursor)) & " " & integer'image(num(d_blink))
                    & " " & integer'image(to_integer(unsigned(d_shape)))
                    & " " & integer'image(num(d_reverse)) & " " & integer'image(tmax)
                    & " " & integer'image(bells) & " " & integer'image(to_integer(d_view)));
                writeline(fo, lo);
                tmax := 0; bells := 0;
                dump_req <= '1';
                for y in 0 to to_integer(d_rows) - 1 loop
                    r_row <= to_unsigned(y, 5);
                    for i in 0 to 2 loop wait until falling_edge(clk); end loop;
                    write(lo, integer'image(to_integer(unsigned(r_size))) & " ");
                    for x in 0 to w - 1 loop
                        dump_addr <= r_base + x;
                        wait until falling_edge(clk);
                        hwrite(lo, r_cell);
                        write(lo, ' ');
                    end loop;
                    writeline(fo, lo);
                end loop;
                dump_req <= '0';
                write(lo, string'("X"));
                while rx_valid = '1' loop
                    write(lo, ' ');
                    hwrite(lo, rx_data);
                    rx_take <= '1';
                    wait until falling_edge(clk);
                end loop;
                rx_take <= '0';
                writeline(fo, lo);
                for p in 0 to 1 loop
                    if SSP then t_page <= 2; else t_page <= p; end if;
                    for x in 0 to 79 loop
                        t_col <= to_unsigned(x, 7);
                        wait until falling_edge(clk);
                        write(lo, integer'image(to_integer(unsigned(t_glyph))) & " ");
                    end loop;
                    writeline(fo, lo);
                end loop;
            when others =>
                report "bad script line" severity failure;
            end case;
        end loop;
        done <= true;
        wait;
    end process;
end architecture;
