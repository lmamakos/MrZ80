-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_lamps.vhd -- the 16 indicators at the right end of the title line
-- (doc/TERMINAL_DESIGN.md 16.3): lamps 10 pixels across, 12 apart, in groups of four
-- with 6 more pixels between them.  Indicator 0 is the rightmost.
--
-- sel asks for an indicator; its level (0 to 255) and whether it is assigned must be
-- there from the second clock edge after that.  on_o and the colour, already mixed
-- with the background BACK, leave 9 clocks after the raster position they belong to.
-- vpos is looked at only for the line of the lamp: the caller decides where the title
-- line is.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_lamps is
    generic (BACK : std_logic_vector(23 downto 0) := x"303030");
    port (
        clk     : in  std_logic;
        hpos    : in  unsigned(10 downto 0);
        vpos    : in  unsigned(9 downto 0);
        sel     : out std_logic_vector(3 downto 0);
        level   : in  std_logic_vector(7 downto 0);
        used    : in  std_logic;
        on_o    : out std_logic;
        r, g, b : out std_logic_vector(7 downto 0)
    );
end entity vt_lamps;

architecture rtl of vt_lamps is
    constant X0 : natural := 960 - 6 - (16 * 12 + 3 * 6);       -- 744

    -- colours of a dark and a fully lit lamp
    type rgb_t is array (0 to 2) of natural range 0 to 255;
    constant DARK : rgb_t := (16#50#, 16#10#, 16#10#);
    constant LIT  : rgb_t := (16#FF#, 16#38#, 16#20#);

    -- square root: a monitor shows half the code as about a quarter of the light
    type curve_t is array (0 to 255) of unsigned(7 downto 0);
    function curve_init return curve_t is
        variable t : curve_t;
        variable s : natural := 0;
    begin
        for i in 0 to 255 loop
            while (2 * s + 1) * (2 * s + 1) <= 4 * 255 * i loop
                s := s + 1;
            end loop;
            t(i) := to_unsigned(s, 8);
        end loop;
        return t;
    end function;
    constant CURVE : curve_t := curve_init;

    -- how much of a pixel the lamp covers, in quarters: a quarter of the disc
    type disc_t is array (0 to 4, 0 to 4) of natural range 0 to 4;
    constant DISC : disc_t := (
        (0, 0, 1, 3, 4),
        (0, 2, 4, 4, 4),
        (1, 4, 4, 4, 4),
        (3, 4, 4, 4, 4),
        (4, 4, 4, 4, 4));

    signal run   : std_logic := '0';
    signal px    : natural range 0 to 11 := 0;
    signal gap   : natural range 0 to 6 := 0;
    signal lamp  : unsigned(3 downto 0) := (others => '0');

    type area_t is array (1 to 7) of natural range 0 to 4;
    signal area : area_t := (others => 0);
    signal lvl2  : unsigned(7 downto 0) := (others => '0');
    signal lvl3  : unsigned(7 downto 0) := (others => '0');
    signal use2, use3, use4, use5, use6, use7, use8 : std_logic := '0';
    type mul_t is array (0 to 2) of unsigned(15 downto 0);
    signal mul4  : mul_t := (others => (others => '0'));
    type part_t is array (0 to 2) of unsigned(7 downto 0);
    signal full5, full6, full7, out8, out9 : part_t := (others => (others => '0'));
    signal on9   : std_logic := '0';

    function mirror(i : natural) return natural is
    begin
        if i < 5 then return i; else return 9 - i; end if;
    end function;
begin
    sel <= std_logic_vector(lamp);

    process (clk)
        variable ln  : unsigned(9 downto 0);
        variable sum : unsigned(10 downto 0);
    begin
        if rising_edge(clk) then
            -- ---- 0: which dot of which lamp
            if hpos = X0 - 1 then
                run <= '1'; px <= 0; gap <= 0; lamp <= "1111";
            elsif run = '1' then
                if gap /= 0 then
                    gap <= gap - 1;
                elsif px = 11 then
                    px <= 0;
                    lamp <= lamp - 1;
                    if lamp = 0 then run <= '0'; end if;
                    if lamp(1 downto 0) = "00" then gap <= 6; end if;
                else
                    px <= px + 1;
                end if;
            end if;

            -- ---- 1: its place in the disc, lines 5 to 14
            ln := vpos - 5;
            area(1) <= 0;
            if run = '1' and gap = 0 and px >= 1 and px <= 10 and ln < 10 then
                area(1) <= DISC(mirror(to_integer(ln(3 downto 0))), mirror(px - 1));
            end if;
            for i in 2 to 7 loop
                area(i) <= area(i - 1);
            end loop;

            -- ---- 2-5: level to colour
            lvl2 <= unsigned(level);
            use2 <= used;
            lvl3 <= CURVE(to_integer(lvl2));
            use3 <= use2; use4 <= use3; use5 <= use4; use6 <= use5; use7 <= use6; use8 <= use7;
            for c in 0 to 2 loop
                mul4(c)  <= lvl3 * to_unsigned(LIT(c) - DARK(c), 8);
                full5(c) <= to_unsigned(DARK(c), 8) + mul4(c)(15 downto 8);
                full6(c) <= full5(c);
                full7(c) <= full6(c);
                -- ---- 8: mix with the background
                sum := full7(c) * to_unsigned(area(7), 3)
                       + unsigned(BACK(23 - 8 * c downto 16 - 8 * c)) * to_unsigned(4 - area(7), 3);
                out8(c) <= sum(9 downto 2);
                out9(c) <= out8(c);
            end loop;
            if area(7) /= 0 and use7 = '1' then use8 <= '1'; else use8 <= '0'; end if;
            on9 <= use8;
        end if;
    end process;

    on_o <= on9;
    r <= std_logic_vector(out9(0));
    g <= std_logic_vector(out9(1));
    b <= std_logic_vector(out9(2));
end architecture rtl;
