-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_render.vhd -- draws the screen of a vt_core on the raster of vt_timing
-- (doc/TERMINAL_DESIGN.md 2.3, 3.1, 6.5).
--
-- The picture and its syncs leave 9 clocks after the raster position they
-- belong to.  The core is asked for a cell (r_req) at the first pixel of each
-- character, every 12th or 7th clock.  Size changes take effect between frames.
--
-- On a double-size row every dot is two pixels wide, and a character takes 24 or 14
-- clocks.  Double height also shows every line of the font twice: the upper half
-- of the characters on one row, the lower half on another.
--
-- Steps of one character, from its first pixel (clock 0):
--   0 r_req, r_addr   1 r_cell   2 cell   3 font address   4 font output
--   5 dots           6 shift register   7 palette index   8 palette output   9 r g b

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.vt_font_pkg.all;

entity vt_render is
    generic (BLINK_FRAMES : natural := 30);     -- half a period
    port (
        clk       : in  std_logic;
        -- raster (vt_timing)
        hpos      : in  unsigned(10 downto 0);
        vpos      : in  unsigned(9 downto 0);
        hsync     : in  std_logic;
        vsync     : in  std_logic;
        hblank    : in  std_logic;
        vblank    : in  std_logic;
        -- screen (vt_core)
        def_fg    : in  std_logic_vector(7 downto 0);   -- default foreground
        r_req     : out std_logic;
        r_addr    : out unsigned(12 downto 0);
        r_cell    : in  std_logic_vector(39 downto 0);
        r_row     : out unsigned(4 downto 0);
        r_base    : in  unsigned(12 downto 0);
        r_size    : in  std_logic_vector(1 downto 0);   -- of row r_row, as in vt_core
        d_wide    : in  std_logic;
        d_rows    : in  unsigned(4 downto 0);
        d_cx      : in  unsigned(7 downto 0);
        d_cy      : in  unsigned(4 downto 0);
        d_cursor  : in  std_logic;
        d_blink   : in  std_logic;
        d_shape   : in  std_logic_vector(1 downto 0);
        d_reverse : in  std_logic;
        -- title line (16): t_glyph follows t_col, the column of the picture, by a clock
        title     : in  std_logic := '0';
        t_col     : out unsigned(6 downto 0);
        t_glyph   : in  std_logic_vector(8 downto 0) := "000100000";
        -- picture
        r, g, b   : out std_logic_vector(7 downto 0);
        hsync_o   : out std_logic;
        vsync_o   : out std_logic;
        hblank_o  : out std_logic;
        vblank_o  : out std_logic
    );
end entity vt_render;

architecture rtl of vt_render is
    attribute ramstyle : string;

    type palette_t is array (0 to 255) of std_logic_vector(23 downto 0);
    function palette_init return palette_t is
        type ansi_t is array (0 to 15) of std_logic_vector(23 downto 0);
        constant ANSI : ansi_t := (
            x"000000", x"AA0000", x"00AA00", x"AA5500", x"0000AA", x"AA00AA", x"00AAAA", x"AAAAAA",
            x"555555", x"FF5555", x"55FF55", x"FFFF55", x"5555FF", x"FF55FF", x"55FFFF", x"FFFFFF");
        type level_t is array (0 to 5) of std_logic_vector(7 downto 0);
        constant LEVEL : level_t := (x"00", x"5F", x"87", x"AF", x"D7", x"FF");
        variable t : palette_t;
        variable k : std_logic_vector(7 downto 0);
    begin
        for i in 0 to 15 loop
            t(i) := ANSI(i);
        end loop;
        for i in 0 to 215 loop
            t(16 + i) := LEVEL(i / 36) & LEVEL((i / 6) mod 6) & LEVEL(i mod 6);
        end loop;
        for i in 0 to 23 loop
            k := std_logic_vector(to_unsigned(8 + 10 * i, 8));
            t(232 + i) := k & k & k;
        end loop;
        return t;
    end function;

    signal font12  : vt_font12_t := VT_FONT12;
    signal font7   : vt_font7_t := VT_FONT7;
    signal palette : palette_t := palette_init;
    attribute ramstyle of font12  : signal is "M10K";
    attribute ramstyle of font7   : signal is "M10K";
    attribute ramstyle of palette : signal is "M10K";

    -- palette indices of the title line
    constant TITLE_FG : std_logic_vector(7 downto 0) := x"FC";      -- D0D0D0
    constant TITLE_BG : std_logic_vector(7 downto 0) := x"EC";      -- 303030

    -- the page, sampled during vertical blanking
    signal wide    : std_logic := '0';
    signal rows    : unsigned(4 downto 0) := to_unsigned(25, 5);

    signal titled  : std_logic := '0';
    signal intitle : std_logic := '0';                          -- on the title line
    signal narrow  : std_logic := '0';                          -- 132 columns, on this line
    signal inside  : std_logic := '0';                          -- on a text row
    signal row     : unsigned(4 downto 0) := (others => '0');
    signal ln      : natural range 0 to 19 := 0;                -- line within the row
    signal run     : std_logic := '0';                          -- 0: pixels of a cell
    signal px      : natural range 0 to 11 := 0;                -- dot of the cell
    signal double  : std_logic := '0';                          -- this row: wide dots
    signal half    : std_logic := '0';                          -- second pixel of a dot
    signal fln     : natural range 0 to 19 := 0;                -- line of the font
    signal col     : unsigned(7 downto 0) := (others => '0');
    signal addr    : unsigned(12 downto 0) := (others => '0');
    signal req     : std_logic;

    signal start_d : std_logic_vector(5 downto 1) := (others => '0');
    signal run_d   : std_logic_vector(6 downto 1) := (others => '0');
    signal cur_d   : std_logic_vector(5 downto 1) := (others => '0');

    signal cell    : std_logic_vector(39 downto 0) := (others => '0');      -- 2
    signal faddr   : unsigned(13 downto 0) := (others => '0');              -- 3
    signal cell3, cell4, cell5 : std_logic_vector(39 downto 0) := (others => '0');
    signal q12     : std_logic_vector(11 downto 0) := (others => '0');      -- 4
    signal q7      : std_logic_vector(6 downto 0) := (others => '0');
    signal dots5   : std_logic_vector(11 downto 0) := (others => '0');      -- 5
    signal sr      : std_logic_vector(11 downto 0) := (others => '0');      -- 6
    signal sr_half : std_logic := '0';
    signal fg, bg  : std_logic_vector(8 downto 0) := (others => '0');       -- 6: dim & index
    signal index   : std_logic_vector(7 downto 0) := (others => '0');       -- 7
    signal dim7, dim8, on7, on8 : std_logic := '0';
    signal rgb     : std_logic_vector(23 downto 0) := (others => '0');      -- 8

    signal frames  : natural range 0 to BLINK_FRAMES := 0;
    signal phase   : std_logic := '1';                          -- blinking things shown

    type sync_t is array (1 to 9) of std_logic_vector(3 downto 0);
    signal sync    : sync_t := (others => "0011");
begin
    req    <= '1' when run = '1' and px = 0 and half = '0' else '0';
    r_req  <= req and not intitle;
    t_col  <= addr(6 downto 0);
    r_addr <= addr;
    r_row  <= row;

    process (clk)
    begin
        if rising_edge(clk) then
            q12 <= font12(to_integer(faddr));
        end if;
    end process;
    process (clk)
    begin
        if rising_edge(clk) then
            q7 <= font7(to_integer(faddr));
        end if;
    end process;
    process (clk)
    begin
        if rising_edge(clk) then
            rgb <= palette(to_integer(unsigned(index)));
        end if;
    end process;

    process (clk)
        variable top  : natural range 0 to 30;
        variable x0   : natural range 0 to 18;
        variable d    : std_logic_vector(11 downto 0);
        variable f, k : std_logic_vector(7 downto 0);
        variable swap : std_logic;
    begin
        if rising_edge(clk) then
            -- ---- frame and line ------------------------------------------------
            if vpos = 600 and hpos = 0 then
                wide <= d_wide;
                rows <= d_rows;
                titled <= title;
                row    <= (others => '0');      -- this early because vt_text reads it now
                if frames = BLINK_FRAMES - 1 then
                    frames <= 0;
                    phase  <= not phase;
                else
                    frames <= frames + 1;
                end if;
            end if;
            case to_integer(rows) is
                when 24     => top := 30;
                when 27     => top := 0;
                when others => top := 20;
            end case;
            if hpos = 1100 then                 -- what the next line shows
                if titled = '1' and vpos = 666 then
                    inside  <= '1';
                    intitle <= '1';
                    row     <= (others => '0');
                    ln      <= 0;
                elsif (top = 0 and vpos = 666) or (top /= 0 and vpos = top - 1) then
                    inside <= '1';
                    intitle <= '0';
                    row    <= (others => '0');
                    ln     <= 0;
                elsif inside = '0' then
                    null;
                elsif ln = 19 then
                    ln  <= 0;
                    intitle <= '0';
                    if row = rows - 1 or intitle = '1' then
                        inside <= '0';
                    else
                        row <= row + 1;
                    end if;
                else
                    ln <= ln + 1;
                end if;
            end if;

            -- ---- 0: cells across the line ---------------------------------------
            narrow <= wide and not intitle;
            if narrow = '1' then x0 := 18; else x0 := 0; end if;
            if (x0 = 0 and hpos = 1249) or (x0 /= 0 and hpos = x0 - 1) then
                run  <= inside;
                px   <= 0;
                half <= '0';
                col  <= (others => '0');
                addr <= r_base;
                double <= r_size(1) or r_size(0);
                case r_size is
                    when "10"   => fln <= ln / 2;
                    when "11"   => fln <= 10 + ln / 2;
                    when others => fln <= ln;
                end case;
                if intitle = '1' then
                    addr   <= (others => '0');
                    double <= '0';
                    fln    <= ln;
                end if;
            elsif run = '1' then
                half <= double and not half;
                if double = '1' and half = '0' then
                    null;
                elsif (narrow = '1' and px = 6) or px = 11 then
                    px   <= 0;
                    col  <= col + 1;
                    addr <= addr + 1;
                    if (narrow = '1' and double = '0' and col = 131)
                       or (narrow = '0' and double = '0' and col = 79)
                       or (narrow = '1' and double = '1' and col = 65)
                       or (narrow = '0' and double = '1' and col = 39) then
                        run <= '0';
                    end if;
                else
                    px <= px + 1;
                end if;
            end if;

            start_d <= start_d(4 downto 1) & req;
            run_d   <= run_d(5 downto 1) & run;
            cur_d   <= cur_d(4 downto 1) & '0';
            if intitle = '0' and row = d_cy and col = d_cx and d_cursor = '1'
               and (phase = '1' or d_blink = '0') then
                cur_d(1) <= '1';
            end if;

            -- ---- 2-4: cell, font ------------------------------------------------
            if start_d(1) = '1' then
                cell <= r_cell;
                if intitle = '1' then
                    cell <= (others => '0');
                    cell(8 downto 0)   <= t_glyph;
                    cell(17 downto 10) <= TITLE_FG;
                    cell(25 downto 18) <= TITLE_BG;
                end if;
            end if;
            faddr <= resize(unsigned(cell(8 downto 0)) * to_unsigned(20, 5), 14) + fln;
            cell3 <= cell;
            cell4 <= cell3;
            cell5 <= cell4;

            -- ---- 5: the dots, leftmost in bit 11 ----------------------------------
            if narrow = '1' then d := q7 & "00000"; else d := q12; end if;
            if cell4(30) = '1' then             -- italic: slant around the middle
                if    fln < 5  then d := "00" & d(11 downto 2);
                elsif fln < 10 then d := '0' & d(11 downto 1);
                elsif fln > 14 then d := d(10 downto 0) & '0';
                end if;
            end if;
            if (cell4(31) = '1' and (fln = 17 or (fln = 18 and narrow = '0')))
               or (cell4(32) = '1' and (fln = 17 or fln = 19))
               or (cell4(36) = '1' and fln = 10) then
                d := (others => '1');
            end if;
            if cell4(35) = '1' or (cell4(33) = '1' and phase = '0') then
                d := (others => '0');           -- conceal; blink
            end if;
            if cur_d(4) = '1' then
                case d_shape is
                    when "00" =>
                        if ln >= 18 then d := (others => '1'); end if;
                    when "10" =>
                        d(11) := '1';
                        if narrow = '0' then d(10) := '1'; end if;
                    when others => null;        -- block: see below
                end case;
            end if;
            dots5 <= d;

            -- ---- 6: colours -------------------------------------------------------
            if start_d(5) = '1' then
                sr <= dots5;
                sr_half <= '0';
                if cell5(26) = '1' then f := def_fg; else f := cell5(17 downto 10); end if;
                if cell5(27) = '1' then k := x"00";  else k := cell5(25 downto 18); end if;
                if cell5(28) = '1' and f(7 downto 3) = "00000" then f(3) := '1'; end if;
                swap := cell5(34) xor (d_reverse and not intitle);
                if cur_d(5) = '1' and d_shape = "01" then swap := not swap; end if;
                if swap = '1' then
                    fg <= '0' & k;
                    bg <= cell5(29) & f;
                else
                    fg <= cell5(29) & f;
                    bg <= '0' & k;
                end if;
            elsif double = '1' and sr_half = '0' then
                sr_half <= '1';
            else
                sr <= sr(10 downto 0) & '0';
                sr_half <= '0';
            end if;

            -- ---- 7-9: palette -------------------------------------------------------
            if sr(11) = '1' then
                index <= fg(7 downto 0); dim7 <= fg(8);
            else
                index <= bg(7 downto 0); dim7 <= bg(8);
            end if;
            on7  <= run_d(6);
            on8  <= on7;
            dim8 <= dim7;
            if on8 = '0' then
                r <= x"00"; g <= x"00"; b <= x"00";
            elsif dim8 = '1' then
                r <= '0' & rgb(23 downto 17);
                g <= '0' & rgb(15 downto 9);
                b <= '0' & rgb(7 downto 1);
            else
                r <= rgb(23 downto 16);
                g <= rgb(15 downto 8);
                b <= rgb(7 downto 0);
            end if;

            sync(1) <= hsync & vsync & hblank & vblank;
            for i in 2 to 9 loop
                sync(i) <= sync(i - 1);
            end loop;
        end if;
    end process;

    hsync_o  <= sync(9)(3);
    vsync_o  <= sync(9)(2);
    hblank_o <= sync(9)(1);
    vblank_o <= sync(9)(0);
end architecture rtl;
