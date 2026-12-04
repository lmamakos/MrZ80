-- tb_fp_freeze: self-checking testbench for the front-panel refresh
-- hold-off (capture freeze) feature (MrZ80, 2026-11).
--
-- The DUT is FrontPanel_Subsystem with a small NUM_LEDS so frames drain
-- quickly, driving a 64-bit capture chain: a Transparent_Capture_Chain
-- (chain bits 0..31, source patT) fed by a Universal_Capture_Chain
-- (chain bits 32..63, source patU; bits 19/20 stretch, short 200-clk
-- hold). A standalone 8-bit Strobe_Capture_Chain on the same
-- latch/shift_en/freeze checks the sticky-flag behaviour across a
-- freeze window. The subsystem's duty sampler latches and shifts the
-- chain continuously (one pass every CB+2 clk plus jitter); the
-- testbench records chain_in (and the strobe chain's chain_out) on every
-- clk with shift_en asserted, which per the documented latch pipeline
-- yields one pass's CB latched bits, chain bit 0 first, and checks the
-- first pass that latches after each check point ("kick").
--
-- Covered:
--   * capture_freeze is high exactly while rfsh_n is low AND mode +4
--     bit 1 is set; the bit resets to 1 and round-trips 0/2 over ports.
--   * S1 baseline (no refresh): the latch captures the live pattern A.
--   * S2 refresh, enabled: the pattern changes to B inside the refresh
--     window, yet the latch still reports A (capture frozen).
--   * S3 release: capture resumes and frames report the live pattern B.
--   * S4 refresh, disabled (+4 bit 1 = 0): the latch reports C through
--     the refresh window, matching the pre-feature behaviour.
--   * S5 re-enable: changes inside the window are ignored again (the
--     frame still reports C).
--   * Strobe chain: a rising edge that arrives while frozen and is
--     still high at release is detected at release (not lost) and held
--     lit by its hold counter; with a latch every pass, the sticky flag
--     alone lasts only until the next pass, so S3 looks inside the hold.
--
-- Pattern A is (re)driven fresh a few clks before every freeze so the
-- stretched bits' hold timers are still loaded when the snapshot is
-- taken; HOLD_CYCLES is short (32 clk on the stretch chain, 200 on the
-- strobe chain) so holds never leak past the drain that separates
-- consecutive checks.
--
-- Run with sim/run_fp_freeze.sh (a few seconds).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_fp_freeze is
end entity;

architecture sim of tb_fp_freeze is
    constant CB : integer := 64;   -- capture-chain length
    constant NL : integer := 4;    -- LED count: drains a frame in ~6k clk

    signal clk           : std_logic := '0';
    signal reset         : std_logic := '1';
    signal refresh_tick  : std_logic := '0';
    signal rfsh_n        : std_logic := '1';
    signal iorq_n        : std_logic := '1';
    signal wr_n          : std_logic := '1';
    signal rd_n          : std_logic := '1';
    signal io_cs         : std_logic := '0';
    signal addr          : std_logic_vector(7 downto 0) := (others => '0');
    signal din           : std_logic_vector(7 downto 0) := (others => '0');
    signal dout          : std_logic_vector(7 downto 0);
    signal latch         : std_logic;
    signal shift_en      : std_logic;
    signal freeze        : std_logic;
    signal chain_in      : std_logic;   -- Transparent chain_out (to DUT)
    signal chain_mid     : std_logic;   -- Universal chain_out -> Transparent
    signal strobe_out    : std_logic;   -- standalone Strobe chain output
    signal led_serial    : std_logic;

    signal patT          : std_logic_vector(31 downto 0) := x"0000_0000";
    signal patU          : std_logic_vector(31 downto 0) := x"0000_0000";
    signal patS          : std_logic_vector(7 downto 0)  := x"00";

    signal mon_bits      : std_logic_vector(0 to CB-1) := (others => '0');
    signal mon_full      : boolean := false;
    signal latch_cnt     : integer := 0;   -- latches seen so far
    signal full_of       : integer := 0;   -- latch number of the pass in mon_bits
    signal snapS         : std_logic_vector(0 to 7) := (others => '0');
    signal done          : boolean := false;

    constant A_T : std_logic_vector(31 downto 0) := x"5A3C_F00F";
    constant A_U : std_logic_vector(31 downto 0) := x"0FF0_AA55";
    constant B_T : std_logic_vector(31 downto 0) := x"A5C3_0FF0";
    constant B_U : std_logic_vector(31 downto 0) := x"F00F_55AA";
    constant C_T : std_logic_vector(31 downto 0) := x"33CC_6699";
    constant C_U : std_logic_vector(31 downto 0) := x"9966_CC33";
    constant D_T : std_logic_vector(31 downto 0) := x"CCCC_3333";
    constant D_U : std_logic_vector(31 downto 0) := x"3333_CCCC";

begin
    clk <= not clk after 10 ns when not done else clk;   -- 50 MHz

    dut : entity work.FrontPanel_Subsystem
        generic map (NUM_LEDS => NL, CHAIN_BITS => CB, SYS_CLK => 50000000)
        port map (
            clk => clk, reset => reset, refresh_tick => refresh_tick,
            rfsh_n => rfsh_n,
            iorq_n => iorq_n, wr_n => wr_n, rd_n => rd_n, io_cs => io_cs,
            addr => addr, din => din, dout => dout,
            latch => latch, shift_en => shift_en, chain_in => chain_in,
            capture_freeze => freeze,
            led_serial => led_serial);

    chainT : entity work.Transparent_Capture_Chain
        generic map (TOTAL_WIDTH => 32)
        port map (
            clk => clk, reset => reset, latch => latch, shift_en => shift_en,
            freeze => freeze,
            combined_data => patT, chain_in => chain_mid, chain_out => chain_in);

    chainU : entity work.Universal_Capture_Chain
        generic map (TOTAL_WIDTH => 32, HOLD_CYCLES => 32,
                    STRETCH_MASK => b"0000_0000_0001_1000_0000_0000_0000_0000")
        port map (
            clk => clk, reset => reset, latch => latch, shift_en => shift_en,
            freeze => freeze,
            combined_data => patU, chain_in => '0', chain_out => chain_mid);

    -- standalone strobe chain: same frame control, own output monitored
    chainS : entity work.Strobe_Capture_Chain
        generic map (TOTAL_WIDTH => 8, HOLD_CYCLES => 200,
                    STROBE_MASK => b"1111_1111")
        port map (
            clk => clk, reset => reset, latch => latch, shift_en => shift_en,
            freeze => freeze,
            combined_data => patS, chain_in => '0', chain_out => strobe_out);

    -- Snapshot monitor: replicates the subsystem's sampling of chain_in.
    -- With the documented latch pipeline the first sample is chain bit 0
    -- (source MSB), then 1, ...; the strobe chain, identical control and
    -- pipeline, presents its MSB (bit 7) first.
    mon : process(clk)
        variable n  : integer := 0;
        variable ns : integer := 0;
    begin
        if rising_edge(clk) then
            if latch = '1' then
                latch_cnt <= latch_cnt + 1;
            end if;
            if shift_en = '1' then
                if n < CB then
                    mon_bits(n) <= chain_in;
                    n := n + 1;
                    if n = CB then mon_full <= true; full_of <= latch_cnt; end if;
                end if;
                if ns < 8 then
                    snapS(ns) <= strobe_out;
                    ns := ns + 1;
                end if;
            else
                n := 0;
                ns := 0;
                mon_full <= false;
            end if;
        end if;
    end process;

    main : process
        procedure clks(n : integer) is
        begin
            for i in 1 to n loop wait until rising_edge(clk); end loop;
        end procedure;

        procedure fail(msg : string) is
        begin
            report "FAIL: " & msg severity failure;
        end procedure;

        procedure io_wr(off : integer; d : integer) is
        begin
            addr <= std_logic_vector(to_unsigned(16#A0# + off, 8));
            din  <= std_logic_vector(to_unsigned(d, 8));
            io_cs <= '1'; iorq_n <= '0';
            clks(2);
            wr_n <= '0';
            clks(6);
            wr_n <= '1'; iorq_n <= '1'; io_cs <= '0';
            clks(6);
        end procedure;

        procedure io_rd(off : integer; d : out integer) is
        begin
            addr <= std_logic_vector(to_unsigned(16#A0# + off, 8));
            io_cs <= '1'; iorq_n <= '0';
            clks(2);
            rd_n <= '0';
            clks(5);
            d := to_integer(unsigned(dout));
            clks(1);
            rd_n <= '1'; iorq_n <= '1'; io_cs <= '0';
            clks(6);
        end procedure;

        -- Kick one frame and check its entire snapshot (chain bits 0..CB-1
        -- against expT/expU, chain bit k = expT(31-k) for k<32 else
        -- expU(63-k)) plus the strobe chain's 8 bits (its MSB first).
        -- Then drain the LED phase so the controller is back in IDLE.
        procedure kick(tag : string; expT, expU : std_logic_vector(31 downto 0);
                     expS : std_logic_vector(0 to 7)) is
            variable ok : boolean := true;
            variable e  : std_logic;
            variable l0 : integer;
        begin
            -- The duty sampler latches the chain continuously (one pass
            -- every CB+2 clk plus jitter); refresh_tick only closes a
            -- display window. Check the first pass that STARTS after this
            -- point: skip a pass already in flight.
            refresh_tick <= '1';
            clks(1);
            refresh_tick <= '0';
            l0 := latch_cnt;
            while not (mon_full and full_of > l0) loop
                wait until rising_edge(clk);
            end loop;
            for k in 0 to CB-1 loop
                if k < 32 then e := expT(31-k); else e := expU(63-k); end if;
                if mon_bits(k) /= e then
                    report "FAIL " & tag & ": chain bit " & integer'image(k)
                         & " got " & std_logic'image(mon_bits(k))
                         & " want " & std_logic'image(e) severity error;
                    ok := false;
                end if;
            end loop;
            for j in 0 to 7 loop
                if snapS(j) /= expS(j) then
                    report "FAIL " & tag & ": strobe bit " & integer'image(7-j)
                         & " got " & std_logic'image(snapS(j))
                         & " want " & std_logic'image(expS(j)) severity error;
                    ok := false;
                end if;
            end loop;
            if not ok then fail(tag); end if;
            report "ok: " & tag;
            wait until shift_en = '0';   -- let the snapshot burst finish
            clks(9000);                 -- drain the LED shift phase (~6k clk)
        end procedure;

        variable d : integer;
    begin
        -- reset + RAM init (~2050 clk)
        reset <= '1'; clks(10); reset <= '0'; clks(2500);

        ---------------------------------------------------------------
        report "F0: refresh hold-off enabled by default (+4 = 06: bit 1 + LED lamp model)";
        io_rd(4, d);
        if d /= 16#06# then fail("mode after reset = " & integer'image(d) & ", expected 06"); end if;
        if freeze /= '0' then fail("capture_freeze active while rfsh_n high"); end if;

        ---------------------------------------------------------------
        report "S1: baseline, no refresh -- latch sees the live pattern";
        patT <= A_T; patU <= A_U;
        clks(6);
        kick("S1 live A", A_T, A_U, (others => '0'));

        ---------------------------------------------------------------
        report "S2: refresh with hold-off ON -- B driven inside the window is ignored";
        patT <= (others => '0'); patU <= (others => '0');
        clks(4);
        patT <= A_T; patU <= A_U;      -- fresh A (reloads the stretch holds)
        patS <= b"0000_0001";         -- strobe bit 0 edge, seen before the freeze
        clks(4);
        rfsh_n <= '0';
        clks(1);
        if freeze /= '1' then fail("capture_freeze low while rfsh_n low and enabled"); end if;
        patT <= B_T; patU <= B_U;     -- bus "changes" mid-refresh (I:R territory)
        patS <= b"0000_0011";        -- strobe bit 1 rises while frozen, stays high
        clks(8);
        kick("S2 frozen holds A", A_T, A_U, (7 => '1', others => '0'));
        rfsh_n <= '1';

        ---------------------------------------------------------------
        report "S3: release -- capture resumes on the live pattern";
        -- 60 clk: the 32-clk stretch holds of A expire, but both strobe
        -- holds are still running: bit 0 (edge before the freeze, countdown
        -- paused while frozen) and bit 1 (edge detected at release).
        clks(60);
        kick("S3 live B after release", B_T, B_U, (6 => '1', 7 => '1', others => '0'));

        ---------------------------------------------------------------
        report "S4: refresh with hold-off OFF (+4 bit 1 = 0) samples through";
        io_wr(4, 0);
        io_rd(4, d);
        if d /= 16#00# then fail("+4 readback after write 00 = " & integer'image(d)); end if;
        rfsh_n <= '0';
        clks(1);
        if freeze /= '0' then fail("capture_freeze active while hold-off disabled"); end if;
        patT <= C_T; patU <= C_U;
        patS <= (others => '0');
        clks(45);  -- let the 32-clk stretch holds from pattern B expire before
                   -- this frame's snapshot sources are frozen by the latch
        kick("S4 legacy C through refresh", C_T, C_U, (others => '0'));

        ---------------------------------------------------------------
        report "S5: re-enable -- changes inside the window are ignored again";
        io_wr(4, 2);
        io_rd(4, d);
        if d /= 16#02# then fail("+4 readback after write 02 = " & integer'image(d)); end if;
        clks(1);
        if freeze /= '1' then fail("capture_freeze low after re-enable with rfsh_n low"); end if;
        patT <= (others => '0'); patU <= (others => '0');
        clks(4);
        patT <= C_T; patU <= C_U;     -- fresh C, still inside the refresh window
        clks(4);
        patT <= D_T; patU <= D_U;     -- D driven while frozen
        clks(8);
        kick("S5 frozen holds C", C_T, C_U, (others => '0'));
        rfsh_n <= '1';
        clks(2);
        if freeze /= '0' then fail("capture_freeze stuck after refresh ended"); end if;

        report "PASS";
        done <= true;
        wait;
    end process;
end architecture;
