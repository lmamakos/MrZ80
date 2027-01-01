-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_mem.vhd -- changes the 4014's picture in DDR3: erases it, writes the words that
-- tek_draw has gathered, and ages it (doc/TEK4014_DESIGN.md 4.1, 4.2).  A reader and a writer
-- of ddr3_port.
--
-- A dot is a byte: 00 dark, 01 stored; 1sssssss stored, and 01ssssss written through, both
-- struck in frame s.  "now" is the number of this frame.  Because the numbers repeat, 26 rows
-- are read in every frame (from "tick" on), and in them stored dots of 64 frames or more
-- become 01, and written-through ones of 32 or more 00.
--
-- A word that is written through (m_thru) is read first: its stored dots stay stored, and are
-- struck again.
--
-- One thing at a time: an erase, a word of tek_draw, or 32 words that are being aged.  So
-- nothing can change between their read and their write.  Words that are written through and
-- aging take turns.
--
-- "keep" is low while the picture's memory must not be touched: before its first use.  "off"
-- drops everything at once, for a memory that does not answer.  "ready" is ddr3_port's.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_mem is
    port (
        clk     : in  std_logic;
        off     : in  std_logic;
        ready   : in  std_logic;
        keep    : in  std_logic;
        tick    : in  std_logic;
        now     : in  unsigned(6 downto 0);
        -- tek_flash
        m_erase : in  std_logic;
        m_empty : out std_logic;                                -- all has been erased
        -- tek_draw
        m_valid : in  std_logic;
        m_row   : in  unsigned(9 downto 0);
        m_word  : in  unsigned(7 downto 0);
        m_be    : in  std_logic_vector(7 downto 0);
        m_thru  : in  std_logic;
        m_ready : out std_logic;
        -- ddr3_port
        r_req   : out std_logic;
        r_addr  : out std_logic_vector(24 downto 0);
        r_len   : out std_logic_vector(7 downto 0);
        r_take  : in  std_logic;
        r_valid : in  std_logic;
        r_last  : in  std_logic;
        r_word  : in  std_logic_vector(7 downto 0);
        r_data  : in  std_logic_vector(63 downto 0);
        w_req   : out std_logic;
        w_addr  : out std_logic_vector(24 downto 0);
        w_data  : out std_logic_vector(63 downto 0);
        w_be    : out std_logic_vector(7 downto 0);
        w_take  : in  std_logic
    );
end entity tek_mem;

architecture rtl of tek_mem is
    constant ROWS   : natural := 780;
    constant WORDS  : natural := 130;
    constant AT_ONCE : natural := 26;                           -- rows aged in a frame

    -- erasing
    signal row    : unsigned(9 downto 0) := (others => '0');
    signal word   : unsigned(7 downto 0) := (others => '0');
    signal empty  : std_logic := '0';
    signal erase  : std_logic;

    -- aging
    type state_t is (A_IDLE, A_READ, A_FILL, A_GET, A_PUT, T_READ, T_FILL, T_PUT);
    signal st     : state_t := A_IDLE;
    signal todo   : natural range 0 to AT_ONCE := 0;            -- rows still to come in this frame
    signal a_row  : unsigned(9 downto 0) := (others => '0');
    signal part   : unsigned(2 downto 0) := "000";              -- 32 words of it, the last one 2
    signal n      : unsigned(4 downto 0) := "00000";
    signal any    : std_logic := '0';                           -- something must be written
    signal last   : std_logic_vector(4 downto 0);

    -- for each byte of a word: it changes; it stays stored
    type notes_t is array (0 to 31) of std_logic_vector(15 downto 0);
    signal notes  : notes_t := (others => (others => '0'));
    attribute ramstyle : string;
    attribute ramstyle of notes : signal is "MLAB, no_rw_check";
    signal note, q : std_logic_vector(15 downto 0) := (others => '0');
    signal put    : std_logic;

    -- writing through
    signal thru   : std_logic;                                  -- there is a word
    signal turn   : std_logic := '0';                           -- it goes before aging
    signal hold, hold_q : std_logic_vector(7 downto 0) := (others => '0');      -- its stored dots
begin
    -- ---- what becomes of the bytes that are read --------------------------------------------
    process (r_data, now)
        variable d   : std_logic_vector(7 downto 0);
        variable age : unsigned(6 downto 0);
    begin
        for i in 0 to 7 loop
            d   := r_data(8*i+7 downto 8*i);
            age := now - unsigned(d(6 downto 0));
            note(i)   <= (d(7) and age(6)) or (not d(7) and d(6) and age(5));
            note(8+i) <= d(7);
            hold(i)   <= d(7) or (d(0) and not d(6));
        end loop;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if r_valid = '1' and st = A_FILL then
                notes(to_integer(unsigned(r_word(4 downto 0)))) <= note;
            end if;
            q <= notes(to_integer(n));
        end if;
    end process;
    put <= '1' when st = A_PUT and q(7 downto 0) /= x"00" else '0';
    last <= "00001" when part = 4 else "11111";
    thru <= m_valid and m_thru and not m_erase;

    process (clk)
    begin
        if rising_edge(clk) then
            case st is
            when A_IDLE =>
                any <= '0';
                n   <= (others => '0');
                if thru = '1' and (turn = '1' or todo = 0) then
                    st   <= T_READ;
                    turn <= '0';
                elsif todo /= 0 and erase = '0' then
                    st   <= A_READ;
                    turn <= '1';
                end if;
            when A_READ =>
                if r_take = '1' then st <= A_FILL; end if;
            when A_FILL =>
                if r_valid = '1' then
                    if note(7 downto 0) /= x"00" then any <= '1'; end if;
                    if r_last = '1' then st <= A_GET; end if;
                end if;
            when A_GET =>
                st <= A_PUT;                                    -- q is word n in the next clock
            when A_PUT =>
                if any = '0' or (n = unsigned(last) and (put = '0' or w_take = '1')) then
                    st   <= A_IDLE;
                    part <= part + 1;
                    if part = 4 then
                        part  <= "000";
                        a_row <= a_row + 1;
                        if a_row = ROWS - 1 then a_row <= (others => '0'); end if;
                        if todo /= 0 then todo <= todo - 1; end if;
                    end if;
                elsif put = '0' or w_take = '1' then
                    n  <= n + 1;
                    st <= A_GET;
                end if;
            when T_READ =>
                if r_take = '1' then st <= T_FILL; end if;
            when T_FILL =>
                hold_q <= hold;
                if r_valid = '1' then st <= T_PUT; end if;
            when T_PUT =>
                if w_take = '1' or m_valid = '0' then st <= A_IDLE; end if;
            end case;
            if tick = '1' then todo <= AT_ONCE; end if;
            if keep = '0' then todo <= 0; end if;
            if ready = '0' or off = '1' then st <= A_IDLE; end if;
        end if;
    end process;
    r_req  <= '1' when st = A_READ or st = T_READ else '0';
    r_addr <= "0000000" & std_logic_vector(m_row) & std_logic_vector(m_word) when st = T_READ else
              "0000000" & std_logic_vector(a_row) & std_logic_vector(part) & "00000";
    r_len  <= x"01" when st = T_READ else x"02" when part = 4 else x"20";

    -- ---- erasing ------------------------------------------------------------------------------
    process (clk)
    begin
        if rising_edge(clk) then
            if m_erase = '0' then
                row   <= (others => '0');
                word  <= (others => '0');
                empty <= '0';
            elsif w_take = '1' and erase = '1' then
                word <= word + 1;
                if word = WORDS - 1 then
                    word <= (others => '0');
                    row  <= row + 1;
                    if row = ROWS - 1 then empty <= '1'; end if;
                end if;
            end if;
        end if;
    end process;
    erase   <= m_erase and not empty when st = A_IDLE else '0';
    m_empty <= off or empty;

    -- ---- the writer -----------------------------------------------------------------------------
    m_ready <= off or (w_take and m_valid) when (st = A_IDLE and m_erase = '0') or st = T_PUT else off;
    process (st, put, q, a_row, part, n, m_erase, erase, row, word, m_valid, m_row, m_word, m_be, m_thru, hold_q, now, off)
    begin
        if st = T_READ or st = T_FILL or st = T_PUT then
            w_req  <= '0';
            if st = T_PUT then w_req <= m_valid and not off; end if;
            w_addr <= "0000000" & std_logic_vector(m_row) & std_logic_vector(m_word);
            w_be   <= m_be;
            for i in 0 to 7 loop
                w_data(8*i+7 downto 8*i) <= "01" & std_logic_vector(now(5 downto 0));
                if hold_q(i) = '1' then w_data(8*i+7 downto 8*i) <= '1' & std_logic_vector(now); end if;
            end loop;
        elsif st /= A_IDLE then
            w_req  <= put and not off;
            w_addr <= "0000000" & std_logic_vector(a_row) & std_logic_vector(part) & std_logic_vector(n);
            w_be   <= q(7 downto 0);
            w_data <= (others => '0');
            for i in 0 to 7 loop w_data(8*i) <= q(8+i); end loop;
        elsif m_erase = '1' then
            w_req  <= erase and not off;
            w_addr <= "0000000" & std_logic_vector(row) & std_logic_vector(word);
            w_be   <= x"FF";
            w_data <= (others => '0');
        else
            w_req  <= m_valid and not m_thru and not off;
            w_addr <= "0000000" & std_logic_vector(m_row) & std_logic_vector(m_word);
            w_be   <= m_be;
            for i in 0 to 7 loop w_data(8*i+7 downto 8*i) <= '1' & std_logic_vector(now); end loop;
        end if;
    end process;
end architecture rtl;
