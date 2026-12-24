-- tb_cache_sys.vhd - the SDRAM cache on the whole machine. sim/cache_sys.asm runs
-- while the bench changes the CPU speed (the cache is off at 10 MHz) and writes to
-- SDRAM as the SSP's physical client and an OSD file do. sdram_checker compares
-- every byte the CPU reads with what was last written.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_cache_sys is
    generic (BIN : string := "/tmp/cache_sys.bin";
             SEED : positive := 1; EVENTS : natural := 150);
end entity;

architecture sim of tb_cache_sys is
    type file_t is file of character;
    signal clk, clk_ram : std_logic := '0';
    signal done : boolean := false;
    signal n_reset : std_logic := '0';
    signal speed : std_logic_vector(1 downto 0) := "10";
    signal dl_a : std_logic_vector(15 downto 0) := (others => '0');
    signal dl_d : std_logic_vector(7 downto 0) := (others => '0');
    signal dl_we : std_logic := '0';
    -- the core's request and, after the multiplexer, the controller's
    signal z_a, s_a, x_a : std_logic_vector(26 downto 0) := (others => '0');
    signal z_din, s_din, x_din, s_dout : std_logic_vector(7 downto 0) := (others => '0');
    signal z_we, z_rd, s_we, s_rd, s_rdy : std_logic;
    signal s_line : std_logic_vector(31 downto 0);
    signal x_sel, x_we, x_busrq, x_grant : std_logic := '0';
    signal busrq_n, busak_n : std_logic := '1';
    signal ph_req, ph_we, ph_done, ph_err : std_logic := '0';
    signal ph_addr : std_logic_vector(27 downto 0) := (others => '0');
    signal ph_wd, ph_rd : std_logic_vector(7 downto 0) := (others => '0');
    signal cen, wait_n, rd_n, wr_n, m_out, m_sdram, in_sdram, sel, wren : std_logic;
    signal phys : std_logic_vector(27 downto 0);
    signal cdin, cdout, b_d : std_logic_vector(7 downto 0);
    signal b_a : std_logic_vector(15 downto 0);
    signal reads, errors, hits, rounds : natural := 0;
    signal smerr : natural := 0;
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
            sdram_addr => z_a, sdram_din => z_din, sdram_we => z_we, sdram_rd => z_rd,
            sdram_dout => s_dout, sdram_line => s_line, sdram_ready => s_rdy,
            bin_loaded => '1', boot_to_blockram => '1',
            dl_bram_addr => dl_a, dl_bram_data => dl_d, dl_bram_we => dl_we,
            ext_busrq => x_busrq, ext_grant => x_grant,
            ssp_busrq_n => busrq_n, ssp_busack_n => busak_n,
            ssp_ph_req => ph_req, ssp_ph_we => ph_we, ssp_ph_addr => ph_addr,
            ssp_ph_wdata => ph_wd, ssp_ph_done => ph_done, ssp_ph_err => ph_err,
            ssp_ph_rdata => ph_rd);

    s_a <= x_a when x_sel = '1' else z_a;   s_din <= x_din when x_sel = '1' else z_din;
    s_we <= x_we when x_sel = '1' else z_we;  s_rd <= '0' when x_sel = '1' else z_rd;
    ram : entity work.sdram_cdc_fake(sim)
        port map (clk_sys => clk, clk_ram => clk_ram, sdram_we_mux => s_we, sdram_rd_mux => s_rd,
                  sdram_addr_mux => s_a, sdram_din_mux => s_din, sdram_ready_mux => s_rdy,
                  sdram_dout_mux => s_dout, sdram_line_mux => s_line);

    cen     <= << signal dut.cpu_cen : std_logic >>;
    wait_n  <= << signal dut.cpu_wait_n : std_logic >>;
    rd_n    <= << signal dut.n_RD : std_logic >>;
    wr_n    <= << signal dut.n_WR : std_logic >>;
    m_out   <= << signal dut.mmu_req_mem_out : std_logic >>;
    m_sdram <= << signal dut.phys_in_sdram : std_logic >>;
    phys    <= << signal dut.mmu_phys_addr : std_logic_vector(27 downto 0) >>;
    cdin    <= << signal dut.cpuDataIn : std_logic_vector(7 downto 0) >>;
    cdout   <= << signal dut.cpuDataOut : std_logic_vector(7 downto 0) >>;
    sel     <= << signal dut.cache_sel : std_logic >>;
    wren    <= << signal dut.bram_wren : std_logic >>;
    b_a     <= << signal dut.bram_address : std_logic_vector(15 downto 0) >>;
    b_d     <= << signal dut.bram_data : std_logic_vector(7 downto 0) >>;
    in_sdram <= m_out and m_sdram;
    chk : entity work.sdram_checker
        port map (clk, cen, wait_n, busak_n, in_sdram, rd_n, wr_n, phys, cdin, cdout,
                  s_we, s_a, s_din, reads, errors, hits, sel);

    process (clk)
        variable last : std_logic := '0';
    begin
        if rising_edge(clk) then
            if wren = '1' and last = '0' and n_reset = '1' then
                if unsigned(b_a) = 16#0900# then rounds <= rounds + 1; end if;
                if unsigned(b_a) = 16#0902# and b_d /= x"00" then smerr <= smerr + 1; end if;
            end if;
            last := wren;
        end if;
    end process;

    process
        file f : file_t;
        variable c : character;
        variable s1, s2 : positive;
        variable r : real;
        variable n, r0 : integer;
        variable n_ssp, n_osd, n_spd : natural := 0;
        impure function rnd(m : positive) return integer is
        begin uniform(s1, s2, r); return integer(floor(r * real(m))); end function;
        procedure clocks(k : natural) is
        begin for i in 1 to k loop wait until rising_edge(clk); end loop; wait for 1 ns; end procedure;
        -- somewhere in the block that the program keeps reading
        impure function target return natural is
        begin return 16#5000# + rnd(128); end function;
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
        -- the core's own reset takes a while longer
        while rounds < 2 and now < 4 ms loop clocks(100); end loop;
        assert rounds >= 2 report "the program does not run" severity failure;
        for e in 1 to EVENTS loop
            clocks(rnd(1500) + 1);
            n := rnd(10);
            if n < 4 then                               -- SSP: park, write a few bytes, go
                n_ssp := n_ssp + 1;
                busrq_n <= '0';
                while busak_n = '1' loop clocks(1); end loop;
                clocks(rnd(4));
                for i in 0 to rnd(3) loop
                    ph_we <= '1'; ph_wd <= std_logic_vector(to_unsigned(rnd(256), 8));
                    ph_addr <= std_logic_vector(to_unsigned(target, 28)); ph_req <= '1';
                    clocks(1); while ph_done = '0' loop clocks(1); end loop;
                    assert ph_err = '0' report "SSP write refused" severity failure;
                    ph_req <= '0'; clocks(1 + rnd(3));
                end loop;
                busrq_n <= '1';
                while busak_n = '0' loop clocks(1); end loop;
            elsif n < 7 then                            -- OSD file: the same with ext_busrq
                n_osd := n_osd + 1;
                x_busrq <= '1';
                while x_grant = '0' loop clocks(1); end loop;
                x_sel <= '1';
                for i in 0 to rnd(6) loop
                    x_a <= std_logic_vector(to_unsigned(target, 27));
                    x_din <= std_logic_vector(to_unsigned(rnd(256), 8)); x_we <= '1';
                    clocks(1); while s_rdy = '0' loop clocks(1); end loop;
                    clocks(1); x_we <= '0'; clocks(8);
                end loop;
                x_sel <= '0'; clocks(1); x_busrq <= '0';
                while busak_n = '0' loop clocks(1); end loop;
            else
                n_spd := n_spd + 1;
                n := rnd(5);                            -- mostly with the cache on
                if n = 0 then speed <= "00"; elsif n < 3 then speed <= "01"; else speed <= "10"; end if;
            end if;
            if rnd(3) > 0 then clocks(4000); end if;    -- let the cache come back
        end loop;
        r0 := rounds;
        for i in 1 to 200 loop exit when rounds > r0 + 1; clocks(1000); end loop;
        assert rounds > r0 + 1 report "the program has stopped" severity failure;
        assert smerr = 0 report "self-modified code went wrong" severity failure;
        assert errors = 0 report integer'image(errors) & " wrong bytes of " & integer'image(reads) severity failure;
        assert hits > reads / 3 report "only " & integer'image(hits) & " hits" severity failure;
        report "tb_cache_sys: PASS (" & integer'image(reads) & " SDRAM reads, " & integer'image(hits)
             & " from the cache; " & integer'image(rounds) & " rounds, " & integer'image(n_ssp) & " SSP, "
             & integer'image(n_osd) & " OSD, " & integer'image(n_spd) & " speed changes)";
        done <= true; std.env.stop;
    end process;
end architecture;
