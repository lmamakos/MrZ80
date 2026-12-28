-- tb_custint.vhd - the custom Forth instructions of the T80 with interrupts.
--
-- A bare T80s core runs sim/tb_custint.asm.  INT_n goes low again a varying number of clocks
-- after the handler has returned, so that over the run interrupts fall on every place in
-- every instruction.  The payload's results must be as without interrupts, the return
-- address pushed must be that of the next instruction (seen from the results), and
-- each custom instruction must have been the last one before an interrupt at least 20 times.
--
-- Run from the project root:  sim/run_custint.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.T80_Pack.all;

entity tb_custint is
	generic (
		WAITS : natural := 0;                  -- as in tb_fcode.vhd
		INTS  : boolean := true;
		BIN   : string := "sim/tb_custint.bin"
	);
end tb_custint;

architecture sim of tb_custint is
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
	signal int_n   : std_logic := '1';

	type exp_t is record
		offs : natural;
		val  : natural;
	end record;
	type exp_arr is array (natural range <>) of exp_t;
	constant EXPECTED : exp_arr := (
		(16#8000#, 96), (16#8002#, 96),
		(16#8010#, 16#E000#), (16#8012#, 16#7777#), (16#8014#, 16#4444#), (16#8016#, 16#F000#),
		(16#8018#, 16#1111#), (16#801A#, 16#2222#), (16#801C#, 16#3333#));

	type hits_t is array (0 to 255) of natural;
	type ops_t is array (natural range <>) of natural;
	constant OPS : ops_t := (16#90#, 16#91#, 16#92#, 16#C5#, 16#D5#, 16#E5#, 16#C1#, 16#D1#, 16#E1#);
begin

	clk <= not clk after 50 ns when not done else '0';

	cpu : entity work.T80s
		generic map (Mode => 0, T2Write => 0, IOWait => 1)
		port map (
			RESET_n => reset_n, CLK_n => clk, WAIT_n => wait_n, INT_n => int_n,
			NMI_n => '1', BUSRQ_n => '1', M1_n => m1_n, MREQ_n => mreq_n,
			IORQ_n => iorq_n, RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
			HALT_n => halt_n, BUSAK_n => busak_n, A => a, DI => di, DO => do,
			REG => open,
			FREEZE_req_n => '1', FREEZE_any => '0');

	di <= x"FF" when m1_n = '0' and iorq_n = '0' else mem(to_integer(unsigned(a)));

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
		variable cyc, errors, gap, since, taken : natural := 0;
		variable prev_m1_n, prev_ack : std_logic := '1';
		variable ack : std_logic;
		variable back : boolean := false;
		variable hits : hits_t := (others => 0);
		variable op, prefix : natural := 0;       -- of the latest instruction, and of
		variable op1, prefix1 : natural := 0;     -- the one before
		variable got, addr : natural;
	begin
		wait until loaded;
		for i in 1 to 5 loop
			wait until rising_edge(clk);
		end loop;
		reset_n <= '1';
		loop
			wait until rising_edge(clk);
			cyc := cyc + 1;
			ack := m1_n or iorq_n;
			if ack = '0' and prev_ack = '1' then
				taken := taken + 1;
				-- this M1 cycle has been taken for the fetch of an instruction
				if prefix1 = 16#ED# then
					hits(op1) := hits(op1) + 1;
				end if;
				int_n <= '1';
				since := 0;
				back := false;
				gap := (gap + 1) mod 61;               -- 61 lengths, each 1 clock longer
			elsif int_n = '1' and back then
				since := since + 1;
				if INTS and since > gap then
					int_n <= '0';
				end if;
			end if;
			prev_ack := ack;
			-- opcode fetches: keep the latest opcode, and an ED before it
			if m1_n = '0' and prev_m1_n = '1' then
				addr := to_integer(unsigned(a));
				if addr >= 16#300# and int_n = '1' then   -- the handler has returned
					back := true;
				end if;
				got := to_integer(unsigned(mem(addr)));
				if prefix = 16#ED# and op = 16#ED# then
					op := got;
				else
					op1 := op;
					prefix1 := prefix;
					op := got;
					if got = 16#ED# then
						prefix := 16#ED#;
					else
						prefix := 0;
					end if;
				end if;
			end if;
			prev_m1_n := m1_n;
			exit when halt_n = '0';
			if cyc > 3000000 then
				report "timeout" severity error;
				errors := errors + 1;
				exit;
			end if;
		end loop;
		for i in EXPECTED'range loop
			got := to_integer(unsigned(mem(EXPECTED(i).offs + 1))) * 256 + to_integer(unsigned(mem(EXPECTED(i).offs)));
			if got /= EXPECTED(i).val then
				report "FAIL at " & to_hstring(to_unsigned(EXPECTED(i).offs, 16)) & ": got " &
					integer'image(got) & ", not " & integer'image(EXPECTED(i).val) severity error;
				errors := errors + 1;
			end if;
		end loop;
		if mem(16#801F#) /= x"A5" then
			report "the payload did not finish" severity error;
			errors := errors + 1;
		end if;
		got := to_integer(unsigned(mem(16#8101#))) * 256 + to_integer(unsigned(mem(16#8100#)));
		if got /= taken then
			report "interrupts: " & integer'image(taken) & " taken, " & integer'image(got) &
				" handled" severity error;
			errors := errors + 1;
		end if;
		report integer'image(taken) & " interrupts in " & integer'image(cyc) & " clocks";
		if INTS then
			for i in OPS'range loop
				report "  after ED " & to_hstring(to_unsigned(OPS(i), 8)) & ": " &
					integer'image(hits(OPS(i)));
				if hits(OPS(i)) < 20 then
					report "too few to be a test" severity error;
					errors := errors + 1;
				end if;
			end loop;
		end if;
		done <= true;
		assert errors = 0 report "tb_custint: FAIL" severity failure;
		report "tb_custint: PASS";
		wait;
	end process;
end sim;
