-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_draw.vhd -- the 4014's beam: draws vectors and characters, and gathers the dots into
-- the 8-byte words of the picture's memory (doc/TEK4014_DESIGN.md 3.4, 3.5, 3.7, 5.5).  The
-- operations are described in tek_parse.vhd.
--
-- With "fast" a dot takes a clock, and an operation no longer than its dots.  Otherwise a
-- vector takes 12 us, and 2.5 us for each step from dot to dot, and a character 1 ms, or a
-- quarter of that if it is written through.
--
-- op_beam: 1 is defocused: each dot is four, with the ones to the right of it and above.  2 is
-- written through.
--
-- m_*: one word at a time; m_be marks its dots.  It stays until m_ready is high in a clock.
-- m_thru says that they are written through, and belongs to the whole operation.
-- e_req asks for an empty picture, which is there when e_done is high (tek_flash).  All of an
-- operation's words have been taken before the next operation is.
--
-- A vector of n steps along its longer axis, and m along the other one, has n + 1 dots;
-- dot i is floor((floor(n / 2) + i m) / n) away from the start along the other axis.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.tek_font_pkg.all;

entity tek_draw is
    port (
        clk      : in  std_logic;
        n_reset  : in  std_logic;
        fast     : in  std_logic;
        op_valid : in  std_logic;
        op_ready : out std_logic;
        op       : in  std_logic_vector(1 downto 0);
        op_x0    : in  unsigned(9 downto 0);
        op_y0    : in  unsigned(9 downto 0);
        op_x1    : in  unsigned(9 downto 0);
        op_y1    : in  unsigned(9 downto 0);
        op_line  : in  std_logic_vector(2 downto 0);
        op_beam  : in  std_logic_vector(1 downto 0);
        op_char  : in  std_logic_vector(6 downto 0);
        op_small : in  std_logic;
        -- tek_flash
        e_req    : out std_logic;
        e_plain  : out std_logic;                   -- at once and without light
        e_done   : in  std_logic;
        -- tek_mem
        m_valid  : out std_logic;
        m_row    : out unsigned(9 downto 0);        -- 0 is the top one
        m_word   : out unsigned(7 downto 0);
        m_be     : out std_logic_vector(7 downto 0);
        m_thru   : out std_logic;
        m_ready  : in  std_logic
    );
end entity tek_draw;

architecture rtl of tek_draw is
    constant TOP : natural := 779;                  -- y of the picture's first row
    -- in clocks of 20 ns
    constant T_VECTOR : natural := 600;             -- 12 us
    constant T_STEP   : natural := 125;             -- 2.5 us
    constant T_CHAR   : natural := 50000;           -- 1 ms
    constant T_THRU   : natural := 12500;           -- 0.25 ms

    type state_t is (D_IDLE, D_SETUP, D_LINE, D_GLYPH, D_ROW, D_FETCH, D_DOTS, D_FLUSH, D_WAIT, D_ERASE);
    signal st     : state_t := D_IDLE;

    -- the dot
    signal x      : unsigned(10 downto 0) := (others => '0');   -- a character may pass 1023
    signal y      : signed(11 downto 0) := (others => '0');
    signal x1, y1 : unsigned(9 downto 0) := (others => '0');

    -- vectors
    signal steep  : std_logic := '0';               -- the longer axis is y
    signal x_down, y_down : std_logic := '0';
    signal n, m   : unsigned(9 downto 0) := (others => '0');
    signal acc    : unsigned(9 downto 0) := (others => '0');
    signal left   : unsigned(9 downto 0) := (others => '0');    -- steps to come
    signal line   : std_logic_vector(2 downto 0) := "000";
    signal phase  : natural range 0 to 17 := 0;     -- of the pattern

    -- characters
    signal rom    : tek_font_t := TEK_FONT;
    attribute ramstyle  : string;
    attribute max_depth : natural;
    attribute ramstyle  of rom : signal is "M10K";
    attribute max_depth of rom : signal is 1024;
    signal glyph  : unsigned(6 downto 0) := (others => '0');
    signal small  : std_logic := '0';
    signal at     : unsigned(11 downto 0) := (others => '0');
    signal q, bits : std_logic_vector(8 downto 0) := (others => '0');
    signal rows   : natural range 0 to 16 := 0;     -- to come after this one
    signal x_left : unsigned(10 downto 0) := (others => '0');

    -- the word being gathered, and the one on its way to the memory
    signal g_valid, o_valid : std_logic := '0';
    signal g_row, o_row   : unsigned(9 downto 0) := (others => '0');
    signal g_word, o_word : unsigned(7 downto 0) := (others => '0');
    signal g_be, o_be     : std_logic_vector(7 downto 0) := (others => '0');

    signal thru, fat : std_logic := '0';            -- the beam
    signal quarter : unsigned(1 downto 0) := "00";  -- of a defocused dot: 0 to the right, 1 up

    signal lit_q  : std_logic;                      -- the beam is on
    signal dot    : std_logic;                      -- ... and there is a dot to draw at (col, row)
    signal done   : std_logic;                      -- it is the last one for (x, y)
    signal col    : unsigned(10 downto 0);
    signal row    : signed(11 downto 0);
    signal other  : std_logic;                      -- it belongs to another word
    signal stall  : std_logic;
    signal plain  : std_logic := '0';

    signal rest   : natural range 0 to 65535 := 0;  -- of the operation's time, but for the steps
    signal beat   : natural range 0 to T_STEP-1 := 0;           -- until the next dot

    -- patterns begin with their longest dash
    function lit(l : std_logic_vector(2 downto 0); p : natural) return std_logic is
        variable on_p : boolean;
    begin
        case l is
            when "001"  => on_p := p < 1;                       -- dotted: 1 on, 3 off
            when "010"  => on_p := p < 8 or p = 11;             -- dot-dashed: 8, 3, 1, 3
            when "011"  => on_p := p < 4;                       -- short dashes: 4, 4
            when "100"  => on_p := p < 12;                      -- long dashes: 12, 6
            when others => on_p := true;
        end case;
        if on_p then return '1'; else return '0'; end if;
    end function;
    function last(l : std_logic_vector(2 downto 0)) return natural is
    begin
        case l is
            when "001"  => return 3;
            when "010"  => return 14;
            when "011"  => return 7;
            when "100"  => return 17;
            when others => return 0;
        end case;
    end function;
begin
    op_ready <= '1' when st = D_IDLE else '0';
    e_req    <= '1' when st = D_ERASE else '0';
    e_plain  <= plain;
    m_valid  <= o_valid;
    m_row    <= o_row;
    m_word   <= o_word;
    m_be     <= o_be;
    m_thru   <= thru;

    col   <= x + quarter(0 downto 0);
    row   <= to_signed(TOP, 12) - y - signed('0' & quarter(1 downto 1));
    lit_q <= lit(line, phase) when st = D_LINE else
             bits(8) when st = D_DOTS else '0';
    dot   <= '0' when row < 0 or row > TOP else lit_q;
    done  <= '1' when fat = '0' or lit_q = '0' or quarter = 3 else '0';
    other <= '1' when g_row /= unsigned(row(9 downto 0)) or g_word /= col(10 downto 3) else '0';
    stall <= dot and g_valid and other and o_valid;

    process (clk)
    begin
        if rising_edge(clk) then
            q <= rom(to_integer(at));
        end if;
    end process;

    process (clk)
        variable sum  : unsigned(10 downto 0);
        variable side : boolean;
        variable g    : unsigned(6 downto 0);
    begin
        if rising_edge(clk) then
            if m_ready = '1' then o_valid <= '0'; end if;

            if dot = '1' and stall = '0' then
                g_valid <= '1';
                g_row   <= unsigned(row(9 downto 0));
                g_word  <= col(10 downto 3);
                if g_valid = '1' and other = '1' then
                    o_valid <= '1';
                    o_row <= g_row; o_word <= g_word; o_be <= g_be;
                end if;
                if g_valid = '0' or other = '1' then g_be <= (others => '0'); end if;
                g_be(to_integer(col(2 downto 0))) <= '1';
            end if;
            if stall = '0' and done = '0' then quarter <= quarter + 1; end if;

            if beat /= 0 then beat <= beat - 1; end if;
            if rest /= 0 and st /= D_LINE then rest <= rest - 1; end if;

            case st is
            when D_IDLE =>
                x      <= '0' & op_x0;
                y      <= signed("00" & op_y0);
                x1     <= op_x1;
                y1     <= op_y1;
                line   <= op_line;
                small  <= op_small;
                fat    <= '0'; thru <= '0';
                if op_beam = "01" then fat  <= '1'; end if;
                if op_beam = "10" then thru <= '1'; end if;
                quarter <= "00";
                g      := unsigned(op_char) - 16#21#;
                glyph  <= g;
                phase  <= 0;
                steep  <= '0';
                plain  <= op(0);
                rest   <= T_VECTOR;
                if op = "01" then
                    rest <= T_CHAR;
                    if op_beam = "10" then rest <= T_THRU; end if;
                end if;
                if op_valid = '1' then
                    case op is
                        when "00"   => st <= D_SETUP;
                        when "01"   => st <= D_GLYPH;
                        when others => st <= D_ERASE;
                    end case;
                end if;

            -- ---- vectors ------------------------------------------------------------------
            when D_SETUP =>                         -- n and m, then the longer one becomes n
                if steep = '0' then
                    x_down <= '0'; n <= x1 - x(9 downto 0);
                    if x1 < x(9 downto 0) then x_down <= '1'; n <= x(9 downto 0) - x1; end if;
                    y_down <= '0'; m <= y1 - unsigned(y(9 downto 0));
                    if y1 < unsigned(y(9 downto 0)) then y_down <= '1'; m <= unsigned(y(9 downto 0)) - y1; end if;
                    steep <= '1';
                else
                    left <= n;
                    acc  <= '0' & n(9 downto 1);
                    steep <= '0';
                    if m > n then
                        steep <= '1';
                        n <= m; m <= n;
                        left <= m;
                        acc  <= '0' & m(9 downto 1);
                    end if;
                    beat <= T_STEP - 1;
                    st <= D_LINE;
                end if;

            when D_LINE =>
                if stall = '0' and done = '1' and (beat = 0 or fast = '1' or left = 0) then
                    quarter <= "00";
                    beat <= T_STEP - 1;
                    if phase = last(line) then phase <= 0; else phase <= phase + 1; end if;
                    sum  := ('0' & acc) + m;
                    side := sum >= n;
                    if side then sum := sum - n; end if;
                    acc  <= sum(9 downto 0);
                    if steep = '0' or side then
                        if x_down = '1' then x <= x - 1; else x <= x + 1; end if;
                    end if;
                    if steep = '1' or side then
                        if y_down = '1' then y <= y - 1; else y <= y + 1; end if;
                    end if;
                    left <= left - 1;
                    if left = 0 then st <= D_FLUSH; end if;
                end if;

            -- ---- characters -----------------------------------------------------------------
            when D_GLYPH =>
                if small = '0' then                 -- 17 rows, the 13th on the baseline
                    at     <= resize(glyph * to_unsigned(17, 5), 12);
                    y      <= y + 12;
                    x_left <= x + 1;
                    rows   <= 16;
                else                                -- 13 rows, the 11th on the baseline
                    at     <= TEK_SMALL + resize(glyph * to_unsigned(13, 5), 12);
                    y      <= y + 10;
                    x_left <= x;
                    rows   <= 12;
                end if;
                st <= D_ROW;

            when D_ROW =>                           -- at -> q
                x  <= x_left;
                st <= D_FETCH;

            when D_FETCH =>
                bits <= q;
                at   <= at + 1;
                phase <= 0;
                st   <= D_DOTS;

            when D_DOTS =>
                if stall = '0' and done = '1' then
                    quarter <= "00";
                    bits  <= bits(7 downto 0) & '0';
                    x     <= x + 1;
                    phase <= phase + 1;
                    if phase = 8 then
                        y    <= y - 1;
                        st   <= D_ROW;
                        if rows = 0 then st <= D_FLUSH; else rows <= rows - 1; end if;
                    end if;
                end if;

            -- ---- the rest --------------------------------------------------------------------
            when D_FLUSH =>
                if o_valid = '0' then
                    o_valid <= g_valid;
                    o_row <= g_row; o_word <= g_word; o_be <= g_be;
                    g_valid <= '0';
                    st <= D_WAIT;
                end if;

            when D_WAIT =>
                if o_valid = '0' and (rest = 0 or fast = '1') then st <= D_IDLE; end if;

            when D_ERASE =>
                if e_done = '1' then st <= D_IDLE; end if;
            end case;

            if n_reset = '0' then
                st <= D_IDLE;
                g_valid <= '0'; o_valid <= '0';
            end if;
        end if;
    end process;
end architecture rtl;
