-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_show.vhd -- the 4014's picture: reads its rows from DDR3 (a reader of ddr3_port) and
-- shows them at two thirds of their size (doc/TEK4014_DESIGN.md 4.3, 5.4).
--
-- Memory: 780 rows of 1040 dots, one byte each (tek_mem), the top row first; row r starts at
-- word r * 256 of the picture's place.  The picture is 694x520 pixels from x 133, y 20 or,
-- without a title line, y 10.  Two raster lines show three rows, two pixels three dots.
--
-- Four rows are kept here.  A row is read as soon as the one it replaces has been shown;
-- the first ones from raster line 650.  "late" is high for one clock for each raster line
-- that begins before both of its rows are complete: it shows what is in their place.
--
-- hpos and vpos are the raster position (vt_timing).  The colors follow it by 9 clocks,
-- like those of every other source:
--   4 window on the dots   5 brightness   6 across   7 down   8 color table   9 r, g, b
-- "enable" and "title" are sampled at the beginning of raster line 590, like the choice of
-- the page in vt_display; "show" is what applies to the coming frame.  The cursor's place is
-- sampled in raster line 650.  "now" must not change while there is picture.
--
-- light is added to the picture after 7, where "hide" is low, and to black where it is high
-- (tek_flash).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_show is
    port (
        clk    : in  std_logic;
        enable : in  std_logic;
        title  : in  std_logic;
        now    : in  unsigned(6 downto 0);      -- the frame's number
        hpos   : in  unsigned(10 downto 0);
        vpos   : in  unsigned(9 downto 0);
        -- ddr3_port
        ready  : in  std_logic;
        req    : out std_logic;
        row    : out unsigned(9 downto 0);      -- also while its words arrive
        take   : in  std_logic;
        valid  : in  std_logic;
        last   : in  std_logic;
        word   : in  std_logic_vector(7 downto 0);
        data   : in  std_logic_vector(63 downto 0);
        busy   : out std_logic;                 -- from the request to the last word
        late   : out std_logic;
        -- cursor: the beam's place in dots, y upwards
        c_on    : in  std_logic;
        c_x     : in  unsigned(9 downto 0);
        c_y     : in  unsigned(9 downto 0);
        c_small : in  std_logic;
        c_cross : in  std_logic;                -- not the cursor, but the crosshair
        -- tek_flash
        light  : in  unsigned(8 downto 0);
        hide   : in  std_logic;
        top    : out unsigned(9 downto 0);      -- raster line of the first row
        -- picture
        show   : out std_logic;
        r, g, b : out std_logic_vector(7 downto 0)
    );
end entity tek_show;

architecture rtl of tek_show is
    constant X0    : natural := 133;
    constant LINES : natural := 520;
    constant ROWS  : natural := 780;
    constant WORDS : natural := 130;
    constant PAIRS : natural := 347;            -- of pixels in a raster line

    attribute ramstyle : string;

    -- ---- fetching ---------------------------------------------------------------------
    signal show_r   : std_logic := '0';
    signal top_r    : unsigned(9 downto 0) := to_unsigned(20, 10);
    signal run      : std_logic := '0';
    signal req_r    : std_logic := '0';
    signal reading  : std_logic := '0';
    signal stale    : std_logic := '0';         -- the row was asked for in the frame before
    signal row_r    : unsigned(9 downto 0) := (others => '0');
    signal next_row : unsigned(9 downto 0) := (others => '0');
    signal low      : unsigned(9 downto 0) := (others => '0');      -- first row still to be shown
    signal have     : unsigned(9 downto 0) := (others => '0');      -- rows below it are here

    -- ---- the four rows: 128 words each, and the two words after them ---------------------
    type main_t is array (0 to 511) of std_logic_vector(63 downto 0);
    type side_t is array (0 to 7) of std_logic_vector(63 downto 0);
    signal main_m : main_t := (others => (others => '0'));
    signal side_m : side_t := (others => (others => '0'));
    attribute ramstyle of main_m : signal is "M10K, no_rw_check";
    attribute ramstyle of side_m : signal is "MLAB, no_rw_check";
    signal main_q, side_q, q : std_logic_vector(63 downto 0) := (others => '0');
    signal at_slot  : unsigned(1 downto 0) := "00";
    signal at_word  : unsigned(7 downto 0) := x"00";
    signal at_q     : unsigned(7 downto 0) := x"00";

    -- ---- the raster line ------------------------------------------------------------------
    signal live     : std_logic := '0';         -- this raster line has picture
    signal odd      : std_logic := '0';         -- the second of the two
    signal row_a    : unsigned(9 downto 0) := (others => '0');      -- its first row

    signal step     : unsigned(1 downto 0) := "00";                 -- loading the next words
    signal n        : unsigned(7 downto 0) := x"00";                -- their number
    signal a0, a1, b0, b1 : std_logic_vector(63 downto 0) := (others => '0');
    signal at       : unsigned(2 downto 0) := "000";                -- first dot of the pair
    signal drawing  : std_logic := '0';
    signal second   : std_logic := '0';                             -- pixel of the pair
    signal pair     : unsigned(8 downto 0) := (others => '0');

    -- brightness of the 3 dots of both rows, 0 to 63
    type bright_t is array (0 to 2) of unsigned(5 downto 0);
    signal da, db   : bright_t := (others => (others => '0'));
    signal ha, hb   : unsigned(7 downto 0) := x"00";
    signal sum, lit : unsigned(8 downto 0) := (others => '0');
    signal on_pic   : std_logic_vector(5 to 8) := (others => '0');

    -- A stored dot settles from PEAK to REST, by 28 * exp(-age / 8).  One that is written
    -- through is at PEAK for 3 frames and then goes out, by exp(-(age - 2) / 2).
    -- (To be tuned together with colors, below.)
    constant PEAK   : natural := 63;
    constant REST   : natural := 35;
    constant CURSOR : natural := 24;                                -- where there is nothing else
    constant CROSS  : natural := 44;                                -- the crosshair
    type glow_t is array (0 to 63) of natural range 0 to PEAK - REST;
    constant GLOW : glow_t := (
        28, 25, 22, 19, 17, 15, 13, 12, 10, 9, 8, 7, 6, 6, 5, 4,
        4, 3, 3, 3, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1,
        1, others => 0);
    type gone_t is array (0 to 15) of natural range 0 to PEAK;
    constant GONE : gone_t := (63, 63, 63, 38, 23, 14, 9, 5, 3, 2, 1, 1, others => 0);

    function bright(d : std_logic_vector(7 downto 0); t : unsigned(6 downto 0);
                    cur, cross_on : std_logic) return unsigned is
        variable age : unsigned(6 downto 0);
        variable v   : unsigned(5 downto 0);
    begin
        age := t - unsigned(d(6 downto 0));
        v   := (others => '0');
        if d(7) = '1' then
            v := to_unsigned(REST, 6);
            if age(6) = '0' then v := v + GLOW(to_integer(age(5 downto 0))); end if;
        elsif d(6) = '1' then
            if age(5 downto 4) = "00" then v := to_unsigned(GONE(to_integer(age(3 downto 0))), 6); end if;
        elsif d(0) = '1' then
            v := to_unsigned(REST, 6);
        end if;
        if cur = '1' and cross_on = '1' then
            if v < CROSS then v := to_unsigned(CROSS, 6); end if;
        elsif cur = '1' then
            if v < CURSOR then v := to_unsigned(CURSOR, 6); end if;
        end if;
        return v;
    end function;

    -- the cursor: 8x13 dots at 1 dot from the beam or, for the small font, 6x10 at the beam;
    -- the crosshair: one column of dots, and one row
    signal cur_on   : std_logic := '0';
    signal cross_r  : std_logic := '0';
    signal cur_x    : unsigned(10 downto 0) := (others => '0');
    signal cur_y    : unsigned(9 downto 0) := (others => '0');      -- its last row
    signal cur_w    : unsigned(3 downto 0) := "1000";
    signal cur_h    : unsigned(3 downto 0) := "1101";
    signal cur_a, cur_b : std_logic := '0';                         -- it is in these rows
    signal ahead    : unsigned(10 downto 0) := (others => '0');     -- first dot of the pair - cur_x

    function within(v : unsigned; size : unsigned(3 downto 0)) return std_logic is
    begin
        if v < size then return '1'; end if;
        return '0';
    end function;

    -- Colors, 8 bits of green, 6 of red and 6 of blue: from the dark tube to the settled
    -- line one dot wide (210) and on to almost white (378).
    type table_t is array (0 to 511) of std_logic_vector(19 downto 0);
    function colors return table_t is
        variable t : table_t;
        variable rr, gg, bb, s : natural;
    begin
        for i in t'range loop
            s := i;
            if s > 378 then s := 378; end if;
            if s <= 210 then
                gg := 18 + (172 * s) / 210;
                rr := (30 * s) / 210;
                bb := 8 + (62 * s) / 210;
            else
                gg := 190 + (65 * (s - 210)) / 168;
                rr := 30 + (195 * (s - 210)) / 168;
                bb := 70 + (155 * (s - 210)) / 168;
            end if;
            t(i) := std_logic_vector(to_unsigned(gg, 8)) & std_logic_vector(to_unsigned(rr / 4, 6))
                  & std_logic_vector(to_unsigned(bb / 4, 6));
        end loop;
        return t;
    end function;
    signal table   : table_t := colors;
    attribute ramstyle of table : signal is "M10K";
    signal color   : std_logic_vector(19 downto 0) := (others => '0');
begin
    show <= show_r;
    req  <= req_r;
    row  <= row_r;
    top  <= top_r;
    busy <= req_r or reading;

    -- ---- rows from the memory -----------------------------------------------------------
    process (clk)
    begin
        if rising_edge(clk) then
            if req_r = '1' and take = '1' then
                req_r   <= '0';
                reading <= '1';
            end if;
            if valid = '1' and last = '1' then
                reading <= '0';
                stale   <= '0';
                if stale = '0' then have <= row_r + 1; end if;
            end if;
            if run = '1' and req_r = '0' and reading = '0' then
                if next_row < low then
                    next_row <= low;                    -- too late for the ones before
                elsif next_row < ROWS and next_row < low + 4 then
                    req_r    <= '1';
                    row_r    <= next_row;
                    next_row <= next_row + 1;
                end if;
            end if;

            if hpos = 850 and live = '1' then           -- the raster line has been shown
                low <= row_a + 1;
                if odd = '1' then low <= row_a + 2; end if;
            end if;
            if hpos = 0 and vpos = 590 then
                run    <= '0';
                show_r <= enable;
                top_r  <= to_unsigned(10, 10);
                if title = '1' then top_r <= to_unsigned(20, 10); end if;
            elsif hpos = 0 and vpos = 650 then
                run      <= show_r;
                next_row <= (others => '0');
                low      <= (others => '0');
                have     <= (others => '0');
                stale    <= req_r or reading;
            end if;
            if ready = '0' then
                run     <= '0';
                req_r   <= '0';
                reading <= '0';
                stale   <= '0';
            end if;
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if valid = '1' and word(7) = '0' then
                main_m(to_integer(row_r(1 downto 0) & unsigned(word(6 downto 0)))) <= data;
            end if;
            main_q <= main_m(to_integer(at_slot & at_word(6 downto 0)));
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if valid = '1' and word(7) = '1' then
                side_m(to_integer(row_r(1 downto 0) & unsigned(word(0 downto 0)))) <= data;
            end if;
            side_q <= side_m(to_integer(at_slot & at_word(0 downto 0)));
        end if;
    end process;

    -- ---- the raster line -----------------------------------------------------------------
    q <= main_q when at_q(7) = '0' else side_q when at_q < WORDS else (others => '0');

    process (clk)
        variable next_word : std_logic;
        variable wide_a, wide_b : std_logic_vector(127 downto 0);
        variable k : natural range 0 to 15;
        variable s : unsigned(9 downto 0);
        variable c, ca, cb : std_logic;
    begin
        if rising_edge(clk) then
            if hpos = 1100 then                         -- prepare the next one
                n <= x"00";
                if vpos + 1 = top_r then
                    live  <= '1';
                    odd   <= '0';
                    row_a <= (others => '0');
                elsif vpos + 1 = top_r + LINES then
                    live  <= '0';
                elsif live = '1' then
                    odd   <= not odd;
                    row_a <= row_a + 1;
                    if odd = '1' then row_a <= row_a + 2; end if;
                end if;
            end if;

            if hpos = 0 and vpos = 650 then             -- the cursor
                cur_on <= c_on;
                cur_y  <= to_unsigned(ROWS - 1, 10) - c_y;
                cur_x  <= ('0' & c_x) + 1;
                cur_w  <= to_unsigned(8, 4);
                cur_h  <= to_unsigned(13, 4);
                if c_small = '1' then
                    cur_x <= '0' & c_x;
                    cur_w <= to_unsigned(6, 4);
                    cur_h <= to_unsigned(10, 4);
                end if;
                cross_r <= c_cross;
                if c_cross = '1' then
                    cur_x <= '0' & c_x;
                    cur_w <= to_unsigned(1, 4);
                    cur_h <= to_unsigned(1, 4);
                end if;
                if c_y > ROWS - 1 then cur_on <= '0'; end if;      -- above the picture
            end if;
            cur_a <= cur_on and within(cur_y - row_a, cur_h);
            cur_b <= cur_on and within(cur_y - row_a - 1, cur_h);

            late <= '0';
            if hpos = X0 - 4 and live = '1' and show_r = '1' and have < row_a + 2 then
                late <= '1';
            end if;

            -- 4: a0/b0 hold the word with the pair's first dot, a1/b1 the one after it, which
            -- comes 4 clocks after next_word: no pair needs it sooner
            next_word := '0';
            if hpos = X0 - 4 then
                next_word := live;
            elsif hpos = X0 + 3 then
                next_word := live;
                drawing   <= live;
                second    <= '0';
                at        <= "000";
                pair      <= (others => '0');
                ahead     <= 0 - cur_x;
            elsif drawing = '1' then
                second <= not second;
                if second = '1' then
                    at   <= at + 3;
                    if at >= 5 then next_word := '1'; end if;
                    pair <= pair + 1;
                    ahead <= ahead + 3;
                    if pair = PAIRS - 1 then drawing <= '0'; end if;
                end if;
            end if;

            case step is
                when "01"   => at_slot <= row_a(1 downto 0) + 1; n <= n + 1; step <= "10";
                when "10"   => a1 <= q; step <= "11";
                when "11"   => b1 <= q; step <= "00";
                when others => null;
            end case;
            at_q <= at_word;
            if next_word = '1' then
                a0      <= a1;
                b0      <= b1;
                at_slot <= row_a(1 downto 0);
                at_word <= n;
                step    <= "01";
            end if;

            -- 5
            if second = '0' then
                wide_a := a1 & a0;
                wide_b := b1 & b0;
                for i in 0 to 2 loop
                    k := to_integer('0' & at) + i;
                    c := within(ahead + i, cur_w);
                    ca := c and cur_a;
                    cb := c and cur_b;
                    if cross_r = '1' then
                        ca := (c and cur_on) or cur_a;
                        cb := (c and cur_on) or cur_b;
                    end if;
                    da(i) <= bright(wide_a(8*k+7 downto 8*k), now, ca, cross_r);
                    db(i) <= bright(wide_b(8*k+7 downto 8*k), now, cb, cross_r);
                end loop;
            end if;
            on_pic <= drawing & on_pic(5 to 7);

            -- 6: "second" is one clock ahead here
            if second = '1' then
                ha <= ('0' & da(0) & '0') + da(1);
                hb <= ('0' & db(0) & '0') + db(1);
            else
                ha <= ('0' & da(2) & '0') + da(1);
                hb <= ('0' & db(2) & '0') + db(1);
            end if;

            -- 7
            if odd = '0' then
                s := ('0' & ha & '0') + hb;
            else
                s := ('0' & hb & '0') + ha;
            end if;
            sum <= s(8 downto 0);
            if s(9) = '1' then sum <= (others => '1'); end if;

            -- 9
            if on_pic(8) = '1' then
                g <= color(19 downto 12);
                r <= color(11 downto 6) & color(11 downto 10);
                b <= color(5 downto 0) & color(5 downto 4);
            else
                r <= x"00"; g <= x"00"; b <= x"00";
            end if;
        end if;
    end process;

    -- 8
    process (sum, light, hide)
        variable s : unsigned(9 downto 0);
    begin
        s := '0' & light;
        if hide = '0' then s := s + sum; end if;
        lit <= s(8 downto 0);
        if s(9) = '1' then lit <= (others => '1'); end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            color <= table(to_integer(lit));
        end if;
    end process;
end architecture rtl;
