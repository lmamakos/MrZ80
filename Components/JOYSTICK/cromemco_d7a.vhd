-- cromemco_d7a.vhd -- the input side of a Cromemco D+7A I/O board with two JS-1
-- joystick consoles, played with the MiSTer's game controllers.
--
-- Eight ports, at $18-$1F (the D+7A's recommended address):
--   +0  R   buttons, 0 = pressed: bits 3:0 SW4..SW1 of console 1, 7:4 of console 2
--   +1  R   console 1, X    signed: +127 = right
--   +2  R   console 1, Y    signed: +127 = up
--   +3  R   console 2, X
--   +4  R   console 2, Y
--   +5..+7  R   the free analog inputs: 0
-- Writes (the board's analog outputs, which drive the JS-1's speakers) do nothing.
--
-- joyN and anaN are hps_io's joystick_N and joystick_l_analog_N.  A pressed direction of the
-- D-pad is a stick pushed all the way, and wins over the analog stick.
-- Readings from -127 to +127: Cromemco's GOTCHA takes -128 for a move the other way.
-- Near its center the stick reads exactly 0, because games measure its rest position once.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cromemco_d7a is
	generic (
		DEAD_ZONE : natural := 12              -- readings of -12..+12 are 0
	);
	port (
		clk   : in  std_logic;
		reg   : in  std_logic_vector(2 downto 0);
		rdata : out std_logic_vector(7 downto 0);
		joy0  : in  std_logic_vector(7 downto 0);   -- 0 right, 1 left, 2 down, 3 up, 7:4 buttons
		joy1  : in  std_logic_vector(7 downto 0);
		ana0  : in  std_logic_vector(15 downto 0);  -- 7:0 X, 15:8 Y; signed, + = right, down
		ana1  : in  std_logic_vector(15 downto 0)
	);
end cromemco_d7a;

architecture rtl of cromemco_d7a is
	-- one axis: POS and NEG are the D-pad, V the stick, INV turns its sign round
	function axis(pos, neg : std_logic; v : std_logic_vector(7 downto 0); inv : boolean)
		return std_logic_vector is
		variable s : signed(8 downto 0);
	begin
		s := resize(signed(v), 9);
		if inv then
			s := -s;
		end if;
		if pos = '1' and neg = '0' then
			s := to_signed(127, 9);
		elsif neg = '1' and pos = '0' then
			s := to_signed(-127, 9);
		elsif s > 127 then
			s := to_signed(127, 9);
		elsif s < -127 then
			s := to_signed(-127, 9);
		elsif abs(s) <= DEAD_ZONE then
			s := (others => '0');
		end if;
		return std_logic_vector(s(7 downto 0));
	end function;

	type regs_t is array (0 to 7) of std_logic_vector(7 downto 0);
	signal r : regs_t := (0 => x"FF", others => x"00");
begin
	process (clk)
	begin
		if rising_edge(clk) then
			r(0) <= not (joy1(7 downto 4) & joy0(7 downto 4));
			r(1) <= axis(joy0(0), joy0(1), ana0(7 downto 0),  false);
			r(2) <= axis(joy0(3), joy0(2), ana0(15 downto 8), true);
			r(3) <= axis(joy1(0), joy1(1), ana1(7 downto 0),  false);
			r(4) <= axis(joy1(3), joy1(2), ana1(15 downto 8), true);
		end if;
	end process;

	rdata <= r(to_integer(unsigned(reg)));
end rtl;
