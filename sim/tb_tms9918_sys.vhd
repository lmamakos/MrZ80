-- tb_tms9918_sys.vhd -- the TMS9918A in the real MicrocomputerZ80CPM fabric, and the change
-- between it and the bitmap graphics page: sim/tb_tms9918.asm checks the ports, the video
-- memory through the ports and through the MMU, and the interrupt.  This bench checks at
-- each PHASE which picture is shown, and, while the program reads the video memory without
-- a pause, 20 lines of the bitmap.
-- Run from the project root:  sim/run_tms9918.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_tms9918_sys is
    generic (BIN : string := "/tmp/tms9918.bin");
end entity tb_tms9918_sys;

architecture sim of tb_tms9918_sys is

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
    signal v : unsigned(9 downto 0) := to_unsigned(240, 10);
    signal bm_show, bm_full : std_logic;
    signal bm_r, bm_g, bm_b : std_logic_vector(7 downto 0);
    signal gfx_sel : std_logic_vector(1 downto 0) := "00";
    signal bm_tms, dz_show : std_logic;
    signal phase : natural := 0;
    type pos_t is array (1 to 9) of natural;
    signal hd, vd : pos_t := (others => 700);
    signal seen, wrong, stolen : natural := 0;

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
        << signal .tb_tms9918_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_tms9918_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= force "000000";
        wait for 5 * (2 * CLK_SYS_HALF_PERIOD);
        << signal .tb_tms9918_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_tms9918_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= release;
        wait;
    end process;

    -- the raster begins in line 240, where the VDP's own line counter would be at 81; held
    -- until the VDP has counted on from there
    seed_line: process
    begin
        << signal .tb_tms9918_sys.dut.tms1.line : signed(0 to 8) >> <= force to_signed(81, 9);
        wait until v = 241;
        << signal .tb_tms9918_sys.dut.tms1.line : signed(0 to 8) >> <= release;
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
            gfx_sel => gfx_sel, bm_tms => bm_tms, dz_show => dz_show, bm_show => bm_show, bm_full => bm_full, bm_r => bm_r, bm_g => bm_g, bm_b => bm_b,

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

    probe_bram_addr <= << signal .tb_tms9918_sys.dut.bram_address : std_logic_vector(15 downto 0) >>;
    probe_bram_data <= << signal .tb_tms9918_sys.dut.bram_data    : std_logic_vector(7 downto 0)  >>;
    probe_bram_wren <= << signal .tb_tms9918_sys.dut.bram_wren    : std_logic >>;

    raster : process (clk_sys)
    begin
        if rising_edge(clk_sys) then
            h <= h + 1;
            if h = 1249 then
                h <= (others => '0');
                -- to save time, on to the change of frames when the program begins to read
                if    phase = 7 and v > 460 and v < 588 then v <= to_unsigned(588, 10);
                elsif v = 594 then v <= to_unsigned(660, 10);
                elsif v = 666 then v <= (others => '0');
                else v <= v + 1; end if;
            end if;
        end if;
    end process;

    -- the first 20 lines show rows 56 to 62 of the memory, all of them E3h
    picture : process (clk_sys)
    begin
        if rising_edge(clk_sys) then
            hd <= to_integer(h) & hd(1 to 8);
            vd <= to_integer(v) & vd(1 to 8);
            if hd(9) < 960 and vd(9) < 20 then
                seen <= seen + 1;
                if (bm_r & bm_g & bm_b) /= x"FF00FF" then wrong <= wrong + 1; end if;
                if << signal .tb_tms9918_sys.dut.tms_gnt : std_logic >> = '1' then stolen <= stolen + 1; end if;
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
                    when 16#0904# =>
                        phase <= to_integer(unsigned(probe_bram_data));
                        case to_integer(unsigned(probe_bram_data)) is
                            when 8  => gfx_sel <= "01";
                            when 9  => gfx_sel <= "10";
                            when 11 => gfx_sel <= "11";
                            when 12 => gfx_sel <= "00";
                            when others => null;
                        end case;
                    when 16#0901# =>
                        if probe_bram_data = x"AA" then sim_done <= true; end if;
                    when others => null;
                end case;
            end if;
        end if;
    end process;

    report_proc: process
        procedure step(n : natural; show, full : std_logic) is
        begin
            if phase /= n then wait until phase = n for 5 ms; end if;
            assert phase = n report "FAIL: tb_tms9918_sys: step " & integer'image(n) & " not reached, check "
                & integer'image(to_integer(unsigned(sh_fail))) severity failure;
            for i in 1 to 6 loop wait until falling_edge(clk_sys); end loop;
            assert bm_show = show and bm_full = full
                report "FAIL: tb_tms9918_sys: what is shown in step " & integer'image(n) severity failure;
        end procedure;
    begin
        -- tms: the choice for the next frame.  bm_full is only high for the bitmap (size 1)
        step(1, '1', '1'); step(2, '1', '0'); step(3, '1', '0'); step(4, '1', '1');
        step(5, '1', '1'); step(6, '1', '0');
        wait until phase = 7 for 8 ms;
        assert phase = 7 report "FAIL: tb_tms9918_sys: stuck at check "
            & integer'image(to_integer(unsigned(sh_fail))) & ", got " & to_hstring(sh_got) severity failure;
        step(8, '1', '1');
        assert seen = 20 * 960 report "FAIL: tb_tms9918_sys: the picture was not checked" severity failure;
        assert stolen > 300 report "FAIL: tb_tms9918_sys: the memory was not read" severity failure;
        assert wrong = 0 report "FAIL: tb_tms9918_sys: wrong pixels: " & integer'image(wrong) severity failure;
        assert dz_show = '1' report "FAIL: tb_tms9918_sys: the Dazzler" severity failure;
        step(9, '0', '0');
        step(10, '1', '0');
        assert dz_show = '1' report "FAIL: tb_tms9918_sys: the Dazzler" severity failure;
        step(11, '0', '0');
        assert dz_show = '0' report "FAIL: tb_tms9918_sys: the Dazzler is still shown" severity failure;
        step(12, '0', '0');
        assert dz_show = '0' report "FAIL: tb_tms9918_sys: the Dazzler is back" severity failure;
        if not sim_done then wait until sim_done for 1 ms; end if;
        assert sim_done report "FAIL: tb_tms9918_sys: the program did not finish" severity failure;
        assert sh_fail = x"00"
            report "FAIL: tb_tms9918_sys: check " & integer'image(to_integer(unsigned(sh_fail)))
                 & " got " & to_hstring(sh_got) & " want " & to_hstring(sh_want) severity failure;
        report "PASS: tb_tms9918_sys";
        std.env.stop;
    end process;

end architecture sim;
