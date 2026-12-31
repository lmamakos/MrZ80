-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_flash.vhd -- an erase of the 4014's picture: when the memory is erased, how long it
-- takes, and the light that goes with it (doc/TEK4014_DESIGN.md 4.4).
--
-- req asks for an erase and stays until done is high.  It takes 60 frames, and the old picture
-- stays until the light has covered it.
--   plain    the memory is erased at once, without light, and that is all
--   fast     Full speed: it is erased at once, and the light comes afterwards
--   vis = 0  the picture is not on the screen: it is erased at once, without light, but the
--            erase takes its time.  A light that is on goes out.
--
-- "tick" begins a frame, while no picture is shown.  k is the number of frames since the
-- one in which the last flash began, and 63 for all above.  No flash begins before k = 30.
--
-- light is added to the picture's brightness (tek_show); where "hide" is high the picture is
-- not there.  Both follow hpos and vpos by 7 clocks.
--   Tube       the same light everywhere
--   Explosion  d is a pixel's distance from the middle, rounded down.  r1 and r2 are the radii
--              of two rings, and their light falls off with r - d.  Sparks fall off more slowly.
--              Inside the first ring there is an even glow as well.
-- d is kept up to date from pixel to pixel: e = dx * dx + dy * dy - d * d, between 0 and 2 d.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_flash is
    port (
        clk     : in  std_logic;
        n_reset : in  std_logic;                        -- the machine's
        tick    : in  std_logic;
        vis     : in  std_logic;                        -- the 4014 is on the screen
        fast    : in  std_logic;
        kind    : in  std_logic_vector(1 downto 0);     -- 0 tube, 1 explosion, others none
        -- tek_draw
        req     : in  std_logic;
        plain   : in  std_logic;
        done    : out std_logic;
        -- tek_mem
        m_erase : out std_logic;
        m_ready : in  std_logic;
        -- tek_show
        top     : in  unsigned(9 downto 0);             -- raster line of the picture's first row
        hpos    : in  unsigned(10 downto 0);
        vpos    : in  unsigned(9 downto 0);
        light   : out unsigned(8 downto 0);
        hide    : out std_logic
    );
end entity tek_flash;

architecture rtl of tek_flash is
    constant X0    : natural := 133;                    -- as in tek_show
    constant LINES : natural := 520;
    constant CX    : natural := 347;                    -- the middle, in the picture's pixels
    constant CY    : natural := 260;
    constant D0    : natural := 433;                    -- its distance from the first pixel ...
    constant E0    : natural := CX * CX + CY * CY - D0 * D0;    -- ... and the rest

    constant APART      : natural := 30;                -- frames from one flash to the next
    constant ERASE_TIME : natural := 60;                -- frames an erase takes
    constant TUBE_AT    : natural := 2;                 -- frame in which the memory is erased
    constant BOOM_AT    : natural := 24;
    constant TUBE_FULL  : natural := 240;               -- 210 is a stored line, 378 almost white
    constant TUBE_HOLD  : natural := 7;                 -- the last frame at full light
    constant BOOM_GLOW  : natural := 300;
    constant BOOM_R     : natural := 16;                -- the first ring in frame 0
    constant SECOND_AT  : natural := 9;                 -- frame in which the second ring begins
    constant BOOM_END   : natural := 56;
    constant SEED       : std_logic_vector(15 downto 0) := x"ACE1";

    -- ---- the course of an erase --------------------------------------------------------
    type state_t is (F_IDLE, F_HOLD, F_ERASE, F_REST, F_DONE);
    signal st     : state_t := F_IDLE;
    signal frames : unsigned(5 downto 0) := (others => '0');    -- since the request
    signal k      : unsigned(5 downto 0) := (others => '1');
    signal start  : std_logic := '0';                   -- a flash begins with the next frame
    signal boom   : std_logic := '0';                   -- it is an explosion
    signal lit    : std_logic := '0';                   -- the explosion is on
    signal second : std_logic := '0';                   -- its second ring, too
    signal old    : std_logic := '0';                   -- the old picture is still in the memory
    signal level  : unsigned(8 downto 0) := (others => '0');
    signal r1, r2 : unsigned(9 downto 0) := (others => '0');

    -- how much a ring grows after its frame i: fast at first
    function growth(i : unsigned(5 downto 0)) return unsigned is
    begin
        if i < 16 then return to_unsigned(30, 5) - i(3 downto 0); end if;
        return to_unsigned(14, 5);
    end function;

    -- ---- the distance --------------------------------------------------------------------
    type place_t is record
        d   : unsigned(8 downto 0);
        e   : unsigned(9 downto 0);
        a   : unsigned(8 downto 0);                     -- how far along this axis
        out_w : std_logic;                              -- away from the middle
    end record;
    -- one pixel on, along one axis.  d changes by 1 at the most, because a <= d.
    function step(p : place_t) return place_t is
        variable q : place_t;
        variable t : signed(11 downto 0);
        variable w : signed(11 downto 0);               -- 2 d
    begin
        q := p;
        w := signed("00" & p.d & '0');
        if p.out_w = '0' then
            q.a := p.a - 1;
            if p.a = 1 then q.out_w := '1'; end if;
            t := signed("00" & p.e) - signed("00" & p.a & '0') + 1;
            if t < 0 then
                q.d := p.d - 1;
                t   := t + w - 1;
            end if;
        else
            q.a := p.a + 1;
            t := signed("00" & p.e) + signed("00" & p.a & '1');
            if t > w then
                q.d := p.d + 1;
                t   := t - w - 1;
            end if;
        end if;
        q.e := unsigned(t(9 downto 0));
        return q;
    end function;

    constant CORNER : place_t := (to_unsigned(D0, 9), to_unsigned(E0, 10), to_unsigned(CY, 9), '0');
    signal px0    : place_t := CORNER;                  -- the first pixel of the raster line
    signal px     : place_t := CORNER;
    signal inside : std_logic := '0';                   -- this raster line has picture
    signal odd    : std_logic := '0';
    signal run    : std_logic := '0';
    signal half   : std_logic := '0';

    -- Sparks: 2x2 pixels where 7 bits of a shift register are 0, one place in 128.  It goes one
    -- step for every 2 pixels, and the second raster line of 2 repeats the first.
    signal rnd, rnd_line : std_logic_vector(15 downto 0) := SEED;
    signal spark  : std_logic;

    signal a4, b4 : signed(10 downto 0) := (others => '0');     -- radius - d
    signal spark4 : std_logic := '0';
    signal a5, b5 : unsigned(5 downto 0) := (others => '0');
    signal in_a5, in_b5, in_a6 : std_logic := '0';
    signal a6, b6 : unsigned(8 downto 0) := (others => '0');

    -- 390 * exp(-i / 16) - 12
    type fall_t is array (0 to 63) of natural range 0 to 378;
    constant FALL : fall_t := (
        378, 354, 332, 311, 292, 273, 256, 240, 225, 210, 197, 184, 172, 161, 151, 141,
        131, 123, 115, 107, 100, 93, 87, 81, 75, 70, 65, 60, 56, 52, 48, 44,
        41, 38, 35, 32, 29, 27, 24, 22, 20, 18, 16, 15, 13, 11, 10, 9,
        7, 6, 5, 4, 3, 2, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0);

    function sat6(v : unsigned) return unsigned is      -- 63 for all above
    begin
        if v > 63 then return to_unsigned(63, 6); end if;
        return resize(v, 6);
    end function;
begin
    m_erase <= '1' when st = F_ERASE else '0';
    done    <= '1' when st = F_DONE else '0';

    process (clk)
        variable next_level : unsigned(8 downto 0);
    begin
        if rising_edge(clk) then
            if tick = '1' then
                if frames /= 63 then frames <= frames + 1; end if;
                if k /= 63 then k <= k + 1; end if;

                next_level := level - level(8 downto 3) - 1;
                if level = 0 then next_level := (others => '0'); end if;
                if start = '1' then
                    start  <= '0';
                    k      <= (others => '0');
                    lit    <= boom;
                    second <= '0';
                    r1     <= to_unsigned(BOOM_R, 10);
                    level  <= to_unsigned(TUBE_FULL / 2, 9);
                    if boom = '1' then level <= to_unsigned(BOOM_GLOW, 9); end if;
                    old    <= '0';
                    if st = F_HOLD then old <= boom; end if;
                else
                    if lit = '0' and k = 0 and level /= 0 then
                        level <= to_unsigned(TUBE_FULL, 9);
                    elsif lit = '1' or k >= TUBE_HOLD then
                        level <= next_level;
                    end if;
                    r1 <= r1 + growth(k);
                    r2 <= r2 + growth(k - SECOND_AT);
                    if k = SECOND_AT - 1 then
                        r2     <= to_unsigned(BOOM_R, 10);
                        second <= lit;
                    end if;
                    if k = BOOM_END - 1 then
                        lit    <= '0';
                        second <= '0';
                    end if;
                    if st /= F_HOLD and st /= F_ERASE then old <= '0'; end if;
                end if;
            end if;

            case st is
            when F_IDLE =>
                frames <= (others => '0');
                if req = '1' then
                    st <= F_ERASE;
                    if plain = '0' and vis = '1' and kind(1) = '0' and k >= APART - 1 then
                        start <= '1';
                        boom  <= kind(0);
                        if fast = '0' then st <= F_HOLD; end if;
                    end if;
                end if;
            when F_HOLD =>
                if fast = '1' or vis = '0' then
                    st <= F_ERASE;
                elsif tick = '1' and start = '0' and ((boom = '0' and k = TUBE_AT - 1)
                                                      or (boom = '1' and k = BOOM_AT - 1)) then
                    st <= F_ERASE;
                end if;
            when F_ERASE =>
                if m_ready = '1' then
                    st <= F_REST;
                    if plain = '1' then st <= F_DONE; end if;
                end if;
            when F_REST =>
                if fast = '1' or frames >= ERASE_TIME then st <= F_DONE; end if;
            when F_DONE =>
                st <= F_IDLE;
            end case;

            if vis = '0' or n_reset = '0' then
                start <= '0';
                lit   <= '0'; second <= '0'; old <= '0';
                level <= (others => '0');
            end if;
            if n_reset = '0' then st <= F_IDLE; end if;
        end if;
    end process;

    -- ---- the light of a pixel ----------------------------------------------------------------
    spark <= '1' when (rnd(0) or rnd(1) or rnd(4) or rnd(8) or rnd(10) or rnd(13) or rnd(15)) = '0' else '0';

    process (clk)
        variable s : unsigned(9 downto 0);
    begin
        if rising_edge(clk) then
            if hpos = 1100 then                         -- prepare the next raster line
                if vpos + 1 = top then
                    inside   <= '1';
                    odd      <= '0';
                    px0      <= CORNER;
                    rnd      <= SEED;
                    rnd_line <= SEED;
                elsif vpos + 1 = top + LINES then
                    inside   <= '0';
                elsif inside = '1' then
                    odd      <= not odd;
                    px0      <= step(px0);
                    if odd = '0' then rnd <= rnd_line; else rnd_line <= rnd; end if;
                end if;
            end if;

            -- 3: px and rnd belong to the pixel
            if hpos = X0 + 2 then
                px   <= (px0.d, px0.e, to_unsigned(CX, 9), '0');
                run  <= inside;
                half <= '0';
            elsif run = '1' then
                px   <= step(px);
                half <= not half;
                if half = '1' then
                    rnd <= rnd(14 downto 0) & (rnd(15) xor rnd(13) xor rnd(12) xor rnd(10));
                end if;
                if px.out_w = '1' and px.a = CX - 1 then run <= '0'; end if;
            end if;

            -- 4
            a4 <= signed('0' & r1) - signed("00" & px.d);
            b4 <= signed('0' & r2) - signed("00" & px.d);
            spark4 <= spark;

            -- 5
            in_a5 <= lit and not a4(10);
            in_b5 <= second and not b4(10);
            a5 <= sat6(unsigned(a4(9 downto 1)));
            if spark4 = '1' then a5 <= sat6(('0' & unsigned(a4(9 downto 4))) + k(5 downto 2)); end if;
            b5 <= sat6(unsigned(b4(9 downto 1)));

            -- 6
            in_a6 <= in_a5;
            a6 <= (others => '0');
            b6 <= (others => '0');
            if in_a5 = '1' then a6 <= to_unsigned(FALL(to_integer(a5)), 9); end if;
            if in_b5 = '1' then b6 <= to_unsigned(FALL(to_integer(b5)), 9); end if;

            -- 7
            s := ('0' & a6) + b6(8 downto 1);
            if in_a6 = '1' or lit = '0' then s := s + level; end if;
            light <= s(8 downto 0);
            if s(9) = '1' then light <= (others => '1'); end if;
            hide  <= in_a6 and old;
        end if;
    end process;
end architecture rtl;
