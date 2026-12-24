-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_cpu_speed.vhd - the CPU speed setting on the whole machine
-- (MicrocomputerZ80CPM), running sim/cpu_speed.asm.
--
--   A  each speed: every T-state has its length, 5, 3 or 2 clocks; the program,
--      its SDRAM and I/O checks and its interrupts work
--   B  every I/O strobe is a multiple of 5 clocks long, whatever the speed is
--   C  the speed changes at random moments: nothing is lost, no T-state is
--      shorter than 2 clocks
--   D  10 MHz while the CPU is parked, stepping or loading registers, and with a
--      data breakpoint armed; an execute breakpoint or one not armed does not
--      slow it down
--   E  a data breakpoint stops the CPU right after the instruction that made
--      the access, HOLD_LAT clocks of extra delay included
--   F  the SSP starts a program through the reset vector at 25 MHz
--
-- Run by sim/run_cpu_speed.sh.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_cpu_speed is
    generic (BIN : string := "/tmp/cpu_speed.bin"; HOLD_LAT : natural := 3;
             PART : natural := 0);      -- 1: A, 2: C, 3: D, E, F; 0: all.  B is always checked
end entity tb_cpu_speed;

architecture sim of tb_cpu_speed is
    signal clk, clk_ram : std_logic := '0';
    signal n_reset  : std_logic := '0';
    signal done     : boolean := false;
    signal speed    : std_logic_vector(1 downto 0) := "00";
    signal dl_a     : std_logic_vector(15 downto 0) := (others => '0');
    signal dl_d     : std_logic_vector(7 downto 0) := (others => '0');
    signal dl_we    : std_logic := '0';
    signal s_a      : std_logic_vector(26 downto 0);
    signal s_din, s_dout : std_logic_vector(7 downto 0);
    signal s_we, s_rd, s_rdy : std_logic;

    signal cen, iorq_n, busak_n, wren : std_logic;
    signal b_a      : std_logic_vector(15 downto 0);
    signal b_d      : std_logic_vector(7 downto 0);
    signal reg      : std_logic_vector(211 downto 0);

    signal busrq    : std_logic := '0';                 -- the bench's park request
    signal hit      : std_logic;
    signal hits     : natural := 0;
    signal held     : std_logic := '0';
    signal dly      : std_logic_vector(HOLD_LAT downto 0);
    signal clr      : std_logic := '0';
    signal busrq_n  : std_logic;
    signal int_hold, nop_inj, arm : std_logic := '0';
    signal cfg      : std_logic_vector(127 downto 0) := (others => '0');

    signal z_reset_n : std_logic := '1';
    signal tr_arm   : std_logic := '0';
    signal entered  : natural := 0;
    signal errs, ints : natural := 0;
    signal rounds   : natural := 0;                     -- since the start
    signal want     : natural := 0;                     -- clocks per T-state; 0 = any
    signal bad_len, bad_io, tstates, ios : natural := 0;
    signal shortest : natural := 99;
    signal s_line   : std_logic_vector(31 downto 0);
begin
    clk     <= not clk after 10 ns when not done;
    clk_ram <= not clk_ram after 5.17 ns when not done; -- 96.7 MHz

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
            ssp_busrq_n => busrq_n, ssp_busack_n => busak_n, ssp_int_hold => int_hold,
            ssp_reg_nop_inj => nop_inj, ssp_z_reset_n => z_reset_n, ssp_tramp_arm => tr_arm,
            ssp_tramp_target => x"0310", ssp_t80_reg => reg,
            ssp_bp_cfg => cfg, ssp_bp_arm => arm, ssp_bp_hit => hit);
    ram : entity work.sdram_cdc_fake(sim)
        port map (clk_sys => clk, clk_ram => clk_ram, sdram_we_mux => s_we, sdram_rd_mux => s_rd,
                  sdram_addr_mux => s_a, sdram_din_mux => s_din, sdram_ready_mux => s_rdy,
                  sdram_dout_mux => s_dout, sdram_line_mux => s_line);

    cen    <= << signal dut.cpu_cen : std_logic >>;
    iorq_n <= << signal dut.n_IORQ : std_logic >>;
    wren   <= << signal dut.bram_wren : std_logic >>;
    b_a    <= << signal dut.bram_address : std_logic_vector(15 downto 0) >>;
    b_d    <= << signal dut.bram_data : std_logic_vector(7 downto 0) >>;

    -- the bridge's hold on a hit
    dly(0)  <= hit or held;
    busrq_n <= not (busrq or dly(HOLD_LAT));
    process (clk)
    begin
        if rising_edge(clk) then
            dly(HOLD_LAT downto 1) <= dly(HOLD_LAT - 1 downto 0);
            if hit = '1' then held <= '1'; hits <= hits + 1; end if;
            if clr = '1' then held <= '0'; end if;
        end if;
    end process;

    -- lengths, in clocks
    process (clk)
        variable t, io : natural := 0;
        variable io_t  : boolean := false;              -- this T-state has an I/O strobe
        variable w_q   : natural := 0;                  -- want at the start of the T-state
        variable wr_q  : std_logic := '0';
    begin
        if rising_edge(clk) and n_reset = '1' then
            t := t + 1;
            if iorq_n = '0' then io := io + 1; io_t := true;
            elsif io > 0 then
                ios <= ios + 1;
                if io mod 5 /= 0 then
                    bad_io <= bad_io + 1;
                    if bad_io < 5 then report "I/O strobe of " & integer'image(io) & " clocks" severity warning; end if;
                end if;
                io := 0;
            end if;
            if cen = '1' then
                tstates <= tstates + 1;
                if t < shortest then shortest <= t; end if;
                if want /= 0 and w_q = want and not io_t and t /= want then
                    bad_len <= bad_len + 1;
                    if bad_len < 5 then report "T-state of " & integer'image(t) & " clocks" severity warning; end if;
                end if;
                t := 0; io_t := false; w_q := want;
            end if;
            if wren = '1' and wr_q = '0' then
                case to_integer(unsigned(b_a)) is
                    when 16#0900# => errs <= to_integer(unsigned(b_d));
                    when 16#0902# => rounds <= rounds + 1;
                    when 16#0904# => ints <= ints + 1;
                    when 16#0906# => entered <= entered + 1;
                    when others => null;
                end case;
            end if;
            wr_q := wren;
        end if;
    end process;

    process
        type file_t is file of character;
        file f : file_t open read_mode is BIN;
        variable c : character;
        variable a, fails, checks, r0, i0, t0, h0 : natural := 0;
        variable s1, s2 : positive := 7;
        variable x : real;
        constant DIV : integer_vector(0 to 2) := (5, 3, 2);
        constant EN : natural := 28;
        procedure check(ok : boolean; msg : string) is
        begin
            checks := checks + 1;
            if not ok then fails := fails + 1; report "FAIL: " & msg severity warning; end if;
        end procedure;
        procedure clocks(n : natural) is
        begin for i in 1 to n loop wait until falling_edge(clk); end loop; end procedure;
        procedure run(n : natural; msg : string) is      -- n rounds
        begin
            r0 := rounds;
            for i in 1 to 100 * n loop
                clocks(1000);
                exit when rounds >= r0 + n;
            end loop;
            check(rounds >= r0 + n, msg & ": the program stopped");
            check(errs = 0, msg & ": " & integer'image(errs) & " errors");
        end procedure;
        -- the T-states are `len` clocks long from here on
        procedure expect(len : natural; msg : string; settle : natural := 12) is
        begin
            clocks(settle);
            want <= len; clocks(1); h0 := bad_len; t0 := tstates;
            clocks(3000);
            check(bad_len = h0, msg & ": T-states of the wrong length");
            check(tstates > t0 + 400, msg & ": no T-states");
            want <= 0; clocks(10);
        end procedure;
        procedure park is
        begin
            busrq <= '1';
            for i in 1 to 2000 loop clocks(1); exit when busak_n = '0'; end loop;
            check(busak_n = '0', "parked");
        end procedure;
        -- slot n of the breakpoints: X W R EN, physical address
        procedure slot(n : natural; kind : std_logic_vector(3 downto 0); at : natural) is
        begin
            cfg(32 * n + 31 downto 32 * n) <= kind & std_logic_vector(to_unsigned(at, 28));
        end procedure;
    begin
        clocks(10);
        while not endfile(f) loop
            read(f, c);
            dl_a <= std_logic_vector(to_unsigned(a, 16));
            dl_d <= std_logic_vector(to_unsigned(character'pos(c), 8));
            dl_we <= '1'; clocks(1); a := a + 1;
        end loop;
        dl_we <= '0'; clocks(5);
        n_reset <= '1';
        run(1, "start");

        if PART = 0 or PART = 1 then
        -- A
        for s in 0 to 2 loop
            speed <= std_logic_vector(to_unsigned(s, 2));
            clocks(20);
            i0 := ints;
            want <= DIV(s); h0 := bad_len;
            run(4, "speed " & integer'image(s));
            check(bad_len = h0, "speed " & integer'image(s) & ": T-states of the wrong length");
            for i in 1 to 60 loop exit when ints > i0; clocks(1000); end loop;
            check(ints > i0, "speed " & integer'image(s) & ": no interrupt");
            want <= 0; clocks(10);
        end loop;
        speed <= "11"; expect(2, "speed 3 is 25 MHz");
        end if;

        if PART = 0 or PART = 2 then
        -- C
        i0 := ints; r0 := rounds;
        for i in 1 to 12000 loop
            uniform(s1, s2, x); speed <= std_logic_vector(to_unsigned(integer(floor(x * 3.0)), 2));
            uniform(s1, s2, x); clocks(1 + integer(floor(x * x * 40.0)));
        end loop;
        check(errs = 0, "random speeds: " & integer'image(errs) & " errors");
        check(rounds > r0 + 3, "random speeds: the program stopped");
        check(shortest = 2, "shortest T-state: " & integer'image(shortest));
        end if;

        if PART = 0 or PART = 3 then
        -- D
        speed <= "10"; expect(2, "D: 25 MHz");
        park; expect(5, "D: parked");
        busrq <= '0'; clocks(50); expect(2, "D: running again");
        int_hold <= '1'; expect(5, "D: stepping"); int_hold <= '0';
        slot(1, "0101", 16#8000A10#); arm <= '0';       -- W, not armed
        expect(2, "D: breakpoint not armed");
        slot(1, "0100", 16#8000A10#); arm <= '1';       -- armed, slot off
        expect(2, "D: slot off");
        slot(1, "1001", 16#8003FF0#);                   -- X, never reached
        expect(2, "D: execute breakpoint");
        for n in 0 to 3 loop
            cfg <= (others => '0'); clocks(12);
            slot(n, "0101", 16#8003FF0#); expect(5, "D: write breakpoint, slot " & integer'image(n));
            slot(n, "0011", 16#8003FF0#); expect(5, "D: read breakpoint, slot " & integer'image(n));
        end loop;
        cfg <= (others => '0'); expect(2, "D: breakpoints removed");
        run(3, "D");

        -- E: the store at 0300h, from every speed
        for s in 0 to 2 loop
            for k in 1 to 3 loop
                speed <= std_logic_vector(to_unsigned(s, 2));
                h0 := hits;
                slot(k, "0101", 16#8000A10#);
                for i in 1 to 200000 loop clocks(1); exit when busak_n = '0'; end loop;
                check(busak_n = '0' and hits = h0 + 1, "E: write breakpoint did not stop the CPU");
                clocks(20);
                check(unsigned(reg(79 downto 64)) = 16#0303#, "E: stopped at "
                      & to_hstring(reg(79 downto 64)) & ", speed " & integer'image(s));
                cfg <= (others => '0'); clocks(5);
                clr <= '1'; clocks(1); clr <= '0';
                run(1, "E");
            end loop;
        end loop;

        -- F
        speed <= "10";
        for i in 0 to 6 loop
            h0 := entered;
            tr_arm <= '1'; z_reset_n <= '0'; clocks(20 + i); z_reset_n <= '1';
            clocks(200); tr_arm <= '0';
            for j in 1 to 100 loop exit when entered > h0; clocks(100); end loop;
            check(entered = h0 + 1, "F: the program was not started at 0310h");
        end loop;
        run(2, "F"); expect(2, "F: 25 MHz afterwards");
        end if;

        check(bad_io = 0, integer'image(bad_io) & " I/O strobes of the wrong length");
        check(ios > 500, "only " & integer'image(ios) & " I/O strobes");
        assert fails = 0 report "tb_cpu_speed: " & integer'image(fails) & " of "
            & integer'image(checks) & " checks failed" severity failure;
        report "tb_cpu_speed: all " & integer'image(checks) & " checks passed ("
            & integer'image(rounds) & " rounds, " & integer'image(ios) & " I/O strobes, "
            & integer'image(ints) & " interrupts)";
        done <= true;
        std.env.stop;
    end process;
end architecture sim;
