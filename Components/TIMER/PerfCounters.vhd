-- ============================================================================
-- PerfCounters.vhd - performance counters: twelve 64-bit counts of what the
--                    Z-80 does, read through one I/O port.
-- ----------------------------------------------------------------------------
-- Write a command (io_cs with io_wr_n low):
--   bit 0  LATCH: copy all counters, at the same instant, to the latches, and
--          start reading at the first byte
--   bit 1  RESET: all counters to zero. With LATCH in the same write, the latches
--          get the counts up to that instant and no event is lost in between.
--   others ignored; write 0
-- Read: the next latched byte: twelve counters of 8 bytes in this order, each
-- with its least significant byte first, then zeros.
--
--    0  cache read hits          6  I/O input operations
--    1  cache read misses        7  I/O output operations
--    2  cache write hits         8  wait T-states (part of 4)
--    3  cache write misses       9  clk periods (50 MHz) in the T-states of 4
--    4  T-states                10  M1 cycles: opcode fetches, prefixes and
--    5  instructions                those of a halted CPU included
--                               11  interrupts accepted
--
-- Counted is what the CPU does of its own: not while it is in reset, parked
-- (busak_n low: the SSP's bus cycles are not the CPU's), executing the jump of the
-- reset-vector trampoline or a settle step (skip), and not the JR $ that ssp_bp
-- puts in place of an instruction with an execute breakpoint. The first T-state of
-- that JR is over before ssp_bp knows, so T-states are counted one T-state late.
--
-- MONOTONIC: only the configuration of the FPGA and a RESET command
-- clear the counters; there is deliberately no reset input for them.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity PerfCounters is
    port (
        clk       : in  std_logic;
        -- the CPU
        rst_n     : in  std_logic;                      -- T80 reset
        cen       : in  std_logic;                      -- a T-state ends on this clk edge
        waiting   : in  std_logic;                      -- ... and it is a wait state
        busak_n   : in  std_logic;
        skip      : in  std_logic;                      -- trampoline or settle step
        injecting : in  std_logic;                      -- ssp_bp: JR $ in progress
        istart    : in  std_logic;                      -- ssp_bp: 1 clk per instruction
        m1_n, mreq_n, iorq_n, rd_n, wr_n : in std_logic;-- the T80's own strobes
        -- 1 clk each: write miss, write hit, read miss, read hit
        cache_ev  : in  std_logic_vector(3 downto 0);
        -- the port
        io_cs     : in  std_logic;
        io_wr_n   : in  std_logic;
        io_rd_n   : in  std_logic;
        din       : in  std_logic_vector(7 downto 0);
        dout      : out std_logic_vector(7 downto 0)
    );
end PerfCounters;

architecture rtl of PerfCounters is

    constant N : natural := 12;
    type cnt_t is array (0 to N-1) of unsigned(63 downto 0);
    signal cnt, lat   : cnt_t := (others => (others => '0'));

    -- what to add at the next clk edge
    signal inc        : std_logic_vector(N-1 downto 0) := (others => '0');  -- 9 unused
    signal inc_clk    : unsigned(7 downto 0) := (others => '0');

    signal hold       : std_logic := '0';               -- the JR $ is still running
    signal own, jr    : std_logic;
    signal t_len      : unsigned(7 downto 0) := x"01";  -- clk edges in this T-state
    signal p_v, p_w   : std_logic := '0';               -- the last T-state: count it, waited
    signal p_len      : unsigned(7 downto 0) := (others => '0');

    -- strobes: M1 fetch, interrupt acknowledge, I/O in, I/O out
    signal stb, stb_q : std_logic_vector(3 downto 0) := (others => '0');

    signal wr_q, rd_q : std_logic_vector(1 downto 0) := "00";
    signal cmd        : std_logic_vector(1 downto 0) := "00";
    signal ptr        : unsigned(6 downto 0) := (others => '0');
    signal q          : std_logic_vector(7 downto 0) := (others => '0');

begin

    own <= rst_n and busak_n and not skip;
    -- the injected jump, from the clk after its opcode strobe until the CPU
    -- parks. Should it not park, the next instruction it starts counts again.
    jr  <= injecting or (hold and not istart);

    events : process (clk)
        variable ev : std_logic_vector(3 downto 0);
        variable go : std_logic;
    begin
        if rising_edge(clk) then
            if rst_n = '0' or busak_n = '0' then
                hold <= '0';
            else
                hold <= jr;
            end if;

            stb(0) <= busak_n and not (m1_n or mreq_n or rd_n);
            stb(1) <= busak_n and not (m1_n or iorq_n);
            stb(2) <= busak_n and not (iorq_n or rd_n);
            stb(3) <= busak_n and not (iorq_n or wr_n);
            stb_q  <= stb;
            ev     := stb and not stb_q;

            go := own and not jr;
            inc <= (others => '0');
            if go = '1' then
                inc(3 downto 0) <= cache_ev;
                inc(5)  <= istart;
                inc(10) <= ev(0);
                inc(11) <= ev(1);
                inc(6)  <= ev(2);
                inc(7)  <= ev(3);
            end if;

            -- a T-state is counted at the end of the next one
            inc_clk <= (others => '0');
            t_len   <= t_len + 1;
            if cen = '1' then
                t_len <= x"01";
                p_v   <= go;
                p_w   <= waiting;
                p_len <= t_len;
                if p_v = '1' and jr = '0' then
                    inc(4)  <= '1';
                    inc(8)  <= p_w;
                    inc_clk <= p_len;
                end if;
            end if;
            if rst_n = '0' then
                p_v <= '0';
            end if;
        end if;
    end process;

    counters : process (clk)
        variable base : unsigned(63 downto 0);
    begin
        if rising_edge(clk) then
            for i in 0 to N-1 loop
                if cmd(1) = '1' then base := (others => '0'); else base := cnt(i); end if;
                if i = 9 then
                    cnt(i) <= base + inc_clk;
                elsif inc(i) = '1' then
                    cnt(i) <= base + 1;
                else
                    cnt(i) <= base;
                end if;
                if cmd(0) = '1' then
                    lat(i) <= cnt(i);
                end if;
            end loop;
        end if;
    end process;

    -- one command per write, in the second clk of its strobe; one step of the
    -- read pointer when a read is over
    port_io : process (clk)
        variable w : unsigned(63 downto 0);
    begin
        if rising_edge(clk) then
            wr_q <= wr_q(0) & (io_cs and not io_wr_n);
            rd_q <= rd_q(0) & (io_cs and not io_rd_n);
            cmd  <= "00";
            if wr_q = "01" then
                cmd <= din(1 downto 0);
            end if;
            if cmd(0) = '1' then
                ptr <= (others => '0');
            elsif rd_q = "10" and ptr < 8*N then
                ptr <= ptr + 1;
            end if;

            if ptr < 8*N then
                w := lat(to_integer(ptr(6 downto 3)));
                q <= std_logic_vector(w(8*to_integer(ptr(2 downto 0)) + 7 downto
                                        8*to_integer(ptr(2 downto 0))));
            else
                q <= (others => '0');
            end if;
        end if;
    end process;
    dout <= q;

end rtl;
