-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- ddr3_client.vhd -- SIMULATION-ONLY: ddr3_port with the memory behind it, as vt_core's reader
-- and writer see them, for the benches in GHDL.  The port itself is tested by run_tek4014.sh.
--   MODE 0   no waits
--   MODE 1   random waits: reads begin after 5 to 25 clocks, writes take 1 to 3
--   MODE 2   the worst of the board test (doc/TEK4014_DESIGN.md 7.2): 95 clocks for every read,
--            130 words in 265 clocks, and 13 clocks for 6 writes
-- At first the memory contains random cells.  "dead" high: it answers nothing.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity ddr3_client is
    generic (MODE : natural := 1; SEED : natural := 1; SETTLE : natural := 300; TIMEOUT : natural := 2000);
    port (
        clk    : in  std_logic;
        reset  : in  std_logic := '0';          -- the framework's RESET
        dead   : in  std_logic := '0';
        ready  : out std_logic;
        stuck  : out std_logic;
        rreq   : in  std_logic;
        raddr  : in  std_logic_vector(24 downto 0);
        rlen   : in  std_logic_vector(7 downto 0);
        rtake  : out std_logic;
        valid  : out std_logic;
        last   : out std_logic;
        word   : out std_logic_vector(7 downto 0);
        rdata  : out std_logic_vector(39 downto 0);
        wreq   : in  std_logic;
        waddr  : in  std_logic_vector(24 downto 0);
        wdata  : in  std_logic_vector(39 downto 0);
        wtake  : out std_logic
    );
end entity ddr3_client;

architecture sim of ddr3_client is
    signal up, free : std_logic := '0';
    signal take_r, take_w : std_logic;
begin
    ready  <= up;
    take_r <= rreq and up and free and not dead;
    take_w <= wreq and up and free and not dead and not rreq;
    rtake  <= take_r;
    wtake  <= take_w;

    process (clk)
        type mem_t is array (0 to 2**17-1) of std_logic_vector(39 downto 0);
        variable mem   : mem_t;
        variable born  : boolean := false;
        variable x     : unsigned(39 downto 0) := to_unsigned(SEED, 40);
        variable left, at, n, pause, count, waiting : natural := 0;
        -- a command that has been taken stays the same until then
        variable held  : boolean := false;
        variable h_addr : std_logic_vector(24 downto 0);

        impure function rnd(k : natural) return natural is
        begin
            x := x xor shift_left(x, 13);
            x := x xor shift_right(x, 7);
            x := x xor shift_left(x, 17);
            return to_integer(x(30 downto 8)) mod k;
        end function;
        impure function spot(a : std_logic_vector(24 downto 0)) return natural is
        begin
            assert a(24 downto 17) = x"02" and unsigned(a(7 downto 0)) < 132
                report "ddr3_client: address out of range" severity failure;
            return to_integer(unsigned(a(16 downto 0)));
        end function;
    begin
        if rising_edge(clk) then
            if not born then
                born := true;
                n := rnd(7);
                for i in mem'range loop
                    n := rnd(7);
                    mem(i) := std_logic_vector(x);
                end loop;
                count := 0;
            end if;
            valid <= '0';
            last  <= '0';
            if pause /= 0 then pause := pause - 1; end if;
            if left /= 0 and dead = '0' then
                if pause = 0 then
                    valid <= '1';
                    word  <= std_logic_vector(to_unsigned(n, 8));
                    rdata <= mem(at + n);
                    if left = 1 then last <= '1'; end if;
                    left := left - 1;
                    n := n + 1;
                    if MODE = 1 and rnd(20) = 0 then pause := 2; end if;
                    if MODE = 2 and n mod 3 = 0 then pause := 2; end if;
                end if;
            end if;
            assert not (held and rreq = '1') or raddr = h_addr report "ddr3_client: a request was changed" severity failure;
            held := rreq = '1' and take_r = '0' and up = '1';
            h_addr := raddr;
            if take_r = '1' then
                at   := spot(raddr);
                left := to_integer(unsigned(rlen));
                assert left = 80 or left = 132 report "ddr3_client: length" severity failure;
                n := 0;
                case MODE is
                    when 0 => pause := 1;
                    when 1 => pause := 5 + rnd(21);
                    when others => pause := 95;
                end case;
            elsif take_w = '1' then
                mem(spot(waddr)) := wdata;
                count := count + 1;
                if MODE = 1 then pause := rnd(3); end if;
                if MODE = 2 then
                    pause := 1;
                    if count mod 6 = 0 then pause := 2; end if;
                end if;
            end if;

            waiting := waiting + 1;
            if dead = '0' or (left = 0 and rreq = '0' and wreq = '0') then waiting := 0; end if;
            stuck <= '0';
            if waiting > TIMEOUT then stuck <= '1'; end if;

            if reset = '1' then
                up <= '0';
                left := 0;
                pause := SETTLE;
            elsif pause = 0 then
                up <= '1';
            end if;
            free <= '0';
            if left = 0 and pause = 0 then free <= '1'; end if;
        end if;
    end process;
end architecture sim;
