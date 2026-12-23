-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_vt_bell.vhd -- length, pitch, saturation and the switch of vt_bell, with a
-- tenth of its period.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_vt_bell is
end entity;

architecture sim of tb_vt_bell is
    signal clk, ring : std_logic := '0';
    signal enable : std_logic := '1';
    signal in_l, in_r, out_l, out_r : std_logic_vector(15 downto 0) := x"0000";
    signal done : boolean := false;
begin
    clk <= not clk after 10 ns when not done;
    dut : entity work.vt_bell
        generic map (HALF_PERIOD => 3125)
        port map (clk, enable, ring, in_l, in_r, out_l, out_r);

    process
        variable plus, minus, changes : natural;
        variable last : std_logic_vector(15 downto 0);

        procedure pulse is
        begin
            ring <= '1'; wait until falling_edge(clk); ring <= '0';
        end procedure;

        -- count for 11 ms; a second ring after 5 ms must not lengthen the tone
        procedure listen(again : boolean) is
        begin
            plus := 0; minus := 0; changes := 0; last := x"0000";
            for i in 1 to 550000 loop
                if again and i = 250000 then ring <= '1'; else ring <= '0'; end if;
                wait until falling_edge(clk);
                if signed(out_l) > 0 then plus := plus + 1; end if;
                if signed(out_l) < 0 then minus := minus + 1; end if;
                if out_l /= last then changes := changes + 1; end if;
                last := out_l;
            end loop;
        end procedure;
    begin
        in_l <= x"0000"; in_r <= x"1234";
        for i in 0 to 9 loop wait until falling_edge(clk); end loop;
        assert out_l = x"0000" and out_r = x"1234" report "not silent" severity failure;
        pulse;
        listen(true);
        assert plus = 250000 and minus = 250000 report "length" severity failure;
        assert changes = 161 report "pitch" severity failure;       -- 80 periods
        assert out_l = x"0000" and out_r = x"1234" report "does not end" severity failure;

        in_l <= x"7F00"; in_r <= x"8100";
        pulse;
        for i in 0 to 9 loop wait until falling_edge(clk); end loop;
        assert out_l = x"7FFF" and out_r = x"9100" report "saturation, up" severity failure;
        for i in 0 to 3124 loop wait until falling_edge(clk); end loop;
        assert out_l = x"6F00" and out_r = x"8000" report "saturation, down" severity failure;

        enable <= '0';
        for i in 0 to 3 loop wait until falling_edge(clk); end loop;
        assert out_l = x"7F00" and out_r = x"8100" report "switched off" severity failure;
        pulse;
        for i in 0 to 9 loop wait until falling_edge(clk); end loop;
        assert out_l = x"7F00" report "rings while off" severity failure;
        report "vt_bell: OK" severity note;
        done <= true;
        wait;
    end process;
end architecture;
