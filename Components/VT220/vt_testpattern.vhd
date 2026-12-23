-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_testpattern.vhd -- a picture that shows whether the 960x540 raster
-- reaches the display undamaged:
--
--   * a one-pixel white frame on the outermost pixels: all four sides visible
--     means nothing is cropped;
--   * lines   0-134: one-pixel vertical stripes, one-pixel horizontal stripes
--     and a one-pixel checkerboard, 320 pixels wide each: even texture means
--     exact scaling, bands or moire mean uneven scaling;
--   * lines 135-269: the eight primary colours, 120 pixels each;
--   * lines 270-404: grey, red, green and blue ramps, 256 levels in 960 pixels;
--   * lines 405-539: a grid of 12x20 character cells, and a white bar that
--     moves one pixel per frame (16 s across): steps or tears mean lost frames.
--
-- The outputs are registered: one clock after the inputs, syncs included.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_testpattern is
    port (
        clk        : in  std_logic;
        hpos       : in  unsigned(10 downto 0);
        vpos       : in  unsigned(9 downto 0);
        hsync      : in  std_logic;
        vsync      : in  std_logic;
        hblank     : in  std_logic;
        vblank     : in  std_logic;
        frame      : in  std_logic;
        r, g, b    : out std_logic_vector(7 downto 0);
        hsync_o    : out std_logic;
        vsync_o    : out std_logic;
        hblank_o   : out std_logic;
        vblank_o   : out std_logic
    );
end entity vt_testpattern;

architecture rtl of vt_testpattern is
    signal bar    : natural range 0 to 959 := 0;    -- left edge of the moving bar
    signal cx     : natural range 0 to 11 := 0;     -- column within a cell
    signal cy     : natural range 0 to 19 := 0;     -- line within a cell
    signal ramp   : unsigned(7 downto 0) := (others => '0');
    signal ramp_e : natural range 0 to 14 := 0;     -- 256/960 = 4/15 per pixel
    signal cbar   : unsigned(2 downto 0) := (others => '0');
    signal cbar_x : natural range 0 to 119 := 0;
begin
    process (clk)
        variable x : natural range 0 to 2047;
        variable y : natural range 0 to 1023;
        variable c : std_logic_vector(23 downto 0);
        variable l : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clk) then
            x := to_integer(hpos);
            y := to_integer(vpos);

            if frame = '1' then
                if bar = 959 then bar <= 0; else bar <= bar + 1; end if;
            end if;

            -- counters valid for the pixel on the inputs
            if hblank = '1' then
                cx <= 0; ramp <= (others => '0'); ramp_e <= 0;
                cbar <= (others => '0'); cbar_x <= 0;
            else
                if cx = 11 then cx <= 0; else cx <= cx + 1; end if;
                if ramp_e >= 11 then
                    ramp_e <= ramp_e - 11; ramp <= ramp + 1;
                else
                    ramp_e <= ramp_e + 4;
                end if;
                if cbar_x = 119 then
                    cbar_x <= 0; cbar <= cbar + 1;
                else
                    cbar_x <= cbar_x + 1;
                end if;
            end if;
            if vblank = '1' then
                cy <= 0;
            elsif x = 1249 then
                if cy = 19 then cy <= 0; else cy <= cy + 1; end if;
            end if;

            c := (others => '0');
            l := std_logic_vector(ramp);
            if x = 0 or x = 959 or y = 0 or y = 539 then
                c := (others => '1');
            elsif y < 135 then
                if x < 320 then
                    c := (others => hpos(0));
                elsif x < 640 then
                    c := (others => vpos(0));
                else
                    c := (others => hpos(0) xor vpos(0));
                end if;
            elsif y < 270 then
                c := (23 downto 16 => cbar(0), 15 downto 8 => cbar(1), 7 downto 0 => cbar(2));
            elsif y < 304 then
                c := l & l & l;
            elsif y < 338 then
                c := l & x"0000";
            elsif y < 372 then
                c := x"00" & l & x"00";
            elsif y < 405 then
                c := x"0000" & l;
            elsif x >= bar and x < bar + 4 then
                c := (others => '1');
            elsif cx = 0 or cy = 0 then
                c := x"00AA00";
            end if;
            if hblank = '1' or vblank = '1' then
                c := (others => '0');
            end if;

            r <= c(23 downto 16);
            g <= c(15 downto 8);
            b <= c(7 downto 0);
            hsync_o  <= hsync;
            vsync_o  <= vsync;
            hblank_o <= hblank;
            vblank_o <= vblank;
        end if;
    end process;
end architecture rtl;
