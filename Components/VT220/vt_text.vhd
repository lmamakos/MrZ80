-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_text.vhd -- the cells of a vt_core in the board's DDR3 memory (doc/TERMINAL_DDR3_DESIGN.md):
-- a reader and a writer of ddr3_port.
--
-- Memory: 512 rows of 256 cells, a word for each: bits 39:0 are the cell, the others 0.  BASE
-- is the upper part of the word address; below it are the row and the column.
--
-- Writing: a clock with x_we high writes a cell.  It goes into a queue, and from there to the
-- port.  x_room is low when there are fewer than 8 free places left.
--
-- Reading by the executor: it holds x_get high and x_grow at the row it wants, until x_have is
-- high.  From then on x_q is the cell at x_gcol one clock later.  The row is a copy, to which
-- everything that is written to this row goes as well, so it stays right.  The DDR3 is read
-- only if the copy is one of another row, and not before the queue is empty.
-- If something is written while the row is being read, the copy is not used: that happens
-- only when a machine reset has interrupted the executor.
--
-- Reading for the display: a buffer for the even rows of the screen and one for the odd ones.
-- When r_row becomes 0 rows 0 and 1 are read, and when it becomes n, row n + 1.  So r_row must
-- be 0 some time before the first row is shown.  f_map says what is on row f_row of the screen,
-- two clocks later: its size, and the row of the memory.  r_cell is the cell at r_addr one
-- clock after it; r_base and r_size belong to r_row one clock after it.
--
-- While "clean" is low, nothing is read, and the cells are black: the memory contains what was
-- there before.  If the port is stuck, "dead" goes high until a machine reset: then cells
-- are dropped, and nobody has to wait for anything.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_text is
    generic (BASE : std_logic_vector(7 downto 0) := x"02");     -- $30200000
    port (
        clk     : in  std_logic;
        n_reset : in  std_logic;
        wide    : in  std_logic;                        -- rows of 132 cells, not 80
        clean   : in  std_logic;
        dead    : out std_logic;
        -- executor
        x_we    : in  std_logic;
        x_row   : in  unsigned(8 downto 0);
        x_col   : in  unsigned(7 downto 0);
        x_cell  : in  std_logic_vector(39 downto 0);
        x_room  : out std_logic;
        x_get   : in  std_logic;
        x_grow  : in  unsigned(8 downto 0);
        x_have  : out std_logic;
        x_gcol  : in  unsigned(7 downto 0);
        x_q     : out std_logic_vector(39 downto 0);
        -- row map
        f_row   : out unsigned(4 downto 0);
        f_look  : out std_logic;                        -- f_row has just been set
        f_map   : in  unsigned(10 downto 0);            -- size, row
        -- renderer
        r_req   : in  std_logic;
        r_addr  : in  unsigned(12 downto 0);
        r_cell  : out std_logic_vector(39 downto 0);
        r_row   : in  unsigned(4 downto 0);
        r_base  : out unsigned(12 downto 0);
        r_size  : out std_logic_vector(1 downto 0);
        late    : out std_logic;                        -- a cell of a row that was not here in time
        -- ddr3_port
        m_ready : in  std_logic;
        m_stuck : in  std_logic;
        m_rreq  : out std_logic;
        m_raddr : out std_logic_vector(24 downto 0);
        m_rlen  : out std_logic_vector(7 downto 0);
        m_rtake : in  std_logic;
        m_valid : in  std_logic;
        m_last  : in  std_logic;
        m_word  : in  std_logic_vector(7 downto 0);
        m_rdata : in  std_logic_vector(39 downto 0);
        m_wreq  : out std_logic;
        m_waddr : out std_logic_vector(24 downto 0);
        m_wdata : out std_logic_vector(39 downto 0);
        m_wtake : in  std_logic
    );
end entity vt_text;

architecture rtl of vt_text is
    attribute ramstyle : string;
    subtype cell_t is std_logic_vector(39 downto 0);

    signal dead_r  : std_logic := '0';

    -- ---- the queue, and the word that is offered to the port ------------------------------
    type queue_t is array (0 to 31) of std_logic_vector(56 downto 0);
    signal queue   : queue_t := (others => (others => '0'));
    attribute ramstyle of queue : signal is "MLAB, no_rw_check";
    signal q_in, q_out : unsigned(5 downto 0) := (others => '0');
    signal head    : std_logic_vector(56 downto 0) := (others => '0');
    signal head_v  : std_logic := '0';
    signal room    : std_logic := '0';
    signal empty   : std_logic;

    -- ---- reading ---------------------------------------------------------------------------
    type state_t is (T_IDLE, T_MAP1, T_MAP2, T_GET, T_REQ, T_FILL);
    signal st      : state_t := T_IDLE;
    signal edit    : std_logic := '0';                  -- for the executor, not the display
    signal slot    : natural range 0 to 1 := 0;         -- for the display: buffer
    signal row     : unsigned(8 downto 0) := (others => '0');
    signal len     : std_logic_vector(7 downto 0) := x"50";

    -- the copy of a row
    type copy_t is array (0 to 255) of cell_t;
    signal copy    : copy_t := (others => (others => '0'));
    attribute ramstyle of copy : signal is "M10K, no_rw_check";
    signal tag     : unsigned(8 downto 0) := (others => '0');       -- its row
    signal tag_ok  : std_logic := '0';
    signal spoiled : std_logic := '0';
    signal have    : std_logic;
    signal filling : std_logic;
    signal c_we    : std_logic;
    signal c_addr  : unsigned(7 downto 0);
    signal c_data  : cell_t;

    -- the two rows for the display
    type lines_t is array (0 to 511) of cell_t;
    signal lines   : lines_t := (others => (others => '0'));
    attribute ramstyle of lines : signal is "M10K, no_rw_check";
    signal line_we : std_logic;
    signal line_q  : cell_t := (others => '0');
    type rows_t is array (0 to 1) of unsigned(4 downto 0);
    type sizes_t is array (0 to 1) of std_logic_vector(1 downto 0);
    signal want    : rows_t := (others => (others => '0'));         -- rows of the screen that are wanted,
    signal due     : std_logic_vector(0 to 1) := "00";              -- ... and not asked for yet
    signal holds   : rows_t := (others => (others => '0'));         -- what is there,
    signal whole   : std_logic_vector(0 to 1) := "00";              -- ... from the first to the last cell
    signal seen    : std_logic_vector(0 to 1) := "00";              -- something is there
    signal size    : sizes_t := (others => "00");
    signal f_row_r : unsigned(4 downto 0) := (others => '0');
    signal r_row_q : unsigned(4 downto 0) := (others => '1');
    signal black   : std_logic := '1';

    function index(b : std_logic) return natural is
    begin
        if b = '1' then return 1; else return 0; end if;
    end function;
begin
    dead <= dead_r;
    process (clk)
    begin
        if rising_edge(clk) then
            if m_stuck = '1' then
                dead_r <= '1';
            elsif n_reset = '0' then
                dead_r <= '0';
            end if;
        end if;
    end process;

    -- ---- writing -----------------------------------------------------------------------------
    process (clk)
        variable used : unsigned(5 downto 0);
    begin
        if rising_edge(clk) then
            if x_we = '1' then
                queue(to_integer(q_in(4 downto 0))) <= std_logic_vector(x_row) & std_logic_vector(x_col) & x_cell;
                q_in <= q_in + 1;
            end if;
            if m_wtake = '1' then head_v <= '0'; end if;
            if q_in /= q_out and (head_v = '0' or m_wtake = '1') then
                head   <= queue(to_integer(q_out(4 downto 0)));
                head_v <= '1';
                q_out  <= q_out + 1;
            end if;
            used := q_in - q_out;
            room <= '0';
            if used < 24 then room <= '1'; end if;
            if dead_r = '1' then
                q_in   <= (others => '0');
                q_out  <= (others => '0');
                head_v <= '0';
            end if;
        end if;
    end process;
    x_room  <= room or dead_r;
    empty   <= '1' when q_in = q_out and head_v = '0' and x_we = '0' else '0';
    m_wreq  <= head_v and not dead_r;
    m_waddr <= BASE & head(56 downto 40);
    m_wdata <= head(39 downto 0);

    -- ---- the copy ------------------------------------------------------------------------------
    filling <= edit when st = T_FILL else '0';
    c_we    <= m_valid when filling = '1' else
               '1' when x_we = '1' and tag_ok = '1' and x_row = tag else '0';
    c_addr  <= unsigned(m_word) when filling = '1' else x_col;
    c_data  <= m_rdata when filling = '1' else x_cell;
    process (clk)
    begin
        if rising_edge(clk) then
            if c_we = '1' then
                copy(to_integer(c_addr)) <= c_data;
            end if;
            x_q <= copy(to_integer(x_gcol));
        end if;
    end process;
    have   <= '1' when tag_ok = '1' and tag = x_grow else '0';
    x_have <= have or dead_r;

    -- ---- the rows for the display -----------------------------------------------------------------
    line_we <= m_valid and not edit when st = T_FILL else '0';
    process (clk)
    begin
        if rising_edge(clk) then
            if line_we = '1' then
                lines(slot * 256 + to_integer(unsigned(m_word))) <= m_rdata;
            end if;
            line_q <= lines(to_integer(r_addr(8 downto 0)));
        end if;
    end process;
    r_cell <= (others => '0') when black = '1' else line_q;
    f_row  <= f_row_r;

    process (clk)
        variable s : natural range 0 to 1;
    begin
        if rising_edge(clk) then
            s := index(r_row(0));
            r_base <= "0000" & r_row(0) & x"00";
            r_size <= size(s);
            black  <= dead_r or not clean or not seen(index(r_addr(8)));
            late   <= '0';
            if r_req = '1' and clean = '1' and dead_r = '0' and seen(s) = '1'
               and (whole(s) = '0' or holds(s) /= r_row) then
                late <= '1';
            end if;
        end if;
    end process;

    -- ---- reading: one row at a time ----------------------------------------------------------------
    process (clk)
        variable s : natural range 0 to 1;
    begin
        if rising_edge(clk) then
            if x_we = '1' then spoiled <= '1'; end if;
            case st is
            when T_IDLE =>
                len <= x"50";
                if wide = '1' then len <= x"84"; end if;
                if dead_r = '1' or m_ready = '0' then
                    null;
                elsif clean = '1' and due /= "00" then
                    s := 0;
                    if due(0) = '0' then s := 1; end if;
                    slot     <= s;
                    f_row_r  <= want(s);
                    due(s)   <= '0';
                    whole(s) <= '0';
                    edit     <= '0';
                    st       <= T_MAP1;
                elsif x_get = '1' and have = '0' and empty = '1' then
                    row      <= x_grow;
                    tag      <= x_grow;
                    tag_ok   <= '0';
                    spoiled  <= '0';
                    edit     <= '1';
                    st       <= T_REQ;
                end if;
            when T_MAP1 => st <= T_MAP2;                -- f_row, f_look -> f_map
            when T_MAP2 => st <= T_GET;
            when T_GET =>
                row        <= f_map(8 downto 0);
                size(slot) <= std_logic_vector(f_map(10 downto 9));
                st         <= T_REQ;
            when T_REQ =>
                if m_rtake = '1' then
                    st <= T_FILL;
                elsif dead_r = '1' then
                    st <= T_IDLE;
                end if;
            when T_FILL =>
                if m_valid = '1' and m_last = '1' then
                    st <= T_IDLE;
                    if edit = '1' then
                        tag_ok <= not spoiled and not x_we;
                    else
                        whole(slot) <= '1';
                        seen(slot)  <= '1';
                        holds(slot) <= f_row_r;
                    end if;
                end if;
            end case;

            r_row_q <= r_row;
            if r_row /= r_row_q then
                if r_row = 0 then
                    want <= ("00000", "00001");
                    due  <= "11";
                else
                    s := index(not r_row(0));
                    want(s) <= r_row + 1;
                    due(s)  <= '1';
                end if;
            end if;

            if clean = '0' or dead_r = '1' then
                seen <= "00";
            end if;
            if dead_r = '1' then tag_ok <= '0'; end if;
            if m_ready = '0' then                       -- the port has forgotten what was asked for
                st     <= T_IDLE;
                seen   <= "00";
                tag_ok <= '0';
            end if;
        end if;
    end process;
    f_look  <= '1' when st = T_MAP1 else '0';
    m_rreq  <= '1' when st = T_REQ and dead_r = '0' else '0';
    m_raddr <= BASE & std_logic_vector(row) & x"00";
    m_rlen  <= len;
end architecture rtl;
