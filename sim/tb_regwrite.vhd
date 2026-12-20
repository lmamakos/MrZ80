-- tb_regwrite.vhd - the T80 direct register load (DIRSet/DIRUnhalt/DIR, D-48)
-- against the REAL T80s, with the generics and clock enable of the production
-- core (Mode 1, T2Write 1, IOWait 0, CEN 1-in-5).
--
-- The CPU is parked on an instruction boundary through BUSRQ_n (the T80's own
-- boundary gate), registers are loaded with a one-clock DIRSet, and the CPU is
-- released into a dump routine at 0200h that stores every register to the
-- stack (SP = 9000h) and HALTs, so the check reads what the PROGRAM sees, not
-- just REG:
--
--   8FFF A   8FFE F   8FFD B   8FFC C   8FFB D   8FFA E   8FF9 H   8FF8 L
--   8FF7 IXh 8FF6 IXl 8FF5 IYh 8FF4 IYl            (then EX AF,AF' + EXX)
--   8FF3 A'  8FF2 F'  8FF1 B'  8FF0 C'  8FEF D'  8FEE E'  8FED H'  8FEC L'
--   8FEB I (LD A,I)   8FEA F of LD A,I: bit 2 (P/V) = IFF2;  8000/1 = SP
--
-- Cases:
--   full      every register loaded while the EXX alternate set is active:
--             REG reads back DIR bit for bit, the program sees each value
--   settle    park after ADD A,n: its result is still pending (REG shows the
--             old A); a one-NOP step (the SSP settle) lands it, PC and R are
--             put back by a load that also changes B
--   pend-alu  park after ADD A,n, NO settle: the load wins over the pending
--             ALU result and flags
--   pend-mem  the same for a pending LD A,(nn) (memory read write-back)
--   pend-file the same for a pending LD C,(HL) (register-file write-back)
--   ei        park after EI: a load with IFF = 0 stays 0 (the EI re-arm in the
--             next fetch is dropped)
--   im        park after IM 2: a load with IM 1 stays IM 1
--   halt      halted CPU: a load without DIRUnhalt keeps it halted with the
--             new registers; with DIRUnhalt and a new PC it runs from there
--
-- Run from the project root:  sim/run_regwrite.sh

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_regwrite is
end tb_regwrite;

architecture sim of tb_regwrite is

	type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);
	signal mem : mem_t := (others => x"00");

	signal clk     : std_logic := '0';
	signal cen     : std_logic := '0';
	signal reset_n : std_logic := '0';
	signal busrq_n : std_logic := '1';
	signal m1_n, mreq_n, iorq_n, rd_n, wr_n, rfsh_n, halt_n, busak_n : std_logic;
	signal a       : std_logic_vector(15 downto 0);
	signal di, do  : std_logic_vector(7 downto 0);
	signal reg     : std_logic_vector(211 downto 0);
	signal dir     : std_logic_vector(211 downto 0) := (others => '0');
	signal dirset  : std_logic := '0';
	signal unhalt  : std_logic := '0';
	signal nopinj  : std_logic := '0';
	signal done    : boolean := false;
	-- stimulus pokes into memory (the memory process is its only driver)
	signal pk_we   : std_logic := '0';
	signal pk_clr  : std_logic := '0';
	signal pk_addr : natural range 0 to 65535 := 0;
	signal pk_data : std_logic_vector(7 downto 0) := x"00";

	type bytes is array (natural range <>) of natural;

	-- the dump routine at 0200h (see the header)
	constant DUMP : bytes := (
		16#ED#, 16#73#, 16#00#, 16#80#,		-- LD (8000h),SP
		16#F5#, 16#C5#, 16#D5#, 16#E5#,		-- PUSH AF BC DE HL
		16#DD#, 16#E5#, 16#FD#, 16#E5#,		-- PUSH IX ; PUSH IY
		16#08#, 16#D9#,				-- EX AF,AF' ; EXX
		16#F5#, 16#C5#, 16#D5#, 16#E5#,		-- PUSH AF BC DE HL (shadow)
		16#ED#, 16#57#,				-- LD A,I
		16#F5#,					-- PUSH AF
		16#76#);				-- HALT
	constant DUMP_AT : natural := 16#0200#;

begin

	clk <= not clk after 5 ns when not done else '0';

	process (clk)
		variable n : natural := 0;
	begin
		if rising_edge(clk) then
			n := (n + 1) mod 5;
			if n = 0 then cen <= '1'; else cen <= '0'; end if;
		end if;
	end process;

	cpu : entity work.T80s
		generic map (Mode => 1, T2Write => 1, IOWait => 0)
		port map (
			RESET_n => reset_n, CLK_n => clk, CEN => cen, WAIT_n => '1',
			INT_n => '1', NMI_n => '1', BUSRQ_n => busrq_n,
			M1_n => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
			RD_n => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
			HALT_n => halt_n, BUSAK_n => busak_n, A => a, DI => di, DO => do,
			FREEZE_req_n => '1', FREEZE_any => '0',
			REG => reg, DIRSet => dirset, DIRUnhalt => unhalt, DIR => dir);

	-- the SSP settle step's override (ssp_bp nop_inj): opcode fetches read 00
	di <= x"00" when nopinj = '1' and m1_n = '0' else mem(to_integer(unsigned(a)));

	stim : process
		alias alt is << signal .tb_regwrite.cpu.u0.Alternate : std_logic >>;
		variable errors : natural := 0;
		variable cases  : natural := 0;
		variable v      : std_logic_vector(211 downto 0);

		function vec(v_a, v_f, v_ap, v_fp, v_i, v_r, v_sp, v_pc, v_bc, v_de, v_hl, v_ix,
		             v_bcp, v_dep, v_hlp, v_iy, v_im, v_iff1, v_iff2 : natural)
		             return std_logic_vector is
			variable r : std_logic_vector(211 downto 0);
		begin
			r(7 downto 0)     := std_logic_vector(to_unsigned(v_a, 8));
			r(15 downto 8)    := std_logic_vector(to_unsigned(v_f, 8));
			r(23 downto 16)   := std_logic_vector(to_unsigned(v_ap, 8));
			r(31 downto 24)   := std_logic_vector(to_unsigned(v_fp, 8));
			r(39 downto 32)   := std_logic_vector(to_unsigned(v_i, 8));
			r(47 downto 40)   := std_logic_vector(to_unsigned(v_r, 8));
			r(63 downto 48)   := std_logic_vector(to_unsigned(v_sp, 16));
			r(79 downto 64)   := std_logic_vector(to_unsigned(v_pc, 16));
			r(95 downto 80)   := std_logic_vector(to_unsigned(v_bc, 16));
			r(111 downto 96)  := std_logic_vector(to_unsigned(v_de, 16));
			r(127 downto 112) := std_logic_vector(to_unsigned(v_hl, 16));
			r(143 downto 128) := std_logic_vector(to_unsigned(v_ix, 16));
			r(159 downto 144) := std_logic_vector(to_unsigned(v_bcp, 16));
			r(175 downto 160) := std_logic_vector(to_unsigned(v_dep, 16));
			r(191 downto 176) := std_logic_vector(to_unsigned(v_hlp, 16));
			r(207 downto 192) := std_logic_vector(to_unsigned(v_iy, 16));
			r(209 downto 208) := std_logic_vector(to_unsigned(v_im, 2));
			if v_iff1 /= 0 then r(210) := '1'; else r(210) := '0'; end if;
			if v_iff2 /= 0 then r(211) := '1'; else r(211) := '0'; end if;
			return r;
		end function;

		function f16(r : std_logic_vector; hi : natural) return natural is
		begin
			return to_integer(unsigned(r(hi downto hi - 15)));
		end function;
		function f8(r : std_logic_vector; hi : natural) return natural is
		begin
			return to_integer(unsigned(r(hi downto hi - 7)));
		end function;

		procedure check(name, what : string; got, exp : natural) is
		begin
			if got /= exp then
				report name & ": " & what & " = " &
					to_hstring(to_unsigned(got, 16)) & ", expected " &
					to_hstring(to_unsigned(exp, 16)) severity error;
				errors := errors + 1;
			end if;
		end procedure;

		impure function m8(addr : natural) return natural is
		begin
			return to_integer(unsigned(mem(addr)));
		end function;

		procedure clocks(n : natural) is
		begin
			for k in 1 to n loop
				wait until rising_edge(clk);
			end loop;
		end procedure;

		procedure poke(addr, val : natural) is
		begin
			pk_addr <= addr;
			pk_data <= std_logic_vector(to_unsigned(val, 8));
			pk_we   <= '1';
			wait until rising_edge(clk);
			pk_we   <= '0';
		end procedure;

		procedure boot(code : bytes) is
		begin
			reset_n <= '0';
			busrq_n <= '1';
			pk_clr  <= '1';
			wait until rising_edge(clk);
			pk_clr  <= '0';
			for k in code'range loop
				poke(k - code'low, code(k));
			end loop;
			for k in DUMP'range loop
				poke(DUMP_AT + k - DUMP'low, DUMP(k));
			end loop;
			clocks(20);
			reset_n <= '1';
		end procedure;

		-- park at the end of the instruction whose opcode is fetched at addr:
		-- the request goes up during its M1, and the T80 grants only at an
		-- instruction boundary, i.e. after that instruction
		procedure park_after(name : string; addr : natural) is
			variable k : natural := 0;
		begin
			loop
				wait until rising_edge(clk);
				exit when m1_n = '0' and mreq_n = '0' and rd_n = '0'
				          and to_integer(unsigned(a)) = addr;
				k := k + 1;
				assert k < 100000 report name & ": no fetch at " &
					to_hstring(to_unsigned(addr, 16)) severity failure;
			end loop;
			busrq_n <= '0';
			wait until busak_n = '0' for 100 us;
			assert busak_n = '0' report name & ": no park" severity failure;
			clocks(12);
		end procedure;

		procedure park_now(name : string) is
		begin
			busrq_n <= '0';
			wait until busak_n = '0' for 100 us;
			assert busak_n = '0' report name & ": no park" severity failure;
			clocks(12);
		end procedure;

		-- one-clock DIRSet; REG must then read back exactly what was loaded
		procedure load(name : string; val : std_logic_vector(211 downto 0);
		               uh : std_logic := '0') is
		begin
			dir    <= val;
			wait until rising_edge(clk);
			dirset <= '1';
			unhalt <= uh;
			wait until rising_edge(clk);
			dirset <= '0';
			unhalt <= '0';
			clocks(2);
			if reg /= val then
				report name & ": REG after DIRSet = " & to_hstring(reg) &
					", loaded " & to_hstring(val) severity error;
				errors := errors + 1;
			end if;
		end procedure;

		-- the SSP settle: one-instruction step that executes an injected NOP
		-- (release, wait for BusAck to drop, request again, wait for the
		-- re-park), then a load with the pre-step PC and R
		procedure settle(name : string) is
			variable pre : std_logic_vector(211 downto 0);
		begin
			pre     := reg;
			nopinj  <= '1';
			busrq_n <= '1';
			wait until busak_n = '1' for 100 us;
			assert busak_n = '1' report name & ": settle: no release" severity failure;
			busrq_n <= '0';
			wait until busak_n = '0' for 100 us;
			assert busak_n = '0' report name & ": settle: no re-park" severity failure;
			nopinj  <= '0';
			clocks(12);
			v := reg;
			v(79 downto 64) := pre(79 downto 64);
			v(47 downto 40) := pre(47 downto 40);
			load(name & " (settle restore)", v);
		end procedure;

		procedure resume_to_halt(name : string) is
		begin
			busrq_n <= '1';
			wait until halt_n = '1' for 20 us;	-- a halted CPU stays low
			wait until halt_n = '0' for 200 us;
			assert halt_n = '0' report name & ": did not reach HALT" severity failure;
			clocks(40);
		end procedure;

		-- what the dump routine stored, against the expected registers
		procedure check_dump(name : string; e : std_logic_vector(211 downto 0)) is
		begin
			check(name, "A",   m8(16#8FFF#), f8(e, 7));
			check(name, "F",   m8(16#8FFE#), f8(e, 15));
			check(name, "BC",  m8(16#8FFD#) * 256 + m8(16#8FFC#), f16(e, 95));
			check(name, "DE",  m8(16#8FFB#) * 256 + m8(16#8FFA#), f16(e, 111));
			check(name, "HL",  m8(16#8FF9#) * 256 + m8(16#8FF8#), f16(e, 127));
			check(name, "IX",  m8(16#8FF7#) * 256 + m8(16#8FF6#), f16(e, 143));
			check(name, "IY",  m8(16#8FF5#) * 256 + m8(16#8FF4#), f16(e, 207));
			check(name, "A'",  m8(16#8FF3#), f8(e, 23));
			check(name, "F'",  m8(16#8FF2#), f8(e, 31));
			check(name, "BC'", m8(16#8FF1#) * 256 + m8(16#8FF0#), f16(e, 159));
			check(name, "DE'", m8(16#8FEF#) * 256 + m8(16#8FEE#), f16(e, 175));
			check(name, "HL'", m8(16#8FED#) * 256 + m8(16#8FEC#), f16(e, 191));
			check(name, "I",   m8(16#8FEB#), f8(e, 39));
			check(name, "IFF2 (P/V of LD A,I)", (m8(16#8FEA#) / 4) mod 2,
			      to_integer(unsigned(e(211 downto 211))));
			check(name, "SP",  m8(16#8001#) * 256 + m8(16#8000#), f16(e, 63));
		end procedure;

		procedure finish(name : string) is
		begin
			cases := cases + 1;
			report name & ": done" severity note;
		end procedure;

		variable e : std_logic_vector(211 downto 0);
	begin
		-------------------------------------------------------------------
		-- full: alternate set active (EXX), every register loaded
		boot((16#D9#, 16#18#, 16#FE#));			-- EXX ; JR $
		park_after("full", 16#0000#);
		check("full", "Alternate at the park (EXX odd)", to_integer(unsigned'('0' & alt)), 1);
		e := vec(16#11#, 16#22#, 16#33#, 16#44#, 16#55#, 16#66#, 16#9000#, DUMP_AT,
		         16#0B0C#, 16#0D0E#, 16#0F10#, 16#1112#,
		         16#2B2C#, 16#2D2E#, 16#2F30#, 16#1314#, 1, 1, 1);
		load("full", e);
		check("full", "Alternate after the load (untouched)", to_integer(unsigned'('0' & alt)), 1);
		resume_to_halt("full");
		check_dump("full", e);
		check("full", "IM after the run", to_integer(unsigned(reg(209 downto 208))), 1);
		finish("full");

		-------------------------------------------------------------------
		-- settle: ADD A,11h's result is still pending at the park
		boot((16#31#, 16#00#, 16#90#,			-- LD SP,9000h
		      16#3E#, 16#55#,				-- LD A,55h
		      16#C6#, 16#11#,				-- ADD A,11h
		      16#18#, 16#FE#));				-- JR $
		park_after("settle", 16#0005#);
		check("settle", "A before the settle (pending write-back)", f8(reg, 7), 16#55#);
		check("settle", "PC at the park", f16(reg, 79), 16#0007#);
		settle("settle");
		check("settle", "A after the settle", f8(reg, 7), 16#66#);
		check("settle", "PC after the settle", f16(reg, 79), 16#0007#);
		e := reg;
		e(95 downto 88)  := x"99";			-- B
		e(79 downto 64)  := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("settle", e);
		resume_to_halt("settle");
		check_dump("settle", e);
		finish("settle");

		-------------------------------------------------------------------
		-- pend-alu: no settle; the load must win over the pending ADD
		boot((16#31#, 16#00#, 16#90#, 16#3E#, 16#55#, 16#C6#, 16#11#, 16#18#, 16#FE#));
		park_after("pend-alu", 16#0005#);
		e := reg;
		e(7 downto 0)   := x"A5";			-- A
		e(15 downto 8)  := x"00";			-- F
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("pend-alu", e);
		resume_to_halt("pend-alu");
		check_dump("pend-alu", e);
		finish("pend-alu");

		-------------------------------------------------------------------
		-- pend-mem: LD A,(0100h) pending
		boot((16#31#, 16#00#, 16#90#,			-- LD SP,9000h
		      16#3A#, 16#00#, 16#01#,			-- LD A,(0100h)
		      16#18#, 16#FE#));
		poke(16#0100#, 16#5A#);
		park_after("pend-mem", 16#0003#);
		e := reg;
		e(7 downto 0)   := x"C3";
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("pend-mem", e);
		resume_to_halt("pend-mem");
		check_dump("pend-mem", e);
		finish("pend-mem");

		-------------------------------------------------------------------
		-- pend-file: LD C,(HL) pending (register-file write-back)
		boot((16#31#, 16#00#, 16#90#,			-- LD SP,9000h
		      16#21#, 16#00#, 16#01#,			-- LD HL,0100h
		      16#4E#,					-- LD C,(HL)
		      16#18#, 16#FE#));
		poke(16#0100#, 16#E7#);
		park_after("pend-file", 16#0006#);
		e := reg;
		e(87 downto 80) := x"3C";			-- C
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("pend-file", e);
		resume_to_halt("pend-file");
		check_dump("pend-file", e);
		finish("pend-file");

		-------------------------------------------------------------------
		-- ei: the EI re-arm in the next fetch must not undo IFF = 0
		boot((16#31#, 16#00#, 16#90#, 16#FB#, 16#18#, 16#FE#));	-- LD SP ; EI ; JR $
		park_after("ei", 16#0003#);
		e := reg;
		e(211 downto 210) := "00";
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("ei", e);
		resume_to_halt("ei");
		check_dump("ei", e);
		check("ei", "IFF1 at the end", to_integer(unsigned(reg(210 downto 210))), 0);
		finish("ei");

		-------------------------------------------------------------------
		-- im: the IM 2 decode in the next fetch must not undo IM 1
		boot((16#31#, 16#00#, 16#90#, 16#ED#, 16#5E#, 16#18#, 16#FE#));	-- IM 2
		park_after("im", 16#0003#);
		e := reg;
		e(209 downto 208) := "01";
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("im", e);
		resume_to_halt("im");
		check_dump("im", e);
		check("im", "IM at the end", to_integer(unsigned(reg(209 downto 208))), 1);
		finish("im");

		-------------------------------------------------------------------
		-- halt: without DIRUnhalt the CPU stays halted with the new
		-- registers; with it, it runs from the new PC
		boot((16#31#, 16#00#, 16#90#, 16#76#));	-- LD SP,9000h ; HALT
		wait until halt_n = '0' for 100 us;
		assert halt_n = '0' report "halt: no HALT" severity failure;
		park_now("halt");
		settle("halt");					-- settle while halted too
		check("halt", "PC after the settle", f16(reg, 79), 16#0004#);
		e := reg;
		e(95 downto 80) := x"4242";			-- BC
		load("halt", e);
		busrq_n <= '1';
		clocks(400);
		check("halt", "HALT_n without DIRUnhalt", to_integer(unsigned'('0' & halt_n)), 0);
		check("halt", "PC still halted", f16(reg, 79), 16#0004#);
		check("halt", "BC kept", f16(reg, 95), 16#4242#);
		park_now("halt");
		e := reg;
		e(79 downto 64) := std_logic_vector(to_unsigned(DUMP_AT, 16));
		load("halt", e, '1');
		check("halt", "HALT_n right after DIRUnhalt", to_integer(unsigned'('0' & halt_n)), 1);
		resume_to_halt("halt");
		check_dump("halt", e);
		check("halt", "PC at the dump's HALT", f16(reg, 79), DUMP_AT + DUMP'length);
		finish("halt");

		-------------------------------------------------------------------
		if errors = 0 then
			report "tb_regwrite: all " & integer'image(cases) & " cases PASSED" severity note;
		else
			report "tb_regwrite: " & integer'image(errors) & " check(s) FAILED" severity failure;
		end if;
		done <= true;
		wait;
	end process;

	-- the memory: CPU writes (T2Write: WR_n low in T2) and stimulus pokes
	process (clk)
	begin
		if rising_edge(clk) then
			if pk_clr = '1' then
				mem <= (others => x"00");
			elsif pk_we = '1' then
				mem(pk_addr) <= pk_data;
			elsif mreq_n = '0' and wr_n = '0' then
				mem(to_integer(unsigned(a))) <= do;
			end if;
		end if;
	end process;

end sim;
