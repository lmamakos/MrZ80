-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_timing.vhd -- the raster of every video source in the core.
--
-- 960x540 progressive, one pixel per clock at 50 MHz: 1250 clocks per line
-- (40 kHz) and 667 lines per frame (59.97 Hz).  See doc/TERMINAL_DESIGN.md 2.1.
--
-- All outputs are registered and aligned with each other: while hblank and
-- vblank are low, (hpos, vpos) is the pixel being shown.  A source that needs
-- N clocks to produce a pixel delays the syncs and blanking by N as well.
-- The syncs are active high; vsync changes on the leading edge of hsync.
-- There is no reset: the picture must not be disturbed by a machine reset.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_timing is
    generic (START_LINE : natural := 666);      -- line at power-up; benches start later
    port (
        clk    : in  std_logic;
        hpos   : out unsigned(10 downto 0);   -- 0..1249, active 0..959
        vpos   : out unsigned(9 downto 0);    -- 0..666,  active 0..539
        hsync  : out std_logic;
        vsync  : out std_logic;
        hblank : out std_logic;
        vblank : out std_logic;
        frame  : out std_logic                -- one clock, at hpos = vpos = 0
    );
end entity vt_timing;

architecture rtl of vt_timing is
    constant H_ACTIVE : natural := 960;
    constant H_FRONT  : natural := 48;
    constant H_SYNC   : natural := 96;
    constant H_TOTAL  : natural := 1250;
    constant V_ACTIVE : natural := 540;
    constant V_FRONT  : natural := 8;
    constant V_SYNC   : natural := 5;
    constant V_TOTAL  : natural := 667;

    -- The first clock shows the last pixel of the last line, so that the
    -- outputs are consistent from the second clock on.
    signal h : natural range 0 to H_TOTAL-1 := H_TOTAL-1;
    signal v : natural range 0 to V_TOTAL-1 := START_LINE;
    signal hs_r, vs_r, fr_r : std_logic := '0';
    signal hb_r, vb_r       : std_logic := '1';
begin
    process (clk)
        variable hn : natural range 0 to H_TOTAL-1;
        variable vn : natural range 0 to V_TOTAL-1;
    begin
        if rising_edge(clk) then
            hn := h;
            vn := v;
            if h = H_TOTAL-1 then
                hn := 0;
                if v = V_TOTAL-1 then
                    vn := 0;
                else
                    vn := v + 1;
                end if;
            else
                hn := h + 1;
            end if;
            h <= hn;
            v <= vn;

            fr_r <= '0';
            if hn = 0 then
                hb_r <= '0';
                if vn = 0 then
                    vb_r <= '0';
                    fr_r <= '1';
                elsif vn = V_ACTIVE then
                    vb_r <= '1';
                end if;
            elsif hn = H_ACTIVE then
                hb_r <= '1';
            end if;

            if hn = H_ACTIVE + H_FRONT then
                hs_r <= '1';
                if vn = V_ACTIVE + V_FRONT then
                    vs_r <= '1';
                elsif vn = V_ACTIVE + V_FRONT + V_SYNC then
                    vs_r <= '0';
                end if;
            elsif hn = H_ACTIVE + H_FRONT + H_SYNC then
                hs_r <= '0';
            end if;
        end if;
    end process;

    hpos   <= to_unsigned(h, 11);
    vpos   <= to_unsigned(v, 10);
    hsync  <= hs_r;
    vsync  <= vs_r;
    hblank <= hb_r;
    vblank <= vb_r;
    frame  <= fr_r;
end architecture rtl;
