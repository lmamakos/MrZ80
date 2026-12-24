-- tb_sdram_cache.vhd - unit bench of Components/CACHE/sdram_cache.vhd against a
-- reference memory: random reads, writes and fills on addresses that share
-- lines, and writes behind its back while it is off.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

entity tb_sdram_cache is end entity;

architecture sim of tb_sdram_cache is
    constant IB : natural := 4;             -- 16 lines, so that lines collide often
    signal clk : std_logic := '0';
    signal enable, active, hit, upd, fill : std_logic := '0';
    signal rd_addr, lk_addr : std_logic_vector(26 downto 0) := (others => '0');
    signal q, upd_data : std_logic_vector(7 downto 0) := (others => '0');
    signal fill_data : std_logic_vector(31 downto 0) := (others => '0');
    signal done : boolean := false;
begin
    clk <= not clk after 10 ns when not done;

    dut : entity work.sdram_cache
        generic map (INDEX_BITS => IB)
        port map (clk, enable, active, rd_addr, lk_addr, hit, q, upd, upd_data, fill, fill_data);

    process
        type mem_t is array (0 to 1023) of integer range 0 to 255;
        variable mem : mem_t;
        variable s1, s2 : positive := 4711;
        variable r : real;
        variable a, d, op, n : integer;
        variable hits, misses, clears : natural := 0;
        impure function rnd(m : positive) return integer is
        begin
            uniform(s1, s2, r); return integer(floor(r * real(m)));
        end function;
        -- 1024 bytes: 512 at 0 and 512 at 5A00000h, so that high tag bits count
        function phys(i : integer) return std_logic_vector is
        begin
            if i < 512 then return std_logic_vector(to_unsigned(i, 27)); end if;
            return std_logic_vector(to_unsigned(16#5A00000# + i, 27));
        end function;
        procedure lookup(i : integer) is
        begin
            rd_addr <= phys(i); wait until rising_edge(clk); lk_addr <= phys(i);
            rd_addr <= phys(rnd(1024)); wait for 1 ns;
        end procedure;
    begin
        for i in mem'range loop mem(i) := (i * 7) mod 256; end loop;
        for k in 1 to 60000 loop
            if k mod 3000 = 1 then
                -- off, memory changes, on again: nothing old may be left
                enable <= '0';
                for j in 1 to 100 loop mem(rnd(1024)) := rnd(256); end loop;
                n := 0;
                wait until rising_edge(clk); wait for 1 ns;
                enable <= '1';
                while active = '0' loop
                    lookup(rnd(1024)); n := n + 1;
                    assert hit = '0' report "hit while clearing" severity failure;
                end loop;
                assert n = 2**IB report "clearing took " & integer'image(n) severity failure;
                clears := clears + 1;
            end if;
            a := rnd(256); if rnd(2) = 1 then a := a + 512; end if;
            op := rnd(10);
            lookup(a);
            if op < 3 then                          -- write-through
                d := rnd(256); mem(a) := d;
                upd <= '1'; upd_data <= std_logic_vector(to_unsigned(d, 8));
                wait until rising_edge(clk); upd <= '0';
            elsif hit = '1' then
                hits := hits + 1;
                assert to_integer(unsigned(q)) = mem(a)
                    report "wrong data at " & integer'image(a) severity failure;
            else
                misses := misses + 1;
                n := rnd(4);
                for j in 1 to n loop wait until rising_edge(clk); end loop;
                for j in 0 to 3 loop
                    fill_data(8*j+7 downto 8*j) <= std_logic_vector(to_unsigned(mem(a - a mod 4 + j), 8));
                end loop;
                fill <= '1'; wait until rising_edge(clk); fill <= '0';
                lookup(a);
                assert hit = '1' and to_integer(unsigned(q)) = mem(a)
                    report "line not there after its fill" severity failure;
            end if;
        end loop;
        assert hits > 5000 and misses > 5000 report "too little tested" severity failure;
        report "tb_sdram_cache: PASS (" & integer'image(hits) & " hits, " & integer'image(misses)
             & " misses, " & integer'image(clears) & " clears)";
        done <= true; wait;
    end process;
end architecture;
