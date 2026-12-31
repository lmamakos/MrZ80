-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_gin.vhd -- the place of the 4014's crosshair, moved by the cursor keys and the mouse while
-- "active" is high (doc/TEK4014_DESIGN.md 3.6).  It stops at the edges of the screen, stays where
-- it is when "active" goes low, and starts in the middle after a reset.
--
-- move   pulses from vt_core: 0 up, 1 down, 2 right, 3 left; with 4 high it is 10 dots, not 1
-- mouse  hps_io's ps2_mouse: bit 24 changes with every packet; 23:16 and 5 are the movement
--        upwards, 15:8 and 4 to the right, 9 bits each; 0 left button, 1 right, 2 middle
-- click  a pulse when a button goes down: 0 left, 1 middle, 2 right

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_gin is
    port (
        clk     : in  std_logic;
        n_reset : in  std_logic;                            -- the machine's
        active  : in  std_logic;
        move    : in  std_logic_vector(4 downto 0);
        mouse   : in  std_logic_vector(24 downto 0);
        click   : out std_logic_vector(2 downto 0);
        x       : out unsigned(9 downto 0);                 -- in dots, y upwards
        y       : out unsigned(9 downto 0)
    );
end entity tek_gin;

architecture rtl of tek_gin is
    constant X_MAX : natural := 1023;
    constant Y_MAX : natural := 779;

    type state_t is (G_IDLE, G_X, G_Y);
    signal st      : state_t := G_IDLE;
    signal toggle  : std_logic := '0';
    signal buttons : std_logic_vector(2 downto 0) := "000";
    signal key     : std_logic_vector(4 downto 0) := "00000";       -- a movement by key, waiting
    signal dx, dy  : signed(8 downto 0) := (others => '0');
    signal x_r     : unsigned(9 downto 0) := to_unsigned(512, 10);
    signal y_r     : unsigned(9 downto 0) := to_unsigned(390, 10);

    function moved(p : unsigned(9 downto 0); d : signed(8 downto 0); most : natural) return unsigned is
        variable s : signed(11 downto 0);
    begin
        s := signed("00" & p) + d;
        if s < 0 then return to_unsigned(0, 10); end if;
        if s > most then return to_unsigned(most, 10); end if;
        return unsigned(s(9 downto 0));
    end function;
begin
    x <= x_r;
    y <= y_r;

    process (clk)
        variable step : signed(8 downto 0);
    begin
        if rising_edge(clk) then
            click <= "000";
            case st is
            when G_IDLE =>
                dx <= (others => '0');
                dy <= (others => '0');
                if toggle /= mouse(24) then
                    toggle  <= mouse(24);
                    buttons <= mouse(2 downto 0);
                    dx      <= signed(mouse(4) & mouse(15 downto 8));
                    dy      <= signed(mouse(5) & mouse(23 downto 16));
                    if active = '1' then
                        click <= (mouse(1) and not buttons(1)) & (mouse(2) and not buttons(2))
                               & (mouse(0) and not buttons(0));
                        st    <= G_X;
                    end if;
                elsif key(3 downto 0) /= "0000" then
                    step := to_signed(1, 9);
                    if key(4) = '1' then step := to_signed(10, 9); end if;
                    if key(0) = '1' then dy <= step; end if;
                    if key(1) = '1' then dy <= -step; end if;
                    if key(2) = '1' then dx <= step; end if;
                    if key(3) = '1' then dx <= -step; end if;
                    key <= "00000";
                    st  <= G_X;
                end if;
            when G_X =>
                x_r <= moved(x_r, dx, X_MAX);
                st  <= G_Y;
            when G_Y =>
                y_r <= moved(y_r, dy, Y_MAX);
                st  <= G_IDLE;
            end case;
            if move(3 downto 0) /= "0000" then key <= move; end if;

            if n_reset = '0' then
                st  <= G_IDLE;
                key <= "00000";
                x_r <= to_unsigned(512, 10);
                y_r <= to_unsigned(390, 10);
            end if;
        end if;
    end process;
end architecture rtl;
