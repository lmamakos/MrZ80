-- tb_serial_ports.vhd -- the two serial ports in the real MicrocomputerZ80CPM fabric
-- (T80, chip selects, the two ACIAs, interrupts), with the program in
-- sim/tb_serial_ports.asm.  For serial_swap = 0, 1 and 0 again, changed while the
-- program runs: characters sent to both ports at the same time must be answered
-- on the port they came from, by the ACIA the swap puts there, and each ACIA
-- must see its own port's CTS and hold up its transmitter for it.  Also: with the
-- program stopped, the RTS of each port goes off at its own buffer's level.
-- Run from the project root:  sim/run_serial_ports.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_serial_ports is
    generic (BIN : string := "/tmp/itimer_z80.bin");
end entity tb_serial_ports;

architecture sim of tb_serial_ports is

    signal clk_sys : std_logic := '0';
    signal clk_ram : std_logic := '0';
    constant CLK_SYS_HALF_PERIOD : time := 10 ns;      -- 50 MHz
    constant CLK_RAM_HALF_PERIOD : time := 4.4643 ns;  -- ~112 MHz

    signal N_RESET : std_logic := '0';
    signal dl_bram_addr : std_logic_vector(15 downto 0) := (others => '0');
    signal dl_bram_data : std_logic_vector(7 downto 0)  := (others => '0');
    signal dl_bram_we   : std_logic := '0';

    signal sdram_addr  : std_logic_vector(26 downto 0);
    signal sdram_din   : std_logic_vector(7 downto 0);
    signal sdram_we    : std_logic;
    signal sdram_rd    : std_logic;
    signal sdram_dout  : std_logic_vector(7 downto 0);
    signal sdram_ready : std_logic;

    signal txd1, rts1, txd2, rts2               : std_logic;
    signal sdCS, sdMOSI, sdSCLK, driveLED        : std_logic;
    signal fpLED_serial                          : std_logic;

    signal probe_bram_addr : std_logic_vector(15 downto 0);
    signal probe_bram_data : std_logic_vector(7 downto 0);
    signal probe_bram_wren : std_logic;
    signal found82, found84, ints : std_logic_vector(7 downto 0) := x"00";
    signal sim_done : boolean := false;

    constant BITT : time := 128 * 20 ns;               -- baud_increment 2000h
    signal rxd1, rxd2 : std_logic := '1';
    signal cts1, cts2, swap : std_logic := '0';
    type byte_t is array (1 to 2) of integer;
    signal n_got : byte_t := (0, 0);                   -- characters from ports 1 and 2
    signal last  : byte_t := (-1, -1);

    type char_file_t is file of character;

begin

    -- cpuClkCount, sdClkCount and serialClkCount have no VHDL initial value; seed them as
    -- tb_inir_race does (simulation-only).
    seed_counters: process
    begin
        << signal .tb_serial_ports.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_serial_ports.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_serial_ports.dut.serialClkCount : unsigned(15 downto 0) >> <= force x"0000";
        wait for 5 * (2 * CLK_SYS_HALF_PERIOD);
        << signal .tb_serial_ports.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_serial_ports.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_serial_ports.dut.serialClkCount : unsigned(15 downto 0) >> <= release;
        wait;
    end process;

    clk_sys_gen: process
    begin
        clk_sys <= '0'; wait for CLK_SYS_HALF_PERIOD;
        clk_sys <= '1'; wait for CLK_SYS_HALF_PERIOD;
    end process;

    clk_ram_gen: process
    begin
        clk_ram <= '0'; wait for CLK_RAM_HALF_PERIOD;
        clk_ram <= '1'; wait for CLK_RAM_HALF_PERIOD;
    end process;

    dut: entity work.MicrocomputerZ80CPM(struct)
        port map(
            N_RESET        => N_RESET,
            clk            => clk_sys,
            baud_increment => x"2000",

            serial_swap => swap,
            rxd1 => rxd1, txd1 => txd1, rts1 => rts1, cts1 => cts1,
            rxd2 => rxd2, txd2 => txd2, rts2 => rts2, cts2 => cts2,

            sdCS => sdCS, sdMOSI => sdMOSI, sdMISO => '1', sdSCLK => sdSCLK,
            driveLED => driveLED,

            fpLED_serial => fpLED_serial,

            sdram_addr  => sdram_addr,
            sdram_din   => sdram_din,
            sdram_we    => sdram_we,
            sdram_rd    => sdram_rd,
            sdram_dout  => sdram_dout,
            sdram_ready => sdram_ready,

            bin_loaded       => '1',
            boot_to_blockram => '1',

            dl_bram_addr => dl_bram_addr,
            dl_bram_data => dl_bram_data,
            dl_bram_we   => dl_bram_we
        );

    cdc: entity work.sdram_cdc_fake(sim)
        port map(
            clk_sys         => clk_sys,
            clk_ram         => clk_ram,
            sdram_we_mux    => sdram_we,
            sdram_rd_mux    => sdram_rd,
            sdram_addr_mux  => sdram_addr,
            sdram_din_mux   => sdram_din,
            sdram_ready_mux => sdram_ready,
            sdram_dout_mux  => sdram_dout
        );

    probe_bram_addr <= << signal .tb_serial_ports.dut.bram_address : std_logic_vector(15 downto 0) >>;
    probe_bram_data <= << signal .tb_serial_ports.dut.bram_data    : std_logic_vector(7 downto 0)  >>;
    probe_bram_wren <= << signal .tb_serial_ports.dut.bram_wren    : std_logic >>;

    preload: process
        file f       : char_file_t open read_mode is BIN;
        variable c   : character;
        variable addr: integer := 0;
    begin
        N_RESET    <= '0';
        dl_bram_we <= '0';
        wait for 200 ns;
        while not endfile(f) loop
            read(f, c);
            dl_bram_addr <= std_logic_vector(to_unsigned(addr, 16));
            dl_bram_data <= std_logic_vector(to_unsigned(character'pos(c), 8));
            dl_bram_we   <= '1';
            wait until rising_edge(clk_sys);
            addr := addr + 1;
        end loop;
        file_close(f);
        dl_bram_we <= '0';
        wait for 200 ns;
        report "preload done: " & integer'image(addr) & " bytes";
        N_RESET <= '1';
        wait;
    end process;

    monitor: process(clk_sys)
    begin
        if rising_edge(clk_sys) and probe_bram_wren = '1' then
            case to_integer(unsigned(probe_bram_addr)) is
                when 16#0900# => found82 <= probe_bram_data;
                when 16#0901# => found84 <= probe_bram_data;
                when 16#0902# => ints    <= probe_bram_data;
                when others => null;
            end case;
        end if;
    end process;

    receivers: for p in 1 to 2 generate
        signal line : std_logic;
    begin
        line <= txd1 when p = 1 else txd2;
        process
            variable c : integer;
        begin
            wait until falling_edge(line) and N_RESET = '1';
            wait for BITT / 2;
            assert line = '0' report "FAIL: glitch on a transmit line" severity failure;
            c := 0;
            for i in 0 to 7 loop
                wait for BITT;
                if line = '1' then c := c + 2 ** i; end if;
            end loop;
            wait for BITT;
            assert line = '1' report "FAIL: no stop bit" severity failure;
            last(p) <= c; n_got(p) <= n_got(p) + 1;
        end process;
    end generate;

    stimulus: process
        variable n : byte_t;
        -- one character to each port at the same time; -1 = none
        procedure send(c1, c2 : integer) is
            variable b1, b2 : std_logic_vector(9 downto 0) := (others => '1');
        begin
            if c1 >= 0 then b1 := '1' & std_logic_vector(to_unsigned(c1, 8)) & '0'; end if;
            if c2 >= 0 then b2 := '1' & std_logic_vector(to_unsigned(c2, 8)) & '0'; end if;
            for i in 0 to 9 loop rxd1 <= b1(i); rxd2 <= b2(i); wait for BITT; end loop;
        end procedure;
        procedure expect(what : string; a1, a2 : integer) is        -- the answers; -1 = none
            variable want : byte_t := (a1, a2);
        begin
            wait for 40 * BITT;
            for p in 1 to 2 loop
                if want(p) < 0 then
                    assert n_got(p) = n(p) report "FAIL: " & what & ": port " & integer'image(p)
                        & " sent " & integer'image(last(p)) severity failure;
                else
                    assert n_got(p) = n(p) + 1 and last(p) = want(p) report "FAIL: " & what & ": port "
                        & integer'image(p) & " sent " & integer'image(n_got(p) - n(p)) & " characters, the last "
                        & integer'image(last(p)) & ", not " & integer'image(want(p)) severity failure;
                end if;
            end loop;
            n := n_got;
        end procedure;
        constant Q : integer := character'pos('?');
        variable d1, d2, m : integer;
    begin
        wait until found84 /= x"00";
        assert found82 = x"AA" and found84 = x"AA" report "FAIL: ACIAs not found" severity failure;
        wait for 100 us;
        n := n_got;
        for k in 0 to 2 loop
            swap <= '1' when k = 1 else '0';
            wait for 1 us;
            d1 := 1; d2 := 2;                          -- port 1 is at $82
            if k = 1 then d1 := 2; d2 := 1; end if;
            send(65, 97);   expect("both", 65 + d1, 97 + d2);
            send(66, -1);   expect("port 1", 66 + d1, -1);
            send(-1, 98);   expect("port 2", -1, 98 + d2);
            -- the other port's status: CTS is bit 3, transmitter empty bit 1
            cts2 <= '1'; wait for 1 us;
            send(Q, -1);    expect("CTS of port 2", 16#0A#, -1);
            send(67, 99);   expect("port 2 held", 67 + d1, -1);
            cts2 <= '0';    expect("port 2 released", -1, 99 + d2);
            cts1 <= '1'; wait for 1 us;
            send(-1, Q);    expect("CTS of port 1", -1, 16#0A#);
            send(68, 100);  expect("port 1 held", -1, 100 + d2);
            cts1 <= '0';    expect("port 1 released", 68 + d1, -1);
        end loop;
        assert unsigned(ints) >= 20 report "FAIL: only " & integer'image(to_integer(unsigned(ints)))
            & " interrupts" severity failure;

        -- Nobody reads: the first character waits for CTS, and the program with it
        cts1 <= '1'; cts2 <= '1';
        send(1, -1); send(1, -1); wait for 40 * BITT;
        assert rts1 = '0' and rts2 = '0' report "FAIL: RTS off with empty buffers" severity failure;
        m := 0;
        while rts2 = '0' and m < 200 loop send(1 + m mod 32, 1 + m mod 32); m := m + 1; end loop;
        assert m = 1024 / 8 + 1 report "FAIL: RTS of port 2 off after " & integer'image(m) severity failure;
        assert rts1 = '0' report "FAIL: RTS of port 1 off too early" severity failure;
        for i in 1 to 6 loop send(-1, 1 + m mod 32); m := m + 1; end loop;    -- in flight
        n := n_got;
        cts1 <= '0'; cts2 <= '0';
        wait until n_got(2) = n(2) + m for 4000 * BITT;
        wait for 40 * BITT;
        assert n_got(2) = n(2) + m and last(2) = 1 + (m - 1) mod 32 + 2 report "FAIL: port 2 answered "
            & integer'image(n_got(2) - n(2)) & ", the last " & integer'image(last(2)) severity failure;
        assert rts2 = '0' report "FAIL: RTS of port 2 stays off" severity failure;
        sim_done <= true;
        report "PASS: tb_serial_ports at " & time'image(now);
        std.env.stop;
    end process;

    timeout: process
    begin
        wait for 60 ms;
        assert sim_done report "FAIL: tb_serial_ports: timeout" severity failure;
        wait;
    end process;

end architecture sim;
