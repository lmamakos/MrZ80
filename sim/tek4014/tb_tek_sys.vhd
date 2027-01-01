-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_tek_sys.vhd -- the 4014 beside the real MicrocomputerZ80CPM, connected as in MrZ80.sv:
-- a Z-80 program (tek_sys.asm) uses it through ports $80 and $81.  At the end the picture's
-- memory goes to DUMP, for test_sys.py, which also checks the lines that begin with "sys:".

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_tek_sys is
    generic (BIN : string := ""; DUMP : string := "");
end entity tb_tek_sys;

architecture sim of tb_tek_sys is
    signal clk_sys, clk_ram, n_reset, reset : std_logic := '0';
    signal dl_addr : std_logic_vector(15 downto 0) := (others => '0');
    signal dl_data : std_logic_vector(7 downto 0) := (others => '0');
    signal dl_we   : std_logic := '0';
    signal sdram_addr : std_logic_vector(26 downto 0);
    signal sdram_din, sdram_dout : std_logic_vector(7 downto 0);
    signal sdram_we, sdram_rd, sdram_ready : std_logic;
    signal bram_addr : std_logic_vector(15 downto 0);
    signal bram_data : std_logic_vector(7 downto 0);
    signal bram_wren : std_logic;

    signal hpos : unsigned(10 downto 0) := (others => '0');
    signal vpos : unsigned(9 downto 0) := (others => '0');
    signal vt_disp : std_logic_vector(33 downto 0);
    signal ok, enter, active, used, wanted, home, page, valid, ready, req, take : std_logic;
    signal data  : std_logic_vector(7 downto 0);
    signal reply : std_logic_vector(47 downto 0);
    signal short, gin, gin_key : std_logic;
    signal move  : std_logic_vector(4 downto 0);
    signal click : std_logic_vector(2 downto 0);
    signal vt_row : std_logic_vector(4 downto 0);
    signal key   : std_logic_vector(16 downto 0) := (others => '0');
    signal mouse : std_logic_vector(24 downto 0) := (others => '0');

    -- the port, as in MrZ80.sv: bit 0 the text, the others the 4014
    signal m_ready, m_stuck, m_last : std_logic;
    signal r_req, r_take, r_valid : std_logic_vector(2 downto 0);
    signal r_addr  : std_logic_vector(74 downto 0);
    signal r_len   : std_logic_vector(23 downto 0);
    signal r_word  : std_logic_vector(7 downto 0);
    signal r_data  : std_logic_vector(63 downto 0);
    signal w_req, w_take : std_logic_vector(1 downto 0);
    signal w_addr  : std_logic_vector(49 downto 0);
    signal w_data  : std_logic_vector(127 downto 0) := (others => '0');
    signal w_be    : std_logic_vector(15 downto 0) := (others => '1');

    signal busy, rd, we, rvalid : std_logic := '0';
    signal burst, be : std_logic_vector(7 downto 0);
    signal addr  : std_logic_vector(28 downto 0);
    signal wdata, rdata : std_logic_vector(63 downto 0) := (others => '0');

    signal finished : boolean := false;
    type char_file_t is file of character;
begin
    clk_sys <= not clk_sys after 10 ns;
    clk_ram <= not clk_ram after 5 ns;
    reset   <= '1', '0' after 100 ns;

    -- without an initial value in the design
    seed : process
    begin
        << signal .tb_tek_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= force "000000";
        << signal .tb_tek_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= force "000000";
        wait for 100 ns;
        << signal .tb_tek_sys.dut.cpuClkCount : std_logic_vector(5 downto 0) >> <= release;
        << signal .tb_tek_sys.dut.sdClkCount  : std_logic_vector(5 downto 0) >> <= release;
        wait;
    end process;

    dut : entity work.MicrocomputerZ80CPM(struct)
        port map (
            N_RESET => n_reset, clk => clk_sys, baud_increment => x"00C9",
            rxd1 => '1', txd1 => open, rts1 => open, cts1 => '0',
            rxd2 => '1', txd2 => open, rts2 => open, cts2 => '0',
            sdCS => open, sdMOSI => open, sdMISO => '1', sdSCLK => open, driveLED => open,
            fpLED_serial => open, fp_sense_sw => x"44332211", fp_sense_enc => x"77",
            cpu_speed => "10", vt_disp => vt_disp,
            tek_ok => ok, tek_enter => enter, tek_active => active, tek_used => used, tek_shown => wanted,
            tek_home => home, tek_page => page, tek_valid => valid, tek_data => data, tek_ready => ready,
            tek_req => req, tek_reply => reply, tek_take => take, tek_short => short, tek_gin => gin,
            tek_key => gin_key, tek_move => move, tek_click => click, vt_key => key,
            tm_ready => m_ready, tm_stuck => m_stuck, tm_rreq => r_req(0), tm_raddr => r_addr(24 downto 0),
            tm_rlen => r_len(7 downto 0), tm_rtake => r_take(0), tm_valid => r_valid(0), tm_last => m_last,
            tm_word => r_word, tm_rdata => r_data(39 downto 0), tm_wreq => w_req(0),
            tm_waddr => w_addr(24 downto 0), tm_wdata => w_data(39 downto 0), tm_wtake => w_take(0),
            vt_req => '0', vt_row => vt_row,
            sdram_addr => sdram_addr, sdram_din => sdram_din, sdram_we => sdram_we, sdram_rd => sdram_rd,
            sdram_dout => sdram_dout, sdram_ready => sdram_ready,
            bin_loaded => '1', boot_to_blockram => '1',
            dl_bram_addr => dl_addr, dl_bram_data => dl_data, dl_bram_we => dl_we);

    cdc : entity work.sdram_cdc_fake(sim)
        port map (clk_sys => clk_sys, clk_ram => clk_ram, sdram_we_mux => sdram_we, sdram_rd_mux => sdram_rd,
                  sdram_addr_mux => sdram_addr, sdram_din_mux => sdram_din, sdram_ready_mux => sdram_ready,
                  sdram_dout_mux => sdram_dout);

    tek : entity work.tek4014
        port map (clk => clk_sys, n_reset => n_reset, fast => '1', flash => "10", ok => ok, enter => enter,
                  active => active, used => used, wanted => wanted, home => home, page => page,
                  b_valid => valid, b_data => data, b_ready => ready, q_req => req, q_data => reply,
                  q_short => short, q_take => take, gin => gin, key => gin_key, move => move,
                  click => click, mouse => mouse, bell => open, covered => '0', title => '1',
                  hpos => std_logic_vector(hpos), vpos => std_logic_vector(vpos), show => open,
                  r => open, g => open, b => open, late => open,
                  p_ready => m_ready, p_stuck => m_stuck, r_req => r_req(2 downto 1),
                  r_addr => r_addr(74 downto 25), r_len => r_len(23 downto 8), r_take => r_take(2 downto 1),
                  r_valid => r_valid(2 downto 1), r_last => m_last, r_word => r_word, r_data => r_data,
                  w_req => w_req(1), w_addr => w_addr(49 downto 25), w_data => w_data(127 downto 64),
                  w_be => w_be(15 downto 8), w_take => w_take(1));

    port_1 : entity work.ddr3_port
        generic map (READERS => 3, WRITERS => 2, SETTLE => 2000)
        port map (clk => clk_sys, reset => reset, long_ok => '1', ready => m_ready, stuck => m_stuck,
                  r_req => r_req, r_addr => r_addr, r_len => r_len, r_take => r_take, r_valid => r_valid,
                  r_last => m_last, r_word => r_word, r_data => r_data,
                  w_req => w_req, w_addr => w_addr, w_data => w_data, w_be => w_be, w_take => w_take,
                  waiting => open, extra => open,
                  ddr_busy => busy, ddr_burstcnt => burst, ddr_addr => addr, ddr_dout => rdata,
                  ddr_dout_ready => rvalid, ddr_rd => rd, ddr_din => wdata, ddr_be => be, ddr_we => we);

    -- the display goes through the rows of the text all the time
    vt_row <= std_logic_vector(to_unsigned(to_integer(vpos) / 20, 5)) when vpos < 500 else "00000";

    -- The user: in GIN mode Shift and cursor right, then the mouse moves and its left button is
    -- pressed; the next time a cursor key up, and Q
    user : process
        procedure press(k : std_logic_vector(16 downto 0)) is
        begin
            wait until rising_edge(clk_sys);
            key <= k;
            wait until rising_edge(clk_sys);
            key <= (others => '0');
            wait for 2 us;
        end procedure;
    begin
        wait until gin = '1';
        wait for 1 us;
        press('1' & "100" & x"43" & "10000");
        wait until rising_edge(clk_sys);
        mouse <= '1' & x"FB" & x"14" & "00101001";      -- 5 down, 20 to the right
        wait until gin = '0';
        wait until gin = '1';
        wait for 1 us;
        press('1' & "100" & x"41" & "00000");
        press('1' & "000" & x"51" & "00000");
        wait;
    end process;

    raster : process (clk_sys)
    begin
        if rising_edge(clk_sys) then
            hpos <= hpos + 1;
            if hpos = 1249 then
                hpos <= (others => '0');
                vpos <= vpos + 1;
                if vpos = 666 then vpos <= (others => '0'); end if;
            end if;
        end if;
    end process;

    memory : process (clk_sys)
        type mem_t is array (0 to 16#60000# - 1) of std_logic_vector(63 downto 0);
        variable mem  : mem_t := (others => x"A5A5A5A5A5A5A5A5");
        variable a, left, at, wait_n : natural := 0;
        variable lfsr : unsigned(15 downto 0) := x"ACE1";
        file f        : char_file_t;
        variable written : boolean := false;
    begin
        if rising_edge(clk_sys) then
            lfsr := lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
            rvalid <= '0';
            if left /= 0 then
                if wait_n /= 0 then
                    wait_n := wait_n - 1;
                else
                    rvalid <= '1';
                    rdata  <= mem(at);
                    at := at + 1; left := left - 1;
                end if;
            end if;
            if busy = '0' and (rd = '1' or we = '1') then
                assert addr(28 downto 25) = "0011" report "sys: FAIL: address" severity failure;
                a := to_integer(unsigned(addr(24 downto 0)));
                if rd = '1' then
                    at := a; left := to_integer(unsigned(burst)); wait_n := 12;
                else
                    for i in 0 to 7 loop
                        if be(i) = '1' then mem(a)(8*i+7 downto 8*i) := wdata(8*i+7 downto 8*i); end if;
                    end loop;
                end if;
            end if;
            busy <= lfsr(0) and lfsr(5) and lfsr(9);
            if finished and not written then
                written := true;
                file_open(f, DUMP, write_mode);
                for r in 0 to 779 loop
                    for x in 0 to 1039 loop
                        write(f, character'val(to_integer(unsigned(mem(r * 256 + x / 8)(8*(x mod 8)+7 downto 8*(x mod 8))))));
                    end loop;
                end loop;
                file_close(f);
                report "sys: column " & integer'image(to_integer(unsigned(vt_disp(13 downto 6)))) &
                       " row " & integer'image(to_integer(unsigned(vt_disp(18 downto 14)))) &
                       " active " & std_logic'image(active) & " used " & std_logic'image(used);
            end if;
        end if;
    end process;

    load : process
        file f     : char_file_t open read_mode is BIN;
        variable c : character;
        variable n : natural := 0;
    begin
        wait for 200 ns;
        while not endfile(f) loop
            read(f, c);
            dl_addr <= std_logic_vector(to_unsigned(n, 16));
            dl_data <= std_logic_vector(to_unsigned(character'pos(c), 8));
            dl_we   <= '1';
            wait until rising_edge(clk_sys);
            n := n + 1;
        end loop;
        dl_we <= '0';
        wait for 200 ns;
        n_reset <= '1';
        wait;
    end process;

    bram_addr <= << signal .tb_tek_sys.dut.bram_address : std_logic_vector(15 downto 0) >>;
    bram_data <= << signal .tb_tek_sys.dut.bram_data    : std_logic_vector(7 downto 0)  >>;
    bram_wren <= << signal .tb_tek_sys.dut.bram_wren    : std_logic >>;

    watch : process (clk_sys)
        variable a, reply_n : natural := 0;
    begin
        if rising_edge(clk_sys) and bram_wren = '1' then
            a := to_integer(unsigned(bram_addr));
            if a = 16#0900# and bram_data = x"AA" then finished <= true; end if;
            if a = 16#0910# + reply_n then
                reply_n := reply_n + 1;
                report "sys: reply " & integer'image(to_integer(unsigned(bram_data)));
            end if;
        end if;
    end process;

    stop : process
    begin
        wait until finished for 40 ms;
        assert finished report "sys: FAIL: the program does not end" severity failure;
        wait for 1 us;
        report "sys: end";
        std.env.stop;
    end process;
end architecture sim;
