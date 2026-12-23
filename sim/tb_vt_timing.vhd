-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_timing.vhd -- measures the raster of vt_timing against
-- doc/TERMINAL_DESIGN.md 2.1.  The expected figures are written out here, not
-- taken from the design.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vt_timing is
end entity;

architecture sim of tb_vt_timing is
    signal clk : std_logic := '0';
    signal hpos : unsigned(10 downto 0);
    signal vpos : unsigned(9 downto 0);
    signal hs, vs, hb, vb, fr : std_logic;
    signal done : boolean := false;
begin
    clk <= not clk after 10 ns when not done;

    t : entity work.vt_timing port map (clk, hpos, vpos, hs, vs, hb, vb, fr);

    process
        variable x, y : natural := 0;
        variable good : boolean;
        function one(b : boolean) return std_logic is
        begin if b then return '1'; else return '0'; end if; end function;
    begin
        wait until falling_edge(clk);
        for n in 0 to 2*1250*667 - 1 loop
            x := n mod 1250;
            y := (n / 1250) mod 667;
            good := hpos = x and vpos = y and hb = one(x >= 960) and vb = one(y >= 540)
                    and hs = one(x >= 1008 and x < 1104)
                    and vs = one(y*1250 + x >= 548*1250 + 1008 and y*1250 + x < 553*1250 + 1008)
                    and fr = one(x = 0 and y = 0);
            assert good report "wrong at line " & integer'image(y) & ", clock " & integer'image(x)
                severity failure;
            wait until falling_edge(clk);
        end loop;
        report "vt_timing: OK (1250 x 667 clocks, 960 x 540 visible, two frames)";
        done <= true;
        wait;
    end process;
end architecture;
