-- tb_fpp_z80.vhd -- a Z-80 and the floating point unit's I/O ports, for sim/run_fpp.sh, which
-- turns it into Verilog and adds the real fpu_port.sv.  The RAM is in tb_fpp_z80.cpp: mem_q is
-- the byte at mem_addr one clock before.
-- The decode, the clock enables and the read path are those of MicrocomputerZ80CPM.vhd:
-- 50 MHz, and DIV clocks for a T-state (2 = 25 MHz, 3 = 16.7 MHz, 5 = 10 MHz), but always 5
-- for the one with an I/O strobe.
-- OUT ($FF) reports to the bench: it appears on rep/rep_wr.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_fpp_z80 is
	port (
		clk     : in  std_logic;
		n_reset : in  std_logic;
		div     : in  std_logic_vector(2 downto 0);
		mem_addr : out std_logic_vector(15 downto 0);
		mem_q    : in  std_logic_vector(7 downto 0);
		mem_we   : out std_logic;
		rep     : out std_logic_vector(7 downto 0);
		rep_wr  : out std_logic
	);
end tb_fpp_z80;

architecture rtl of tb_fpp_z80 is
	signal cen : std_logic := '0';
	signal cnt, tdiv : unsigned(2 downto 0) := "000";
	signal mreq_n, iorq_n, rd_n, wr_n, m1_n, n_ioRD, n_ioWR : std_logic;
	signal addr  : std_logic_vector(15 downto 0);
	signal dout, din, fpp_q : std_logic_vector(7 downto 0);
	signal n_fppCS, rep_cs, rep_d : std_logic := '0';
begin
	tdiv <= "101" when iorq_n = '0' else unsigned(div);

	process (clk)
	begin
		if rising_edge(clk) then
			if cen = '1' then
				cnt <= "001";
				cen <= '0';
			else
				cnt <= cnt + 1;
				if not (cnt < tdiv - 1) then
					cen <= '1';
				end if;
			end if;
			rep_d <= rep_cs;
		end if;
	end process;

	cpu : entity work.T80s
		generic map (Mode => 1, T2Write => 1, IOWait => 0)
		port map (
			RESET_n => n_reset, CLK_n => clk, CEN => cen, WAIT_n => '1', INT_n => '1',
			NMI_n => '1', BUSRQ_n => '1', FREEZE_req_n => '1', FREEZE_any => '0', M1_n => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
			RD_n => rd_n, WR_n => wr_n, A => addr, DI => din, DO => dout);

	mem_addr <= addr;
	mem_we   <= not (mreq_n or wr_n);

	n_ioRD  <= iorq_n or rd_n;
	n_ioWR  <= iorq_n or wr_n;
	n_fppCS <= '0' when addr(7 downto 1) = "1101101" and (n_ioWR = '0' or n_ioRD = '0') else '1';
	rep_cs  <= '1' when addr(7 downto 0) = x"FF" and n_ioWR = '0' else '0';
	rep     <= dout;                              -- also the byte for mem_we
	rep_wr  <= rep_cs and not rep_d;
	din     <= fpp_q when n_fppCS = '0' else mem_q when mreq_n = '0' else x"FF";

	fpp1 : entity work.fpp_io
		port map (clk => clk, n_reset => n_reset, cs => not n_fppCS, n_wr => n_ioWR,
		          a0 => addr(0), wdata => dout, rdata => fpp_q);
end rtl;
