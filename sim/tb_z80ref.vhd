-- tb_z80ref.vhd - run a payload on T80s with the core's generics (Mode 1,
-- T2Write 1, IOWait 0), stop at HALT, and write its results area
-- (8000h-BFFFh) to OUTF.  sim/z80ref_test.py generates the payload and
-- compares the dump with a reference Z-80 emulator; sim/run_z80ref.sh runs it.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
library work;
entity tb_z80ref is
	generic (BIN : string := "t.bin"; OUTF : string := "dump.bin"; MAXCLK : natural := 400000);
end entity;
architecture sim of tb_z80ref is
	signal clk : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, busak_n : std_logic;
	signal a : std_logic_vector(15 downto 0);
	signal di, do : std_logic_vector(7 downto 0);
	type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
	signal mem : mem_t := (others => x"00");
	signal loaded, done : boolean := false;
	signal reg : std_logic_vector(211 downto 0);
begin
	clk <= not clk after 50 ns when not done else '0';
	cpu : entity work.T80s
		generic map (Mode => 1, T2Write => 1, IOWait => 0)
		port map (
			RESET_n => reset_n, CLK_n => clk, WAIT_n => '1', INT_n => '1',
			NMI_n => '1', BUSRQ_n => '1', M1_n => m1_n, MREQ_n => mreq_n,
			IORQ_n => iorq_n, RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
			HALT_n => halt_n, BUSAK_n => busak_n, A => a, DI => di, DO => do,
			REG => reg, FREEZE_req_n => '1', FREEZE_any => '0');
	-- a read of 7FFFh returns the interrupt mode (0, 1, 2); I/O reads return
	-- the RAM byte at the port address (sim/z80ref_test.py models the same)
	di <= "000000" & reg(209 downto 208) when mreq_n = '0' and a = x"7FFF" else
	      mem(to_integer(unsigned(a)));
	ram : process (clk)
		type char_file_t is file of character;
		file f : char_file_t;
		variable c : character;
		variable n : natural;
		variable st : file_open_status;
	begin
		if not loaded then
			file_open(st, f, BIN, read_mode);
			assert st = open_ok report "cannot open " & BIN severity failure;
			n := 0;
			while not endfile(f) loop
				read(f, c);
				mem(n) <= std_logic_vector(to_unsigned(character'pos(c), 8));
				n := n + 1;
			end loop;
			file_close(f);
			loaded <= true;
		elsif rising_edge(clk) then
			if mreq_n = '0' and wr_n = '0' then
				mem(to_integer(unsigned(a))) <= do;
			end if;
		end if;
	end process;
	stim : process
		type char_file_t is file of character;
		file o : char_file_t;
		variable cyc : natural := 0;
	begin
		wait until loaded;
		for i in 1 to 5 loop wait until rising_edge(clk); end loop;
		reset_n <= '1';
		loop
			wait until rising_edge(clk);
			cyc := cyc + 1;
			exit when halt_n = '0' or cyc >= MAXCLK;
		end loop;
		for i in 1 to 10 loop wait until rising_edge(clk); end loop;
		if halt_n = '0' then
			report "halted after " & integer'image(cyc) & " clocks";
		else
			report "no HALT within " & integer'image(MAXCLK) & " clocks (PC near " &
				integer'image(to_integer(unsigned(a))) & ")";
		end if;
		file_open(o, OUTF, write_mode);
		for i in 16#8000# to 16#BFFF# loop
			write(o, character'val(to_integer(unsigned(mem(i)))));
		end loop;
		file_close(o);
		done <= true;
		wait;
	end process;
end architecture;
