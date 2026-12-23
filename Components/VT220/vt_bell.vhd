-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_bell.vhd -- the terminals' bell: an 800 Hz square wave for 100 ms, added to
-- the sound (doc/TERMINAL_DESIGN.md 9).  A ring during the tone does nothing.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_bell is
    generic (
        HALF_PERIOD : positive := 31250;    -- clocks: 800 Hz at 50 MHz
        HALVES      : positive := 160;      -- 100 ms
        LEVEL       : positive := 4096      -- amplitude; full scale is 32767
    );
    port (
        clk    : in  std_logic;
        enable : in  std_logic;
        ring   : in  std_logic;             -- one clock
        in_l   : in  std_logic_vector(15 downto 0);     -- signed samples
        in_r   : in  std_logic_vector(15 downto 0);
        out_l  : out std_logic_vector(15 downto 0);
        out_r  : out std_logic_vector(15 downto 0)
    );
end entity vt_bell;

architecture rtl of vt_bell is
    signal clocks : natural range 0 to HALF_PERIOD - 1 := 0;
    signal left   : natural range 0 to HALVES := 0;     -- half periods to go
    signal high   : std_logic := '0';

    function add(a : std_logic_vector(15 downto 0); tone : integer) return std_logic_vector is
        variable s : signed(16 downto 0);
    begin
        s := resize(signed(a), 17) + tone;
        if s > 32767 then
            return x"7FFF";
        elsif s < -32768 then
            return x"8000";
        end if;
        return std_logic_vector(s(15 downto 0));
    end function;
begin
    process (clk)
        variable tone : integer range -LEVEL to LEVEL;
    begin
        if rising_edge(clk) then
            if enable = '0' then
                left <= 0;
            elsif left = 0 then
                clocks <= 0;
                high   <= '1';
                if ring = '1' then left <= HALVES; end if;
            elsif clocks = HALF_PERIOD - 1 then
                clocks <= 0;
                high   <= not high;
                left   <= left - 1;
            else
                clocks <= clocks + 1;
            end if;

            if left = 0 then tone := 0;
            elsif high = '1' then tone := LEVEL;
            else tone := -LEVEL;
            end if;
            out_l <= add(in_l, tone);
            out_r <= add(in_r, tone);
        end if;
    end process;
end architecture rtl;
