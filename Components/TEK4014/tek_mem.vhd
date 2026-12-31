-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tek_mem.vhd -- changes the 4014's picture in DDR3: erases it, and writes the words
-- that tek_draw has gathered (doc/TEK4014_DESIGN.md 4.1, 4.2).  A writer of ddr3_port.
-- "off" drops everything at once, for a memory that does not answer.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tek_mem is
    port (
        clk     : in  std_logic;
        off     : in  std_logic;
        -- tek_draw
        m_erase : in  std_logic;
        m_valid : in  std_logic;
        m_row   : in  unsigned(9 downto 0);
        m_word  : in  unsigned(7 downto 0);
        m_be    : in  std_logic_vector(7 downto 0);
        m_ready : out std_logic;
        -- ddr3_port
        w_req   : out std_logic;
        w_addr  : out std_logic_vector(24 downto 0);
        w_data  : out std_logic_vector(63 downto 0);
        w_be    : out std_logic_vector(7 downto 0);
        w_take  : in  std_logic
    );
end entity tek_mem;

architecture rtl of tek_mem is
    constant ROWS   : natural := 780;
    constant WORDS  : natural := 130;
    constant STORED : std_logic_vector(7 downto 0) := x"01";    -- a dot, settled

    signal row   : unsigned(9 downto 0) := (others => '0');
    signal word  : unsigned(7 downto 0) := (others => '0');
    signal empty : std_logic := '0';                            -- all has been erased
begin
    process (clk)
    begin
        if rising_edge(clk) then
            if m_erase = '0' then
                row   <= (others => '0');
                word  <= (others => '0');
                empty <= '0';
            elsif w_take = '1' then
                word <= word + 1;
                if word = WORDS - 1 then
                    word <= (others => '0');
                    row  <= row + 1;
                    if row = ROWS - 1 then empty <= '1'; end if;
                end if;
            end if;
        end if;
    end process;

    m_ready <= off or empty or (w_take and not m_erase);
    w_req   <= (m_valid or (m_erase and not empty)) and not off;
    w_addr  <= "0000000" & std_logic_vector(row) & std_logic_vector(word) when m_erase = '1' else
               "0000000" & std_logic_vector(m_row) & std_logic_vector(m_word);
    w_be    <= x"FF" when m_erase = '1' else m_be;
    w_data  <= (others => '0') when m_erase = '1' else
               STORED & STORED & STORED & STORED & STORED & STORED & STORED & STORED;
end architecture rtl;
