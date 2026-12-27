-- tb_uart_depth.vhd -- a serial port's receive buffer at the machine's depth
-- (bufferedUART, RX_BUFFER_SIZE = DEPTH).  Run by sim/run_terminal.sh
--
-- First a few characters, so that the main pass does not start at the beginning
-- of the buffer and wraps around its end.  Then feed more characters than fit,
-- check where RTS goes off, read them all, check order, count, where RTS comes
-- on, and that the first DEPTH-1 are the ones that were kept.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_uart_depth is
    generic (DEPTH : positive := 4096);
end entity tb_uart_depth;

architecture tb of tb_uart_depth is
    constant BITT : natural := 128;                     -- clocks per serial bit
    -- RTS goes off above ON_MAX characters and on below OFF_MIN
    function level(large, small : positive) return natural is
    begin
        if DEPTH >= 64 then return DEPTH / large; else return DEPTH / small; end if;
    end function;
    constant OFF_MIN : natural := level(16, 4);
    constant ON_MAX  : natural := level(8, 2);
    signal clk    : std_logic := '0';
    signal done   : boolean := false;
    signal n_wr, n_rd, n_int, rxd, txd, n_rts : std_logic := '1';
    signal reg_sel : std_logic := '0';
    signal din, dout : std_logic_vector(7 downto 0) := x"00";
    signal div    : unsigned(2 downto 0) := "000";      -- 16 x the bit rate: clk / 8
begin
    clk <= not clk after 10 ns when not done;
    div <= div + 1 when rising_edge(clk);
    uart : entity work.bufferedUART
        generic map (RX_BUFFER_SIZE => DEPTH)
        port map (clk => clk, n_wr => n_wr, n_rd => n_rd, n_int => n_int, regSel => reg_sel,
                  dataIn => din, dataOut => dout, rxClock => div(2), txClock => div(2),
                  rxd => rxd, txd => txd, n_rts => n_rts, n_cts => '0', n_dcd => '0');

    process
        constant LEAD : natural := OFF_MIN;             -- characters in the first pass
        variable got, on_at, n, kept : natural;
        variable d    : std_logic_vector(7 downto 0);   -- what was read
        variable sent : natural := 0;                   -- characters sent before this pass
        procedure clocks(n : natural) is
        begin
            wait for n * 20 ns;
        end procedure;
        procedure feed(c : natural) is
            variable b : std_logic_vector(9 downto 0);
        begin
            b := '1' & std_logic_vector(to_unsigned(c mod 256, 8)) & '0';
            for i in 0 to 9 loop rxd <= b(i); clocks(BITT); end loop;
        end procedure;
        procedure rd(r : std_logic) is
        begin
            reg_sel <= r; clocks(4); n_rd <= '0'; clocks(15); d := dout; n_rd <= '1'; clocks(8);
        end procedure;
    begin
        clocks(200);
        reg_sel <= '0'; din <= x"96"; clocks(4); n_wr <= '0'; clocks(15); n_wr <= '1'; clocks(8);
        for pass in 1 to 2 loop
            assert n_rts = '0' report "RTS off when empty" severity failure;
            if pass = 1 then n := LEAD; kept := LEAD; else n := DEPTH + 5; kept := DEPTH - 1; end if;
            for i in 1 to n loop
                -- a character sequence whose period, 251, does not divide the depth
                feed((sent + i) mod 251);
                if i = ON_MAX then assert n_rts = '0' report "RTS off too early" severity failure; end if;
                if i = ON_MAX + 1 then assert n_rts = '1' report "RTS on too long" severity failure; end if;
            end loop;
            got := 0; on_at := 0;
            loop
                rd('0');
                exit when d(0) = '0';
                got := got + 1;
                assert got < DEPTH report "more characters than the buffer holds" severity failure;
                assert n_int = '0' report "no interrupt with a character waiting" severity failure;
                rd('1');
                assert unsigned(d) = (sent + got) mod 251
                    report "pass " & integer'image(pass) & " character " & integer'image(got) severity failure;
                if on_at = 0 and n_rts = '0' then on_at := kept - got; end if;
            end loop;
            assert got = kept report integer'image(got) & " characters kept" severity failure;
            assert pass = 1 or on_at = OFF_MIN - 1 report "RTS on with " & integer'image(on_at) & " left" severity failure;
            assert n_int = '1' report "interrupt when empty" severity failure;
            sent := sent + n;
        end loop;
        report "receive buffer of " & integer'image(DEPTH) & ": all checks passed";
        done <= true;
        wait;
    end process;
end architecture tb;
