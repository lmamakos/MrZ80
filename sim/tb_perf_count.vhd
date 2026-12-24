-- tb_perf_count.vhd - the performance counters (Components/TIMER/PerfCounters.vhd) on the
-- whole machine, running sim/perf_count.asm.
--
--   A  known pieces of code: every counter against the number worked out by hand,
--      at 10, 16.7 and 25 MHz. The T-states are the T80's: an I/O cycle takes 3, not
--      4, an indexed operand 16 where a Z-80 has 19 and so on
--   B  the same work over and over: the cache counters against a model of the cache,
--      T-states and waits against the bench's own count, clocks against the time it took
--   C  ... with the SSP parking the CPU at random moments and, meanwhile, reading the
--      counters itself: the counters stand still, and the work costs what it did
--   D  ... with an execute breakpoint in the loop: the same, the JR $ is not counted
--   E  ... and at the other speeds: only waits, clocks and the cache differ
--   F  a CPU reset leaves the counters alone
--   G  the lamps: as many pulses as events, all CACHE_PULSE_LEN clk long
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_perf_count is
    generic (BIN : string := "/tmp/perf_count.bin"; SPEED0 : natural := 2; SEED : positive := 1;
             BP_AT : natural := 0;                   -- bpt in perf_count.asm, physical
             PART : natural := 1);              -- 1: A, B, C;  2: D, E, F.  G is always checked
end entity;

architecture sim of tb_perf_count is
    type file_t is file of character;
    type mem_t is array (0 to 16#2FFF#) of std_logic_vector(7 downto 0);
    signal ram_s : mem_t := (others => x"00");              -- block RAM as written
    type rec_t is array (0 to 11) of integer;

    signal clk, clk_ram : std_logic := '0';
    signal done : boolean := false;
    signal n_reset : std_logic := '0';
    signal speed : std_logic_vector(1 downto 0) := std_logic_vector(to_unsigned(SPEED0, 2));
    signal dl_a : std_logic_vector(15 downto 0) := (others => '0');
    signal dl_d : std_logic_vector(7 downto 0) := (others => '0');
    signal dl_we : std_logic := '0';
    signal s_a : std_logic_vector(26 downto 0);
    signal s_din, s_dout : std_logic_vector(7 downto 0);
    signal s_we, s_rd, s_rdy : std_logic;
    signal s_line : std_logic_vector(31 downto 0);

    signal busrq, held, clr, xsup, arm : std_logic := '0';
    signal busrq_n, busak_n, hit : std_logic;
    signal cfg : std_logic_vector(127 downto 0) := (others => '0');
    signal e_own : std_logic := '0';
    signal e_iorq_n, e_rd_n, e_wr_n : std_logic := '1';
    signal e_a : std_logic_vector(15 downto 0) := x"00D9";
    signal e_do : std_logic_vector(7 downto 0) := x"00";
    signal e_di : std_logic_vector(7 downto 0);

    signal t2 : std_logic;
    signal cen, wait_n, rd_n, wr_n, m_out, m_sdram, wren, c_on, pcs_n, iowr_n : std_logic;
    signal phys : std_logic_vector(27 downto 0);
    signal b_a : std_logic_vector(15 downto 0);
    signal b_d, cdout : std_logic_vector(7 downto 0);
    signal rounds, stage, hits : natural := 0;
    signal wrec, mrec, mlat : rec_t := (others => 0);       -- the last round's; the model's
    signal lamp, evs : std_logic_vector(3 downto 0);
    signal n_ev, n_lamp, bad_lamp : natural := 0;

    function rec(m : mem_t; at : natural) return rec_t is
        variable r : rec_t;
        variable v : unsigned(63 downto 0);
    begin
        for i in 0 to 11 loop
            for k in 0 to 7 loop v(8*k+7 downto 8*k) := unsigned(m(at + 8*i + k)); end loop;
            assert v(63 downto 31) = 0 report "a count of 2^31 or more" severity failure;
            r(i) := to_integer(v(30 downto 0));
        end loop;
        return r;
    end function;
    function str(r : rec_t) return string is
        variable l : std.textio.line;
    begin
        for i in 0 to 11 loop std.textio.write(l, integer'image(r(i)) & " "); end loop;
        return l.all;
    end function;
begin
    clk     <= not clk after 10 ns when not done;
    clk_ram <= not clk_ram after 5.17 ns when not done;

    dut : entity work.MicrocomputerZ80CPM(struct)
        port map (
            N_RESET => n_reset, clk => clk, baud_increment => x"0970", cpu_speed => speed,
            rxd1 => '1', txd1 => open, rts1 => open, cts1 => '0',
            rxd2 => '1', txd2 => open, rts2 => open,
            sdCS => open, sdMOSI => open, sdMISO => '1', sdSCLK => open, driveLED => open,
            fpLED_serial => open,
            sdram_addr => s_a, sdram_din => s_din, sdram_we => s_we, sdram_rd => s_rd,
            sdram_dout => s_dout, sdram_line => s_line, sdram_ready => s_rdy,
            bin_loaded => '1', boot_to_blockram => '1',
            dl_bram_addr => dl_a, dl_bram_data => dl_d, dl_bram_we => dl_we,
            ssp_busrq_n => busrq_n, ssp_busack_n => busak_n,
            ssp_eng_own => e_own, ssp_eng_addr => e_a, ssp_eng_dout => e_do,
            ssp_eng_iorq_n => e_iorq_n, ssp_eng_rd_n => e_rd_n, ssp_eng_wr_n => e_wr_n,
            ssp_cpu_din => e_di,
            ssp_bp_cfg => cfg, ssp_bp_arm => arm, ssp_bp_xsup => xsup, ssp_bp_hit => hit);
    ram : entity work.sdram_cdc_fake(sim)
        port map (clk_sys => clk, clk_ram => clk_ram, sdram_we_mux => s_we, sdram_rd_mux => s_rd,
                  sdram_addr_mux => s_a, sdram_din_mux => s_din, sdram_ready_mux => s_rdy,
                  sdram_dout_mux => s_dout, sdram_line_mux => s_line);

    cen     <= << signal dut.cpu_cen : std_logic >>;
    wait_n  <= << signal dut.cpu_wait_n : std_logic >>;
    rd_n    <= << signal dut.t80_rd_n : std_logic >>;
    wr_n    <= << signal dut.t80_wr_n : std_logic >>;
    m_out   <= << signal dut.mmu_req_mem_out : std_logic >>;
    m_sdram <= << signal dut.phys_in_sdram : std_logic >>;
    phys    <= << signal dut.mmu_phys_addr : std_logic_vector(27 downto 0) >>;
    wren    <= << signal dut.bram_wren : std_logic >>;
    b_a     <= << signal dut.bram_address : std_logic_vector(15 downto 0) >>;
    b_d     <= << signal dut.bram_data : std_logic_vector(7 downto 0) >>;
    cdout   <= << signal dut.cpuDataOut : std_logic_vector(7 downto 0) >>;
    c_on    <= << signal dut.cache_on : std_logic >>;
    pcs_n   <= << signal dut.n_perfCS : std_logic >>;
    iowr_n  <= << signal dut.n_ioWR : std_logic >>;
    t2      <= '1' when << signal dut.cpu1.TState : std_logic_vector(2 downto 0) >> = "010" else '0';
    lamp    <= << signal dut.fpChainCache.combined_data : std_logic_vector(3 downto 0) >>;
    evs     <= << signal dut.cache_ev : std_logic_vector(3 downto 0) >>;

    -- block RAM
    process (clk)
        variable last : std_logic := '0';
        variable a : natural;
    begin
        if rising_edge(clk) then
            if wren = '1' and n_reset = '1' then
                a := to_integer(unsigned(b_a));
                if a < 16#3000# then ram_s(a) <= b_d; end if;
                if last = '0' and a = 16#0900# then
                    if b_d /= x"00" or rounds > 0 then
                        rounds <= rounds + 1; wrec <= rec(ram_s, 16#2000#); mrec <= mlat;
                    end if;
                end if;
                if a = 16#0902# then stage <= to_integer(unsigned(b_d)); end if;
            end if;
            last := wren;
        end if;
    end process;

    -- the bridge's hold on a hit
    busrq_n <= not (busrq or held or hit);
    process (clk)
    begin
        if rising_edge(clk) then
            if hit = '1' then held <= '1'; hits <= hits + 1; end if;
            if clr = '1' then held <= '0'; end if;
        end if;
    end process;

    -- a model of the cache: 2048 lines of 4 bytes, write-through, replaced by reads only;
    -- and the time between two commands of the program
    process (clk)
        type tags_t is array (0 to 2047) of integer;
        variable tags : tags_t := (others => -1);
        variable n : rec_t := (others => 0);
        variable line, idx, t : natural := 0;
        variable wr_q, cmd_q : std_logic := '0';
        variable w, c : std_logic;
        variable t_v : boolean := false;
        variable t_w : natural := 0;
    begin
        if rising_edge(clk) then
            t := t + 1;
            if c_on = '0' then tags := (others => -1); end if;
            line := to_integer(unsigned(phys(26 downto 2))); idx := line mod 2048;
            w := busak_n and m_out and m_sdram and not wr_n;
            if c_on = '1' and busak_n = '1' and m_out = '1' and m_sdram = '1' then
                if rd_n = '0' and cen = '1' and wait_n = '1' then
                    if tags(idx) = line then n(0) := n(0) + 1; else n(1) := n(1) + 1; end if;
                    tags(idx) := line;
                elsif w = '1' and wr_q = '0' then
                    if tags(idx) = line then n(2) := n(2) + 1; else n(3) := n(3) + 1; end if;
                end if;
            end if;
            wr_q := w;
            c := busak_n and not (pcs_n or iowr_n);
            -- as the counters do it: the T-state before this one, at its end
            if cen = '1' then
                if t_v then n(4) := n(4) + 1; n(8) := n(8) + t_w; end if;
                t_v := busak_n = '1'; t_w := 0;
                if t2 = '1' and wait_n = '0' then t_w := 1; end if;
            end if;
            if c = '1' and cmd_q = '0' then
                n(9) := t;
                mlat <= n;
                if cdout(1) = '1' then n := (others => 0); t := 0; end if;
            end if;
            cmd_q := c;
        end if;
    end process;

    -- the lamps
    process (clk)
        type len_t is array (0 to 3) of natural;
        variable len : len_t := (others => 0);
        variable ne, nl, nb : natural := 0;
    begin
        if rising_edge(clk) then
            for i in 0 to 3 loop
                if evs(i) = '1' then ne := ne + 1; end if;
                if lamp(3 - i) = '1' then len(i) := len(i) + 1;
                elsif len(i) > 0 then
                    nl := nl + 1;
                    if len(i) /= 5 then nb := nb + 1; end if;
                    len(i) := 0;
                end if;
            end loop;
            n_ev <= ne; n_lamp <= nl; bad_lamp <= nb;
        end if;
    end process;

    process
        file f : file_t;
        variable c : character;
        variable s1, s2 : positive;
        variable r : real;
        variable n, fails, checks, parks, h0, r0 : natural := 0;
        variable e, x, base, s, z : rec_t;
        impure function rnd(m : positive) return integer is
        begin uniform(s1, s2, r); return integer(floor(r * real(m))); end function;
        procedure clocks(k : natural) is
        begin for i in 1 to k loop wait until falling_edge(clk); end loop; end procedure;
        procedure check(ok : boolean; msg : string) is
        begin
            checks := checks + 1;
            if not ok then
                fails := fails + 1;
                if fails < 25 then report "FAIL: " & msg severity warning; end if;
            end if;
        end procedure;
        -- record i less the empty one: T without waits, instructions, in, out, M1, interrupts
        procedure known(i : natural; t, ins, inp, outp, m1, ints : natural) is
        begin
            x := rec(ram_s, 16#1000# + 96*i);
            check(x(4) - x(8) - (e(4) - e(8)) = t and x(5) - e(5) = ins and x(6) - e(6) = inp and
                  x(7) - e(7) = outp and x(10) - e(10) = m1 and x(11) = ints,
                  "A: record " & integer'image(i) & ": " & str(x) & " empty: " & str(e));
        end procedure;
        -- one byte of the port, by the SSP's bus engine
        procedure eng(wr : boolean; variable d : inout std_logic_vector(7 downto 0)) is
        begin
            e_own <= '1'; e_do <= d; clocks(5); e_iorq_n <= '0';
            if wr then e_wr_n <= '0'; else e_rd_n <= '0'; end if;
            clocks(10);
            if not wr then d := e_di; end if;
            e_iorq_n <= '1'; e_wr_n <= '1'; e_rd_n <= '1'; clocks(5); e_own <= '0'; clocks(1);
        end procedure;
        procedure eng_read(variable q : out rec_t) is
            variable m : mem_t := (others => x"00");
            variable d : std_logic_vector(7 downto 0) := x"01";
        begin
            eng(true, d);
            for i in 0 to 95 loop eng(false, d); m(i) := d; end loop;
            q := rec(m, 0);
        end procedure;
        procedure go is                             -- let the CPU run until it is off the bus
        begin
            busrq <= '0';
            loop clocks(1); exit when busak_n = '1'; end loop;
        end procedure;
        -- continue from the breakpoint: one instruction with x_sup, then on
        procedure cont is
        begin
            busrq <= '1'; clr <= '1'; clocks(1); clr <= '0'; xsup <= '1';
            go; busrq <= '1';
            while busak_n = '1' loop clocks(1); end loop;
            xsup <= '0'; go;
        end procedure;
        procedure round is                          -- the next whole round
        begin
            r0 := rounds;
            for i in 1 to 40000 loop exit when rounds >= r0 + 2; clocks(20); end loop;
            assert rounds >= r0 + 2 report "the program stopped" severity failure;
            clocks(3);
        end procedure;
        -- the same work: T-states without waits, instructions, I/O, M1, interrupts
        procedure same(msg : string) is
        begin
            check(wrec(4) - wrec(8) = base(4) - base(8) and wrec(5) = base(5) and wrec(6) = base(6)
                  and wrec(7) = base(7) and wrec(10) = base(10) and wrec(11) = 0, msg & ": " & str(wrec));
        end procedure;
        procedure cache_same(msg : string) is
        begin
            check(wrec(0 to 3) = base(0 to 3) and wrec(0 to 3) = mrec(0 to 3),
                  msg & ", cache: " & str(wrec) & " model: " & str(mrec));
        end procedure;
    begin
        s1 := 77 + SEED; s2 := 1000 + SEED * 13;
        file_open(f, BIN, read_mode); n := 0;
        wait for 200 ns;
        while not endfile(f) loop
            read(f, c);
            dl_a <= std_logic_vector(to_unsigned(n, 16));
            dl_d <= std_logic_vector(to_unsigned(character'pos(c), 8)); dl_we <= '1';
            clocks(1); n := n + 1;
        end loop;
        dl_we <= '0'; clocks(10); n_reset <= '1';
        for i in 1 to 6000 loop exit when stage = 16#AA#; clocks(100); end loop;
        assert stage = 16#AA# report "the program does not run" severity failure;

        if PART = 1 then
        -- A
        x := rec(ram_s, 16#1000#);
        check(x(5) > 5 and x(5) < 12 and x(7) = 0, "A: at the start: " & str(x));
        e := rec(ram_s, 16#1000# + 96);
        report "empty: " & str(e);
        check(e(5) = 2 and e(7) = 1 and e(6) = 0 and e(11) = 0 and e(4) = 17, "A: empty: " & str(e));
        known(2, 40, 10, 0, 0, 10, 0);
        x := rec(ram_s, 16#1000# + 2*96);
        n := 5; if SPEED0 = 1 then n := 3; elsif SPEED0 = 2 then n := 2; end if;
        check(x(9) - e(9) = 40 * n and x(8) = 0, "A: clocks of ten NOPs: " & str(x));
        known(3, 8 + 8 + 16 + 17, 4, 0, 0, 8, 0);
        known(4, 30, 3, 1, 2, 3, 0);
        known(5, 15*17 + 14, 16, 0, 0, 32, 0);
        known(6, 7*17 + 14, 8, 8, 0, 16, 0);
        known(7, 7*13, 7, 0, 0, 7, 0);
        if SPEED0 = 0 then
            check(x(0) + x(1) + x(2) + x(3) = 0, "A: cache off: " & str(x));
        else
            check(x(0) = 2 and x(1) = 3 and x(2) = 1 and x(3) = 1 and x(8) > 3, "A: cache: " & str(x));
        end if;
        -- HALT, NOP; push af, ld, out, pop af, ei, ret
        x := rec(ram_s, 16#1000# + 8*96);
        check(x(11) = 1 and x(5) - e(5) = 8 and x(7) - e(7) = 1 and x(10) - e(10) > 100, "A: interrupt: " & str(x));
        known(9, 0, 0, 0, 0, 0, 0);
        x := rec(ram_s, 16#1000# + 10*96);          -- latched again at once: 100 NOPs are gone
        check(x(4) > e(4) and x(5) < 700, "A: latch without reset: " & str(x));
        check(ram_s(16#1000# + 11*96) = x"00" and ram_s(16#1001# + 11*96) = x"00", "A: past the end");

        end if;

        -- B
        round; round; base := wrec;
        report "round: " & str(base);
        report "model: " & str(mrec);
        for i in 1 to 2 loop
            round; same("B");
            cache_same("B");
            check(wrec(9) = mrec(9) and wrec(4) = mrec(4) and wrec(8) = mrec(8), "B: T-states, waits, clocks: " & str(wrec) & " model: " & str(mrec));
            check((wrec(8) > 0) = (SPEED0 /= 0) or wrec(8) > 0, "B: no waits");
        end loop;
        if SPEED0 = 0 then check(base(0) + base(1) + base(2) + base(3) = 0, "B: cache off");
        else check(base(0) > 250 and base(1) > 40 and base(2) > 20 and base(3) > 20, "B: events"); end if;

        -- C
        if PART = 1 then
        for k in 1 to 2 loop
            r0 := rounds + 1;
            while rounds < r0 + 1 loop
                clocks(1 + rnd(400));
                busrq <= '1';
                while busak_n = '1' loop clocks(1); end loop;
                parks := parks + 1; clocks(rnd(8));
                if rnd(4) = 0 then
                    eng_read(s); clocks(rnd(50)); eng_read(z);
                    check(s = z, "C: the counters move while the CPU is parked: " & str(s) & " / " & str(z));
                end if;
                go;
            end loop;
            clocks(3);
        end loop;
        -- a latch by the SSP in the middle of the program's INIR would spoil that
        -- record: let one round pass, then park without reading
        round;
        for k in 1 to 3 loop
            r0 := rounds + 1;
            while rounds < r0 + 1 loop
                clocks(1 + rnd(200)); busrq <= '1';
                while busak_n = '1' loop clocks(1); end loop;
                parks := parks + 1; clocks(rnd(40)); go;
            end loop;
            clocks(3); same("C: parked"); cache_same("C");
        end loop;

        end if;

        if PART = 2 then
        -- D
        arm <= '1'; cfg(31 downto 0) <= "1001" & std_logic_vector(to_unsigned(BP_AT, 28));
        for k in 1 to 2 loop
            r0 := rounds + 1; h0 := hits;
            while rounds < r0 + 1 loop
                clocks(1);
                if held = '1' and busak_n = '0' then clocks(rnd(30)); cont; end if;
            end loop;
            clocks(3);
            check(hits >= h0 + 24, "D: " & integer'image(hits - h0) & " hits");
            same("D: breakpoint");
            check(wrec(0 to 3) = base(0 to 3), "D, cache: " & str(wrec));
        end loop;
        arm <= '0'; cfg <= (others => '0');
        if held = '1' then cont; end if;
        round;

        -- E
        for k in 0 to 2 loop
            speed <= std_logic_vector(to_unsigned(k, 2)); clocks(3000);
            round; same("E: speed " & integer'image(k));
            check((wrec(0) = 0) = (k = 0), "E: hits at speed " & integer'image(k));
            check(wrec(0 to 3) = mrec(0 to 3) and wrec(9) = mrec(9), "E: " & str(wrec) & " model: " & str(mrec));
        end loop;

        -- F
        busrq <= '1'; while busak_n = '1' loop clocks(1); end loop;
        eng_read(s); go;
        clocks(5); n_reset <= '0'; clocks(1000); n_reset <= '1';
        clocks(1);
        while stage /= 0 loop clocks(20); end loop;
        clocks(4000);                               -- record 0 is written
        x := rec(ram_s, 16#1000#);
        check(x(4) > s(4) and x(4) < s(4) + 400 and x(5) > s(5) and x(5) < s(5) + 60,
              "F: before the reset: " & str(s) & " after: " & str(x));

        end if;

        -- G
        check((n_ev > 1000 or SPEED0 = 0) and n_ev - n_lamp < 5 and n_lamp <= n_ev, "G: " & integer'image(n_ev) & " events, "
              & integer'image(n_lamp) & " pulses");
        check(bad_lamp = 0, "G: " & integer'image(bad_lamp) & " pulses of the wrong length");

        assert fails = 0 report "tb_perf_count: " & integer'image(fails) & " of " & integer'image(checks)
            & " checks failed" severity failure;
        report "tb_perf_count: PASS (" & integer'image(checks) & " checks, " & integer'image(rounds) & " rounds, "
            & integer'image(parks) & " parks, " & integer'image(hits) & " breakpoint hits)";
        done <= true; std.env.stop;
    end process;
end architecture;
