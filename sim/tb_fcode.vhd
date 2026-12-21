-- tb_fcode.vhd - self-checking GHDL testbench for the custom code-field
-- instructions F_ENTER (ED 93 00) and F_DOVAR (ED 94 00) in
-- Components/Z80/T80_MCode.vhd and T80.vhd.
--
-- A bare T80s core (Mode 0) runs the payload assembled from sim/tb_fcode.asm
-- out of a flat 64 KB behavioural RAM.  The payload stores what it observes
-- into a results area at 8000h and HALTs; this testbench then compares that
-- area against the table below.  It also timestamps every opcode fetch and
-- checks the M1-to-M1 spacing of the instructions in the payload's timing
-- probe at 0400h, so a change in T-state count is caught too.
--
-- Run from the project root:  sim/run_fcode.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;
use work.T80_Pack.all;

entity tb_fcode is
	generic (
		-- 0: no wait states (timing checks active).  N>0: pull WAIT_n low
		-- in a pseudo-random pattern (~1 in N clocks, 1-3 clocks long);
		-- T-state timing checks are skipped in this mode.
		WAITS : natural := 0;
		BIN   : string := "sim/tb_fcode.bin"
	);
end tb_fcode;

architecture sim of tb_fcode is

	type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
	signal mem : mem_t := (others => x"00");

	signal clk     : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, busak_n : std_logic;
	signal a       : std_logic_vector(15 downto 0);
	signal di, do  : std_logic_vector(7 downto 0);
	signal loaded  : boolean := false;
	signal done    : boolean := false;
	signal wait_n  : std_logic := '1';

	constant RSLT : natural := 16#8000#;

	type exp_t is record
		offs : natural;
		val  : std_logic_vector(7 downto 0);
		what : string(1 to 23);
	end record;
	type exp_arr is array (natural range <>) of exp_t;
	constant EXPECTED : exp_arr := (
		(16#00#, x"00", "T1 DE = 2nd cell      L"), (16#01#, x"00", "T1 DE = 2nd cell      H"),
		(16#02#, x"FE", "T1 IX after ENTER     L"), (16#03#, x"DF", "T1 IX after ENTER     H"),
		(16#04#, x"12", "T1 (IX_old-1)=D        "), (16#05#, x"34", "T1 (IX_old-2)=E        "),
		(16#06#, x"CC", "T1 BC untouched       L"), (16#07#, x"BB", "T1 BC untouched       H"),
		(16#08#, x"EE", "T1 HL untouched       L"), (16#09#, x"DD", "T1 HL untouched       H"),
		(16#0A#, x"00", "T1 SP untouched       L"), (16#0B#, x"F0", "T1 SP untouched       H"),
		(16#10#, x"FE", "T2 SP after DOVAR     L"), (16#11#, x"EF", "T2 SP after DOVAR     H"),
		(16#12#, x"56", "T2 (SP_old-1)=B        "), (16#13#, x"78", "T2 (SP_old-2)=C        "),
		(16#14#, x"EE", "T2 HL untouched       L"), (16#15#, x"DD", "T2 HL untouched       H"),
		(16#16#, x"00", "T2 IX untouched       L"), (16#17#, x"E0", "T2 IX untouched       H"),
		(16#18#, x"00", "T2 DE = next cell     L"), (16#19#, x"00", "T2 DE = next cell     H"),
		(16#1A#, x"00", "T2 BC = pfa           L"), (16#1B#, x"00", "T2 BC = pfa           H"),
		(16#1C#, x"EF", "T2 (BC) = cell low     "),
		(16#20#, x"00", "T3 EXX alt DE = IP    L"), (16#21#, x"00", "T3 EXX alt DE = IP    H"),
		(16#22#, x"A5", "T3 EXX (IX-1)=alt D    "), (16#23#, x"5A", "T3 EXX (IX-2)=alt E    "),
		(16#24#, x"FE", "T3 EXX IX             L"), (16#25#, x"DF", "T3 EXX IX             H"),
		(16#26#, x"11", "T3 main DE untouched  L"), (16#27#, x"11", "T3 main DE untouched  H"),
		(16#28#, x"00", "T3 EXX alt BC = pfa   L"), (16#29#, x"00", "T3 EXX alt BC = pfa   H"),
		(16#2A#, x"33", "T3 EXX alt BC pushed  L"), (16#2B#, x"33", "T3 EXX alt BC pushed  H"),
		(16#2C#, x"44", "T3 main BC untouched  L"), (16#2D#, x"44", "T3 main BC untouched  H"),
		(16#30#, x"00", "T4 TOS = vv pfa       L"), (16#31#, x"00", "T4 TOS = vv pfa       H"),
		(16#32#, x"FE", "T4 IX, wa frame       L"), (16#33#, x"DF", "T4 IX, wa frame       H"),
		(16#34#, x"00", "T4 IP after done      L"), (16#35#, x"00", "T4 IP after done      H"),
		(16#36#, x"00", "T4 old TOS on stack   L"), (16#37#, x"00", "T4 old TOS on stack   H"),
		(16#38#, x"00", "T4 SP back            L"), (16#39#, x"F0", "T4 SP back            H"),
		(16#3A#, x"00", "T4 wa saved IP        L"), (16#3B#, x"00", "T4 wa saved IP        H"),
		(16#40#, x"FF", "T5 ENTER keeps F=FF    "), (16#41#, x"FF", "T5 ENTER keeps A=FF    "),
		(16#42#, x"00", "T5 DOVAR keeps F=00    "), (16#43#, x"00", "T5 DOVAR keeps A=00    "),
		(16#44#, x"89", "T6 ED 95 NOP: HL      L"), (16#45#, x"67", "T6 ED 95 NOP: HL      H"),
		(16#46#, x"77", "T6 IY untouched       L"), (16#47#, x"77", "T6 IY untouched       H"),
		(16#4F#, x"A5", "completion marker      ")
	);

	-- expected clocks from one opcode-fetch M1 to the next, in the
	-- timing probe at 0400h
	type timing_t is record
		addr   : natural;
		clocks : natural;
		what   : string(1 to 10);
	end record;
	type timing_arr is array (natural range <>) of timing_t;
	constant TIMING : timing_arr := (
		(16#0404#, 20, "F_ENTER   "),
		(16#0416#, 21, "F_DOVAR   "),
		(16#0423#, 14, "F_NEXT    ")
	);

begin

	clk <= not clk after 50 ns when not done else '0';

	cpu : entity work.T80s
		generic map (Mode => 0, T2Write => 0, IOWait => 1)
		port map (
			RESET_n => reset_n, CLK_n => clk, WAIT_n => wait_n, INT_n => '1',
			NMI_n => '1', BUSRQ_n => '1', M1_n => m1_n, MREQ_n => mreq_n,
			IORQ_n => iorq_n, RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
			HALT_n => halt_n, BUSAK_n => busak_n, A => a, DI => di, DO => do,
			REG => open,
			FREEZE_req_n => '1', FREEZE_any => '0');  -- LOCAL D-25: no SSP park in this bench

	di <= mem(to_integer(unsigned(a)));

	-- pseudo-random wait-state generator (LFSR), changes on falling edges
	waitgen : process (clk)
		variable lfsr : std_logic_vector(15 downto 0) := x"ACE1";
		variable hold : natural := 0;
	begin
		if falling_edge(clk) and WAITS > 0 then
			lfsr := lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
			if hold > 0 then
				hold := hold - 1;
				wait_n <= '0';
			elsif to_integer(unsigned(lfsr(7 downto 0))) mod WAITS = 0 then
				hold := to_integer(unsigned(lfsr(9 downto 8)));	-- 0..3 extra
				wait_n <= '0';
			else
				wait_n <= '1';
			end if;
		end if;
	end process;

	-- load payload, then write cycles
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
			report "loaded " & integer'image(n) & " bytes";
			loaded <= true;
		elsif rising_edge(clk) then
			if mreq_n = '0' and wr_n = '0' then
				mem(to_integer(unsigned(a))) <= do;
			end if;
		end if;
	end process;

	stim : process
		variable cyc : natural := 0;
		variable last_m1_cyc : natural := 0;
		variable last_m1_addr : natural := 0;
		variable prev_m1_n : std_logic := '1';
		variable errors : natural := 0;
		variable timing_seen : natural := 0;
		variable got : std_logic_vector(7 downto 0);
		variable addr : natural;
	begin
		wait until loaded;
		for i in 1 to 5 loop
			wait until rising_edge(clk);
		end loop;
		reset_n <= '1';

		loop
			wait until rising_edge(clk);
			cyc := cyc + 1;
			-- opcode fetch: falling edge of M1_n (A already holds the PC)
			if m1_n = '0' and prev_m1_n = '1' then
				addr := to_integer(unsigned(a));
				-- the second M1 of an ED-prefixed instruction is not a new
				-- instruction; only timestamp/check at instruction starts
				if not (addr = last_m1_addr + 1 and mem(last_m1_addr) = x"ED") then
					for i in TIMING'range loop
						if last_m1_addr = TIMING(i).addr and WAITS = 0 then
							timing_seen := timing_seen + 1;
							if cyc - last_m1_cyc /= TIMING(i).clocks then
								report "TIMING FAIL " & TIMING(i).what & ": " &
									integer'image(cyc - last_m1_cyc) & " clocks, expected " &
									integer'image(TIMING(i).clocks) severity error;
								errors := errors + 1;
							else
								report "timing ok   " & TIMING(i).what & ": " &
									integer'image(cyc - last_m1_cyc) & " T";
							end if;
						end if;
					end loop;
					last_m1_cyc := cyc;
					last_m1_addr := addr;
				end if;
			end if;
			prev_m1_n := m1_n;
			exit when halt_n = '0' and to_integer(unsigned(a)) >= 16#0400#;
			if halt_n = '0' then
				report "CPU halted early at " & integer'image(to_integer(unsigned(a)))
					severity error;
				errors := errors + 1;
				exit;
			end if;
			if cyc > 2000000 then
				report "timeout" severity error;
				errors := errors + 1;
				exit;
			end if;
		end loop;

		for i in EXPECTED'range loop
			got := mem(RSLT + EXPECTED(i).offs);
			if got /= EXPECTED(i).val then
				report "FAIL " & EXPECTED(i).what & ": got " & to_hstring(got) &
					" expected " & to_hstring(EXPECTED(i).val) severity error;
				errors := errors + 1;
			end if;
		end loop;
		if timing_seen /= TIMING'length and WAITS = 0 then
			report "timing probe incomplete: saw " & integer'image(timing_seen) &
				" of " & integer'image(TIMING'length) severity error;
			errors := errors + 1;
		end if;

		if errors = 0 then
			if WAITS = 0 then
				report "tb_fcode: ALL " & integer'image(EXPECTED'length) &
					" result bytes and " & integer'image(TIMING'length) &
					" timing checks PASSED (" & integer'image(cyc) & " clocks)";
			else
				report "tb_fcode: ALL " & integer'image(EXPECTED'length) &
					" result bytes PASSED with wait states, timing checks skipped (" &
					integer'image(cyc) & " clocks)";
			end if;
		else
			report "tb_fcode: " & integer'image(errors) & " FAILURE(S)" severity failure;
		end if;
		done <= true;
		wait;
	end process;

end sim;
