-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_parse.vhd -- the 4014's control characters, escape sequences, modes and addresses
-- (doc/TEK4014_DESIGN.md 3): turns bytes from the host into operations for tek_draw and
-- replies for vt_core.
--
-- A pulse on "enter" makes the 4014 active: from then on it takes the host's bytes, until
-- a sequence that leaves the mode, which takes effect before the next byte.  "page_key" is
-- the PAGE key, and works at any time.
--
-- Operations: op_* stay as they are while op_valid is high, and one is taken at the end of
-- a clock with op_ready high.  Coordinates are in dots, y upwards.
--   OP_VECTOR  from (x0, y0) to (x1, y1) with line type op_line, 0 = solid
--   OP_CHAR    character op_char, 21 to 7E, its left end and baseline at (x0, y0)
--   OP_ERASE
--   OP_CLEAR   the same, at once and without a flash
-- The first operation after a reset is always OP_CLEAR, because the picture's memory
-- holds anything then.
--
-- Reply: 6 bytes, the first in the low bits, while q_req is high and until q_take.  With
-- q_short the first one is not sent.
--
-- "gin" is high in GIN mode.  Then q_data always has the crosshair's place (gin_x, gin_y) as a
-- reply, and "key" says that vt_core has sent it, behind a key.  The host's bytes are taken as
-- before, but GIN mode is Alpha mode with a Bypass that cannot be ended without it, and no other
-- mode can be chosen.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_parse is
    port (
        clk      : in  std_logic;
        n_reset  : in  std_logic;               -- of the machine
        enter    : in  std_logic;
        active   : out std_logic;
        page_key : in  std_logic;
        -- from the host
        b_valid  : in  std_logic;
        b_data   : in  std_logic_vector(7 downto 0);
        b_ready  : out std_logic;
        bell     : out std_logic;
        -- to the host
        q_req    : out std_logic;
        q_data   : out std_logic_vector(47 downto 0);
        q_short  : out std_logic;
        q_take   : in  std_logic;
        gin      : out std_logic;
        key      : in  std_logic;
        gin_x    : in  unsigned(9 downto 0);
        gin_y    : in  unsigned(9 downto 0);
        -- to tek_draw
        op_valid : out std_logic;
        op_ready : in  std_logic;
        op       : out std_logic_vector(1 downto 0);
        op_x0    : out unsigned(9 downto 0);
        op_y0    : out unsigned(9 downto 0);
        op_x1    : out unsigned(9 downto 0);
        op_y1    : out unsigned(9 downto 0);
        op_line  : out std_logic_vector(2 downto 0);
        op_beam  : out std_logic_vector(1 downto 0);    -- 1 defocused, 2 write-through
        op_char  : out std_logic_vector(6 downto 0);
        op_small : out std_logic;               -- the small font
        -- for the cursor: the beam's place, in dots, and "alpha" while there is one
        alpha    : out std_logic;
        x_dot    : out unsigned(9 downto 0);
        y_dot    : out unsigned(9 downto 0);
        small    : out std_logic
    );
end entity tek_parse;

architecture rtl of tek_parse is
    constant OP_VECTOR : std_logic_vector(1 downto 0) := "00";
    constant OP_CHAR_C : std_logic_vector(1 downto 0) := "01";
    constant OP_ERASE  : std_logic_vector(1 downto 0) := "10";
    constant OP_CLEAR  : std_logic_vector(1 downto 0) := "11";

    subtype code_t is std_logic_vector(6 downto 0);
    constant NUL : code_t := "0000000";
    constant ETX : code_t := "0000011";
    constant ENQ : code_t := "0000101";
    constant BEL : code_t := "0000111";
    constant BS  : code_t := "0001000";
    constant HT  : code_t := "0001001";
    constant LF  : code_t := "0001010";
    constant VT  : code_t := "0001011";
    constant FF  : code_t := "0001100";
    constant CR  : code_t := "0001101";
    constant ETB : code_t := "0010111";
    constant CAN : code_t := "0011000";
    constant SUB : code_t := "0011010";
    constant ESC : code_t := "0011011";
    constant FS  : code_t := "0011100";
    constant GS  : code_t := "0011101";
    constant RS  : code_t := "0011110";
    constant US  : code_t := "0011111";
    constant DEL : code_t := "1111111";

    function chr(c : character) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(character'pos(c), 7));
    end function;

    subtype unit_t is unsigned(11 downto 0);                    -- a coordinate, in units
    constant HOME_Y : unit_t := to_unsigned(3071, 12);

    type state_t is (P_READY, P_BYTE, P_EXEC, P_STEP, P_OP, P_ADVANCE, P_LINEFEED, P_REPLY);
    signal st     : state_t := P_READY;
    signal after_op : state_t := P_READY;

    type text_t is (L_GROUND, L_ESC, L_CSI, L_STRING, L_STRING_ESC);
    signal lx     : text_t := L_GROUND;                         -- inside a sequence
    signal num    : unsigned(7 downto 0) := x"00";              -- CSI: the number being read
    signal hit    : std_logic := '0';                           --   38 was among the ones before
    signal start  : std_logic := '0';                           --   nothing has come yet
    signal priv   : std_logic := '0';                           --   it began with ?
    signal bad    : std_logic := '0';                           --   something else is in it

    type mode_t is (M_ALPHA, M_GRAPH, M_POINT, M_SPECIAL, M_STEP);
    signal mode   : mode_t := M_ALPHA;

    signal on_r   : std_logic := '0';
    signal enter_req, page_req : std_logic := '0';
    signal fresh  : std_logic := '1';                           -- nothing was erased yet
    signal b      : code_t := NUL;

    -- the beam
    signal x      : unit_t := (others => '0');
    signal y      : unit_t := HOME_Y;
    signal margin : std_logic := '0';                           -- it is in the middle
    signal size   : std_logic_vector(1 downto 0) := "00";
    signal line   : std_logic_vector(2 downto 0) := "000";
    signal beam   : std_logic_vector(1 downto 0) := "00";
    signal bypass : std_logic := '0';
    signal gin_r  : std_logic := '0';

    -- the address
    signal hy, ly, hx, lo_x : unsigned(4 downto 0) := (others => '0');
    signal ex     : unsigned(3 downto 0) := (others => '0');
    signal low_y  : std_logic := '0';                           -- a Low Y came in this one
    signal twice  : std_logic := '0';                           -- it was the byte before
    signal dark   : std_logic := '0';                           -- the next vector is not drawn
    signal moved  : std_logic := '0';                           -- an address was executed
    signal level  : std_logic := '0';                           -- an intensity byte comes next
    signal pen    : std_logic := '0';

    signal valid_r, q_r : std_logic := '0';
    signal answer : std_logic_vector(39 downto 0) := (others => '0');       -- without the CR

    -- a place, in dots, as the low bits of a reply
    function place(px, py : unsigned(9 downto 0)) return std_logic_vector is
    begin
        return "001" & std_logic_vector(py(4 downto 0)) & "001" & std_logic_vector(py(9 downto 5))
             & "001" & std_logic_vector(px(4 downto 0)) & "001" & std_logic_vector(px(9 downto 5));
    end function;

    function space_of(s : std_logic_vector(1 downto 0)) return natural is
    begin
        case s is
            when "00"   => return 56;
            when "01"   => return 51;
            when "10"   => return 34;
            when others => return 31;
        end case;
    end function;
    function feed_of(s : std_logic_vector(1 downto 0)) return natural is
    begin
        case s is
            when "00"   => return 88;
            when "01"   => return 82;
            when "10"   => return 53;
            when others => return 48;
        end case;
    end function;
begin
    active   <= on_r;
    b_ready  <= '1' when st = P_READY and on_r = '1' and enter_req = '0' and page_req = '0' else '0';
    op_valid <= valid_r;
    q_req    <= q_r;
    q_data   <= x"0D" & place(gin_x, gin_y) & x"00" when gin_r = '1' else x"0D" & answer;
    gin      <= gin_r;
    alpha    <= on_r when mode = M_ALPHA else '0';
    x_dot    <= x(11 downto 2);
    y_dot    <= y(11 downto 2);
    small    <= size(1);

    process (clk)
        variable sum  : unsigned(12 downto 0);
        variable left : unit_t;                                 -- the margin
        variable u    : unsigned(4 downto 0);

        procedure to_alpha is
        begin
            mode <= M_ALPHA;
        end procedure;

        procedure to_plot(m : mode_t) is
        begin
            mode  <= m;
            low_y <= '0'; twice <= '0';
            dark  <= '1';
            moved <= '0';
            level <= '1';
            pen   <= '0';
        end procedure;

        procedure erase is
        begin
            to_alpha;
            x <= (others => '0'); y <= HOME_Y;
            margin   <= '0';
            bypass   <= '0';
            gin_r    <= '0';
            ex       <= (others => '0');
            op       <= OP_ERASE;
            valid_r  <= '1';
            after_op <= P_READY;
            st       <= P_OP;
        end procedure;

        -- from the beam to (tx, ty), which may be the same place
        procedure vector(fx, fy, tx, ty : unit_t) is
        begin
            op      <= OP_VECTOR;
            op_x0   <= fx(11 downto 2); op_y0 <= fy(11 downto 2);
            op_x1   <= tx(11 downto 2); op_y1 <= ty(11 downto 2);
            op_line <= line;
            op_beam <= beam;
            after_op <= P_READY;
            valid_r <= '1';
            st <= P_OP;
        end procedure;

        variable nx, ny : unit_t;
    begin
        if rising_edge(clk) then
            bell <= '0';
            if margin = '1' then left := to_unsigned(2048, 12); else left := (others => '0'); end if;
            nx := hx & lo_x & ex(1 downto 0);
            ny := hy & ly & ex(3 downto 2);
            if key = '1' then gin_r <= '0'; end if;

            case st is
            when P_READY =>
                if enter_req = '1' then
                    enter_req <= '0';
                    lx <= L_GROUND;
                    to_alpha;
                    bypass <= '0';
                    gin_r  <= '0';
                    fresh  <= '0';
                    if fresh = '1' then
                        erase;
                        op <= OP_CLEAR;
                    end if;
                elsif page_req = '1' then
                    page_req <= '0';
                    lx <= L_GROUND;
                    erase;
                elsif b_valid = '1' and on_r = '1' then
                    b  <= b_data(6 downto 0);
                    st <= P_BYTE;
                end if;

            when P_BYTE =>
                st <= P_READY;
                case lx is
                when L_STRING =>
                    if b = ESC then
                        lx <= L_STRING_ESC;
                    elsif b = BEL then
                        lx <= L_GROUND;
                    elsif b(6 downto 5) = "00" and b /= NUL then
                        lx <= L_GROUND; st <= P_BYTE;           -- it was no string: once more
                    end if;

                when L_STRING_ESC =>
                    if b = chr('\') then
                        lx <= L_GROUND;
                    else
                        lx <= L_ESC; st <= P_BYTE;
                    end if;

                when L_CSI =>
                    if b /= NUL then start <= '0'; end if;
                    if b(6 downto 5) = "00" then
                        if b /= NUL then lx <= L_GROUND; st <= P_BYTE; end if;
                    elsif b(6 downto 4) = "011" and unsigned(b(3 downto 0)) <= 9 then
                        if num > 24 then
                            num <= (others => '1');
                        else
                            num <= resize(num(4 downto 0) * to_unsigned(10, 4), 8) + unsigned(b(3 downto 0));
                        end if;
                    elsif b = chr(';') then
                        if num = 38 then hit <= '1'; end if;
                        num <= (others => '0');
                    elsif b = chr('?') and start = '1' then
                        priv <= '1';
                    elsif b(6 downto 5) = "01" then
                        bad <= '1';
                    elsif b /= DEL then                         -- the final byte
                        lx <= L_GROUND;
                        if b = chr('l') and priv = '1' and bad = '0' and (hit = '1' or num = 38) then
                            on_r  <= '0';
                            gin_r <= '0';
                        end if;
                    end if;

                when L_ESC =>
                    lx <= L_GROUND;
                    case b is
                        when NUL | LF | CR | DEL | ESC => lx <= L_ESC;
                        when ENQ =>
                            answer  <= place(x(11 downto 2), y(11 downto 2)) & x"35";
                            if mode /= M_ALPHA then answer(3 downto 2) <= "10"; end if;
                            answer(1) <= margin;
                            q_short   <= '0';
                            if gin_r = '1' and key = '0' then
                                answer  <= place(gin_x, gin_y) & x"00";
                                q_short <= '1';
                            end if;
                            gin_r  <= '0';
                            q_r    <= '1';
                            bypass <= '1';
                            st     <= P_REPLY;
                        when FF  => erase;
                        when CAN => bypass <= '1';
                        when ETB => bypass <= gin_r;
                        when ETX => on_r <= '0'; gin_r <= '0';
                        when SUB =>
                            to_alpha;
                            gin_r  <= '1';
                            bypass <= '1';
                        when FS  =>
                            if gin_r = '0' then to_plot(M_SPECIAL); end if;
                        when others =>
                            if b = chr('?') then                -- stands for DEL
                                b  <= DEL;
                                st <= P_BYTE;
                            elsif b = chr('[') then
                                lx <= L_CSI;
                                num <= (others => '0');
                                start <= '1'; hit <= '0'; priv <= '0'; bad <= '0';
                            elsif b = chr(']') then
                                lx <= L_STRING;
                            elsif b(6 downto 2) = "01110" then  -- 8 9 : ;
                                size <= b(1 downto 0);
                            elsif b(6 downto 5) = "11" and b(4 downto 3) /= "11" then
                                beam <= b(4 downto 3);
                                line <= b(2 downto 0);
                                if unsigned(b(2 downto 0)) > 4 then line <= "000"; end if;
                            end if;
                    end case;

                when L_GROUND =>
                    if b(6 downto 5) = "00" then
                        case b is
                            when ESC => lx <= L_ESC;
                            when BEL =>
                                bell   <= '1';
                                bypass <= gin_r;
                                dark   <= '0';
                            when BS =>
                                if mode = M_ALPHA and bypass = '0' then
                                    if x < space_of(size) then
                                        x <= (others => '0');
                                    else
                                        x <= x - space_of(size);
                                    end if;
                                end if;
                            when HT =>
                                if mode = M_ALPHA and bypass = '0' then st <= P_ADVANCE; end if;
                            when LF =>
                                bypass <= gin_r;
                                if mode = M_ALPHA then st <= P_LINEFEED; end if;
                            when VT =>
                                if mode = M_ALPHA and bypass = '0' then
                                    if y + feed_of(size) > HOME_Y or y > HOME_Y then
                                        y <= HOME_Y;
                                    else
                                        y <= y + feed_of(size);
                                    end if;
                                end if;
                            when CR =>
                                bypass <= '0';
                                gin_r  <= '0';
                                ex     <= (others => '0');
                                if mode = M_ALPHA or moved = '1' then x <= left; end if;
                                to_alpha;
                            when FS => if gin_r = '0' then to_plot(M_POINT); end if;
                            when GS => if gin_r = '0' then to_plot(M_GRAPH); end if;
                            when RS => if gin_r = '0' then to_plot(M_STEP);  end if;
                            when US =>
                                bypass <= gin_r;
                                to_alpha;
                            when others => null;
                        end case;
                    elsif mode = M_ALPHA then
                        if bypass = '1' or b = DEL then
                            null;
                        elsif b = chr(' ') then
                            st <= P_ADVANCE;
                        else
                            op       <= OP_CHAR_C;
                            op_x0    <= x(11 downto 2);
                            op_y0    <= y(11 downto 2);
                            op_char  <= b;
                            op_small <= size(1);
                            op_beam  <= beam;
                            valid_r  <= '1';
                            after_op <= P_ADVANCE;
                            st       <= P_OP;
                        end if;
                    elsif mode = M_STEP then
                        st <= P_STEP;
                    elsif mode = M_SPECIAL and level = '1' then
                        level <= '0';
                    else
                        u := unsigned(b(4 downto 0));
                        twice <= '0';
                        case b(6 downto 5) is
                            when "01" =>
                                if low_y = '1' then hx <= u; else hy <= u; end if;
                            when "11" =>
                                if twice = '1' then ex <= ly(3 downto 0); end if;
                                ly    <= u;
                                low_y <= '1';
                                twice <= '1';
                            when others =>
                                lo_x <= u;
                                st   <= P_EXEC;
                        end case;
                    end if;
                end case;

            when P_EXEC =>                      -- the address is complete
                low_y  <= '0';
                bypass <= '0';
                moved  <= '1';
                dark   <= '0';
                level  <= '1';
                st     <= P_READY;
                if mode /= M_GRAPH then
                    vector(nx, ny, nx, ny);
                elsif dark = '0' then
                    vector(x, y, nx, ny);
                end if;
                x <= nx;
                y <= ny;

            when P_STEP =>                      -- Incremental Plot
                st <= P_READY;
                if    b = chr('P') then pen <= '1';
                elsif b = chr(' ') then pen <= '0';
                elsif b(6 downto 4) = "100" and b(3 downto 0) /= "0000" and unsigned(b(3 downto 0)) <= 10
                        and b(3 downto 0) /= "0011" and b(3 downto 0) /= "0111" then
                    -- 41 E, 42 W, 44 N, 48 S; 45 NE, 46 NW, 49 SE, 4A SW
                    nx := x; ny := y;
                    if b(0) = '1' then nx := x + 1; elsif b(1) = '1' then nx := x - 1; end if;
                    if b(2) = '1' then ny := y + 1; elsif b(3) = '1' then ny := y - 1; end if;
                    x <= nx;
                    y <= ny;
                    moved  <= '1';
                    bypass <= '0';
                    if pen = '1' then vector(nx, ny, nx, ny); end if;
                end if;

            when P_OP =>
                if op_ready = '1' then
                    valid_r <= '0';
                    st <= after_op;
                end if;

            when P_ADVANCE =>
                sum := ('0' & x) + space_of(size);
                x  <= sum(11 downto 0);
                st <= P_READY;
                if sum(12) = '1' then
                    x  <= left;
                    st <= P_LINEFEED;
                end if;

            when P_LINEFEED =>
                y  <= y - feed_of(size);
                st <= P_READY;
                if y < feed_of(size) then
                    y      <= HOME_Y;
                    margin <= not margin;
                    x(11)  <= not x(11);
                end if;

            when P_REPLY =>
                if q_take = '1' then
                    q_r <= '0';
                    st  <= P_READY;
                end if;
            end case;

            if enter = '1' then
                on_r      <= '1';
                enter_req <= '1';
            end if;
            if page_key = '1' then page_req <= '1'; end if;

            if n_reset = '0' then
                st     <= P_READY;
                lx     <= L_GROUND;
                on_r   <= '0'; enter_req <= '0'; page_req <= '0';
                fresh  <= '1';
                mode   <= M_ALPHA;
                x      <= (others => '0'); y <= HOME_Y;
                margin <= '0';
                size   <= "00"; line <= "000"; beam <= "00";
                bypass <= '0'; gin_r <= '0';
                hy <= (others => '0'); ly <= (others => '0');
                hx <= (others => '0'); lo_x <= (others => '0');
                ex <= (others => '0');
                valid_r <= '0'; q_r <= '0';
            end if;
        end if;
    end process;
end architecture rtl;
