-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_timing.vhd -- measures the raster of vt_timing, as delayed by
-- vt_testpattern, against doc/TERMINAL_DESIGN.md 2.1, and writes one frame of
-- the picture to a PPM file.  The expected figures are written out here, not
-- taken from the design.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_vt_timing is
    generic (PPM : string := "vt_testpattern.ppm");
end entity;

architecture sim of tb_vt_timing is
    signal clk : std_logic := '0';
    signal hpos : unsigned(10 downto 0);
    signal vpos : unsigned(9 downto 0);
    signal hs, vs, hb, vb, fr : std_logic;
    signal hso, vso, hbo, vbo : std_logic;
    signal r, g, b : std_logic_vector(7 downto 0);
    signal done : boolean := false;
begin
    clk <= not clk after 10 ns when not done;

    t : entity work.vt_timing port map (clk, hpos, vpos, hs, vs, hb, vb, fr);
    p : entity work.vt_testpattern port map (
        clk, hpos, vpos, hs, vs, hb, vb, fr, r, g, b, hso, vso, hbo, vbo);

    process
        file f : text;
        variable l : line;
        variable x, y, act, hsn, vsn, frames : natural := 0;
        variable hs_first, hs_last, vs_first, vs_last : integer := -1;

        procedure check(what : string; got, want : integer) is
        begin
            assert got = want report what & ": got " & integer'image(got)
                & ", expected " & integer'image(want) severity failure;
        end procedure;
        function val(v : std_logic_vector) return natural is
        begin return to_integer(unsigned(v)); end function;
        function one(s : std_logic) return integer is
        begin if s = '1' then return 1; else return 0; end if; end function;
    begin
        -- first clock of the first complete frame at the pattern's output
        loop
            wait until rising_edge(clk);
            exit when fr = '1';
        end loop;

        file_open(f, PPM, write_mode);
        write(l, string'("P3 960 540 255")); writeline(f, l);

        for n in 0 to 2*1250*667 - 1 loop
            wait until falling_edge(clk);
            x := n mod 1250;
            y := (n / 1250) mod 667;
            check("hblank at x=" & integer'image(x), one(hbo), boolean'pos(x >= 960));
            check("vblank at y=" & integer'image(y), one(vbo), boolean'pos(y >= 540));
            check("hsync at x=" & integer'image(x), one(hso),
                  boolean'pos(x >= 1008 and x < 1104));
            check("vsync at y=" & integer'image(y) & " x=" & integer'image(x), one(vso),
                  boolean'pos(y*1250 + x >= 548*1250 + 1008 and y*1250 + x < 553*1250 + 1008));
            if x >= 960 or y >= 540 then
                check("blanked colour", val(r) + val(g) + val(b), 0);
            else
                if x = 0 or x = 959 or y = 0 or y = 539 then
                    check("frame", val(r) + val(g) + val(b), 765);
                end if;
                if n < 1250*667 then
                    write(l, integer'image(val(r)) & " " & integer'image(val(g)) & " "
                             & integer'image(val(b)));
                    writeline(f, l);
                end if;
            end if;
        end loop;
        file_close(f);
        report "vt_timing: OK (1250 x 667 clocks, 960 x 540 visible, two frames)";
        done <= true;
        wait;
    end process;
end architecture;
