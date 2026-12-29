-- tb_tms9918.vhd -- Components/VDP18/tms9918.vhd on the real raster (sim/run_tms9918.sh).
-- SCENE holds registers 0-7 and 16 KB of video memory.
-- PORTS false: the memory is there from the start.  The bench shows one frame and writes
--   it to OUTF, 3 bytes a pixel, and goes on reading and writing the memory during that
--   frame.  sim/tms9918_check.py makes the scenes and compares the picture, and the status
--   that is reported here.
-- PORTS true: all of the memory is written and read back through the ports, while the
--   display is on; then the interrupt.
-- There is an access every GAP clocks (OTIR at 25 MHz: about 50).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_tms9918 is
    generic (SCENE, OUTF : string; GAP : natural := 40; PORTS : boolean := false);
end entity;

architecture sim of tb_tms9918 is
    function start_line return natural is
    begin
        if PORTS then return 600; else return 655; end if;
    end function;
    signal clk     : std_logic := '0';
    signal n_reset : std_logic := '0';
    signal enable  : std_logic := '1';
    signal h       : unsigned(10 downto 0);
    signal v       : unsigned(9 downto 0);
    signal mode    : std_logic := '0';
    signal n_rd, n_wr : std_logic := '1';
    signal n_int, we, show, req, gnt : std_logic;
    signal req_q, gnt_q : std_logic := '0';
    signal wdata, rdata, d, q, r, g, b : std_logic_vector(7 downto 0) := x"00";
    signal a       : std_logic_vector(13 downto 0);
    type pos_t is array (1 to 9) of natural;
    signal hd, vd  : pos_t := (others => 700);
    signal grab    : boolean := false;
    signal pixels  : natural := 0;
    type file_t is file of character;
begin
    clk <= not clk after 10 ns;

    raster : entity work.vt_timing generic map (START_LINE => start_line)
        port map (clk => clk, hpos => h, vpos => v, hsync => open, vsync => open,
                  hblank => open, vblank => open, frame => open);
    dut : entity work.tms9918
        port map (clk => clk, n_reset => n_reset, enable => enable, hpos => h, vpos => v,
                  mode => mode, n_rd => n_rd, n_wr => n_wr, wdata => wdata, rdata => rdata,
                  n_int => n_int, v_req => req, v_gnt => gnt, v_addr => a, v_data => d, v_we => we, v_q => q,
                  show => show, r => r, g => g, b => b);
    -- the worst case that is allowed: every request has to wait for a clock
    gnt <= req and req_q and not gnt_q;

    ram : process (clk)                 -- a variable: much faster than a signal
        type ram_t is array (0 to 16383) of std_logic_vector(7 downto 0);
        impure function start return ram_t is
            file f : file_t open read_mode is SCENE;
            variable c : character;
            variable t : ram_t := (others => x"00");
        begin
            for i in 1 to 8 loop read(f, c); end loop;
            for i in t'range loop
                exit when PORTS;
                read(f, c); t(i) := std_logic_vector(to_unsigned(character'pos(c), 8));
            end loop;
            return t;
        end function;
        variable m : ram_t := start;
    begin
        if rising_edge(clk) then
            gnt_q <= gnt;
            req_q <= req;
            q <= x"E7";                         -- somebody else's
            if gnt = '1' then
                if we = '1' then m(to_integer(unsigned(a))) := d; end if;
                q <= m(to_integer(unsigned(a)));
            end if;
        end if;
    end process;

    process (clk)
        file o : file_t open write_mode is OUTF;
    begin
        if rising_edge(clk) then
            hd <= to_integer(h) & hd(1 to 8);
            vd <= to_integer(v) & vd(1 to 8);
            if grab and hd(9) < 960 and vd(9) < 540 then
                write(o, character'val(to_integer(unsigned(r))));
                write(o, character'val(to_integer(unsigned(g))));
                write(o, character'val(to_integer(unsigned(b))));
                pixels <= pixels + 1;
            end if;
        end if;
    end process;

    process
        type mem_t is array (0 to 16383) of natural range 0 to 255;
        type reg_t is array (0 to 7) of natural range 0 to 255;
        file f : file_t open read_mode is SCENE;
        variable c : character;
        variable m : mem_t;
        variable reg : reg_t;
        variable got, ad, bad : natural := 0;

        -- strobes of 280 ns, as in the machine
        procedure outp(md : std_logic; x : natural) is
        begin
            mode <= md; wdata <= std_logic_vector(to_unsigned(x, 8)); n_wr <= '0';
            for i in 1 to 14 loop wait until falling_edge(clk); end loop;
            n_wr <= '1'; wait until falling_edge(clk); wdata <= x"A5"; mode <= not md;
            for i in 16 to GAP loop wait until falling_edge(clk); end loop;
        end procedure;
        procedure inp(md : std_logic) is
        begin
            mode <= md; n_rd <= '0';
            for i in 1 to 14 loop wait until falling_edge(clk); end loop;
            got := to_integer(unsigned(rdata));
            n_rd <= '1'; wait until falling_edge(clk); mode <= not md;
            for i in 16 to GAP loop wait until falling_edge(clk); end loop;
        end procedure;
        procedure setreg(n, x : natural) is begin outp('1', x); outp('1', 128 + n); end procedure;
    begin
        for i in reg'range loop read(f, c); reg(i) := character'pos(c); end loop;
        for i in m'range loop read(f, c); m(i) := character'pos(c); end loop;
        for i in 1 to 5 loop wait until falling_edge(clk); end loop;
        n_reset <= '1';
        for i in 1 to 5 loop wait until falling_edge(clk); end loop;
        assert show = '0' and n_int = '1' report "FAIL: after reset" severity failure;
        for i in reg'range loop setreg(i, reg(i)); end loop;
        assert show = '1' report "FAIL: show" severity failure;
        if PORTS then
            outp('1', 0); outp('1', 64);
            for i in m'range loop outp('0', m(i)); end loop;
            outp('1', 16#55#); inp('1');                    -- a status read: the next byte is a first one
            outp('1', 0); outp('1', 0);
            for i in m'range loop
                inp('0');
                if got /= m(i) then bad := bad + 1; end if;
            end loop;
            assert bad = 0 report "FAIL: wrong bytes read back: " & integer'image(bad) severity failure;

            -- the interrupt: at the end of the picture, until the status is read
            wait until v = 455; wait until falling_edge(clk);
            inp('1'); inp('1');
            assert got < 128 and n_int = '1' report "FAIL: interrupt flag not cleared" severity failure;
            wait until v = 461; wait until falling_edge(clk);
            assert n_int = not to_unsigned(reg(1), 8)(5) report "FAIL: n_int" severity failure;
            inp('1');
            assert got >= 128 and n_int = '1' report "FAIL: interrupt flag" severity failure;
            inp('1');
            assert got < 128 report "FAIL: a second interrupt" severity failure;
        else
            wait until v = 660; wait until falling_edge(clk);
            inp('1');
            grab <= true;
            while v /= 545 loop                             -- write what is there already, and read
                ad := (ad + 4099) mod 16384;
                outp('1', ad mod 256); outp('1', 64 + ad / 256);
                outp('0', m(ad)); outp('0', m((ad + 1) mod 16384));
                outp('1', ad mod 256); outp('1', ad / 256);
                inp('0');
                if got /= m(ad) then bad := bad + 1; end if;
            end loop;
            grab <= false;
            assert bad = 0 report "FAIL: wrong bytes during the picture: " & integer'image(bad) severity failure;
            assert pixels = 518400 report "FAIL: the bench missed pixels" severity failure;
            inp('1');
            report "STATUS " & integer'image(got);
        end if;

        enable <= '0';                                  -- gives the memory up
        for i in 1 to 4 loop wait until falling_edge(clk); end loop;
        assert show = '0' and n_int = '1' and req = '0' report "FAIL: disabled" severity failure;
        report "PASS: tb_tms9918";
        std.env.stop;
    end process;
end architecture;
