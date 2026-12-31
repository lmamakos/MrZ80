-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_test.vhd -- measures the DDR3 port under the load of the 4014's picture
-- (doc/TEK4014_DESIGN.md 7, M1).  A test, not a part of the terminal: it goes when the
-- figures are known.  ddr3_port and tek_show are the real ones.
--
-- mode: 0 off (no access to the DDR3), 1 and 2 one read for each row of 130 words,
-- 3 and 4 two reads, of 128 and 2.  In 2 and 4 the picture is written over and over with
-- all the time the display leaves; in 1 and 3 it is written once.
--
-- The picture is written in three passes: all bytes wrong; the even bytes right and the odd
-- ones, which must not be written, wrong; then the other way round.  Passes 2 and 3 repeat.
-- Every word that is read for the display is compared with what it should be.  Dark dots
-- have a value that depends on their row and word, so a word from a wrong place shows.
--
-- The figures begin when the picture is complete, and again when the mode changes.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- a decimal counter
entity tek_count is
    generic (DIGITS : positive);
    port (
        clk   : in  std_logic;
        clear : in  std_logic;
        inc   : in  std_logic;
        q     : out std_logic_vector(4*DIGITS-1 downto 0)
    );
end entity tek_count;

architecture rtl of tek_count is
    signal c : std_logic_vector(4*DIGITS-1 downto 0) := (others => '0');
begin
    q <= c;
    process (clk)
        variable carry : std_logic;
    begin
        if rising_edge(clk) then
            carry := inc;
            for i in 0 to DIGITS-1 loop
                if carry = '1' then
                    if c(4*i+3 downto 4*i) = "1001" then
                        c(4*i+3 downto 4*i) <= "0000";
                    else
                        c(4*i+3 downto 4*i) <= std_logic_vector(unsigned(c(4*i+3 downto 4*i)) + 1);
                        carry := '0';
                    end if;
                end if;
            end loop;
            if clear = '1' then c <= (others => '0'); end if;
        end if;
    end process;
end architecture rtl;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.vt_font_pkg.all;

entity tek_test is
    generic (SETTLE  : natural := 65535;        -- see ddr3_port
             TIMEOUT : natural := 5000000;
             SECOND  : positive := 50000000);   -- clocks
    port (
        clk   : in  std_logic;
        reset : in  std_logic;                  -- the framework's RESET, synchronized to clk
        mode  : in  std_logic_vector(2 downto 0);
        title : in  std_logic;
        hpos  : in  std_logic_vector(10 downto 0);
        vpos  : in  std_logic_vector(9 downto 0);
        show  : out std_logic;
        r, g, b : out std_logic_vector(7 downto 0);
        ddr_busy       : in  std_logic;
        ddr_burstcnt   : out std_logic_vector(7 downto 0);
        ddr_addr       : out std_logic_vector(28 downto 0);
        ddr_dout       : in  std_logic_vector(63 downto 0);
        ddr_dout_ready : in  std_logic;
        ddr_rd         : out std_logic;
        ddr_din        : out std_logic_vector(63 downto 0);
        ddr_be         : out std_logic_vector(7 downto 0);
        ddr_we         : out std_logic
    );
end entity tek_test;

architecture rtl of tek_test is
    constant ROWS  : natural := 780;
    constant WORDS : natural := 130;

    attribute ramstyle : string;

    -- 8 dots of the picture: a grid every 64 dots and the outline, settled; two diagonals,
    -- fresh; everything else dark
    function dots(row : unsigned(9 downto 0); word : unsigned(7 downto 0)) return std_logic_vector is
        variable d    : std_logic_vector(63 downto 0);
        variable sig  : std_logic_vector(4 downto 0);
        variable x    : unsigned(2 downto 0);
    begin
        for i in 0 to 7 loop
            x := to_unsigned(i, 3);
            case i is
                when 0      => sig := std_logic_vector(row(4 downto 0));
                when 1      => sig := std_logic_vector(row(9 downto 5));
                when 2      => sig := std_logic_vector(word(4 downto 0));
                when 3      => sig := "00" & std_logic_vector(word(7 downto 5));
                when 4      => sig := not std_logic_vector(row(4 downto 0));
                when 5      => sig := not std_logic_vector(row(9 downto 5));
                when 6      => sig := not std_logic_vector(word(4 downto 0));
                when others => sig := "11" & not std_logic_vector(word(7 downto 5));
            end case;
            d(8*i+7 downto 8*i) := "001" & sig;
            if row(5 downto 0) = 0 or row = ROWS - 1 or (word(2 downto 0) = 0 and i = 0)
                    or (word = WORDS - 1 and i = 7) then
                d(8*i+7 downto 8*i) := x"01";
            end if;
            if ('0' & word = row(9 downto 3) and x = row(2 downto 0))
                    or (word = WORDS - 1 - ('0' & row(9 downto 3)) and x = not row(2 downto 0)) then
                d(8*i+7 downto 8*i) := "100" & sig;
            end if;
        end loop;
        return d;
    end function;

    signal h : unsigned(10 downto 0);
    signal v : unsigned(9 downto 0);

    signal mode_q  : std_logic_vector(2 downto 0) := "000";
    signal enable  : std_logic := '0';
    signal long_ok : std_logic := '0';
    signal again   : std_logic := '0';          -- write over and over
    signal restart : std_logic := '1';

    signal ready, stuck, waiting, extra : std_logic;
    signal d_req, d_take, d_valid : std_logic_vector(0 downto 0);
    signal d_addr  : std_logic_vector(24 downto 0);
    signal d_last, d_busy, late, shown : std_logic;
    signal d_row   : unsigned(9 downto 0);
    signal d_word  : std_logic_vector(7 downto 0);
    signal d_data  : std_logic_vector(63 downto 0);
    signal pr, pg, pb : std_logic_vector(7 downto 0);

    -- writing
    signal w_req, w_take : std_logic_vector(0 downto 0) := "0";
    signal w_row   : unsigned(9 downto 0) := (others => '0');
    signal w_word  : unsigned(7 downto 0) := x"00";
    signal w_pass  : unsigned(1 downto 0) := "00";          -- 3: finished
    signal w_addr  : std_logic_vector(24 downto 0);
    signal w_data, w_dots : std_logic_vector(63 downto 0);
    signal w_be, w_wrong  : std_logic_vector(7 downto 0);
    signal pass_end : std_logic := '0';
    signal whole    : std_logic := '0';                     -- the picture is complete

    -- comparing
    signal c_valid  : std_logic := '0';
    signal c_data, c_dots : std_logic_vector(63 downto 0) := (others => '0');
    signal wrong    : std_logic := '0';

    -- measuring
    signal meas     : std_logic := '0';
    signal idle     : std_logic := '1';                     -- not meas
    signal run_no   : std_logic := '1';                     -- no pass is being written
    signal ticks    : natural range 0 to SECOND-1 := 0;
    signal tick     : std_logic := '0';                     -- once a second
    signal fifth    : natural range 0 to 4 := 0;
    signal tenth    : std_logic := '0';                     -- every 0.1 us
    signal slow_n   : natural range 0 to 999 := 0;
    signal slow     : std_logic := '0';                     -- every 100 us
    signal wait_q   : std_logic := '0';
    signal wait_end : std_logic := '0';
    signal wait_n   : unsigned(8 downto 0) := (others => '0');
    signal over     : std_logic_vector(1 to 4) := "0000";   -- 1, 2, 4, 8 us or more
    signal late_m, wrong_m, extra_m, write_m : std_logic;
    signal w_clear, b_clear, no_wait : std_logic;

    subtype value_t is std_logic_vector(39 downto 0);
    type values_t is array (0 to 14) of value_t;
    signal value : values_t := (others => (others => '0'));
    signal wait_now, wait_max, row_now, row_max : std_logic_vector(23 downto 0) := (others => '0');
    signal pass_now, pass_max : std_logic_vector(19 downto 0) := (others => '0');
    signal writes_now, writes_sec : std_logic_vector(31 downto 0) := (others => '0');

    -- the figures on the screen: 15 lines of 33 characters, 12 by 20 pixels
    constant BX : natural := 282;
    constant BY : natural := 130;
    constant LABEL_LEN : natural := 21;
    type labels_t is array (0 to 14) of string(1 to LABEL_LEN);
    constant LABELS : labels_t := (
        "Reads per picture row",
        "Seconds measured     ",
        "Late raster lines    ",
        "Wrong words          ",
        "Words not asked for  ",
        "Longest wait, us     ",
        "Longest row, us      ",
        "Reads                ",
        "  waited 1 us or more",
        "         2 us or more",
        "         4 us or more",
        "         8 us or more",
        "Writes in a second   ",
        "Longest full write,ms",
        "No answer (1 = yes)  ");
    constant POINT : std_logic_vector(0 to 14) := "000001100000010";      -- one decimal place

    type font_t is array (0 to 2559) of std_logic_vector(11 downto 0);
    function ascii_font return font_t is
        variable f : font_t;
    begin
        for i in f'range loop f(i) := VT_FONT12(i); end loop;
        return f;
    end function;
    signal font : font_t := ascii_font;
    attribute ramstyle of font : signal is "M10K";

    signal in_y     : std_logic := '0';
    signal line_n   : unsigned(3 downto 0) := "0000";
    signal line_y   : unsigned(4 downto 0) := "00000";
    signal held     : value_t := (others => '0');           -- the figure of this line of text
    signal digits   : value_t := (others => '0');
    signal seen     : std_logic := '0';                     -- a digit that is not a leading zero
    signal box5, box6, box7, box8, box9 : std_logic := '0';
    signal col      : unsigned(5 downto 0) := (others => '0');
    signal px5, px6, px7 : unsigned(3 downto 0) := "0000";
    signal code     : unsigned(6 downto 0) := (others => '0');
    signal font_at  : unsigned(11 downto 0);
    signal font_q   : std_logic_vector(11 downto 0) := (others => '0');
    signal ink8, ink9 : std_logic := '0';
begin
    h <= unsigned(hpos);
    v <= unsigned(vpos);

    -- ---- the mode -------------------------------------------------------------------------
    process (clk)
    begin
        if rising_edge(clk) then
            mode_q  <= mode;
            restart <= '0';
            if mode /= mode_q or ready = '0' then restart <= '1'; end if;
            enable  <= '0';
            long_ok <= '0';
            again   <= '0';
            case mode_q is
                when "001"  => enable <= '1'; long_ok <= '1';
                when "010"  => enable <= '1'; long_ok <= '1'; again <= '1';
                when "011"  => enable <= '1';
                when "100"  => enable <= '1'; again <= '1';
                when others => null;
            end case;
        end if;
    end process;

    port_i : entity work.ddr3_port
        generic map (READERS => 1, WRITERS => 1, SETTLE => SETTLE, TIMEOUT => TIMEOUT)
        port map (
            clk => clk, reset => reset, long_ok => long_ok, ready => ready, stuck => stuck,
            r_req => d_req, r_addr => d_addr, r_len => x"82", r_take => d_take,
            r_valid => d_valid, r_last => d_last, r_word => d_word, r_data => d_data,
            w_req => w_req, w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take,
            waiting => waiting, extra => extra,
            ddr_busy => ddr_busy, ddr_burstcnt => ddr_burstcnt, ddr_addr => ddr_addr,
            ddr_dout => ddr_dout, ddr_dout_ready => ddr_dout_ready, ddr_rd => ddr_rd,
            ddr_din => ddr_din, ddr_be => ddr_be, ddr_we => ddr_we);
    d_addr <= "0000000" & std_logic_vector(d_row) & x"00";

    picture : entity work.tek_show
        port map (
            clk => clk, enable => enable, title => title, hpos => h, vpos => v,
            ready => ready, req => d_req(0), row => d_row, take => d_take(0), valid => d_valid(0),
            last => d_last, word => d_word, data => d_data, busy => d_busy, late => late,
            show => shown, r => pr, g => pg, b => pb);
    show <= shown;

    -- ---- writing the picture ----------------------------------------------------------------
    w_dots  <= dots(w_row, w_word);
    w_be    <= x"FF" when w_pass = 0 else x"55" when w_pass = 1 else x"AA";
    w_wrong <= x"FF" when w_pass = 0 else x"AA" when w_pass = 1 else x"55";
    process (w_dots, w_wrong)
    begin
        for i in 0 to 7 loop
            w_data(8*i+7 downto 8*i) <= w_dots(8*i+7 downto 8*i) xor (7 downto 0 => w_wrong(i));
        end loop;
    end process;
    w_addr <= "0000000" & std_logic_vector(w_row) & std_logic_vector(w_word);

    process (clk)
    begin
        if rising_edge(clk) then
            pass_end <= '0';
            if w_take(0) = '1' then
                w_word <= w_word + 1;
                if w_word = WORDS - 1 then
                    w_word <= x"00";
                    w_row  <= w_row + 1;
                    if w_row = ROWS - 1 then
                        w_row    <= (others => '0');
                        pass_end <= '1';
                        case w_pass is
                            when "00"   => w_pass <= "01";
                            when "01"   => w_pass <= "10";
                            when others =>
                                whole  <= '1';
                                w_pass <= "01";
                                if again = '0' then w_pass <= "11"; end if;
                        end case;
                    end if;
                end if;
            end if;
            if restart = '1' or enable = '0' then
                w_req(0) <= '0';
                w_word   <= x"00";
                w_row    <= (others => '0');
                w_pass   <= "00";
                whole    <= '0';
            elsif w_pass /= 3 then
                w_req(0) <= '1';
            end if;
            if w_take(0) = '1' and w_word = WORDS - 1 and w_row = ROWS - 1 and w_pass = 2
                    and again = '0' then
                w_req(0) <= '0';                    -- that was the last word
            end if;
        end if;
    end process;

    -- ---- comparing ------------------------------------------------------------------------------
    process (clk)
    begin
        if rising_edge(clk) then
            c_valid <= d_valid(0);
            c_data  <= d_data;
            c_dots  <= dots(d_row, unsigned(d_word));
            wrong   <= '0';
            if c_valid = '1' and c_data /= c_dots then wrong <= '1'; end if;
        end if;
    end process;

    -- ---- measuring ----------------------------------------------------------------------------------
    process (clk)
    begin
        if rising_edge(clk) then
            if restart = '1' or enable = '0' then
                meas <= '0';
            elsif whole = '1' and shown = '1' and h = 0 and v = 645 then
                meas <= '1';                    -- before the first row of a frame is read
            end if;

            tick <= '0';
            if meas = '0' then
                ticks <= 0;
            elsif ticks = SECOND - 1 then
                ticks <= 0;
                tick  <= '1';
            else
                ticks <= ticks + 1;
            end if;
            tenth <= '0';
            if fifth = 4 then
                fifth <= 0;
                tenth <= '1';
            else
                fifth <= fifth + 1;
            end if;
            slow <= '0';
            if tenth = '1' then
                if slow_n = 999 then
                    slow_n <= 0;
                    slow   <= '1';
                else
                    slow_n <= slow_n + 1;
                end if;
            end if;

            wait_q   <= waiting;
            wait_end <= '0';
            over     <= "0000";
            if waiting = '1' then
                if wait_n /= 511 then wait_n <= wait_n + 1; end if;
            else
                wait_n <= (others => '0');
                if wait_q = '1' and meas = '1' then
                    wait_end <= '1';
                    if wait_n >= 50  then over(1) <= '1'; end if;
                    if wait_n >= 100 then over(2) <= '1'; end if;
                    if wait_n >= 200 then over(3) <= '1'; end if;
                    if wait_n >= 400 then over(4) <= '1'; end if;
                end if;
            end if;

            if meas = '0' then
                wait_max   <= (others => '0');
                row_max    <= (others => '0');
                writes_sec <= (others => '0');
            else
                if unsigned(wait_now) > unsigned(wait_max) then wait_max <= wait_now; end if;
                if unsigned(row_now) > unsigned(row_max) then row_max <= row_now; end if;
                if tick = '1' then writes_sec <= writes_now; end if;
            end if;
            if restart = '1' or enable = '0' then
                pass_max <= (others => '0');
            elsif unsigned(pass_now) > unsigned(pass_max) then
                pass_max <= pass_now;
            end if;
        end if;
    end process;

    idle    <= not meas;
    run_no  <= pass_end or not w_req(0);
    late_m  <= late and meas;
    wrong_m <= wrong and meas;
    extra_m <= extra and meas;
    write_m <= w_take(0) and meas;
    w_clear <= idle or tick;
    b_clear <= not d_busy;
    no_wait <= not waiting;

    c_sec   : entity work.tek_count generic map (6) port map (clk, idle, tick, value(1)(23 downto 0));
    c_late  : entity work.tek_count generic map (8) port map (clk, idle, late_m, value(2)(31 downto 0));
    c_wrong : entity work.tek_count generic map (10) port map (clk, idle, wrong_m, value(3));
    c_extra : entity work.tek_count generic map (10) port map (clk, idle, extra_m, value(4));
    c_reads : entity work.tek_count generic map (10) port map (clk, idle, wait_end, value(7));
    c_over  : for i in 1 to 4 generate
        c : entity work.tek_count generic map (10) port map (clk, idle, over(i), value(7 + i));
    end generate;
    c_wait  : entity work.tek_count generic map (6) port map (clk, no_wait, tenth, wait_now);
    c_row   : entity work.tek_count generic map (6) port map (clk, b_clear, tenth, row_now);
    c_pass  : entity work.tek_count generic map (5) port map (clk, run_no, slow, pass_now);
    c_write : entity work.tek_count generic map (8) port map (clk, w_clear, write_m, writes_now);

    value(0)(3 downto 0)   <= "0001" when long_ok = '1' else "0010";
    value(5)(23 downto 0)  <= wait_max;
    value(6)(23 downto 0)  <= row_max;
    value(12)(31 downto 0) <= writes_sec;
    value(13)(19 downto 0) <= pass_max;
    value(14)(0)           <= stuck;

    -- ---- the figures on the screen --------------------------------------------------------------------
    -- 5 column and pixel   6 character   7 row of the font   8 dot   9 picture
    font_at <= resize(code * to_unsigned(20, 5), 12) + line_y;
    process (clk)
    begin
        if rising_edge(clk) then
            font_q <= font(to_integer(font_at));
        end if;
    end process;

    process (clk)
        variable digit : std_logic_vector(3 downto 0);
    begin
        if rising_edge(clk) then
            if h = 1200 then
                if v + 1 = BY then
                    in_y   <= '1';
                    line_n <= "0000";
                    line_y <= "00000";
                elsif line_y = 19 then
                    line_y <= "00000";
                    line_n <= line_n + 1;
                    if line_n = 14 then in_y <= '0'; end if;
                else
                    line_y <= line_y + 1;
                end if;
            elsif h = 1202 then
                if line_n < 15 and line_y = 0 then held <= value(to_integer(line_n)); end if;
            elsif h = 1204 then
                digits <= held;
                seen   <= '0';
            end if;

            if h = BX + 4 then
                box5 <= in_y;
                col  <= (others => '0');
                px5  <= "0000";
            elsif box5 = '1' then
                px5 <= px5 + 1;
                if px5 = 11 then
                    px5 <= "0000";
                    col <= col + 1;
                    if col = 32 then box5 <= '0'; end if;
                end if;
            end if;

            -- columns 0 to 20 label, 22 to 30 nine digits, then the last digit or a point and it
            digit := digits(39 downto 36);
            if box5 = '1' and px5 = 0 then
                code <= to_unsigned(32, 7);
                if col < LABEL_LEN then
                    code <= to_unsigned(character'pos(
                                LABELS(to_integer(line_n))(to_integer(col) + 1)), 7);
                elsif col >= 22 then
                    if col = 31 and POINT(to_integer(line_n)) = '1' then
                        code <= to_unsigned(character'pos('.'), 7);
                    elsif col < 32 or POINT(to_integer(line_n)) = '1' then
                        if digit /= "0000" or seen = '1' or col >= 31
                                or (col = 30 and POINT(to_integer(line_n)) = '1') then
                            code <= "011" & unsigned(digit);
                            seen <= '1';
                        end if;
                        digits <= digits(35 downto 0) & "0000";
                    end if;
                end if;
            end if;
            px6  <= px5;  px7  <= px6;
            box6 <= box5; box7 <= box6; box8 <= box7; box9 <= box8;
            ink8 <= '0';
            if px7 < 12 then ink8 <= font_q(11 - to_integer(px7)); end if;
            ink9 <= ink8;
        end if;
    end process;

    r <= pr when box9 = '0' else (others => ink9);
    g <= pg when box9 = '0' else (others => ink9);
    b <= pb when box9 = '0' else (others => ink9);
end architecture rtl;
