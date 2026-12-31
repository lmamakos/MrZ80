-- tb_cromemco_d7a.vhd -- Components/JOYSTICK/cromemco_d7a.vhd: buttons, every position of
-- every axis against the rule written down separately, and the D-pad.
-- Lane: sim/run_joystick.sh (make -C sim joystick).
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_cromemco_d7a is end entity;

architecture sim of tb_cromemco_d7a is
	signal clk        : std_logic := '0';
	signal reg        : std_logic_vector(2 downto 0) := "000";
	signal rdata      : std_logic_vector(7 downto 0);
	signal joy0, joy1 : std_logic_vector(7 downto 0) := x"00";
	signal ana0, ana1 : std_logic_vector(15 downto 0) := x"0000";
	signal done       : boolean := false;

	function want(v : integer) return integer is
	begin
		if v > -13 and v < 13 then return 0; end if;
		if v > 127 then return 127; end if;
		if v < -127 then return -127; end if;
		return v;
	end function;
begin
	clk <= not clk after 10 ns when not done;

	uut : entity work.cromemco_d7a
		port map (clk => clk, reg => reg, rdata => rdata,
		          joy0 => joy0, joy1 => joy1, ana0 => ana0, ana1 => ana1);

	process
		procedure expect(r : integer; v : integer; what : string) is
		begin
			reg <= std_logic_vector(to_unsigned(r, 3));
			wait for 1 ns;
			assert rdata = std_logic_vector(to_signed(v, 9)(7 downto 0))
				report "FAIL: " & what & ", port +" & integer'image(r) & " reads " &
				       integer'image(to_integer(signed(rdata))) & ", not " & integer'image(v)
				severity failure;
		end procedure;
		procedure settle is
		begin
			wait until rising_edge(clk);
			wait for 1 ns;
		end procedure;
	begin
		settle;
		expect(0, -1, "no button");
		for r in 1 to 7 loop expect(r, 0, "stick at rest"); end loop;

		for b in 0 to 255 loop          -- buttons: console 1 low, 2 high, 0 = pressed
			joy0 <= std_logic_vector(to_unsigned(b mod 16, 4)) & "0000";
			joy1 <= std_logic_vector(to_unsigned(b / 16, 4)) & "0000";
			settle;
			expect(0, 255 - b, "buttons");
			for r in 1 to 7 loop expect(r, 0, "buttons move no axis"); end loop;
		end loop;
		joy0 <= x"00"; joy1 <= x"00";

		for v in -128 to 127 loop       -- each axis alone, all positions
			for a in 0 to 3 loop
				ana0 <= x"0000"; ana1 <= x"0000";
				case a is
					when 0 => ana0(7 downto 0)  <= std_logic_vector(to_signed(v, 8));
					when 1 => ana0(15 downto 8) <= std_logic_vector(to_signed(v, 8));
					when 2 => ana1(7 downto 0)  <= std_logic_vector(to_signed(v, 8));
					when 3 => ana1(15 downto 8) <= std_logic_vector(to_signed(v, 8));
				end case;
				settle;
				for r in 0 to 3 loop
					if r /= a then expect(r + 1, 0, "another axis");
					elsif a = 1 or a = 3 then expect(r + 1, want(-v), "Y");
					else expect(r + 1, want(v), "X");
					end if;
				end loop;
				expect(0, -1, "an axis presses no button");
			end loop;
		end loop;

		ana0 <= x"3030"; ana1 <= x"D0D0";   -- the D-pad wins over the stick
		joy0 <= x"01"; joy1 <= x"02"; settle;
		expect(1, 127, "right"); expect(2, -48, "stick Y");
		expect(3, -127, "left"); expect(4, 48, "stick Y");
		joy0 <= x"08"; joy1 <= x"04"; settle;
		expect(1, 48, "stick X"); expect(2, 127, "up");
		expect(3, -48, "stick X"); expect(4, -127, "down");
		joy0 <= x"0F"; settle;              -- all four at once: the stick
		expect(1, 48, "both ways"); expect(2, -48, "both ways");
		report "PASS: tb_cromemco_d7a";
		done <= true;
		wait;
	end process;
end architecture;
