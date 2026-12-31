-- fpu_port_stub.vhd - SIMULATION-ONLY stand-in for Components/FPP/fpu_port.sv, so the GHDL
-- lanes can elaborate MicrocomputerZ80CPM(_sim).vhd (GHDL cannot analyse SystemVerilog).
-- It computes nothing.  Enough to see that every byte comes through once: after restart
-- it takes 4 bytes, and then gives the status 80 and those 4 bytes back, plus 1, 2, 3, 4.
-- The real unit runs with a Z-80 in the lane `make -C sim fpp`.
-- Keep the ports in step with fpu_port.sv.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity fpu_port is
	port (
		clk      : in  std_logic;
		rst_n    : in  std_logic;
		restart  : in  std_logic;
		wr_en    : in  std_logic;
		wr_data  : in  std_logic_vector(7 downto 0);
		rd_en    : in  std_logic;
		rd_data  : out std_logic_vector(7 downto 0) := x"00";
		in_ready : out std_logic;
		done     : out std_logic
	);
end fpu_port;

architecture stub of fpu_port is
	type buf_t is array (0 to 3) of unsigned(7 downto 0);
	signal buf   : buf_t := (others => x"00");
	signal n     : integer range 0 to 9 := 9;          -- 0-3 in, 4 status, 5-8 out, 9 idle
begin
	in_ready <= '1' when n < 4 else '0';
	done     <= '1' when n = 4 else '0';
	process (clk)
	begin
		if rising_edge(clk) then
			if rst_n = '0' then
				n <= 9;
				rd_data <= x"00";
			elsif restart = '1' then
				n <= 0;
				rd_data <= x"00";
			elsif wr_en = '1' and n < 4 then
				buf(n) <= unsigned(wr_data);
				n <= n + 1;
			elsif rd_en = '1' then
				rd_data <= x"00";
				if n = 4 then
					rd_data <= x"80";
					n <= 5;
				elsif n >= 5 and n < 9 then
					rd_data <= std_logic_vector(buf(n - 5) + n - 4);
					n <= n + 1;
				end if;
			end if;
		end if;
	end process;
end stub;
