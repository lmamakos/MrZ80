-- ssp_bp.vhd -- SSP breakpoints: physical-address compare + execute-breakpoint
-- self-loop injection (D-25, D-42; R49 review B1-B9, built R50).  Z80-side
-- logic, so VHDL (D-33), at the CPM boundary beside ssp_tramp; verified
-- against the REAL T80s and MMU in sim/tb_bp.vhd.
--
-- Four slots, each {X, W, R, EN, ADDR[27:0]} (bridge registers BP0..BP3).  The
-- compare uses the MMU's PHYSICAL address output for every memory cycle of the
-- T80 itself (its own strobes, before z80_bus_mux, and only while it is not
-- parked): SSP engine cycles, HPS/DMA traffic and the MMU's direct-access port
-- ($BC, an I/O cycle at the T80) never match.
--
--  X  instruction fetch.  Matches only the opcode fetch of an instruction's
--     FIRST byte (T80 insn_start: not the byte after a DD/FD/CB/ED prefix, not
--     an interrupt/NMI acknowledge -- R49 B2) and never while the CPU is halted
--     (a halted T80 re-fetches HALT+1 and discards the byte -- R49 B3).  On a
--     match the opcode read and the following read (the displacement) are
--     overridden with 18 FE = JR $ ; the bridge raises its park request on the
--     same `hit`, so the T80 parks at the end of that JR with PC = the
--     breakpoint address and every register except R untouched (R +1).
--  R  data read: any memory read that is not an M1 opcode fetch (operand and
--     immediate bytes included -- that is what the bus shows).  Suppressed
--     while an injection is in progress, so the injected FE read never trips a
--     data slot (R49 B4).
--  W  data write.
-- Data hits cannot be undone; the bridge parks at the next instruction
-- boundary, i.e. AFTER the instruction that made the access.
--
-- Gating (R49 B1): a slot matches only while `arm` is high.  The bridge drives
-- arm = SSP_ACTIVE and RV healthy -- exactly the condition under which its park
-- request reaches BUSRQ_n -- so a JR $ is never injected when no park can
-- follow (a dead or disabled monitor must not leave the Z80 spinning).
-- `x_sup` (bridge: the step sequencer is running) suppresses X matches: a step
-- or a "continue" off an execute breakpoint executes the real instruction once.
-- Nothing matches while the reset-vector trampoline is active (OQ-05: G aaaa
-- and RESET CPU inject JP aaaa at $0000..$0002).
--
-- nop_inj (bridge: a register-write settle step is running, D-48): every
-- opcode fetch is overridden with 00 (NOP), so the one-instruction step
-- executes a NOP instead of the instruction at PC.  That NOP's fetch lets the
-- T80 finish the overlapped write-back of the instruction before the park;
-- it is not an instruction the program ran, so it makes no history entry and
-- matches no breakpoint.
--
-- Timing: T80s drives MREQ_n/RD_n (or WR_n) low from the end of T1 through T2
-- and samples DI on the cpu_cen edge that ends T2 (later with wait states), so
-- a REGISTERED compare (evaluated on the first clk of the strobe) is in place
-- at least four clk_sys before the sample.  The data override itself is
-- combinational on the T80 strobes, like ssp_tramp's.  The MMU output is
-- combinational from the address register, which is stable for the whole
-- cycle.
--
-- hit: a 1-clk pulse with the slots that matched (several may), the access
-- type(s) {W, R, X}, the physical address and the logical address of the
-- instruction that made the access (the last instruction-start fetch).

library IEEE;
use IEEE.std_logic_1164.all;
use IEEE.numeric_std.all;

entity ssp_bp is
    port (
        clk        : in  std_logic;                       -- clk_sys
        rst_n      : in  std_logic;                       -- T80 reset (vent incl.)

        -- configuration (bridge)
        cfg        : in  std_logic_vector(127 downto 0);  -- slot n at 32n+31..32n
        arm        : in  std_logic;                       -- B1: a park can follow
        x_sup      : in  std_logic;                       -- step running: no X
        tramp_act  : in  std_logic;                       -- trampoline window
        nop_inj    : in  std_logic := '0';                -- settle step: fetch NOPs

        -- the T80's own bus (before z80_bus_mux)
        busak_n    : in  std_logic;
        m1_n       : in  std_logic;
        mreq_n     : in  std_logic;
        rd_n       : in  std_logic;
        wr_n       : in  std_logic;
        halt_n     : in  std_logic;
        insn_start : in  std_logic;                       -- T80 export (R50)
        addr       : in  std_logic_vector(15 downto 0);   -- T80 address
        phys       : in  std_logic_vector(27 downto 0);   -- MMU output
        regs       : in  std_logic_vector(111 downto 0) := (others => '0');
                                                          -- {A F B C D E H L SP IX IY} (history)

        -- CPU data input override (chained after ssp_tramp)
        din_in     : in  std_logic_vector(7 downto 0);
        din_out    : out std_logic_vector(7 downto 0);

        -- hit report (bridge)
        hit        : out std_logic;                       -- 1 clk
        hit_slots  : out std_logic_vector(3 downto 0);
        hit_type   : out std_logic_vector(2 downto 0);    -- W R X
        hit_addr   : out std_logic_vector(27 downto 0);
        hit_pc     : out std_logic_vector(15 downto 0);
        injecting  : out std_logic;                       -- diagnostics

        -- instruction-start event for the history buffer (ssp_hist): a 1-clk
        -- pulse at the opcode fetch of every instruction the T80 itself starts,
        -- with the logical and physical address of that fetch.  Not for a
        -- prefixed byte, an interrupt acknowledge, a HALT re-fetch, engine
        -- cycles (parked) or the reset-vector trampoline.
        istart      : out std_logic;
        istart_addr : out std_logic_vector(15 downto 0);
        istart_phys : out std_logic_vector(27 downto 0);
        istart_regs : out std_logic_vector(111 downto 0)  -- the registers at that instant
    );
end ssp_bp;

architecture rtl of ssp_bp is

    type inj_t is (IDLE, OPC, OPC_END, DISP);
    signal st        : inj_t := IDLE;

    signal rd_cyc    : std_logic;
    signal wr_cyc    : std_logic;
    signal rd_q      : std_logic := '0';
    signal wr_q      : std_logic := '0';
    signal last_pc   : std_logic_vector(15 downto 0) := (others => '0');

    signal hit_r     : std_logic := '0';
    signal slots_r   : std_logic_vector(3 downto 0) := (others => '0');
    signal type_r    : std_logic_vector(2 downto 0) := (others => '0');
    signal addr_r    : std_logic_vector(27 downto 0) := (others => '0');
    signal pc_r      : std_logic_vector(15 downto 0) := (others => '0');

    signal ist_r     : std_logic := '0';
    signal ist_addr_r : std_logic_vector(15 downto 0) := (others => '0');
    signal ist_phys_r : std_logic_vector(27 downto 0) := (others => '0');
    signal ist_regs_r : std_logic_vector(111 downto 0) := (others => '0');

    -- per-slot fields
    function s_x(c : std_logic_vector; n : natural) return std_logic is
    begin return c(32*n + 31); end function;
    function s_w(c : std_logic_vector; n : natural) return std_logic is
    begin return c(32*n + 30); end function;
    function s_r(c : std_logic_vector; n : natural) return std_logic is
    begin return c(32*n + 29); end function;
    function s_en(c : std_logic_vector; n : natural) return std_logic is
    begin return c(32*n + 28); end function;
    function s_a(c : std_logic_vector; n : natural) return std_logic_vector is
    begin return c(32*n + 27 downto 32*n); end function;

begin

    -- the T80 is running a memory cycle of its own
    rd_cyc <= '1' when busak_n = '1' and mreq_n = '0' and rd_n = '0' else '0';
    wr_cyc <= '1' when busak_n = '1' and mreq_n = '0' and wr_n = '0' else '0';

    process (clk)
        variable start_rd, start_wr : boolean;
        variable fetch, xok         : boolean;
        variable eq                 : std_logic_vector(3 downto 0);
        variable mx, mr, mw         : std_logic_vector(3 downto 0);
    begin
        if rising_edge(clk) then
            hit_r <= '0';
            ist_r <= '0';
            if rst_n = '0' then
                st     <= IDLE;
                rd_q   <= '0';
                wr_q   <= '0';
            else
                rd_q <= rd_cyc;
                wr_q <= wr_cyc;
                start_rd := rd_cyc = '1' and rd_q = '0';
                start_wr := wr_cyc = '1' and wr_q = '0';
                fetch    := start_rd and m1_n = '0';

                for i in 0 to 3 loop
                    if s_a(cfg, i) = phys and s_en(cfg, i) = '1' and arm = '1' then
                        eq(i) := '1';
                    else
                        eq(i) := '0';
                    end if;
                    mx(i) := eq(i) and s_x(cfg, i);
                    mr(i) := eq(i) and s_r(cfg, i);
                    mw(i) := eq(i) and s_w(cfg, i);
                end loop;

                -- the instruction-start fetch: remember its address (BP_HIT_PC)
                xok := fetch and insn_start = '1' and halt_n = '1'
                       and nop_inj = '0';
                if xok then
                    last_pc <= addr;
                    if tramp_act = '0' then
                        ist_r      <= '1';
                        ist_addr_r <= addr;
                        ist_phys_r <= phys;
                        ist_regs_r <= regs;
                    end if;
                end if;

                -- injection state: OPC = overriding this opcode read with 18,
                -- OPC_END = waiting for its strobes to go, DISP = overriding
                -- the next memory read with FE, back to IDLE when it ends.
                case st is
                when IDLE =>
                    if xok and tramp_act = '0' and x_sup = '0'
                       and mx /= "0000" then
                        st      <= OPC;
                        hit_r   <= '1';
                        slots_r <= mx;
                        type_r  <= "001";
                        addr_r  <= phys;
                        pc_r    <= addr;
                    elsif start_rd and m1_n = '1' and tramp_act = '0'
                          and nop_inj = '0' and mr /= "0000" then
                        hit_r   <= '1';
                        slots_r <= mr;
                        type_r  <= "010";
                        addr_r  <= phys;
                        pc_r    <= last_pc;
                    elsif start_wr and tramp_act = '0' and nop_inj = '0'
                          and mw /= "0000" then
                        hit_r   <= '1';
                        slots_r <= mw;
                        type_r  <= "100";
                        addr_r  <= phys;
                        pc_r    <= last_pc;
                    end if;
                when OPC =>
                    if rd_cyc = '0' then
                        st <= OPC_END;
                    end if;
                when OPC_END =>
                    if start_rd then
                        if m1_n = '1' then
                            st <= DISP;              -- the JR displacement read
                        else
                            st <= IDLE;              -- not a JR shape: give up
                        end if;
                    end if;
                when DISP =>
                    if rd_cyc = '0' then
                        st <= IDLE;
                    end if;
                end case;
            end if;
        end if;
    end process;

    -- Combinational override, active on the strobes of the overridden read
    -- only.  OPC is entered one clk into the opcode read and DISP one clk into
    -- the displacement read, both well before the T80 samples DI.
    din_out <= x"00" when nop_inj = '1' and rd_cyc = '1' and m1_n = '0' else
               x"18" when st = OPC and rd_cyc = '1' and m1_n = '0' else
               x"FE" when st = DISP and rd_cyc = '1' else
               din_in;

    hit       <= hit_r;
    hit_slots <= slots_r;
    hit_type  <= type_r;
    hit_addr  <= addr_r;
    hit_pc    <= pc_r;
    injecting <= '1' when st /= IDLE else '0';
    istart      <= ist_r;
    istart_addr <= ist_addr_r;
    istart_phys <= ist_phys_r;
    istart_regs <= ist_regs_r;

end rtl;
