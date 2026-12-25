-- tb_indicators.vhd -- the title line's indicators through the real MicrocomputerZ80CPM
-- fabric: sim/tb_indicators.asm checks the registers $A8-$AA and leaves the output
-- latches $F8-$FF and the interrupt flip-flops in a known state; this bench then checks
-- the latches' positions on the capture chain and the light levels that the core delivers.  Run from the project root:  sim/run_indicators.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_indicators is
    generic (BIN : string := "/tmp/indicators.bin");
end entity tb_indicators;

architecture sim of tb_indicators is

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
    signal ind_sel   : std_logic_vector(3 downto 0) := "0000";
    signal ind_level : std_logic_vector(7 downto 0);
    signal ind_used  : std_logic;

    -- the last complete pass of the capture chain, position 0 first
    constant CHAIN_BITS : positive := 384;
    signal ch_latch, ch_shift, ch_serial : std_logic;
    signal chain        : std_logic_vector(0 to CHAIN_BITS-1) := (others => 'U');
    signal chain_passes : natural := 0;

    signal sh_fail : std_logic_vector(7 downto 0) := x"FF";
    signal sh_got  : std_logic_vector(7 downto 0) := (others => '0');
    signal sh_want : std_logic_vector(7 downto 0) := (others => '0');
    signal sim_done : boolean := false;

    type char_file_t is file of character;

begin

    -- cpuClkCount / sdClkCount have no VHDL initial value; seed them as
    -- tb_inir_race does (simulation-only).
    seed_counters: process
    begin
        << signal .tb_indicators.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_indicators.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= force "000000";
        wait for 5 * (2 * CLK_SYS_HALF_PERIOD);
        << signal .tb_indicators.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_indicators.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= release;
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
            baud_increment => x"00C9",

            rxd1 => '1', txd1 => txd1, rts1 => rts1, cts1 => '0',
            rxd2 => '1', txd2 => txd2, rts2 => rts2,

            sdCS => sdCS, sdMOSI => sdMOSI, sdMISO => '1', sdSCLK => sdSCLK,
            driveLED => driveLED,

            fpLED_serial => fpLED_serial,
            fp_sense_sw => x"44332211", fp_sense_enc => x"77",
            fp_ind_sel => ind_sel, fp_ind_level => ind_level, fp_ind_used => ind_used,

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

    probe_bram_addr <= << signal .tb_indicators.dut.bram_address : std_logic_vector(15 downto 0) >>;
    probe_bram_data <= << signal .tb_indicators.dut.bram_data    : std_logic_vector(7 downto 0)  >>;
    probe_bram_wren <= << signal .tb_indicators.dut.bram_wren    : std_logic >>;

    -- Read the chain the way the panel engine does: the bit that is out after the latch
    -- pulse is position 0, and each clock with shift_en brings the next.
    ch_latch  <= << signal .tb_indicators.dut.fpChainLatch   : std_logic >>;
    ch_shift  <= << signal .tb_indicators.dut.fpChainShiftEn : std_logic >>;
    ch_serial <= << signal .tb_indicators.dut.fpChainSerial  : std_logic >>;
    chain_read: process(clk_sys)
        variable bits : std_logic_vector(0 to CHAIN_BITS-1);
        variable n    : natural := CHAIN_BITS;
    begin
        if rising_edge(clk_sys) then
            if ch_latch = '1' then
                n := 0;
            elsif ch_shift = '1' and n < CHAIN_BITS then
                bits(n) := ch_serial;
                n := n + 1;
                if n = CHAIN_BITS then
                    chain <= bits;
                    chain_passes <= chain_passes + 1;
                end if;
            end if;
        end if;
    end process;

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
        variable a : integer;
    begin
        if rising_edge(clk_sys) then
            if probe_bram_wren = '1' then
                a := to_integer(unsigned(probe_bram_addr));
                case a is
                    when 16#0900# => sh_fail <= probe_bram_data;
                    when 16#0902# => sh_got  <= probe_bram_data;
                    when 16#0903# => sh_want <= probe_bram_data;
                    when 16#0901# =>
                        if probe_bram_data = x"AA" then sim_done <= true; end if;
                    when others => null;
                end case;
            end if;
        end if;
    end process;

    report_proc: process
        type want_t is array (0 to 15) of natural range 0 to 2;     -- dark, lit, not assigned
        constant WANT : want_t := (1, 0, 1, 0, 0, 1, 0, 1, 1, 1, 0, 1, 2, 2, 2, 2);
        variable v : natural;
        procedure check_chain(first : natural; want : std_logic_vector) is
        begin
            assert chain(first to first + want'length - 1) = want
                report "FAIL: tb_indicators: chain from position " & integer'image(first) & " is "
                     & to_hstring(chain(first to first + want'length - 1)) & " want " & to_hstring(want)
                severity failure;
        end procedure;
    begin
        wait until sim_done for 5 ms;
        wait for 500 ns;
        assert sim_done report "FAIL: tb_indicators: the program did not finish" severity failure;
        assert sh_fail = x"00"
            report "FAIL: tb_indicators: check " & integer'image(to_integer(unsigned(sh_fail)))
                 & " got " & to_hstring(sh_got) & " want " & to_hstring(sh_want) severity failure;
        v := chain_passes;
        wait until chain_passes >= v + 2 for 100 us;    -- one pass begun after the program's end
        assert chain_passes >= v + 2 report "FAIL: tb_indicators: the chain is not read" severity failure;
        check_chain(0, x"A5");                          -- $FF, where it has always been
        check_chain(260, x"00C");                       -- 8 spare, then IFF1, IFF2, IM
        check_chain(284, x"00");                        -- unused
        check_chain(300, x"0");                         -- the cache, off at 10 MHz
        check_chain(304, x"81422418C33C5AA5");          -- $F8 to $FF
        check_chain(368, x"0000");                      -- the rest of the chain is empty
        -- End the first sampling window early, once the signals have been steady for most
        -- of it (the CPU starts 1.3 ms after the reset): its lit lamps are then more than
        -- half bright.  The levels follow the LED string's frame, 7.8 ms later.
        wait for 3.5 ms;
        wait until falling_edge(clk_sys);
        << signal .tb_indicators.dut.fpRefreshCount : unsigned(19 downto 0) >> <= force to_unsigned(666_660, 20);
        wait until falling_edge(clk_sys);
        << signal .tb_indicators.dut.fpRefreshCount : unsigned(19 downto 0) >> <= release;
        wait for 8 ms;
        for i in 0 to 15 loop
            ind_sel <= std_logic_vector(to_unsigned(i, 4));
            wait until rising_edge(clk_sys);
            wait until rising_edge(clk_sys);
            wait until falling_edge(clk_sys);
            v := to_integer(unsigned(ind_level));
            assert (ind_used = '1') = (WANT(i) /= 2) and (WANT(i) /= 1 or v > 128) and (WANT(i) /= 0 or v < 5)
                report "FAIL: tb_indicators: indicator " & integer'image(i) & " level " & integer'image(v)
                     & " used " & std_logic'image(ind_used) severity failure;
        end loop;
        report "PASS: tb_indicators";
        std.env.stop;
    end process;

end architecture sim;
