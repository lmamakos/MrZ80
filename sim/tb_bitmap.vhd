-- tb_bitmap.vhd -- Components/BITMAP/bitmap.vhd on the real raster (vt_timing), with a
-- memory whose contents are a function of the address (sim/run_bitmap.sh).  Checks the
-- registers, then, while the RAM's port is taken away as often as is allowed, at random
-- moments and in every other clock, every pixel of two frames: one with SIZE and FIRST, during which the
-- registers change to SIZE2 and FIRST2, and one with those.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_bitmap is
    generic (SIZE, FIRST, SIZE2, FIRST2 : natural := 0);
end entity;

architecture sim of tb_bitmap is
    signal clk     : std_logic := '0';
    signal n_reset : std_logic := '0';
    signal h       : unsigned(10 downto 0);
    signal v       : unsigned(9 downto 0);
    signal reg     : std_logic_vector(1 downto 0) := "00";
    signal n_wr    : std_logic := '1';
    signal wdata, rdata, q, r, g, b : std_logic_vector(7 downto 0) := x"00";
    signal a       : std_logic_vector(15 downto 0);
    signal show, full : std_logic;
    signal own, steal : std_logic := '1';           -- steal: the next clock is not ours
    type pos_t is array (1 to 9) of natural;
    signal hd, vd  : pos_t := (others => 700);      -- the raster position 1 to 9 clocks ago
    signal cur_size, cur_first : natural := 0;      -- what the frame should show
    signal checking : boolean := false;
    signal seen, lit, wrong : natural := 0;

    -- neighbours in the row, in the column and in the next 16 KB differ
    function content(ad : natural) return std_logic_vector is
        variable x : unsigned(31 downto 0);
    begin
        x := to_unsigned(ad + 1, 16) * to_unsigned(40503, 16);
        return std_logic_vector(x(15 downto 8) xor x(23 downto 16) xor x(7 downto 0));
    end function;

    function color(p : std_logic_vector(7 downto 0)) return std_logic_vector is
        variable rr, gg, bb : natural;
    begin       -- each gun's level spread over 0 to 255 (red, green: replicated bits)
        rr := to_integer(unsigned(p(7 downto 5)));
        gg := to_integer(unsigned(p(4 downto 2)));
        bb := to_integer(unsigned(p(1 downto 0)));
        return std_logic_vector(to_unsigned(rr * 36 + rr / 2, 8))
             & std_logic_vector(to_unsigned(gg * 36 + gg / 2, 8))
             & std_logic_vector(to_unsigned(bb * 85, 8));
    end function;

    -- both as tables, worked out once
    type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
    type pal_t is array (0 to 255) of std_logic_vector(23 downto 0);
    function all_content return mem_t is
        variable t : mem_t;
    begin
        for i in t'range loop t(i) := content(i); end loop;
        return t;
    end function;
    function all_colors return pal_t is
        variable t : pal_t;
    begin
        for i in t'range loop t(i) := color(std_logic_vector(to_unsigned(i, 8))); end loop;
        return t;
    end function;
    constant MEM : mem_t := all_content;
    constant PAL : pal_t := all_colors;
begin
    clk <= not clk after 10 ns;

    raster : entity work.vt_timing generic map (START_LINE => 583)
        port map (clk => clk, hpos => h, vpos => v, hsync => open, vsync => open,
                  hblank => open, vblank => open, frame => open);
    dut : entity work.bitmap
        port map (clk => clk, n_reset => n_reset, hpos => h, vpos => v, reg => reg, n_wr => n_wr,
                  wdata => wdata, rdata => rdata, v_addr => a, v_q => q, v_own => own,
                  show => show, full => full, r => r, g => g, b => b);

    process (clk)
        variable x, y, row : integer;
        variable random : natural := 1;
        variable want : std_logic_vector(23 downto 0);
    begin
        if rising_edge(clk) then
            random := (random * 1103 + 12345) mod 1048576;
            if steal = '1' then q <= x"E7"; else q <= MEM(to_integer(unsigned(a))); end if;
            own   <= not steal;
            steal <= '0';
            if steal = '0' and (v(3) = '0' or random / 1024 mod 4 = 0) then steal <= '1'; end if;
            hd <= to_integer(h) & hd(1 to 8);
            vd <= to_integer(v) & vd(1 to 8);
            if checking and hd(9) < 960 and vd(9) < 540 then
                want := x"000000";
                if cur_size = 1 then
                    x := hd(9) / 3; y := vd(9) / 3;
                elsif hd(9) >= 160 and hd(9) < 800 and vd(9) >= 70 and vd(9) < 470 then
                    x := (hd(9) - 160) / 2; y := (vd(9) - 70) / 2;
                else
                    x := -1;
                end if;
                if x >= 0 then
                    row  := (cur_first + y) mod 204;
                    want := PAL(to_integer(unsigned(MEM(row / 51 * 16384 + row mod 51 * 320 + x))));
                    lit  <= lit + 1;
                end if;
                seen <= seen + 1;
                if (r & g & b) /= want then wrong <= wrong + 1; end if;
            end if;
        end if;
    end process;

    process
        procedure outp(p, d : natural) is
        begin
            wait until falling_edge(clk);
            reg <= std_logic_vector(to_unsigned(p, 2));
            wdata <= std_logic_vector(to_unsigned(d, 8));
            n_wr <= '0';
            for i in 1 to 3 loop wait until falling_edge(clk); end loop;
            n_wr <= '1';
        end procedure;
        procedure expect(p, d : natural; what : string) is
        begin
            reg <= std_logic_vector(to_unsigned(p, 2));
            wait until falling_edge(clk);
            assert unsigned(rdata) = d report "FAIL: " & what & ": register " & integer'image(p) & " reads "
                & integer'image(to_integer(unsigned(rdata))) severity failure;
        end procedure;
        procedure frame(s, f : natural; change : boolean) is
            variable s0, l0, w0, n : natural;
            variable t : time;
        begin
            cur_size <= s; cur_first <= f;
            wait until v = 660;
            expect(1, 128, "before the picture");
            s0 := seen; l0 := lit; w0 := wrong; checking <= true;
            if change then
                wait until v = 300;
                expect(1, 0, "in the picture");
                outp(0, 128 + SIZE2); outp(2, FIRST2);
            end if;
            reg <= "01";
            if s = 1 then wait until v = 539; else wait until v = 469; end if;
            wait until rdata(7) = '1';
            t := now;
            assert h > 960 and h < 1200 report "FAIL: status: end of the picture" severity failure;
            wait until v = 545;
            checking <= false;
            wait until falling_edge(clk);
            if s = 1 then n := 518400; else n := 256000; end if;
            assert seen - s0 = 518400 and lit - l0 = n report "FAIL: the bench missed pixels" severity failure;
            assert wrong = w0 report "FAIL: size " & integer'image(s) & ", first row " & integer'image(f)
                & ": wrong pixels: " & integer'image(wrong - w0) severity failure;
        end procedure;
    begin
        for i in 1 to 5 loop wait until falling_edge(clk); end loop;
        n_reset <= '1';
        expect(0, 0, "after reset"); expect(1, 128, "after reset"); expect(2, 0, "after reset"); expect(3, 0, "after reset");
        assert show = '0' and full = '0' report "FAIL: shown after reset" severity failure;
        outp(0, 16#7E#); expect(0, 0, "reserved bits");
        outp(0, 16#FF#); expect(0, 16#81#, "control");
        assert show = '1' and full = '1' report "FAIL: show, full" severity failure;
        outp(2, 203); expect(2, 203, "first row");
        outp(2, 204); expect(2, 203, "first row too large");
        outp(2, 255); expect(2, 203, "first row too large");
        outp(1, 0); outp(3, 255);
        expect(0, 16#81#, "writes to 1 and 3"); expect(2, 203, "writes to 1 and 3"); expect(3, 0, "writes to 1 and 3");
        n_reset <= '0'; wait until falling_edge(clk); wait until falling_edge(clk); n_reset <= '1';
        expect(0, 0, "second reset"); expect(2, 0, "second reset");
        outp(0, 128 + SIZE); outp(2, FIRST);
        assert v < 590 report "FAIL: too late for the first frame" severity failure;
        frame(SIZE, FIRST, true);
        frame(SIZE2, FIRST2, false);
        report "PASS: tb_bitmap";
        std.env.stop;
    end process;
end architecture;
