-- fpp_io.vhd -- two Z-80 I/O ports for the floating point unit (fpu_port.sv).
--
--   $DA  W   the next byte: command, then operands (right one first)
--   $DA  R   the next byte: 00 while it works, then the status (bit 7 = 1), then the result
--   $DB  W   any value: start a new operation, whatever the last one was doing
--   $DB  R   bit 7: finished, the status is waiting; bit 0: takes a command or operand byte.
--            Takes nothing out of the unit, so a debugger or an interrupt routine can look.
--
-- fpu_port wants exactly one pulse for each byte.  A Z-80 strobe lasts several clocks, so the
-- pulse is made on its second clock, when address and data are stable.  A read is thus done at
-- the beginning of the strobe, and rdata then holds until the next one.  With reads done at
-- the end, the unit could finish during a read of 00 and drop its status unseen.
library ieee;
use ieee.std_logic_1164.all;

entity fpp_io is
	port (
		clk     : in  std_logic;
		n_reset : in  std_logic;
		cs      : in  std_logic;                     -- an I/O read or write of $DA or $DB
		n_wr    : in  std_logic;
		a0      : in  std_logic;
		wdata   : in  std_logic_vector(7 downto 0);
		rdata   : out std_logic_vector(7 downto 0)
	);
end fpp_io;

architecture rtl of fpp_io is
	component fpu_port is
		port (
			clk      : in  std_logic;
			rst_n    : in  std_logic;
			restart  : in  std_logic;
			wr_en    : in  std_logic;
			wr_data  : in  std_logic_vector(7 downto 0);
			rd_en    : in  std_logic;
			rd_data  : out std_logic_vector(7 downto 0);
			in_ready : out std_logic;
			done     : out std_logic
		);
	end component;

	signal cs_d1, cs_d2 : std_logic := '0';
	signal pulse        : std_logic;
	signal restart      : std_logic;
	signal wr_en, rd_en : std_logic;
	signal rd_data      : std_logic_vector(7 downto 0);
	signal in_ready     : std_logic;
	signal done         : std_logic;
	signal peek         : std_logic_vector(7 downto 0) := x"00";
begin
	process (clk)
	begin
		if rising_edge(clk) then
			cs_d1 <= cs;
			cs_d2 <= cs_d1;
			if pulse = '1' then
				peek <= done & "000000" & in_ready;
			end if;
		end if;
	end process;

	pulse   <= cs_d1 and not cs_d2;
	restart <= pulse and a0 and not n_wr;
	wr_en   <= pulse and not a0 and not n_wr;
	rd_en   <= pulse and not a0 and n_wr;

	rdata <= peek when a0 = '1' else rd_data;

	fpu1 : fpu_port
		port map (
			clk      => clk,
			rst_n    => n_reset,
			restart  => restart,
			wr_en    => wr_en,
			wr_data  => wdata,
			rd_en    => rd_en,
			rd_data  => rd_data,
			in_ready => in_ready,
			done     => done
		);
end rtl;
