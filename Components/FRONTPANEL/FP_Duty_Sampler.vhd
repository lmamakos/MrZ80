-- =====================================================================
-- FP_Duty_Sampler
--
-- Continuous duty-cycle sampler for the front-panel capture chain.
--
-- The capture-chain segments (Transparent/Universal/Strobe_Capture_Chain)
-- are unchanged: they still take a parallel snapshot on `latch` and shift
-- it out MSB-first on `shift_en`. What changes is how often that happens.
-- Instead of one snapshot per LED refresh frame, this entity runs the
-- latch + shift sequence back to back, forever: one PASS is
--
--     latch, settle, CHAIN_BITS shifts, 0..2**JITTER_BITS-1 idle clocks
--
-- (CHAIN_BITS + 2 clocks plus jitter: ~386 clk = 7.7 us for the shipped
-- 384-bit chain, i.e. every signal is sampled at ~130 kHz, all of them at
-- the same instant of each pass).
--
-- Each bit arriving from the chain is added into a per-chain-position
-- accumulator held in block RAM (a read-modify-write, one bit per clock,
-- pipelined: the read of position i+1 overlaps the write of position i).
-- The accumulators form a WINDOW that ends at the first pass boundary
-- after a `refresh_tick`: the two RAM banks then swap, so the renderer
-- reads a frozen, complete window (bank `not wb`) while the next window
-- accumulates in the other one. `frame_go` pulses on every swap, and
-- `n_passes` holds the number of passes in the frozen window, so
--
--     duty(position) = rd_count / n_passes
--
-- Each accumulator word also stores the bit of the LAST pass of the
-- window (`rd_last`): that is exactly the single snapshot the panel used
-- to take once per frame, and the renderer's "snapshot" lamp model
-- displays it.
--
-- No clear sweep: the first pass of a window writes `count = bit` instead
-- of adding. A window longer than 2**ACC_W - 1 passes stops accumulating
-- at that count (n_passes saturates with it, so the duty stays right for
-- the part of the window that was counted); the last-pass bit keeps
-- updating. With ACC_W = 12 that is ~31 ms of the shipped chain, more
-- than two 75 Hz frames.
--
-- Anti-aliasing: a pass is 386 clk, and 386 = 1 (mod 5), so the sample
-- instant already walks across the Z-80's 5-clk T-states. A program loop
-- of about one pass length (77 T-states) could still phase-lock with
-- the sampling and beat slowly; JITTER_BITS adds a pseudo-random
-- 0..2**JITTER_BITS-1 idle clocks between passes (16-bit LFSR) to break
-- that lock. 0 disables it.
--
-- Bit order / handshake: identical to the snapshot the old Master
-- Controller took -- the first bit sampled after a latch is chain
-- position 0 (the MSB of the segment nearest the subsystem), so a map
-- entry and an accumulator index are the same number.
--
-- RAM: two banks of 2**IDX_W words of ACC_W+1 bits (2 x 512 x 13 for a
-- 384-bit chain: two M10Ks). Each bank is a simple dual-port RAM: its
-- read port belongs to the sampler while it is the write bank and to
-- the renderer while it is frozen; the write port is the sampler's.
-- The sampler never reads and writes the same address on one clock.
--
-- Single clock domain, synchronous to the capture chains.
-- =====================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity FP_Duty_Sampler is
    generic (
        CHAIN_BITS  : integer range 1 to 1024 := 256;
        ACC_W       : integer range 4 to 16   := 12;  -- accumulator width
        JITTER_BITS : integer range 0 to 4    := 2    -- 0 = no jitter
    );
    port (
        clk          : in  std_logic;
        reset        : in  std_logic;
        -- Window boundary: the window ends at the next pass boundary.
        refresh_tick : in  std_logic;

        -- Capture-chain handshake (to every segment).
        latch        : out std_logic;
        shift_en     : out std_logic;
        chain_in     : in  std_logic;

        -- One-clk pulse: a window has just been frozen (banks swapped).
        frame_go     : out std_logic;
        -- Passes accumulated in the frozen window (0 only before the
        -- first window has completed).
        n_passes     : out unsigned(ACC_W-1 downto 0);

        -- Renderer read port into the frozen window. rd_count/rd_last
        -- are valid one clk after rd_idx is presented.
        rd_idx       : in  unsigned(9 downto 0);
        rd_count     : out unsigned(ACC_W-1 downto 0);
        rd_last      : out std_logic
    );
end entity;

architecture rtl of FP_Duty_Sampler is
    function clog2(n : integer) return integer is
        variable r : integer := 1;
    begin
        while 2**r < n loop r := r + 1; end loop;
        return r;
    end function;

    constant IDX_W : integer := clog2(CHAIN_BITS);
    constant DEPTH : integer := 2**IDX_W;
    constant MAXP  : integer := 2**ACC_W - 1;

    -- word = last-pass bit (ACC_W) & count (ACC_W-1 downto 0)
    type acc_mem_t is array (0 to DEPTH-1) of std_logic_vector(ACC_W downto 0);
    signal bank0, bank1 : acc_mem_t;
    attribute ramstyle : string;
    attribute ramstyle of bank0 : signal is "M10K, no_rw_check";
    attribute ramstyle of bank1 : signal is "M10K, no_rw_check";

    signal q0, q1           : std_logic_vector(ACC_W downto 0);
    signal raddr0, raddr1   : unsigned(IDX_W-1 downto 0);
    signal r_idx            : unsigned(IDX_W-1 downto 0);
    signal wb               : std_logic := '0';   -- bank being written

    -- write stage
    signal we               : std_logic := '0';
    signal wbank            : std_logic := '0';
    signal waddr            : unsigned(IDX_W-1 downto 0) := (others => '0');
    signal wdata            : std_logic_vector(ACC_W downto 0) := (others => '0');

    -- pipeline register between the read and the write of one bit
    signal p_v, p_bit, p_bank, p_first, p_acc : std_logic := '0';
    signal p_idx            : unsigned(IDX_W-1 downto 0) := (others => '0');

    type st_t is (S_LATCH, S_LWAIT, S_SHIFT, S_IDLE);
    signal st               : st_t := S_LATCH;
    signal bit_cnt          : unsigned(IDX_W-1 downto 0) := (others => '0');
    signal pass_cnt         : unsigned(ACC_W-1 downto 0) := (others => '0');
    signal n_frozen         : unsigned(ACC_W-1 downto 0) := (others => '0');
    signal swap_pend        : std_logic := '0';
    signal idle_cnt         : unsigned(3 downto 0) := (others => '0');
    signal lfsr             : std_logic_vector(15 downto 0) := x"ACE1";

    signal p_q              : std_logic_vector(ACC_W downto 0);
begin
    assert CHAIN_BITS >= 1 report "FP_Duty_Sampler: CHAIN_BITS < 1" severity failure;

    n_passes <= n_frozen;

    -- Read-port ownership: the write bank's port belongs to the sampler,
    -- the frozen bank's to the renderer.
    r_idx  <= resize(rd_idx, IDX_W);
    raddr0 <= bit_cnt when wb = '0' else r_idx;
    raddr1 <= bit_cnt when wb = '1' else r_idx;

    process(clk)
    begin
        if rising_edge(clk) then
            if we = '1' and wbank = '0' then
                bank0(to_integer(waddr)) <= wdata;
            end if;
            q0 <= bank0(to_integer(raddr0));
        end if;
    end process;

    process(clk)
    begin
        if rising_edge(clk) then
            if we = '1' and wbank = '1' then
                bank1(to_integer(waddr)) <= wdata;
            end if;
            q1 <= bank1(to_integer(raddr1));
        end if;
    end process;

    -- Renderer data: the frozen bank's port.
    rd_count <= unsigned(q1(ACC_W-1 downto 0)) when wb = '0' else unsigned(q0(ACC_W-1 downto 0));
    rd_last  <= q1(ACC_W) when wb = '0' else q0(ACC_W);

    -- Sampler data for the word read on the previous clock (p_bank is the
    -- bank it was read from, which a swap in between does not change).
    p_q <= q0 when p_bank = '0' else q1;

    process(clk, reset)
        variable cnt     : unsigned(ACC_W-1 downto 0);
        variable endpass : boolean;
    begin
        if reset = '1' then
            st        <= S_LATCH;
            latch     <= '0';
            shift_en  <= '0';
            frame_go  <= '0';
            bit_cnt   <= (others => '0');
            pass_cnt  <= (others => '0');
            n_frozen  <= (others => '0');
            wb        <= '0';
            swap_pend <= '0';
            idle_cnt  <= (others => '0');
            lfsr      <= x"ACE1";
            p_v       <= '0';
            we        <= '0';
        elsif rising_edge(clk) then
            latch    <= '0';
            shift_en <= '0';
            frame_go <= '0';
            p_v      <= '0';
            we       <= '0';

            if refresh_tick = '1' then
                swap_pend <= '1';
            end if;

            -- Jitter source: a 16-bit Galois LFSR stepped every clock, so
            -- the bits sampled at successive pass ends (variable distance
            -- apart) are close to independent.
            if lfsr(0) = '1' then
                lfsr <= ('0' & lfsr(15 downto 1)) xor x"B400";
            else
                lfsr <= '0' & lfsr(15 downto 1);
            end if;

            -- Write stage: commit the bit read-modify-written last clock.
            if p_v = '1' then
                if p_first = '1' then
                    cnt := (others => '0');
                else
                    cnt := unsigned(p_q(ACC_W-1 downto 0));
                end if;
                if p_acc = '1' and p_bit = '1' then
                    cnt := cnt + 1;
                end if;
                we    <= '1';
                wbank <= p_bank;
                waddr <= p_idx;
                wdata <= p_bit & std_logic_vector(cnt);
            end if;

            case st is
                when S_LATCH =>
                    latch <= '1';
                    st    <= S_LWAIT;

                when S_LWAIT =>
                    -- Same pipeline as the old snapshot: shift_en goes up one
                    -- state ahead of the first sample (latch wins this clock
                    -- in the segments), so every sample below sees a freshly
                    -- shifted bit.
                    shift_en <= '1';
                    bit_cnt  <= (others => '0');
                    st       <= S_SHIFT;

                when S_SHIFT =>
                    shift_en <= '1';
                    -- Read issued this clock (raddr = bit_cnt); write next.
                    p_v     <= '1';
                    p_bit   <= chain_in;
                    p_idx   <= bit_cnt;
                    p_bank  <= wb;
                    if pass_cnt = 0 then p_first <= '1'; else p_first <= '0'; end if;
                    if pass_cnt /= MAXP then p_acc <= '1'; else p_acc <= '0'; end if;

                    endpass := (to_integer(bit_cnt) = CHAIN_BITS-1);
                    if endpass then
                        if swap_pend = '1' or refresh_tick = '1' then
                            -- Close the window: freeze this bank for the renderer.
                            wb        <= not wb;
                            swap_pend <= '0';
                            frame_go  <= '1';
                            pass_cnt  <= (others => '0');
                            if pass_cnt = MAXP then
                                n_frozen <= pass_cnt;
                            else
                                n_frozen <= pass_cnt + 1;
                            end if;
                        elsif pass_cnt /= MAXP then
                            pass_cnt <= pass_cnt + 1;
                        end if;

                        -- Next pass, after 0..2**JITTER_BITS-1 idle clocks
                        -- (bits of the free-running LFSR).
                        if JITTER_BITS > 0 and
                           unsigned(lfsr(JITTER_BITS downto 1)) /= 0 then
                            idle_cnt <= resize(unsigned(lfsr(JITTER_BITS downto 1)), 4);
                            st       <= S_IDLE;
                        else
                            st <= S_LATCH;
                        end if;
                    else
                        bit_cnt <= bit_cnt + 1;
                    end if;

                when S_IDLE =>
                    if idle_cnt <= 1 then
                        st <= S_LATCH;
                    end if;
                    idle_cnt <= idle_cnt - 1;
            end case;
        end if;
    end process;
end architecture;
