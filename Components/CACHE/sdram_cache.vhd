-- sdram_cache.vhd - the storage of a small direct-mapped cache for SDRAM:
-- tags, valid bits and data, the comparison, and clearing. The state machine that
-- uses it is the SDRAM client in MicrocomputerZ80CPM.vhd.
--
-- Physical addresses, lines of 4 bytes (what the SDRAM controller delivers for
-- one read), 2**INDEX_BITS lines. Write-through: SDRAM always has the
-- current data, so a line can be dropped at any time.
--
-- Look-up: the RAMs read the line of rd_addr on every clk edge. The user
-- latches the same address into lk_addr on that edge; in the clk that
-- follows, hit and q are valid for lk_addr.
--   upd   in that clk writes upd_data to the byte if it is a hit (CPU write)
--   fill  writes the whole line of lk_addr, at any later time
-- A line written on one edge is seen by look-ups from the next edge on.
--
-- enable = '0' turns the cache off at once: no hits, nothing is written. When it
-- comes back, all lines are cleared first (2**INDEX_BITS clk), so
-- anything may write to SDRAM behind the cache's back while enable is low.

library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity sdram_cache is
    generic (
        ADDR_BITS  : natural := 27;
        INDEX_BITS : natural := 11          -- 2048 lines = 8 KB
    );
    port (
        clk       : in  std_logic;
        enable    : in  std_logic;
        active    : out std_logic;          -- cleared and in use
        rd_addr   : in  std_logic_vector(ADDR_BITS-1 downto 0);
        lk_addr   : in  std_logic_vector(ADDR_BITS-1 downto 0);
        hit       : out std_logic;
        q         : out std_logic_vector(7 downto 0);
        upd       : in  std_logic;
        upd_data  : in  std_logic_vector(7 downto 0);
        fill      : in  std_logic;
        fill_data : in  std_logic_vector(31 downto 0)   -- byte 0 in bits 7:0
    );
end entity;

architecture rtl of sdram_cache is
    constant LINES    : natural := 2**INDEX_BITS;
    constant TAG_BITS : natural := ADDR_BITS - INDEX_BITS - 2;

    -- valid & tag
    type tag_ram_t  is array (0 to LINES-1) of std_logic_vector(TAG_BITS downto 0);
    type byte_ram_t is array (0 to LINES-1) of std_logic_vector(7 downto 0);
    signal tags : tag_ram_t;
    signal d0, d1, d2, d3 : byte_ram_t;
    -- a line is never looked up on the edge that writes it
    attribute ramstyle : string;
    attribute ramstyle of tags : signal is "M10K, no_rw_check";
    attribute ramstyle of d0   : signal is "M10K, no_rw_check";
    attribute ramstyle of d1   : signal is "M10K, no_rw_check";
    attribute ramstyle of d2   : signal is "M10K, no_rw_check";
    attribute ramstyle of d3   : signal is "M10K, no_rw_check";

    signal tag_q    : std_logic_vector(TAG_BITS downto 0) := (others => '0');
    signal q0, q1, q2, q3 : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_idx, wr_idx : natural range 0 to LINES-1;
    signal tag_we   : std_logic;
    signal tag_d    : std_logic_vector(TAG_BITS downto 0);
    signal we       : std_logic_vector(3 downto 0);
    signal wdata    : std_logic_vector(31 downto 0);
    signal hit_i    : std_logic;
    signal active_r : std_logic := '0';
    signal on_i     : std_logic;
    signal sweep    : unsigned(INDEX_BITS-1 downto 0) := (others => '0');
begin

    on_i   <= active_r and enable;
    active <= on_i;

    rd_idx <= to_integer(unsigned(rd_addr(INDEX_BITS+1 downto 2)));
    hit_i  <= '1' when on_i = '1' and
                       tag_q = '1' & lk_addr(ADDR_BITS-1 downto INDEX_BITS+2) else '0';
    hit    <= hit_i;
    with lk_addr(1 downto 0) select
        q <= q0 when "00", q1 when "01", q2 when "10", q3 when others;

    wr_idx <= to_integer(unsigned(lk_addr(INDEX_BITS+1 downto 2))) when active_r = '1'
              else to_integer(sweep);
    tag_we <= (fill and on_i) or not active_r;
    tag_d  <= '1' & lk_addr(ADDR_BITS-1 downto INDEX_BITS+2) when active_r = '1'
              else (others => '0');
    wdata  <= fill_data when fill = '1'
              else upd_data & upd_data & upd_data & upd_data;

    process (fill, upd, hit_i, on_i, lk_addr)
    begin
        we <= (others => fill and on_i);
        if upd = '1' and hit_i = '1' then
            we(to_integer(unsigned(lk_addr(1 downto 0)))) <= '1';
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if tag_we = '1' then tags(wr_idx) <= tag_d; end if;
            if we(0) = '1' then d0(wr_idx) <= wdata(7 downto 0);   end if;
            if we(1) = '1' then d1(wr_idx) <= wdata(15 downto 8);  end if;
            if we(2) = '1' then d2(wr_idx) <= wdata(23 downto 16); end if;
            if we(3) = '1' then d3(wr_idx) <= wdata(31 downto 24); end if;
            tag_q <= tags(rd_idx);
            q0 <= d0(rd_idx);  q1 <= d1(rd_idx);
            q2 <= d2(rd_idx);  q3 <= d3(rd_idx);

            if enable = '0' then
                active_r <= '0';
                sweep    <= (others => '0');
            elsif active_r = '0' then
                sweep <= sweep + 1;
                if sweep = LINES-1 then
                    active_r <= '1';
                end if;
            end if;
        end if;
    end process;

end architecture;
