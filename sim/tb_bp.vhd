-- tb_bp.vhd -- R-41: breakpoints (ssp_bp, D-25/D-42, R49 B1-B4, R50) against the
-- REAL T80s (production generics: Mode 1, T2Write 1, IOWait 0, cpu_cen 1-of-5)
-- and the REAL MMU (physical_page_bits 14, bin_loaded = 1: frame n = page n at
-- reset), with ssp_tramp ahead of ssp_bp on the CPU data input as in the CPM
-- core.
--
-- The bench plays the bridge: `hit` raises the park request (hold), as the
-- bridge's hit hand-over does; "continue" is the bridge/monitor sequence -- one
-- step with execute matches suppressed (x_sup, = step_busy), then release.
--
-- Cases
--  1 execute: stop BEFORE the instruction (PC = BP, A unchanged), continue
--    executes it exactly once, the next lap stops again
--  2 B4: the injected displacement read (BP+1) never trips a data slot
--  3 prefixes (B2): a slot on a DD prefix stops before LD IX; slots on the
--    byte after DD / CB / ED and on DDCB's displacement and operation bytes
--    never stop, and those instructions execute intact; a slot on a CB / DDCB
--    / ED instruction's first byte stops there
--  4 HALT (B3): a slot on HALT stops before it; a slot on HALT+1 (which a
--    halted T80 keeps fetching) never stops
--  5 data: read and write slots stop AFTER the instruction (PC = next), with
--    BP_HIT_PC = the accessing instruction; PUSH's second write; a read slot
--    is not hit by an opcode fetch
--  6 arm low (B1): no injection, no hit -- the real instruction runs
--  7 x_sup: execute matches suppressed, data matches still reported
--  8 trampoline (OQ-05): JP aaaa injected at $0000..$0002 is never a hit; a
--    slot on the target stops at the target
--  9 physical: a slot on another bank's page never matches; a page mapped
--    through two frames matches through both
-- 10 instruction history events (ssp_bp istart): exactly one per instruction
--    the T80 starts -- one for DD/CB/ED/DDCB instructions (not per prefix
--    byte), one per DJNZ $ / LDIR iteration, one for HALT and none for its
--    re-fetches, none for the trampoline's injected JP
-- 11 interrupt: the acknowledge cycle is no instruction; the ISR's first fetch
--    is, and the instruction after the HALT it woke from
-- 12 physical in the event: logical 4100 and 8100 through two frames of one
--    page give two events with different logical and the same physical address
-- 13 registers in the event: each event carries A F BC DE HL SP IX IY as they were
--    when the instruction started -- the state the previous instruction left,
--    including the instruction right before (LD IY, XOR A, SCF, EXX) and the
--    active set after EXX
--
-- Run from the project root:  sim/run_bp.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_bp is
    generic (
        -- clk_sys from the ssp_bp hit pulse to BUSRQ_n at the T80.  The bridge
        -- drives the line combinationally from the hit (bp_hold_now, R50), so
        -- 0 is the RTL.  A data hit must still park after ITS instruction:
        -- run_bp.sh also sweeps 1..3 (margin at cpu_cen 1-in-5) and expects
        -- 4 to fail -- the latency the two-register CTRL path alone had.
        HOLD_LAT : natural := 0
    );
end tb_bp;

architecture sim of tb_bp is

    type mem_pt is protected
        procedure wr(a : natural; d : std_logic_vector(7 downto 0));
        impure function rd(a : natural) return std_logic_vector;
    end protected;
    type mem_pt is protected body
        type arr_t is array (0 to 262143) of std_logic_vector(7 downto 0);
        variable m : arr_t := (others => x"00");
        procedure wr(a : natural; d : std_logic_vector(7 downto 0)) is
        begin m(a) := d; end procedure;
        impure function rd(a : natural) return std_logic_vector is
        begin return m(a); end function;
    end protected body;
    shared variable mem : mem_pt;

    signal clk        : std_logic := '0';
    signal cen        : std_logic := '0';
    signal cen_cnt    : natural range 0 to 4 := 0;
    signal sys_rst_n  : std_logic := '0';
    signal done_sim   : boolean := false;

    -- T80
    signal t80_rst_n  : std_logic;
    signal busrq_n    : std_logic := '1';
    signal busak_n, m1_n, mreq_n, iorq_n, rd_n, wr_n, halt_n : std_logic;
    signal addr       : std_logic_vector(15 downto 0);
    signal dout       : std_logic_vector(7 downto 0);
    signal din_mem    : std_logic_vector(7 downto 0) := x"FF";
    signal din_tr     : std_logic_vector(7 downto 0);
    signal din_cpu    : std_logic_vector(7 downto 0);
    signal reg        : std_logic_vector(211 downto 0);
    signal insn_start : std_logic;

    -- MMU
    signal phys       : std_logic_vector(27 downto 0);
    signal mmu_dout   : std_logic_vector(7 downto 0);
    signal mmu_cs     : std_logic;
    signal mmu_rst    : std_logic;
    signal mreq_in, iorq_in, req_rd, req_wr : std_logic;

    -- trampoline (bench = bridge)
    signal z_reset_n  : std_logic := '1';
    signal tr_arm     : std_logic := '0';
    signal tr_target  : std_logic_vector(15 downto 0) := x"0000";
    signal tr_done, tr_act : std_logic;

    -- breakpoints
    signal cfg        : std_logic_vector(127 downto 0) := (others => '0');
    signal arm        : std_logic := '1';
    signal x_sup      : std_logic := '0';
    signal hit        : std_logic;
    signal hit_slots  : std_logic_vector(3 downto 0);
    signal hit_type   : std_logic_vector(2 downto 0);
    signal hit_addr   : std_logic_vector(27 downto 0);
    signal hit_pc     : std_logic_vector(15 downto 0);
    signal injecting  : std_logic;

    -- instruction-start events (ssp_hist's feed), collected by the bench
    signal ist        : std_logic;
    signal ist_addr   : std_logic_vector(15 downto 0);
    signal ist_phys   : std_logic_vector(27 downto 0);
    signal int_n      : std_logic := '1';
    signal hist_regs  : std_logic_vector(111 downto 0);
    type nat_arr is array (0 to 1023) of natural;
    type nat_vec is array (natural range <>) of natural;
    type reg_arr is array (0 to 1023) of std_logic_vector(111 downto 0);
    signal ist_regs   : std_logic_vector(111 downto 0);
    signal h_r        : reg_arr := (others => (others => '0'));
    signal h_a, h_p   : nat_arr := (others => 0);
    signal hist_n     : natural := 0;

    -- the bench's "bridge": hold from hits + hold from the test sequence
    signal hold_tb    : std_logic := '0';
    signal hold_hit   : std_logic := '0';
    signal clr_hit    : std_logic := '0';
    signal hits       : natural := 0;
    signal l_slots    : std_logic_vector(3 downto 0) := (others => '0');
    signal l_type     : std_logic_vector(2 downto 0) := (others => '0');
    signal l_addr     : std_logic_vector(27 downto 0) := (others => '0');
    signal l_pc       : std_logic_vector(15 downto 0) := (others => '0');
    signal types_seen : std_logic_vector(2 downto 0) := (others => '0');

    signal errors     : natural := 0;

    function slot(x, r, w : std_logic; a : natural) return std_logic_vector is
    begin
        return x & w & r & '1' & std_logic_vector(to_unsigned(a, 28));
    end function;
    constant OFF : std_logic_vector(31 downto 0) := (others => '0');

begin

    clk <= not clk after 10 ns when not done_sim;

    process (clk)
    begin
        if rising_edge(clk) then
            if cen_cnt = 4 then cen_cnt <= 0; else cen_cnt <= cen_cnt + 1; end if;
            if cen_cnt = 1 then cen <= '1'; else cen <= '0'; end if;
        end if;
    end process;

    cpu : entity work.T80s
        generic map (Mode => 1, T2Write => 1, IOWait => 0)
        port map (
            RESET_n => t80_rst_n, CLK_n => clk, CEN => cen, WAIT_n => '1',
            INT_n => int_n, NMI_n => '1', BUSRQ_n => busrq_n,
            M1_n => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n, RD_n => rd_n,
            WR_n => wr_n, RFSH_n => open, HALT_n => halt_n, BUSAK_n => busak_n,
            A => addr, DI => din_cpu, DO => dout, MRD_T1 => open,
            MC => open, TS => open, ALT => open,
            FREEZE_req_n => '1', FREEZE_any => '0',
            would_boundary => open, insn_start => insn_start, REG => reg);

    mmu_rst <= not sys_rst_n;
    mreq_in <= not mreq_n;
    iorq_in <= not iorq_n;
    req_rd  <= not rd_n;
    req_wr  <= not wr_n;
    mmu_cs  <= '1' when addr(7 downto 4) = "1011" and iorq_n = '0' else '0';
    mmu : entity work.MMU
        generic map (physical_page_bits => 14, block_ram_page => 8192)
        port map (
            clk => clk, reset => mmu_rst, address_in => addr,
            address_out => phys, cpu_data_in => dout, cpu_data_out => mmu_dout,
            cpu_wait => open, req_mem_in => mreq_in, req_mem_out => open,
            req_io_in => iorq_in, req_io_out => open, io_cs => mmu_cs,
            req_read => req_rd, req_write => req_wr, bin_loaded => '1');

    -- memory: 256 KiB at physical 0..3FFFF (pages 0..15)
    process (clk)
    begin
        if rising_edge(clk) then
            if mreq_n = '0' and wr_n = '0' and busak_n = '1' then
                mem.wr(to_integer(unsigned(phys(17 downto 0))), dout);
            end if;
        end if;
    end process;
    process (addr, phys, mreq_n, iorq_n, rd_n, mmu_cs, mmu_dout)
    begin
        if iorq_n = '0' and mmu_cs = '1' then
            din_mem <= mmu_dout;
        elsif mreq_n = '0' then
            din_mem <= mem.rd(to_integer(unsigned(phys(17 downto 0))));
        else
            din_mem <= x"FF";
        end if;
    end process;

    tramp : entity work.ssp_tramp
        port map (
            clk => clk, cen => cen, sys_rst_n => sys_rst_n, z_reset_n => z_reset_n,
            t80_rst_n => t80_rst_n, arm => tr_arm, target => tr_target,
            done => tr_done, active => tr_act, addr => addr, mreq_n => mreq_n,
            rd_n => rd_n, din_in => din_mem, din_out => din_tr);

    dut : entity work.ssp_bp
        port map (
            clk => clk, rst_n => t80_rst_n, cfg => cfg, arm => arm, x_sup => x_sup,
            tramp_act => tr_act, busak_n => busak_n, m1_n => m1_n,
            mreq_n => mreq_n, rd_n => rd_n, wr_n => wr_n, halt_n => halt_n,
            insn_start => insn_start, addr => addr, phys => phys,
            regs => hist_regs, din_in => din_tr, din_out => din_cpu,
            hit => hit, hit_slots => hit_slots, hit_type => hit_type,
            hit_addr => hit_addr, hit_pc => hit_pc, injecting => injecting,
            istart => ist, istart_addr => ist_addr, istart_phys => ist_phys,
            istart_regs => ist_regs);

    -- the registers as ssp_hist's feed packs them: {A F B C D E H L SP IX IY}
    hist_regs <= reg(7 downto 0) & reg(15 downto 8) & reg(95 downto 80) &
                 reg(111 downto 96) & reg(127 downto 112) & reg(63 downto 48) &
                 reg(143 downto 128) & reg(207 downto 192);

    -- the history feed: every istart pulse is an event
    process (clk)
    begin
        if rising_edge(clk) then
            if ist = '1' and hist_n < 1023 then
                h_a(hist_n) <= to_integer(unsigned(ist_addr));
                h_p(hist_n) <= to_integer(unsigned(ist_phys));
                h_r(hist_n) <= ist_regs;
                hist_n      <= hist_n + 1;
            end if;
        end if;
    end process;

    -- the hit hold reaches the line HOLD_LAT clocks late, as through the bridge
    signal_hold_dly : block
        signal dly : std_logic_vector(HOLD_LAT downto 0) := (others => '0');
    begin
        dly(0) <= hit or hold_hit;
        process (clk)
        begin
            if rising_edge(clk) then
                dly(HOLD_LAT downto 1) <= dly(HOLD_LAT - 1 downto 0);
            end if;
        end process;
        busrq_n <= not (hold_tb or dly(HOLD_LAT));
    end block;

    -- the bridge's hit hand-over: park request + latches
    process (clk)
    begin
        if rising_edge(clk) then
            if clr_hit = '1' then
                hold_hit   <= '0';
                types_seen <= "000";
            end if;
            if hit = '1' then
                hold_hit   <= '1';
                hits       <= hits + 1;
                l_slots    <= hit_slots;
                l_type     <= hit_type;
                l_addr     <= hit_addr;
                l_pc       <= hit_pc;
                types_seen <= types_seen or hit_type;
                report "  hit slots=" & to_hstring(hit_slots) & " type(WRX)=" &
                       to_string(hit_type) & " addr=" & to_hstring(hit_addr) &
                       " pc=" & to_hstring(hit_pc);
            end if;
        end if;
    end process;

    stim : process
        variable e : natural := 0;

        procedure clks(n : natural) is
        begin
            for i in 1 to n loop wait until rising_edge(clk); end loop;
        end procedure;

        procedure check(c : boolean; msg : string) is
        begin
            if c then
                report "  ok: " & msg;
            else
                report "  FAIL: " & msg severity error;
                e := e + 1;
            end if;
        end procedure;

        function pc_of(r : std_logic_vector) return std_logic_vector is
        begin return r(79 downto 64); end function;
        function a_of(r : std_logic_vector) return std_logic_vector is
        begin return r(7 downto 0); end function;
        function b_of(r : std_logic_vector) return std_logic_vector is
        begin return r(95 downto 88); end function;
        function ix_of(r : std_logic_vector) return std_logic_vector is
        begin return r(143 downto 128); end function;

        procedure poke(a : natural; bytes : std_logic_vector) is
            constant n : natural := bytes'length / 8;
            variable b : std_logic_vector(bytes'length - 1 downto 0) := bytes;
        begin
            for k in 0 to n - 1 loop
                mem.wr(a + k, b(8*(n - k) - 1 downto 8*(n - k) - 8));
            end loop;
        end procedure;

        -- wait for the T80 to be parked (BusAck), with a budget
        procedure wait_park(budget : natural; ok : out boolean) is
        begin
            ok := false;
            for i in 1 to budget loop
                wait until rising_edge(clk);
                if busak_n = '0' then ok := true; return; end if;
            end loop;
        end procedure;

        -- "G aaaa": vent the T80 and inject JP aaaa (tramp), no park
        procedure go(t : natural) is
        begin
            hold_tb <= '1';  clr_hit <= '1';  clks(1);  clr_hit <= '0';
            tr_target <= std_logic_vector(to_unsigned(t, 16));
            tr_arm    <= '1';
            z_reset_n <= '0';  clks(20);
            z_reset_n <= '1';  hold_tb <= '0';
            clks(1);
            while t80_rst_n = '0' loop          -- the vent is stretched >= 8 cen
                wait until rising_edge(clk);
            end loop;
            tr_arm <= '0';          -- sampled only during the reset (ssp_tramp)
        end procedure;

        -- continue from a park: one step with execute matches suppressed
        -- (the bridge's x_sup = step_busy), then release
        procedure cont is
            variable ok : boolean;
        begin
            hold_tb <= '1';                         -- keep the park while ...
            clr_hit <= '1';  clks(1);  clr_hit <= '0';   -- ... the hit hold drops
            x_sup   <= '1';
            hold_tb <= '0';
            for i in 1 to 2000 loop                  -- released: BusAck drops
                wait until rising_edge(clk);
                exit when busak_n = '1';
            end loop;
            hold_tb <= '1';                          -- re-assert: one instruction
            wait_park(4000, ok);
            check(ok, "continue: the step re-parked");
            x_sup   <= '0';
            hold_tb <= '0';                          -- release ...
            clks(1);
            if hold_hit = '0' then                   -- ... unless the step hit
                for i in 1 to 2000 loop
                    wait until rising_edge(clk);
                    exit when busak_n = '1';
                end loop;
            end if;
        end procedure;

        procedure expect_hit(n0 : natural; typ : std_logic_vector(2 downto 0);
                             a : natural; pc : natural; park_pc : natural;
                             msg : string) is
            variable ok : boolean;
        begin
            wait_park(20000, ok);
            check(ok and hits = n0 + 1, msg & ": one hit and parked");
            check(l_type = typ, msg & ": type " & to_string(typ));
            check(unsigned(l_addr) = a, msg & ": hit address " & to_hstring(l_addr));
            check(unsigned(l_pc) = pc, msg & ": hit PC " & to_hstring(l_pc));
            check(unsigned(pc_of(reg)) = park_pc,
                  msg & ": parked PC " & to_hstring(pc_of(reg)));
        end procedure;

        procedure expect_no_hit(n0 : natural; budget : natural; msg : string) is
        begin
            clks(budget);
            check(hits = n0 and busak_n = '1', msg);
        end procedure;

        -- events since h0 are exactly `exp` (logical addresses), nothing extra
        procedure check_seq(h0 : natural; exp : nat_vec; msg : string) is
            variable good : boolean := (hist_n - h0 >= exp'length);
        begin
            if good then
                for k in 0 to exp'length - 1 loop
                    if h_a(h0 + k) /= exp(exp'low + k) then
                        good := false;
                        report "    event " & integer'image(k) & ": got " &
                               to_hstring(std_logic_vector(to_unsigned(h_a(h0 + k), 16))) &
                               " want " &
                               to_hstring(std_logic_vector(to_unsigned(exp(exp'low + k), 16)));
                    end if;
                end loop;
            else
                report "    only " & integer'image(hist_n - h0) & " events, want " &
                       integer'image(exp'length);
            end if;
            check(good, msg);
        end procedure;

        variable n0 : natural;
        variable h0 : natural;
        variable ok : boolean;
    begin
        -- ---------------------------------------------------------- image
        poke(16#0000#, x"C30001");              -- JP 0100 (boot vector)
        -- case 1/2/6/7: 0100 LD B,0 ; LD A,0 ; 0104 INC A ; INC B ; JR 0104
        poke(16#0100#, x"0600" & x"3E00" & x"3C" & x"04" & x"18FC");
        -- case 3: 01F0 LD IX,0 ; JP 0200
        poke(16#01F0#, x"DD210000" & x"C30002");
        -- 0200 LD IX,1234 ; 0204 BIT 0,A ; 0206 BIT 0,(IX+5) ; 020A NEG ; 020C JR $
        poke(16#0200#, x"DD213412" & x"CB47" & x"DDCB0546" & x"ED44" & x"18FE");
        -- case 4: 0300 HALT
        poke(16#0300#, x"76");
        -- case 5: 0400 LD A,(8010) ; LD (8020),A ; LD SP,9000 ; LD BC,BEEF ;
        --         PUSH BC ; JR $
        poke(16#0400#, x"3A1080" & x"322080" & x"310090" & x"01EFBE" & x"C5" & x"18FE");
        poke(16#8010#, x"5A");
        -- case 9: 0500 frame 1 -> page 5, frame 2 -> page 5, JP 4100
        poke(16#0500#, x"3E05" & x"D3B1" & x"3E05" & x"D3B2" & x"C30041");
        poke(16#04100#, x"76");                 -- page 1: NOT the code we run
        poke(16#14100#, x"C30081");             -- page 5: JP 8100 (via frame 2)
        -- case 10: 0600 NOP ; LD A,12 ; LD IX,1234 ; BIT 0,A ; NEG ; BIT 0,(IX+5) ;
        --          060F LD B,3 ; 0611 DJNZ $ ; 0613 LD HL,0700 ; LD DE,0800 ;
        --          LD BC,3 ; 061C LDIR ; 061E HALT
        poke(16#0600#, x"00" & x"3E12" & x"DD213412" & x"CB47" & x"ED44" &
                       x"DDCB0546" & x"0603" & x"10FE" & x"210007" & x"110008" &
                       x"010300" & x"EDB0" & x"76");
        poke(16#0700#, x"010203");
        -- case 11: 0640 IM 1 ; EI ; HALT ; NOP ; JR $ ; ISR 0038 INC A ; EI ; RET
        poke(16#0640#, x"ED56" & x"FB" & x"76" & x"00" & x"18FE");
        poke(16#0038#, x"3C" & x"FB" & x"C9");
        -- case 13: 0680 EXX ; LD BC,AA11 ; LD DE,BB22 ; LD HL,CC33 ; 068A EXX ;
        --   068B LD A,11 ; LD B,22 ; LD C,33 ; LD D,44 ; LD E,55 ; LD H,66 ; LD L,77 ;
        --   0699 LD SP,9000 ; 069C LD IX,1234 ; 06A0 LD IY,5678 ; 06A4 XOR A ;
        --   06A5 SCF ; 06A6 EXX ; 06A7 JR $
        poke(16#0680#, x"D9" & x"0111AA" & x"1122BB" & x"2133CC" & x"D9" &
                       x"3E11" & x"0622" & x"0E33" & x"1644" & x"1E55" & x"2666" &
                       x"2E77" & x"310090" & x"DD213412" & x"FD217856" & x"AF" &
                       x"37" & x"D9" & x"18FE");

        sys_rst_n <= '0';  clks(20);  sys_rst_n <= '1';
        hold_tb <= '1';                         -- park at the first boundary
        wait_park(2000, ok);

        -- ---------------------------------------------------------- case 1
        report "case 1: execute breakpoint, stop before, continue once";
        cfg <= OFF & OFF & OFF & slot('1', '0', '0', 16#0104#);
        n0 := hits;
        go(16#0100#);
        expect_hit(n0, "001", 16#0104#, 16#0104#, 16#0104#, "INC A at 0104");
        check(a_of(reg) = x"00", "INC A not executed yet (A=00)");
        cont;
        expect_hit(n0 + 1, "001", 16#0104#, 16#0104#, 16#0104#, "second lap");
        check(a_of(reg) = x"01" and b_of(reg) = x"01",
              "continue executed INC A once, then INC B (A=01 B=01): A=" &
              to_hstring(a_of(reg)) & " B=" & to_hstring(b_of(reg)));
        cont;
        expect_hit(n0 + 2, "001", 16#0104#, 16#0104#, 16#0104#, "third lap");
        check(a_of(reg) = x"02" and b_of(reg) = x"02", "A=02 B=02");

        -- ---------------------------------------------------------- case 2
        report "case 2: the injected displacement read is not a data hit (B4)";
        cfg <= OFF & OFF & slot('0', '1', '0', 16#0105#) & slot('1', '0', '0', 16#0104#);
        n0 := hits;
        go(16#0100#);
        expect_hit(n0, "001", 16#0104#, 16#0104#, 16#0104#, "X at 0104 with R at 0105");
        check(types_seen = "001" and l_slots = "0001",
              "only the execute slot reported (types=" & to_string(types_seen) & ")");

        -- ---------------------------------------------------------- case 3
        report "case 3: prefixes (B2)";
        cfg <= OFF & OFF & OFF & slot('1', '0', '0', 16#0200#);
        n0 := hits;
        go(16#01F0#);
        expect_hit(n0, "001", 16#0200#, 16#0200#, 16#0200#, "DD prefix of LD IX");
        check(ix_of(reg) = x"0000", "LD IX not executed yet (IX=0000)");
        cont;
        clks(2000);
        check(ix_of(reg) = x"1234", "continue executed LD IX,1234 intact");
        -- slots on bytes that follow a prefix (and DDCB's d / op bytes) never stop
        cfg <= slot('1', '0', '0', 16#020C#) & slot('1', '0', '0', 16#0207#)
               & slot('1', '0', '0', 16#0205#) & slot('1', '0', '0', 16#0201#);
        n0 := hits;
        go(16#01F0#);
        expect_hit(n0, "001", 16#020C#, 16#020C#, 16#020C#,
                   "after DD (0201), CB (0205), DDCB (0207): only JR $ at 020C");
        check(ix_of(reg) = x"1234", "LD IX ran intact past the slot on its 2nd byte");
        cfg <= slot('1', '0', '0', 16#020C#) & slot('1', '0', '0', 16#020B#)
               & slot('1', '0', '0', 16#0209#) & slot('1', '0', '0', 16#0208#);
        n0 := hits;
        go(16#01F0#);
        expect_hit(n0, "001", 16#020C#, 16#020C#, 16#020C#,
                   "after ED (020B), DDCB d (0208) and op (0209): only 020C");
        check(a_of(reg) = x"01", "NEG ran (A=01 from the reset value FF)");
        -- slots on the first byte of CB / DDCB / ED instructions do stop
        cfg <= slot('1', '0', '0', 16#020C#) & slot('1', '0', '0', 16#020A#)
               & slot('1', '0', '0', 16#0206#) & slot('1', '0', '0', 16#0204#);
        n0 := hits;
        go(16#01F0#);
        expect_hit(n0, "001", 16#0204#, 16#0204#, 16#0204#, "CB instruction");
        cont;
        expect_hit(n0 + 1, "001", 16#0206#, 16#0206#, 16#0206#, "DDCB instruction");
        cont;
        expect_hit(n0 + 2, "001", 16#020A#, 16#020A#, 16#020A#, "ED instruction");
        cont;
        expect_hit(n0 + 3, "001", 16#020C#, 16#020C#, 16#020C#, "and the JR $");

        -- ---------------------------------------------------------- case 4
        report "case 4: HALT (B3)";
        cfg <= OFF & OFF & slot('1', '0', '0', 16#0301#) & slot('1', '0', '0', 16#0300#);
        n0 := hits;
        go(16#0300#);
        expect_hit(n0, "001", 16#0300#, 16#0300#, 16#0300#, "slot on HALT");
        check(halt_n = '1', "stopped before HALT (not halted)");
        cont;
        check(halt_n = '0', "continue executed HALT (halted)");
        expect_no_hit(n0 + 1, 5000, "a halted T80 fetching HALT+1 never hits");

        -- ---------------------------------------------------------- case 5
        report "case 5: data breakpoints";
        cfg <= slot('0', '1', '0', 16#0400#) & slot('0', '0', '1', 16#8FFE#)
               & slot('0', '0', '1', 16#8020#) & slot('0', '1', '0', 16#8010#);
        n0 := hits;
        go(16#0400#);
        expect_hit(n0, "010", 16#8010#, 16#0400#, 16#0403#,
                   "read of 8010 by LD A,(8010)");
        -- T80 detail found here (R50): a register loaded from memory is written
        -- in T1 of the NEXT M-cycle, which a park at the boundary does not
        -- reach -- the REG export (SNAP) still shows the old A.  Pre-existing:
        -- `R` and `S` show the same thing after a load.  Pinned here so a
        -- change in that behaviour is noticed.
        check(a_of(reg) /= x"5A",
              "REG still shows the old A at the park (deferred T80 write-back)");
        cont;
        expect_hit(n0 + 1, "100", 16#8020#, 16#0403#, 16#0406#,
                   "write of 8020 by LD (8020),A");
        check(mem.rd(16#8020#) = x"5A", "the read had happened: LD (8020),A wrote 5A");
        check(a_of(reg) = x"5A", "...and REG shows A=5A one instruction later");
        cont;
        expect_hit(n0 + 2, "100", 16#8FFE#, 16#040C#, 16#040D#,
                   "PUSH BC's second write (8FFE)");
        check(mem.rd(16#8FFE#) = x"EF" and mem.rd(16#8FFF#) = x"BE",
              "PUSH completed (8FFF=BE 8FFE=EF)");
        check(l_slots = "0100", "slot 2 reported");

        -- ---------------------------------------------------------- case 6
        report "case 6: arm low (B1)";
        arm <= '0';
        cfg <= OFF & OFF & OFF & slot('1', '0', '0', 16#0104#);
        n0 := hits;
        go(16#0100#);
        expect_no_hit(n0, 20000, "disarmed: no hit, the CPU keeps running");
        hold_tb <= '1';
        wait_park(4000, ok);
        check(unsigned(b_of(reg)) > 5, "disarmed: the loop ran (B=" &
              to_hstring(b_of(reg)) & ")");
        arm <= '1';

        -- ---------------------------------------------------------- case 7
        report "case 7: x_sup suppresses execute matches only";
        x_sup <= '1';
        cfg <= OFF & OFF & slot('0', '0', '1', 16#8020#) & slot('1', '0', '0', 16#0400#);
        n0 := hits;
        go(16#0400#);
        expect_hit(n0, "100", 16#8020#, 16#0403#, 16#0406#,
                   "execute slot on 0400 suppressed, write slot still hits");
        x_sup <= '0';

        -- ---------------------------------------------------------- case 8
        report "case 8: trampoline window (OQ-05)";
        cfg <= OFF & OFF & slot('1', '0', '0', 16#0100#) & slot('1', '0', '0', 16#0000#);
        n0 := hits;
        go(16#0100#);
        expect_hit(n0, "001", 16#0100#, 16#0100#, 16#0100#,
                   "the injected JP at 0000 is not a hit; the target is");

        -- ---------------------------------------------------------- case 9
        report "case 9: physical addresses (banking)";
        cfg <= OFF & OFF & slot('1', '0', '0', 16#14100#) & slot('1', '0', '0', 16#04100#);
        n0 := hits;
        go(16#0500#);
        expect_hit(n0, "001", 16#14100#, 16#4100#, 16#4100#,
                   "logical 4100 through frame 1 -> page 5, not page 1");
        check(l_slots = "0010", "slot 1 (page 5), not slot 0 (page 1)");
        cont;
        expect_hit(n0 + 1, "001", 16#14100#, 16#8100#, 16#8100#,
                   "the same page through frame 2 (logical 8100)");

        -- ---------------------------------------------------------- case 10
        report "case 10: instruction-start events";
        cfg <= OFF & OFF & OFF & OFF;
        go(16#0600#);
        h0 := hist_n;
        wait until halt_n = '0' for 2 ms;
        check(halt_n = '0', "the program reached HALT");
        clks(3000);                                      -- HALT re-fetches 061F
        check_seq(h0, (16#0600#, 16#0601#, 16#0603#, 16#0607#, 16#0609#, 16#060B#,
                       16#060F#, 16#0611#, 16#0611#, 16#0611#, 16#0613#, 16#0616#,
                       16#0619#, 16#061C#, 16#061C#, 16#061C#, 16#061E#),
                  "one event per instruction: prefixes and DDCB once, DJNZ $ and " &
                  "LDIR per iteration, HALT once, no trampoline JP");
        check(hist_n = h0 + 17, "no event for the halted re-fetches (" &
              integer'image(hist_n - h0) & " events)");
        check(h_p(h0) = 16#0600#, "physical = logical in frame 0 / page 0");

        -- ---------------------------------------------------------- case 11
        report "case 11: interrupt wake from HALT";
        go(16#0640#);
        h0 := hist_n;
        wait until halt_n = '0' for 2 ms;
        check(halt_n = '0', "halted with interrupts on");
        clks(500);
        check(hist_n = h0 + 3, "IM 1, EI, HALT: three events");
        int_n <= '0';
        wait until iorq_n = '0' and m1_n = '0' for 2 ms;
        check(iorq_n = '0' and m1_n = '0', "the interrupt was acknowledged");
        int_n <= '1';
        clks(4000);
        check_seq(h0, (16#0640#, 16#0642#, 16#0643#, 16#0038#, 16#0039#, 16#003A#,
                       16#0644#, 16#0645#, 16#0645#),
                  "the acknowledge is no event; ISR fetches and the instruction " &
                  "after the HALT are");

        -- ---------------------------------------------------------- case 12
        report "case 12: physical address in the event";
        go(16#0500#);
        h0 := hist_n;
        clks(6000);
        check_seq(h0, (16#0500#, 16#0502#, 16#0504#, 16#0506#, 16#0508#, 16#4100#,
                       16#8100#, 16#8100#),
                  "logical addresses through the remap");
        check(h_p(h0 + 5) = 16#14100# and h_p(h0 + 6) = 16#14100#,
              "4100 and 8100 are both physical 14100 (" &
              to_hstring(std_logic_vector(to_unsigned(h_p(h0 + 5), 28))) & ", " &
              to_hstring(std_logic_vector(to_unsigned(h_p(h0 + 6), 28))) & ")");

        -- ---------------------------------------------------------- case 13
        report "case 13: registers in the event";
        go(16#0680#);
        h0 := hist_n;
        wait until hist_n >= h0 + 20 for 2 ms;
        check_seq(h0, (16#0680#, 16#0681#, 16#0684#, 16#0687#, 16#068A#, 16#068B#,
                       16#068D#, 16#068F#, 16#0691#, 16#0693#, 16#0695#, 16#0697#,
                       16#0699#, 16#069C#, 16#06A0#, 16#06A4#, 16#06A5#, 16#06A6#,
                       16#06A7#),
                  "the register-setting program ran as expected");
        -- field positions in the packed vector {A F B C D E H L SP IX IY}
        -- event 12 = 0699 (before LD SP): A..L set by the seven loads before it
        check(h_r(h0 + 12)(111 downto 104) = x"11" and h_r(h0 + 12)(95 downto 88) = x"22" and
              h_r(h0 + 12)(87 downto 80) = x"33" and h_r(h0 + 12)(79 downto 72) = x"44" and
              h_r(h0 + 12)(71 downto 64) = x"55" and h_r(h0 + 12)(63 downto 56) = x"66" and
              h_r(h0 + 12)(55 downto 48) = x"77",
              "A B C D E H L as the loads left them, the instruction before included");
        check(h_r(h0 + 13)(47 downto 32) = x"9000", "SP = 9000 at 069C (LD SP just before)");
        check(h_r(h0 + 14)(31 downto 16) = x"1234", "IX = 1234 at 06A0 (LD IX, DD prefix, just before)");
        check(h_r(h0 + 15)(15 downto 0) = x"5678", "IY = 5678 at 06A4 (LD IY, FD prefix, just before)");
        check(h_r(h0 + 15)(111 downto 104) = x"11", "A is still 11 before XOR A");
        check(h_r(h0 + 16)(111 downto 104) = x"00" and h_r(h0 + 16)(103 downto 96) = x"44",
              "A = 00, F = 44 at 06A5, the state XOR A just left");
        check(h_r(h0 + 17)(103 downto 96) = x"45", "F = 45 at 06A6, after SCF (" &
              to_hstring(h_r(h0 + 17)(103 downto 96)) & ")");
        check(h_r(h0 + 17)(95 downto 80) = x"2233" and h_r(h0 + 17)(79 downto 64) = x"4455" and
              h_r(h0 + 17)(63 downto 48) = x"6677", "BC DE HL = 2233 4455 6677 before EXX");
        check(h_r(h0 + 18)(95 downto 80) = x"AA11" and h_r(h0 + 18)(79 downto 64) = x"BB22" and
              h_r(h0 + 18)(63 downto 48) = x"CC33",
              "BC DE HL = AA11 BB22 CC33 at 06A7: the active set after EXX");
        check(h_r(h0 + 18)(47 downto 32) = x"9000" and h_r(h0 + 18)(31 downto 16) = x"1234" and
              h_r(h0 + 18)(15 downto 0) = x"5678" and h_r(h0 + 18)(111 downto 96) = x"0045",
              "SP IX IY A F unchanged across EXX");

        -- ---------------------------------------------------------- end
        errors <= e;
        clks(2);
        if e = 0 then
            report "tb_bp: PASS";
        else
            report "tb_bp: FAIL (" & integer'image(e) & " errors)" severity failure;
        end if;
        done_sim <= true;
        wait;
    end process;

end sim;
