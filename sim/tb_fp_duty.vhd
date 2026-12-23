-- tb_fp_duty: self-checking testbench for the front panel's duty-cycle
-- display (FP_Duty_Sampler + the FrontPanel_Subsystem renderer and its
-- lamp models).
--
-- The DUT drives a 16-bit Transparent_Capture_Chain whose bits are
-- periodic test signals of known duty cycle; the LED string is 16 LEDs
-- (identity map), each set to ON = white, OFF = black, brightness 0xFF,
-- so a decoded LED's red channel is ~255 * light level. The WS2812
-- decoder is the one from tb_frontpanel.
--
-- Chain position k (LED k) = sig(k):
--     0: always 0            1: always 1
--     2: 50%  (period 8)     3: 9/37  = 24.3%
--     4: 76/101 = 75.2%      5: 10%   (period 1000)
--     6: 1/13 = 7.7%, a single-clock pulse every 13 clk
--     7: step signal driven by the bench (lamp-dynamics tests)
--     8..15: 0
--
-- Covered:
--   * +4 resets to 06 (LED model)
--   * D1 LED model: every test signal's LED shows its duty within
--     +-TOL counts, including the 1-clk pulse train
--   * D2 snapshot model (+4 = 02): every LED is exactly ON or OFF, and
--     the steady signals are right
--   * D3 incandescent model (+4 = 0A): a 0->1 step rises over several
--     frames, monotonically, to exactly full; a 1->0 step falls
--     monotonically to exactly 0, taking longer than the rise
--   * D4 OSD override: osd_lamp forces snapshot over the Z-80's LED
--     selection without changing +4's readback; "1xx" releases it
--   * D6 title line indicators: default map, duty, own registers, lamp
--     models, independence from framebuffer mode and panel brightness
--   * D5 LED model follows a step within one window (no lag)
--
-- Run with sim/run_fp_duty.sh (a minute or so).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_fp_duty is
end tb_fp_duty;

architecture sim of tb_fp_duty is
    constant NL  : integer := 16;
    constant CB  : integer := 16;
    constant TOL : integer := 6;     -- counts of 255
    constant FULL : integer := 254;  -- 255 * 256 * 255 >> 16

    signal clk          : std_logic := '0';
    signal reset        : std_logic := '1';
    signal refresh_tick : std_logic := '0';
    signal iorq_n       : std_logic := '1';
    signal wr_n         : std_logic := '1';
    signal rd_n         : std_logic := '1';
    signal io_cs        : std_logic := '0';
    signal addr         : std_logic_vector(7 downto 0) := (others => '0');
    signal din          : std_logic_vector(7 downto 0) := (others => '0');
    signal dout         : std_logic_vector(7 downto 0);
    signal latch        : std_logic;
    signal shift_en     : std_logic;
    signal chain_in     : std_logic;
    signal led_serial   : std_logic;
    signal osd_lamp     : std_logic_vector(2 downto 0) := "100";
    signal ind_cs       : std_logic := '0';
    signal ind_sel      : std_logic_vector(3 downto 0) := "0000";
    signal ind_level    : std_logic_vector(7 downto 0);
    signal ind_used     : std_logic;
    signal done         : boolean := false;

    signal sig          : std_logic_vector(0 to CB-1) := (others => '0');
    signal pat          : std_logic_vector(CB-1 downto 0);
    signal step         : std_logic := '0';

    type frame_t is array (0 to NL-1) of std_logic_vector(23 downto 0); -- R,G,B
    signal last_frame   : frame_t;
    signal frames_done  : integer := 0;
begin
    clk <= not clk after 10 ns when not done else clk;   -- 50 MHz

    -- Test signals, all synchronous to clk.
    gen : process(clk)
        variable c8, c37, c101, c1000, c13 : integer := 0;
    begin
        if rising_edge(clk) then
            c8    := (c8 + 1) mod 8;
            c37   := (c37 + 1) mod 37;
            c101  := (c101 + 1) mod 101;
            c1000 := (c1000 + 1) mod 1000;
            c13   := (c13 + 1) mod 13;
            sig(0) <= '0';
            sig(1) <= '1';
            if c8 < 4 then sig(2) <= '1'; else sig(2) <= '0'; end if;
            if c37 < 9 then sig(3) <= '1'; else sig(3) <= '0'; end if;
            if c101 < 76 then sig(4) <= '1'; else sig(4) <= '0'; end if;
            if c1000 < 100 then sig(5) <= '1'; else sig(5) <= '0'; end if;
            if c13 = 0 then sig(6) <= '1'; else sig(6) <= '0'; end if;
            sig(7) <= step;
        end if;
    end process;

    -- chain position k is the k-th bit shifted out = combined_data(CB-1-k)
    pk : for k in 0 to CB-1 generate
        pat(CB-1-k) <= sig(k);
    end generate;

    dut : entity work.FrontPanel_Subsystem
        generic map (NUM_LEDS => NL, CHAIN_BITS => CB, SYS_CLK => 50000000)
        port map (
            clk => clk, reset => reset, refresh_tick => refresh_tick,
            iorq_n => iorq_n, wr_n => wr_n, rd_n => rd_n, io_cs => io_cs,
            addr => addr, din => din, dout => dout,
            latch => latch, shift_en => shift_en, chain_in => chain_in,
            osd_lamp => osd_lamp,
            led_serial => led_serial,
            ind_cs => ind_cs, ind_sel => ind_sel, ind_level => ind_level, ind_used => ind_used);

    chain : entity work.Transparent_Capture_Chain
        generic map (TOTAL_WIDTH => CB)
        port map (
            clk => clk, reset => reset, latch => latch, shift_en => shift_en,
            combined_data => pat, chain_in => '0', chain_out => chain_in);

    -- 0.8 ms windows: ~2000 passes of 18..21 clk (under the 4095 cap);
    -- a 16-LED frame takes ~0.5 ms to send.
    tick : process
    begin
        while not done loop
            for i in 1 to 40000 loop wait until rising_edge(clk); end loop;
            refresh_tick <= '1';
            wait until rising_edge(clk);
            refresh_tick <= '0';
        end loop;
        wait;
    end process;

    -- WS2812 decoder (as tb_frontpanel).
    decode : process(clk)
        variable prev : std_logic := '0';
        variable hi, lo : integer := 0;
        variable acc : std_logic_vector(23 downto 0) := (others => '0');
        variable nb, idx : integer := 0;
        variable cur : frame_t;
    begin
        if rising_edge(clk) then
            if led_serial = '1' then
                if prev = '0' then
                    if lo > 200 then idx := 0; nb := 0; end if;
                    hi := 1;
                else
                    hi := hi + 1;
                end if;
                lo := 0;
            else
                if prev = '1' then
                    if hi > 26 then acc := acc(22 downto 0) & '1';
                    else acc := acc(22 downto 0) & '0'; end if;
                    nb := nb + 1;
                    if nb = 24 then
                        nb := 0;
                        if idx < NL then
                            cur(idx) := acc(15 downto 8) & acc(23 downto 16) & acc(7 downto 0);
                        end if;
                        idx := idx + 1;
                        if idx = NL then
                            last_frame  <= cur;
                            frames_done <= frames_done + 1;
                        end if;
                    end if;
                end if;
                lo := lo + 1;
            end if;
            prev := led_serial;
        end if;
    end process;

    main : process
        type exp_t is array (0 to 6) of integer;
        -- expected light (of 255) per test signal in the LED model
        constant EXP : exp_t := (0, FULL, 127, 62, 191, 25, 20);
        type exp_t8 is array (0 to 7) of integer;
        variable used : boolean;
        variable d, v, prev_v, n_up, n_dn : integer;
        variable seen_mid : boolean;

        procedure clks(n : integer) is
        begin
            for i in 1 to n loop wait until rising_edge(clk); end loop;
        end procedure;

        procedure fail(msg : string) is
        begin
            report "FAIL: " & msg severity failure;
        end procedure;

        procedure io_wr(off : integer; dd : integer) is
        begin
            addr <= std_logic_vector(to_unsigned(16#A0# + off, 8));
            din  <= std_logic_vector(to_unsigned(dd, 8));
            io_cs <= '1'; iorq_n <= '0';
            clks(2);
            wr_n <= '0';
            clks(6);
            wr_n <= '1'; iorq_n <= '1'; io_cs <= '0';
            clks(6);
        end procedure;

        procedure io_rd(off : integer; dd : out integer) is
        begin
            addr <= std_logic_vector(to_unsigned(16#A0# + off, 8));
            io_cs <= '1'; iorq_n <= '0';
            clks(2);
            rd_n <= '0';
            clks(5);
            dd := to_integer(unsigned(dout));
            clks(1);
            rd_n <= '1'; iorq_n <= '1'; io_cs <= '0';
            clks(6);
        end procedure;

        constant LVL : exp_t8 := (0, 255, 128, 62, 193, 26, 20, 0);

        procedure ind_wr(off : integer; dd : integer) is
        begin
            addr <= std_logic_vector(to_unsigned(16#A8# + off, 8));
            din  <= std_logic_vector(to_unsigned(dd, 8));
            ind_cs <= '1'; iorq_n <= '0';
            clks(2);
            wr_n <= '0';
            clks(6);
            wr_n <= '1'; iorq_n <= '1'; ind_cs <= '0';
            clks(6);
        end procedure;

        procedure ind_get(i : integer; level : out integer; used : out boolean) is
        begin
            ind_sel <= std_logic_vector(to_unsigned(i, 4));
            clks(3);
            level := to_integer(unsigned(ind_level));
            used  := ind_used = '1';
        end procedure;

        procedure ind_near(i, level, want : integer) is
        begin
            if abs (level - want) > TOL then
                fail("D6: indicator " & integer'image(i) & " = " & integer'image(level)
                     & ", expected " & integer'image(want));
            end if;
        end procedure;

        procedure wait_frames(n : integer) is
            variable target : integer;
        begin
            target := frames_done + n;
            while frames_done < target loop wait until rising_edge(clk); end loop;
        end procedure;

        impure function red(i : integer) return integer is
        begin
            return to_integer(unsigned(last_frame(i)(23 downto 16)));
        end function;

        procedure check_white(i : integer; tag : string) is
        begin
            -- the blend is per channel and the colours are white/black,
            -- so all three channels must agree
            if last_frame(i)(23 downto 16) /= last_frame(i)(15 downto 8) or
               last_frame(i)(23 downto 16) /= last_frame(i)(7 downto 0) then
                fail(tag & ": LED " & integer'image(i) & " not grey: "
                     & to_hstring(last_frame(i)));
            end if;
        end procedure;

        procedure check_duty(tag : string) is
        begin
            for k in 0 to 6 loop
                check_white(k, tag);
                if abs (red(k) - EXP(k)) > TOL then
                    fail(tag & ": LED " & integer'image(k) & " = " & integer'image(red(k))
                         & ", expected " & integer'image(EXP(k)) & " +-" & integer'image(TOL));
                end if;
            end loop;
            for k in 8 to NL-1 loop
                if red(k) /= 0 then fail(tag & ": idle LED " & integer'image(k) & " lit"); end if;
            end loop;
        end procedure;

        procedure check_binary(tag : string) is
        begin
            for k in 0 to NL-1 loop
                check_white(k, tag);
                if red(k) /= 0 and red(k) /= FULL then
                    fail(tag & ": LED " & integer'image(k) & " = " & integer'image(red(k))
                         & ", snapshot model must be 0 or " & integer'image(FULL));
                end if;
            end loop;
            if red(0) /= 0 then fail(tag & ": constant-0 LED lit"); end if;
            if red(1) /= FULL then fail(tag & ": constant-1 LED not full"); end if;
        end procedure;

    begin
        reset <= '1'; clks(10); reset <= '0'; clks(2300);
        io_wr(0, 255);                               -- full brightness
        io_wr(2, 0);                                 -- all LEDs: white on, black off
        for i in 0 to NL-1 loop
            io_wr(3, 255); io_wr(3, 255); io_wr(3, 255);
            io_wr(3, 0);   io_wr(3, 0);   io_wr(3, 0);
        end loop;

        report "D0: +4 resets to 06 (LED lamp model)";
        io_rd(4, d);
        if d /= 16#06# then fail("+4 after reset = " & integer'image(d)); end if;

        report "D1: LED model shows each signal's duty cycle";
        wait_frames(2);
        check_duty("D1 frame A");
        for k in 0 to 6 loop
            report "  LED " & integer'image(k) & " = " & integer'image(red(k))
                 & " (expected " & integer'image(EXP(k)) & ")";
        end loop;
        for f in 1 to 8 loop
            wait_frames(1);
            check_duty("D1 frame " & integer'image(f));
            report "  frame " & integer'image(f) & ": LED3 " & integer'image(red(3))
                 & " LED5 " & integer'image(red(5)) & " LED6 " & integer'image(red(6));
        end loop;
        report "ok: D1";

        report "D2: snapshot model is binary";
        io_wr(4, 16#02#);
        wait_frames(2);
        check_binary("D2 frame A");
        wait_frames(1);
        check_binary("D2 frame B");
        report "ok: D2";

        report "D3: incandescent model step response";
        io_wr(4, 16#0A#);
        wait_frames(3);
        if red(7) /= 0 then fail("D3: step LED not dark before the step"); end if;
        step <= '1';
        prev_v := 0; n_up := 0; seen_mid := false;
        for f in 1 to 40 loop
            wait_frames(1);
            v := red(7);
            check_white(7, "D3 rise");
            if v < prev_v then fail("D3: rise not monotonic"); end if;
            if v > 10 and v < 245 then seen_mid := true; end if;
            if v < 128 then n_up := f; end if;
            prev_v := v;
        end loop;
        if prev_v /= FULL then fail("D3: lamp did not settle at full: " & integer'image(prev_v)); end if;
        if not seen_mid then fail("D3: no intermediate brightness during the rise"); end if;
        step <= '0';
        prev_v := FULL; n_dn := 0; seen_mid := false;
        for f in 1 to 60 loop
            wait_frames(1);
            v := red(7);
            if v > prev_v then fail("D3: fall not monotonic"); end if;
            if v > 10 and v < 245 then seen_mid := true; end if;
            if v > 128 then n_dn := f; end if;
            prev_v := v;
        end loop;
        if prev_v /= 0 then fail("D3: lamp did not settle dark: " & integer'image(prev_v)); end if;
        if not seen_mid then fail("D3: no intermediate brightness during the fall"); end if;
        report "  frames to cross half light: rise " & integer'image(n_up)
             & ", fall " & integer'image(n_dn);
        if n_dn <= n_up then fail("D3: cooling should be slower than heating"); end if;
        report "ok: D3";

        report "D4: OSD lamp override";
        io_wr(4, 16#06#);
        osd_lamp <= "000";                           -- force snapshot
        wait_frames(3);
        check_binary("D4 forced snapshot");
        io_rd(4, d);
        if d /= 16#06# then fail("D4: +4 changed by the OSD override"); end if;
        osd_lamp <= "100";                           -- back to software (LED)
        wait_frames(3);
        check_duty("D4 released");
        report "ok: D4";

        report "D5: LED model has no lag";
        step <= '1';
        wait_frames(3);
        if red(7) /= FULL then fail("D5: LED model step not full after one window"); end if;
        step <= '0';
        wait_frames(3);
        if red(7) /= 0 then fail("D5: LED model step not dark after one window"); end if;
        report "ok: D5";

        report "D6: indicators";
        for i in 0 to 15 loop
            ind_get(i, v, used);
            if used /= (i < 8) then fail("D6: indicator " & integer'image(i) & " assigned?"); end if;
            if i < 8 then ind_near(i, v, LVL(7 - i)); end if;
        end loop;
        -- 8..14 show positions 0..6; 15 the first position outside the chain
        ind_wr(0, 8);
        for i in 8 to 15 loop
            ind_wr(1, (i - 8) + 9 * (i / 15)); ind_wr(2, 0);
        end loop;
        io_wr(4, 16#07#);                            -- framebuffer mode, all bits 0
        io_wr(0, 1);                                 -- and next to no brightness
        wait_frames(3);
        if red(1) /= 0 then fail("D6: framebuffer mode not on"); end if;
        for i in 8 to 15 loop
            ind_get(i, v, used);
            if used /= (i < 15) then fail("D6: indicator " & integer'image(i) & " assigned?"); end if;
            if i < 15 then ind_near(i, v, LVL(i - 8)); end if;
        end loop;
        io_wr(4, 16#02#);                            -- snapshot
        wait_frames(3);
        for i in 8 to 14 loop
            ind_get(i, v, used);
            if v /= 0 and v /= 255 then fail("D6: snapshot level " & integer'image(v)); end if;
        end loop;
        ind_wr(0, 3); ind_wr(1, 7); ind_wr(2, 0);     -- the step signal
        io_wr(4, 16#0A#);                            -- incandescent
        step <= '1';
        wait_frames(2);
        ind_get(3, v, used);
        if v < 5 or v > 250 then fail("D6: no warm-up: " & integer'image(v)); end if;
        wait_frames(30);
        ind_get(3, v, used);
        if v /= 255 then fail("D6: incandescent settled at " & integer'image(v)); end if;
        reset <= '1'; clks(10); reset <= '0'; clks(10);
        ind_get(8, v, used);
        if used or v /= 0 then fail("D6: reset"); end if;
        report "ok: D6";

        report "PASS";
        done <= true;
        wait;
    end process;
end architecture;
