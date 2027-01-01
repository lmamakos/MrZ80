-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_title.vhd -- the titles of the four pages (doc/TERMINAL_DESIGN.md 16.2).
--
-- z80 and ssp are the "title" outputs of the two vt_core:
--   17:16  0 nothing, 1 a character, 2 the title is complete, 3 back to the names
--   15     whose title: 0 the terminal's own, 1 the Dazzler's
--   14:9   position of the character, or the length of the title
--   8:0    glyph
-- Characters go to a second copy, which takes the place of the first when the title
-- is complete, so a title never shows half written.  The bitmap graphics page always
-- has its name for a title, or with "tms" high the TMS9918A's, or with "tek" the 4014's.
--
-- glyph follows col, the column of the picture (0 to 79), by one clock.  The title
-- starts in column 1; the other columns are blank.  While the shown terminal is
-- scrolled back, by "back" lines (17), that is what the line says instead.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_title is
    port (
        clk   : in  std_logic;
        z80   : in  std_logic_vector(17 downto 0);
        ssp   : in  std_logic_vector(17 downto 0);
        page  : in  natural range 0 to 3;           -- shown: Z-80, Dazzler, SSP, bitmap
        tms   : in  std_logic := '0';
        tek   : in  std_logic := '0';
        back  : in  unsigned(8 downto 0) := (others => '0');
        dead  : in  std_logic := '0';               -- the memory of the page shown does not answer
        col   : in  unsigned(6 downto 0);
        glyph : out std_logic_vector(8 downto 0)
    );
end entity vt_title;

architecture rtl of vt_title is
    attribute ramstyle : string;

    type names_t is array (0 to 5) of string(1 to 16);
    constant NAMES : names_t := ("Z-80 Terminal   ", "Dazzler         ", "SSP Monitor     ",
                                 "Graphics        ", "TMS9918A        ", "Tektronix 4014  ");

    type z80_t is array (0 to 255) of std_logic_vector(8 downto 0);     -- page, copy, position
    type ssp_t is array (0 to 127) of std_logic_vector(8 downto 0);     -- copy, position
    signal z80_mem : z80_t := (others => (others => '0'));
    signal ssp_mem : ssp_t := (others => (others => '0'));
    attribute ramstyle of z80_mem : signal is "MLAB, no_rw_check";
    attribute ramstyle of ssp_mem : signal is "MLAB, no_rw_check";

    type lens_t is array (0 to 3) of unsigned(5 downto 0);
    signal len  : lens_t := (others => (others => '0'));                -- 0 = the page's name
    signal copy : std_logic_vector(2 downto 0) := "000";                -- the one shown

    signal pos  : unsigned(6 downto 0);
    signal z80_w, z80_r : unsigned(7 downto 0);
    signal ssp_w, ssp_r : unsigned(6 downto 0);
    signal z80_q, ssp_q, name_q : std_logic_vector(8 downto 0) := (others => '0');
    signal show, named : std_logic := '0';

    constant BACK_TEXT : string(1 to 32) := "Scrolled back     lines         ";
    constant DEAD_TEXT : string(1 to 32) := "DDR3 memory does not answer     ";
    signal scrolled : std_logic := '0';     -- back_q replaces the title
    signal back_q   : std_logic_vector(8 downto 0) := (others => '0');
    -- back as digits: hundreds and tens are counted while they are taken away, over and over
    signal rest     : unsigned(8 downto 0) := (others => '0');
    subtype digit_t is natural range 0 to 9;
    signal c_hundreds, c_tens : digit_t := 0;
    signal hundreds, tens, ones : digit_t := 0;
begin
    pos <= col - 1;
    z80_w <= '1' & not copy(1) & unsigned(z80(14 downto 9)) when z80(15) = '1' else
             '0' & not copy(0) & unsigned(z80(14 downto 9));
    z80_r <= '1' & copy(1) & pos(5 downto 0) when page = 1 else '0' & copy(0) & pos(5 downto 0);
    ssp_w <= not copy(2) & unsigned(ssp(14 downto 9));
    ssp_r <= copy(2) & pos(5 downto 0);

    process (clk)
    begin
        if rising_edge(clk) then
            if z80(17 downto 16) = "01" then
                z80_mem(to_integer(z80_w)) <= z80(8 downto 0);
            end if;
            z80_q <= z80_mem(to_integer(z80_r));
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if ssp(17 downto 16) = "01" then
                ssp_mem(to_integer(ssp_w)) <= ssp(8 downto 0);
            end if;
            ssp_q <= ssp_mem(to_integer(ssp_r));
        end if;
    end process;

    process (clk)
        variable n : natural range 0 to 1;
        variable name : natural range 0 to 5;
    begin
        if rising_edge(clk) then
            scrolled <= '0';
            if back /= 0 then scrolled <= '1'; end if;
            back_q <= std_logic_vector(to_unsigned(character'pos(' '), 9));
            if pos < 32 then
                back_q <= std_logic_vector(to_unsigned(
                              character'pos(BACK_TEXT(to_integer(pos(4 downto 0)) + 1)), 9));
            end if;
            if rest >= 100 then
                rest <= rest - 100;
                c_hundreds <= c_hundreds + 1;
            elsif rest >= 10 then
                rest   <= rest - 10;
                c_tens <= c_tens + 1;
            else
                hundreds <= c_hundreds; tens <= c_tens; ones <= to_integer(rest(3 downto 0));
                rest <= back; c_hundreds <= 0; c_tens <= 0;
            end if;
            if dead = '1' then
                scrolled <= '1';
                if pos < 32 then
                    back_q <= std_logic_vector(to_unsigned(
                                  character'pos(DEAD_TEXT(to_integer(pos(4 downto 0)) + 1)), 9));
                end if;
            elsif pos = 14 and hundreds /= 0 then
                back_q <= std_logic_vector(to_unsigned(48 + hundreds, 9));
            elsif pos = 15 and (hundreds /= 0 or tens /= 0) then
                back_q <= std_logic_vector(to_unsigned(48 + tens, 9));
            elsif pos = 16 then
                back_q <= std_logic_vector(to_unsigned(48 + ones, 9));
            elsif pos = 22 and back = 1 then                -- 1 line, not lines
                back_q <= std_logic_vector(to_unsigned(character'pos(' '), 9));
            end if;

            n := to_integer(unsigned(z80(15 downto 15)));
            case z80(17 downto 16) is
                when "10" =>
                    len(n)  <= unsigned(z80(14 downto 9));
                    copy(n) <= not copy(n);
                when "11" => len(0) <= (others => '0'); len(1) <= (others => '0');
                when others => null;
            end case;
            case ssp(17 downto 16) is
                when "10" =>
                    len(2)  <= unsigned(ssp(14 downto 9));
                    copy(2) <= not copy(2);
                when "11" => len(2) <= (others => '0');
                when others => null;
            end case;

            show  <= '0';
            named <= '0';
            if pos < len(page) then
                show <= '1';
            elsif len(page) = 0 and pos < 16 then
                named <= '1';
            end if;
            name := page;
            if page = 3 and tms = '1' then name := 4; end if;
            if page = 3 and tek = '1' then name := 5; end if;
            name_q <= std_logic_vector(to_unsigned(
                          character'pos(NAMES(name)(to_integer(pos(3 downto 0)) + 1)), 9));
        end if;
    end process;

    glyph <= back_q when scrolled = '1' else
             name_q when named = '1' else
             "000100000" when show = '0' else
             ssp_q  when page = 2 else z80_q;
end architecture rtl;
