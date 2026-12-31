-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- ddr3_port.vhd -- the core's port to the board's DDR3 memory (DDRAM_* of "emu"), shared
-- by several readers and writers (doc/TEK4014_DESIGN.md 5.3).
--
-- Clients see 256 MB from $30000000 as 64-bit words, addressed by 25 bits.  Everything
-- is in the clock domain of "clk", which is also DDRAM_CLK.
--
-- Readers.  r_req asks for r_len words (1 to 255) from r_addr on.  All three stay as they
-- are until r_take is high; at the end of that clock the request has been accepted.  The
-- words follow in order: r_valid is high for the reader they belong to, r_word is the
-- number of the word, from 0, and r_last marks the last one.
-- Writers.  w_req writes one word, of which w_be selects the bytes.  At the end of a clock
-- with w_take high the word has been taken, and the next one may be there in the next clock.
--
-- Priority: reader 0, reader 1, ..., writer 0, writer 1, ...  One command at a time, and
-- nothing is started before the last word of a read has arrived.
--
-- Rules of the port that are easy to break, because nothing reports it:
--   * A write is always a single word.  f2sdram_safe_terminator (sys/) counts the clocks in
--     which a longer burst could go on, not its words, so a pause in it would make the
--     terminator end the burst at the wrong place, and block the port until power is off.
--   * Nothing may start while the framework's RESET is on: the terminator drops commands
--     then, though BUSY looks normal, and a read would never be answered.  "ready" is low
--     from the start of RESET until SETTLE clocks after it.  A read that was in progress is
--     forgotten, and what still arrives of it is discarded; the clients must start again.
--   * A reset of the machine does not reach the terminator, so it must not be used here.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ddr3_port is
    generic (
        READERS : positive := 1;
        WRITERS : positive := 1;
        SETTLE  : natural := 65535;             -- clocks, less than 2**23
        TIMEOUT : natural := 5000000            -- clocks, less than 2**23
    );
    port (
        clk     : in  std_logic;
        reset   : in  std_logic;                -- the framework's RESET, synchronized to clk
        long_ok : in  std_logic := '1';         -- 0: reads are split into bursts of 128 words
        ready   : out std_logic;
        stuck   : out std_logic;                -- no progress for TIMEOUT clocks
        -- readers
        r_req   : in  std_logic_vector(READERS-1 downto 0);
        r_addr  : in  std_logic_vector(25*READERS-1 downto 0);
        r_len   : in  std_logic_vector(8*READERS-1 downto 0);
        r_take  : out std_logic_vector(READERS-1 downto 0);
        r_valid : out std_logic_vector(READERS-1 downto 0);
        r_last  : out std_logic;
        r_word  : out std_logic_vector(7 downto 0);
        r_data  : out std_logic_vector(63 downto 0);
        -- writers
        w_req   : in  std_logic_vector(WRITERS-1 downto 0);
        w_addr  : in  std_logic_vector(25*WRITERS-1 downto 0);
        w_data  : in  std_logic_vector(64*WRITERS-1 downto 0);
        w_be    : in  std_logic_vector(8*WRITERS-1 downto 0);
        w_take  : out std_logic_vector(WRITERS-1 downto 0);
        -- for measurements
        waiting : out std_logic;                -- a burst is wanted, its first word is not here
        extra   : out std_logic;                -- a word came that was not asked for
        -- DDRAM_*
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
end entity ddr3_port;

architecture rtl of ddr3_port is
    constant NONE_R : std_logic_vector(READERS-1 downto 0) := (others => '0');
    constant NONE_W : std_logic_vector(WRITERS-1 downto 0) := (others => '0');

    -- the command on the port
    signal rd, we  : std_logic := '0';
    signal addr    : std_logic_vector(24 downto 0) := (others => '0');
    signal burst   : unsigned(7 downto 0) := x"01";
    signal din     : std_logic_vector(63 downto 0) := (others => '0');
    signal be      : std_logic_vector(7 downto 0) := x"FF";
    signal free    : std_logic;                 -- there is none, or it is accepted now

    -- the read in progress
    signal owner   : std_logic_vector(READERS-1 downto 0) := (others => '0');
    signal left    : unsigned(7 downto 0) := x"00";     -- words to come of this burst
    signal more    : unsigned(7 downto 0) := x"00";     -- words to ask for after it
    signal more_at : unsigned(24 downto 0) := (others => '0');
    signal number  : unsigned(7 downto 0) := x"00";
    signal first   : std_logic := '0';          -- its first word has not come

    signal hold    : std_logic := '1';
    signal timer   : unsigned(22 downto 0) := (others => '0');
    signal stuck_r : std_logic := '0';

    signal start   : std_logic;                 -- a client's command can be taken
    signal pick_r  : std_logic_vector(READERS-1 downto 0);
    signal pick_w  : std_logic_vector(WRITERS-1 downto 0);
begin
    free  <= not ((rd or we) and ddr_busy);
    start <= '1' when free = '1' and hold = '0' and left = 0 and more = 0 else '0';

    process (start, r_req, w_req)
        variable found : std_logic;
    begin
        pick_r <= (others => '0');
        pick_w <= (others => '0');
        found := not start;
        for i in 0 to READERS-1 loop
            if found = '0' and r_req(i) = '1' then
                pick_r(i) <= '1';
                found := '1';
            end if;
        end loop;
        for i in 0 to WRITERS-1 loop
            if found = '0' and w_req(i) = '1' then
                pick_w(i) <= '1';
                found := '1';
            end if;
        end loop;
    end process;
    r_take <= pick_r;
    w_take <= pick_w;

    process (clk)
        variable at : unsigned(24 downto 0);
        variable n  : unsigned(7 downto 0);
        variable go : std_logic;
        variable d  : std_logic_vector(63 downto 0);
        variable e  : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clk) then
            r_valid <= (others => '0');
            r_last  <= '0';
            extra   <= '0';
            r_data  <= ddr_dout;
            r_word  <= std_logic_vector(number);

            -- ---- words that arrive ---------------------------------------------------
            if ddr_dout_ready = '1' and hold = '0' then
                if left /= 0 then
                    r_valid <= owner;
                    if left = 1 and more = 0 then r_last <= '1'; end if;
                    left   <= left - 1;
                    number <= number + 1;
                    first  <= '0';
                else
                    extra <= '1';
                end if;
            end if;

            -- ---- the next command -----------------------------------------------------
            if free = '1' then
                rd <= '0';
                we <= '0';
            end if;
            go := '0';
            at := more_at;
            n  := more;
            if free = '1' and hold = '0' and left = 0 and more /= 0 then
                go := '1';
            end if;
            for i in 0 to READERS-1 loop
                if pick_r(i) = '1' then
                    go := '1';
                    at := unsigned(r_addr(25*i+24 downto 25*i));
                    n  := unsigned(r_len(8*i+7 downto 8*i));
                    owner  <= pick_r;
                    number <= x"00";
                end if;
            end loop;
            if go = '1' then
                rd    <= '1';
                be    <= x"FF";
                addr  <= std_logic_vector(at);
                first <= '1';
                if long_ok = '0' and n > 128 then
                    burst   <= to_unsigned(128, 8);
                    left    <= to_unsigned(128, 8);
                    more    <= n - 128;
                    more_at <= at + 128;
                else
                    burst <= n;
                    left  <= n;
                    more  <= x"00";
                end if;
            end if;
            if pick_w /= NONE_W then
                at := (others => '0');
                d  := (others => '0');
                e  := (others => '0');
                for i in 0 to WRITERS-1 loop
                    if pick_w(i) = '1' then
                        at := at or unsigned(w_addr(25*i+24 downto 25*i));
                        d  := d or w_data(64*i+63 downto 64*i);
                        e  := e or w_be(8*i+7 downto 8*i);
                    end if;
                end loop;
                we    <= '1';
                addr  <= std_logic_vector(at);
                burst <= x"01";
                din   <= d;
                be    <= e;
            end if;

            -- ---- RESET, and no answer --------------------------------------------------
            timer <= (others => '0');
            if hold = '1' then
                left  <= x"00";
                more  <= x"00";
                first <= '0';
                if free = '1' then
                    timer <= timer + 1;
                    if timer = SETTLE then
                        hold  <= '0';
                        timer <= (others => '0');
                    end if;
                end if;
            elsif free = '0' or (left /= 0 and ddr_dout_ready = '0') then
                timer <= timer;
                if timer = TIMEOUT then
                    stuck_r <= '1';
                else
                    timer <= timer + 1;
                end if;
            else
                stuck_r <= '0';
            end if;
            if reset = '1' then
                hold    <= '1';
                stuck_r <= '0';
                timer   <= (others => '0');
            end if;
        end if;
    end process;

    ready   <= not hold;
    stuck   <= stuck_r;
    waiting <= '1' when hold = '0'
                        and (first = '1' or (left = 0 and (more /= 0 or r_req /= NONE_R))) else '0';

    ddr_rd       <= rd;
    ddr_we       <= we;
    ddr_burstcnt <= std_logic_vector(burst);
    ddr_addr     <= "0011" & addr;
    ddr_din      <= din;
    ddr_be       <= be;
end architecture rtl;
