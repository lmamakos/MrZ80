-- tb_bitmap_sys.vhd -- the bitmap graphics page in the real MicrocomputerZ80CPM fabric:
-- sim/tb_bitmap.asm checks the ports $DC-$DF, draws some rows through the MMU and the
-- direct-access port, and shows them; this bench compares the picture with what the
-- Z-80 wrote.  Run from the project root:  sim/run_bitmap.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_bitmap_sys is
    generic (BIN : string := "/tmp/bitmap.bin");
end entity tb_bitmap_sys;

architecture sim of tb_bitmap_sys is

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
    -- raster and picture
    signal h : unsigned(10 downto 0) := (others => '0');
    signal v : unsigned(9 downto 0) := to_unsigned(588, 10);
    signal bm_show, bm_full : std_logic;
    signal bm_r, bm_g, bm_b : std_logic_vector(7 downto 0);
    type pos_t is array (1 to 9) of natural;
    signal hd, vd : pos_t := (others => 700);   -- the raster position 1 to 9 clocks ago
    signal checking : boolean := false;
    signal seen, colored, wrong : natural := 0;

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
        << signal .tb_bitmap_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_bitmap_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= force "000000";
        wait for 5 * (2 * CLK_SYS_HALF_PERIOD);
        << signal .tb_bitmap_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_bitmap_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= release;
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
            cpu_speed => "10",
            vt_hpos => std_logic_vector(h), vt_vpos => std_logic_vector(v),
            bm_show => bm_show, bm_full => bm_full, bm_r => bm_r, bm_g => bm_g, bm_b => bm_b,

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

    probe_bram_addr <= << signal .tb_bitmap_sys.dut.bram_address : std_logic_vector(15 downto 0) >>;
    probe_bram_data <= << signal .tb_bitmap_sys.dut.bram_data    : std_logic_vector(7 downto 0)  >>;
    probe_bram_wren <= << signal .tb_bitmap_sys.dut.bram_wren    : std_logic >>;

    -- the raster of vt_timing.  To save time it waits in line 588 for the program to
    -- end, and leaves out lines 595 to 659.
    raster : process (clk_sys)
    begin
        if rising_edge(clk_sys) then
            h <= h + 1;
            if h = 1249 then
                h <= (others => '0');
                if    v = 588 and not sim_done then null;
                elsif v = 594 then v <= to_unsigned(660, 10);
                elsif v = 666 then v <= (others => '0');
                else v <= v + 1; end if;
            end if;
        end if;
    end process;

    -- the picture against a copy of everything written to the block RAM: size 1, first row 100
    picture : process (clk_sys)
        type ram_t is array (0 to 65535) of std_logic_vector(7 downto 0);
        variable copy : ram_t := (others => x"00");
        variable row  : natural;
        variable p    : std_logic_vector(7 downto 0);
        variable want : std_logic_vector(23 downto 0);
    begin
        if rising_edge(clk_sys) then
            if probe_bram_wren = '1' then
                copy(to_integer(unsigned(probe_bram_addr))) := probe_bram_data;
            end if;
            hd <= to_integer(h) & hd(1 to 8);
            vd <= to_integer(v) & vd(1 to 8);
            if checking and hd(9) < 960 and vd(9) < 540 then
                row  := 100 + vd(9) / 3;
                p    := copy(row / 51 * 16384 + row mod 51 * 320 + hd(9) / 3);
                want := p(7 downto 5) & p(7 downto 5) & p(7 downto 6) & p(4 downto 2) & p(4 downto 2) & p(4 downto 3)
                      & p(1 downto 0) & p(1 downto 0) & p(1 downto 0) & p(1 downto 0);
                seen <= seen + 1;
                if p /= x"00" then colored <= colored + 1; end if;
                if (bm_r & bm_g & bm_b) /= want then wrong <= wrong + 1; end if;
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
    begin
        wait until sim_done for 9 ms;
        assert sim_done report "FAIL: tb_bitmap_sys: the program did not finish" severity failure;
        assert sh_fail = x"00"
            report "FAIL: tb_bitmap_sys: check " & integer'image(to_integer(unsigned(sh_fail)))
                 & " got " & to_hstring(sh_got) & " want " & to_hstring(sh_want) severity failure;
        assert bm_show = '1' and bm_full = '1' report "FAIL: tb_bitmap_sys: show, full" severity failure;
        wait until v = 660;
        checking <= true;
        wait until v = 18;                      -- rows 100 to 105
        checking <= false;
        wait until falling_edge(clk_sys);
        assert seen > 17_000 and colored > 12_000
            report "FAIL: tb_bitmap_sys: pixels " & integer'image(seen) & ", not black " & integer'image(colored)
            severity failure;
        assert wrong = 0 report "FAIL: tb_bitmap_sys: wrong pixels: " & integer'image(wrong) severity failure;
        report "PASS: tb_bitmap_sys";
        std.env.stop;
    end process;

end architecture sim;
