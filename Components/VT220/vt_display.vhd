-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_display.vhd -- the picture: one raster and one text renderer for the Z-80's
-- terminal and the SSP monitor's screen, the bitmap graphics page
-- (doc/GRAPHICS_DESIGN.md) and the Dazzler's page (doc/TERMINAL_DESIGN.md 2.2, 10).
--
-- Shown, in this order: the SSP monitor while ssp_show is high, the bitmap while bm_show
-- is high, the Dazzler while dz_show is high, the Z-80's terminal, or while tk_show is
-- high the 4014 (doc/TEK4014_DESIGN.md) in its place.  The choice is made between frames.
--
-- The two terminals connect through the r_* ports of their vt_core and "disp",
-- its d_* outputs packed as:
--   33 its memory does not answer, 32:24 lines scrolled back, 23 reverse, 22:21 cursor shape, 20 cursor blinks, 19 cursor visible,
--   18:14 cursor row, 13:6 cursor column, 5:1 rows, 0 132 columns
-- z80_base and ssp_base are 14:13 r_size, 12:0 r_base.
-- With "title" high, the top 20 lines show the title of the page and the indicators,
-- whatever the page (16), except a bitmap with bm_full high, which needs that place.
-- z80_title and ssp_title are the cores' "title" outputs.
-- The Dazzler, the bitmap and the 4014 draw from hpos and vpos and must deliver their
-- colors 9 clocks after the position they belong to, as vt_render does.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_display is
    generic (BLINK_FRAMES : natural := 30;      -- see vt_render
             START_LINE : natural := 666);      -- see vt_timing
    port (
        clk      : in  std_logic;
        hpos     : out std_logic_vector(10 downto 0);
        vpos     : out std_logic_vector(9 downto 0);
        -- the Z-80's terminal
        z80_req  : out std_logic;
        z80_cell : in  std_logic_vector(39 downto 0);
        z80_base : in  std_logic_vector(14 downto 0);
        z80_disp : in  std_logic_vector(33 downto 0);
        -- the SSP monitor's screen
        ssp_show : in  std_logic;
        ssp_req  : out std_logic;
        ssp_cell : in  std_logic_vector(39 downto 0);
        ssp_base : in  std_logic_vector(14 downto 0);
        ssp_disp : in  std_logic_vector(33 downto 0);
        -- title line
        title     : in  std_logic;
        z80_title : in  std_logic_vector(17 downto 0);
        ssp_title : in  std_logic_vector(17 downto 0);
        ind_sel   : out std_logic_vector(3 downto 0);   -- see vt_lamps
        ind_level : in  std_logic_vector(7 downto 0);
        ind_used  : in  std_logic;
        -- to both
        addr     : out std_logic_vector(12 downto 0);
        row      : out std_logic_vector(4 downto 0);
        -- Dazzler
        dz_show  : in  std_logic;
        dz_r     : in  std_logic_vector(7 downto 0);
        dz_g     : in  std_logic_vector(7 downto 0);
        dz_b     : in  std_logic_vector(7 downto 0);
        -- bitmap graphics
        bm_show  : in  std_logic;
        bm_full  : in  std_logic;
        bm_tms   : in  std_logic := '0';                -- it is the TMS9918A's picture: the title
        bm_r     : in  std_logic_vector(7 downto 0);
        bm_g     : in  std_logic_vector(7 downto 0);
        bm_b     : in  std_logic_vector(7 downto 0);
        -- Tektronix 4014
        tk_show  : in  std_logic := '0';
        tk_r     : in  std_logic_vector(7 downto 0) := (others => '0');
        tk_g     : in  std_logic_vector(7 downto 0) := (others => '0');
        tk_b     : in  std_logic_vector(7 downto 0) := (others => '0');
        -- picture
        r        : out std_logic_vector(7 downto 0);
        g        : out std_logic_vector(7 downto 0);
        b        : out std_logic_vector(7 downto 0);
        hsync    : out std_logic;
        vsync    : out std_logic;
        hblank   : out std_logic;
        vblank   : out std_logic
    );
end entity vt_display;

architecture rtl of vt_display is
    constant FG_Z80 : std_logic_vector(7 downto 0) := x"07";
    constant FG_SSP : std_logic_vector(7 downto 0) := x"02";    -- green

    signal h : unsigned(10 downto 0);
    signal v : unsigned(9 downto 0);
    signal hs, vs, hb, vb, frame : std_logic;
    signal show_ssp, show_bm, show_dz, show_tk : std_logic := '0';
    signal req     : std_logic;
    signal cell    : std_logic_vector(39 downto 0);
    signal base    : std_logic_vector(14 downto 0);
    signal disp    : std_logic_vector(33 downto 0);
    signal back    : unsigned(8 downto 0);
    signal dead    : std_logic;
    signal fg      : std_logic_vector(7 downto 0);
    signal r_addr  : unsigned(12 downto 0);
    signal r_row   : unsigned(4 downto 0);
    signal tr, tg, tb : std_logic_vector(7 downto 0);
    signal titled  : std_logic := '0';
    signal on_line : std_logic := '0';                      -- on the title line
    signal page    : natural range 0 to 3;
    signal t_col   : unsigned(6 downto 0);
    signal t_glyph : std_logic_vector(8 downto 0);
    signal lamp    : std_logic;
    signal lr, lg, lb : std_logic_vector(7 downto 0);
begin
    timing : entity work.vt_timing
        generic map (START_LINE => START_LINE)
        port map (clk => clk, hpos => h, vpos => v, hsync => hs, vsync => vs,
                  hblank => hb, vblank => vb, frame => frame);
    hpos <= std_logic_vector(h);
    vpos <= std_logic_vector(v);

    process (clk)
    begin
        if rising_edge(clk) then
            -- just before the renderer samples the page
            if v = 590 and h = 0 then
                show_ssp <= ssp_show;
                show_bm  <= bm_show and not ssp_show;
                show_dz  <= dz_show and not bm_show and not ssp_show;
                show_tk  <= tk_show and not dz_show and not bm_show and not ssp_show;
                titled   <= title and (ssp_show or not (bm_show and bm_full));
            end if;
            -- changes during horizontal blanking, after the last pixel has left
            if h = 1100 then
                on_line <= '0';
                if titled = '1' and (v = 666 or v < 19) then on_line <= '1'; end if;
            end if;
        end if;
    end process;

    z80_req <= req and not show_ssp;
    ssp_req <= req and show_ssp;
    addr    <= std_logic_vector(r_addr);
    row     <= std_logic_vector(r_row);
    cell    <= ssp_cell when show_ssp = '1' else z80_cell;
    base    <= ssp_base when show_ssp = '1' else z80_base;
    disp    <= ssp_disp when show_ssp = '1' else z80_disp;
    fg      <= FG_SSP   when show_ssp = '1' else FG_Z80;

    render : entity work.vt_render
        generic map (BLINK_FRAMES => BLINK_FRAMES)
        port map (
            clk => clk, hpos => h, vpos => v, hsync => hs, vsync => vs,
            hblank => hb, vblank => vb, def_fg => fg,
            r_req => req, r_addr => r_addr, r_cell => cell, r_row => r_row,
            r_base => unsigned(base(12 downto 0)), r_size => base(14 downto 13),
            d_wide => disp(0), d_rows => unsigned(disp(5 downto 1)),
            d_cx => unsigned(disp(13 downto 6)), d_cy => unsigned(disp(18 downto 14)),
            d_cursor => disp(19), d_blink => disp(20),
            d_shape => disp(22 downto 21), d_reverse => disp(23),
            title => titled, t_col => t_col, t_glyph => t_glyph,
            r => tr, g => tg, b => tb,
            hsync_o => hsync, vsync_o => vsync, hblank_o => hblank, vblank_o => vblank);

    page <= 2 when show_ssp = '1' else 3 when show_bm = '1' or show_tk = '1' else
            1 when show_dz = '1' else 0;
    back <= (others => '0') when page = 1 or page = 3 else unsigned(disp(32 downto 24));
    dead <= z80_disp(33) when page = 0 else '0';
    titles : entity work.vt_title
        port map (clk => clk, z80 => z80_title, ssp => ssp_title,
                  page => page, tms => bm_tms and show_bm, tek => show_tk, back => back, dead => dead,
                  col => t_col, glyph => t_glyph);

    lamps : entity work.vt_lamps
        port map (clk => clk, hpos => h, vpos => v, sel => ind_sel, level => ind_level,
                  used => ind_used, on_o => lamp, r => lr, g => lg, b => lb);

    r <= lr   when on_line = '1' and lamp = '1' else tr when on_line = '1' else
         bm_r when show_bm = '1' else dz_r when show_dz = '1' else tk_r when show_tk = '1' else tr;
    g <= lg   when on_line = '1' and lamp = '1' else tg when on_line = '1' else
         bm_g when show_bm = '1' else dz_g when show_dz = '1' else tk_g when show_tk = '1' else tg;
    b <= lb   when on_line = '1' and lamp = '1' else tb when on_line = '1' else
         bm_b when show_bm = '1' else dz_b when show_dz = '1' else tk_b when show_tk = '1' else tb;
end architecture rtl;
