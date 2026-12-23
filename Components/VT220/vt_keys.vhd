-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_keys.vhd -- scan codes to keys (doc/TERMINAL_DESIGN.md 8), for both terminal
-- cores.  US layout.  ps2_key comes from hps_io: bit 10 toggles with every
-- event, 9 = pressed, 8 = extended, 7:0 = PS/2 set 2 code.
--
-- k_valid is high for one clock per key pressed; what the other outputs mean is
-- listed with the K_ constants in vt_core.  Characters arrive with Shift, Caps
-- Lock and Ctrl applied; the core applies Alt and the modes set by the host.
-- k_repeat marks a key that was down already.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vt_keys is
    port (
        clk      : in  std_logic;
        ps2_key  : in  std_logic_vector(10 downto 0);
        k_valid  : out std_logic;
        k_kind   : out std_logic_vector(2 downto 0);
        k_code   : out std_logic_vector(7 downto 0);
        k_shift  : out std_logic;
        k_alt    : out std_logic;
        k_ctrl   : out std_logic;
        k_num    : out std_logic;
        k_repeat : out std_logic
    );
end entity vt_keys;

architecture rtl of vt_keys is
    signal toggle  : std_logic := '0';
    signal started : std_logic := '0';
    signal caps    : std_logic := '1';      -- starts on
    signal num     : std_logic := '1';
    signal lsh, rsh, lct, rct, lal, ral : std_logic := '0';
    signal down    : std_logic := '0';      -- the key in down_code is held
    signal down_code : std_logic_vector(8 downto 0) := (others => '0');
    signal caps_down, num_down : std_logic := '0';

    function chr(c : character) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(character'pos(c), 8));
    end function;

    -- unshifted & shifted character of a key; 0 = none
    function char_of(code : std_logic_vector(7 downto 0)) return std_logic_vector is
    begin
        case code is
            when x"1C" => return chr('a') & chr('A');
            when x"32" => return chr('b') & chr('B');
            when x"21" => return chr('c') & chr('C');
            when x"23" => return chr('d') & chr('D');
            when x"24" => return chr('e') & chr('E');
            when x"2B" => return chr('f') & chr('F');
            when x"34" => return chr('g') & chr('G');
            when x"33" => return chr('h') & chr('H');
            when x"43" => return chr('i') & chr('I');
            when x"3B" => return chr('j') & chr('J');
            when x"42" => return chr('k') & chr('K');
            when x"4B" => return chr('l') & chr('L');
            when x"3A" => return chr('m') & chr('M');
            when x"31" => return chr('n') & chr('N');
            when x"44" => return chr('o') & chr('O');
            when x"4D" => return chr('p') & chr('P');
            when x"15" => return chr('q') & chr('Q');
            when x"2D" => return chr('r') & chr('R');
            when x"1B" => return chr('s') & chr('S');
            when x"2C" => return chr('t') & chr('T');
            when x"3C" => return chr('u') & chr('U');
            when x"2A" => return chr('v') & chr('V');
            when x"1D" => return chr('w') & chr('W');
            when x"22" => return chr('x') & chr('X');
            when x"35" => return chr('y') & chr('Y');
            when x"1A" => return chr('z') & chr('Z');
            when x"45" => return chr('0') & chr(')');
            when x"16" => return chr('1') & chr('!');
            when x"1E" => return chr('2') & chr('@');
            when x"26" => return chr('3') & chr('#');
            when x"25" => return chr('4') & chr('$');
            when x"2E" => return chr('5') & chr('%');
            when x"36" => return chr('6') & chr('^');
            when x"3D" => return chr('7') & chr('&');
            when x"3E" => return chr('8') & chr('*');
            when x"46" => return chr('9') & chr('(');
            when x"0E" => return chr('`') & chr('~');
            when x"4E" => return chr('-') & chr('_');
            when x"55" => return chr('=') & chr('+');
            when x"5D" | x"61" => return chr('\') & chr('|');
            when x"54" => return chr('[') & chr('{');
            when x"5B" => return chr(']') & chr('}');
            when x"4C" => return chr(';') & chr(':');
            when x"52" => return chr(''') & chr('"');
            when x"41" => return chr(',') & chr('<');
            when x"49" => return chr('.') & chr('>');
            when x"4A" => return chr('/') & chr('?');
            when x"29" => return chr(' ') & chr(' ');
            when others => return x"0000";
        end case;
    end function;
begin
    process (clk)
        variable code : std_logic_vector(7 downto 0);
        variable ext, press, sh, ct : std_logic;
        variable pair : std_logic_vector(15 downto 0);
        variable c    : std_logic_vector(7 downto 0);
        variable kind : std_logic_vector(2 downto 0);
        variable hit, letter : boolean;
    begin
        if rising_edge(clk) then
            k_valid <= '0';
            toggle  <= ps2_key(10);
            started <= '1';
            if started = '1' and toggle /= ps2_key(10) then
                code  := ps2_key(7 downto 0);
                ext   := ps2_key(8);
                press := ps2_key(9);
                sh    := lsh or rsh;
                ct    := lct or rct;
                hit   := false;
                kind  := "000";
                c     := x"00";

                case code is
                    when x"12" => if ext = '0' then lsh <= press; end if;
                    when x"59" => if ext = '0' then rsh <= press; end if;
                    when x"14" => if ext = '0' then lct <= press; else rct <= press; end if;
                    when x"11" => if ext = '0' then lal <= press; else ral <= press; end if;
                    when x"58" =>
                        caps_down <= press;
                        if press = '1' and caps_down = '0' then caps <= not caps; end if;
                    when x"77" =>
                        if ext = '0' then
                            num_down <= press;
                            if press = '1' and num_down = '0' then num <= not num; end if;
                        end if;
                    when others =>
                        hit := press = '1';
                end case;

                if ext = '1' then
                    case code is
                        when x"5A" => kind := "111"; c := x"0D";        -- keypad Enter
                        when x"4A" => kind := "111"; c := chr('/');     -- keypad /
                        when x"71" => c := x"7F";                       -- Delete
                        when x"75" => kind := "100"; c := chr('A');
                        when x"72" => kind := "100"; c := chr('B');
                        when x"74" => kind := "100"; c := chr('C');
                        when x"6B" => kind := "100"; c := chr('D');
                        when x"6C" => kind := "100"; c := chr('H');
                        when x"69" => kind := "100"; c := chr('F');
                        when x"70" => kind := "101"; c := x"02";        -- Insert
                        when x"7D" => kind := "101"; c := x"05";        -- Page Up
                        when x"7A" => kind := "101"; c := x"06";        -- Page Down
                        when others => hit := false;
                    end case;
                else
                    case code is
                        when x"76" => c := x"1B";                       -- Esc
                        when x"5A" => kind := "001";                    -- Enter
                        when x"0D" => kind := "010";                    -- Tab
                        when x"66" => kind := "011";                    -- Backspace
                        when x"05" => kind := "110"; c := chr('P');     -- F1-F4
                        when x"06" => kind := "110"; c := chr('Q');
                        when x"04" => kind := "110"; c := chr('R');
                        when x"0C" => kind := "110"; c := chr('S');
                        when x"03" => kind := "101"; c := std_logic_vector(to_unsigned(15, 8));
                        when x"0B" => kind := "101"; c := std_logic_vector(to_unsigned(17, 8));
                        when x"83" => kind := "101"; c := std_logic_vector(to_unsigned(18, 8));
                        when x"0A" => kind := "101"; c := std_logic_vector(to_unsigned(19, 8));
                        when x"01" => kind := "101"; c := std_logic_vector(to_unsigned(20, 8));
                        when x"09" => kind := "101"; c := std_logic_vector(to_unsigned(21, 8));
                        when x"78" => kind := "101"; c := std_logic_vector(to_unsigned(23, 8));
                        when x"07" => kind := "101"; c := std_logic_vector(to_unsigned(24, 8));
                        when x"70" => kind := "111"; c := chr('0');     -- keypad
                        when x"69" => kind := "111"; c := chr('1');
                        when x"72" => kind := "111"; c := chr('2');
                        when x"7A" => kind := "111"; c := chr('3');
                        when x"6B" => kind := "111"; c := chr('4');
                        when x"73" => kind := "111"; c := chr('5');
                        when x"74" => kind := "111"; c := chr('6');
                        when x"6C" => kind := "111"; c := chr('7');
                        when x"75" => kind := "111"; c := chr('8');
                        when x"7D" => kind := "111"; c := chr('9');
                        when x"71" => kind := "111"; c := chr('.');
                        when x"79" => kind := "111"; c := chr('+');
                        when x"7B" => kind := "111"; c := chr('-');
                        when x"7C" => kind := "111"; c := chr('*');
                        when others =>
                            pair   := char_of(code);
                            letter := pair(15 downto 13) = "011" and pair(12 downto 8) /= "00000"
                                      and pair(12 downto 8) <= "11010";
                            if (sh = '1') /= (letter and caps = '1') then
                                c := pair(7 downto 0);
                            else
                                c := pair(15 downto 8);
                            end if;
                            if pair = x"0000" then
                                hit := false;
                            elsif ct = '1' then
                                -- Ctrl with @ A-Z [ \ ] ^ _ and Space.  Shift chooses the
                                -- character; 2, 6 and - work without it
                                if letter then
                                    c := "000" & pair(12 downto 8);
                                else
                                    case pair(15 downto 8) is
                                        when x"5B" | x"5C" | x"5D" =>
                                            c := "000" & pair(12 downto 8);
                                        when x"32" | x"20" => c := x"00";
                                        when x"36" => c := x"1E";
                                        when x"2D" => c := x"1F";
                                        when others => null;
                                    end case;
                                end if;
                            end if;
                    end case;
                end if;

                if press = '0' then
                    if down_code = ext & code then down <= '0'; end if;
                elsif hit then
                    k_valid   <= '1';
                    k_kind    <= kind;
                    k_code    <= c;
                    k_shift   <= sh;
                    k_alt     <= lal or ral;
                    k_ctrl    <= ct;
                    k_num     <= num;
                    k_repeat  <= '0';
                    if down = '1' and down_code = ext & code then k_repeat <= '1'; end if;
                    down      <= '1';
                    down_code <= ext & code;
                end if;
            end if;
        end if;
    end process;
end architecture rtl;
