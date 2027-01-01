-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tb_terminal.vhd -- the video terminal as the Z-80 and the keyboard see it:
-- vt_keys, vt_acia and vt_core, with the SSP monitor's ssp_vdu beside them, and
-- the serial ACIA's master reset (bufferedUART).  Run by sim/run_terminal.sh
-- (`make -C sim terminal`).  What sequences do to the screen is tested by
-- `make -C sim vt220`.
--
--   A  status after power-up; strobes of any length count once
--   B  master reset, as RomWBW's ACIA driver uses it
--   C  every key: characters with Shift, Caps Lock and Ctrl, and the others
--   D  Backspace from the OSD and from DECBKM; Delete always 7F
--   E  receive buffer: 63 bytes, sequences whole or not at all
--   F  display buffer: 1024 bytes, status bit 1, nothing lost or repeated
--   G  interrupts; status bit 7 agrees with the interrupt output
--   H  keys go to the SSP monitor's screen while it is shown
--   I  a byte arriving during a read is not lost
--   J  the serial ACIA honours a master reset the same way
--   K  serial transmit: every character once and in order; CTS holds one back
--   L  serial receive: order, RTS, a full buffer
--   M  a serial character arriving during a read is not lost
--   N  control writes other than a master reset leave characters in progress
--      alone, even when the data bus settles after the write strobe
--   O  nothing is sent after a master reset

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_terminal is
end entity tb_terminal;

architecture tb of tb_terminal is
    signal clk     : std_logic := '0';
    signal done    : boolean := false;
    signal n_reset : std_logic := '0';
    signal n_wr, n_rd, n_int : std_logic := '1';
    signal reg_sel : std_logic := '0';
    signal din, dout : std_logic_vector(7 downto 0) := x"00";
    signal ps2_key : std_logic_vector(10 downto 0) := (others => '0');
    signal key     : std_logic_vector(16 downto 0);
    signal key_z80 : std_logic;
    signal show, bsdel : std_logic := '0';
    signal tv, tr, rv, rt, rf : std_logic;
    signal td, rd  : std_logic_vector(7 downto 0);
    signal cx      : unsigned(7 downto 0);
    signal cy      : unsigned(4 downto 0);

    signal s_tv, s_tr, s_rv, s_rt : std_logic := '0';
    signal s_td, s_rd : std_logic_vector(7 downto 0) := x"00";
    signal s_disp  : std_logic_vector(33 downto 0);
    -- the cells of the Z-80's terminal
    signal m_ready, m_stuck, m_rreq, m_rtake, m_valid, m_last, m_wreq, m_wtake : std_logic;
    signal m_raddr, m_waddr : std_logic_vector(24 downto 0);
    signal m_rlen, m_word   : std_logic_vector(7 downto 0);
    signal m_rdata, m_wdata : std_logic_vector(39 downto 0);

    signal u_n_wr, u_n_rd : std_logic := '1';
    signal u_dout  : std_logic_vector(7 downto 0);
    constant BITT  : natural := 128;                    -- clocks per serial bit
    signal u_div   : unsigned(2 downto 0) := "000";     -- 16 x the bit rate: clk / 8
    signal u_rxd, u_txd, u_rts, u_nint : std_logic := '1';
    signal u_cts   : std_logic := '0';
    type bytes_t is array (0 to 255) of std_logic_vector(7 downto 0);
    signal u_sent  : bytes_t := (others => x"00");      -- what the UART sent
    signal u_nsent : natural := 0;
    signal u_bad   : natural := 0;                      -- stop bits that were 0
    signal u_feed  : std_logic_vector(7 downto 0) := x"00";
    signal u_go, u_busy : boolean := false;             -- send u_feed to the UART

    -- bytes that reached the terminal core
    signal shown, sum : natural := 0;
    signal agree   : boolean := true;
begin
    clk <= not clk after 10 ns when not done;
    key_z80 <= key(16) and not show;

    keys : entity work.vt_keys
        port map (clk => clk, ps2_key => ps2_key, k_valid => key(16),
                  k_kind => key(15 downto 13), k_code => key(12 downto 5), k_shift => key(4),
                  k_alt => key(3), k_ctrl => key(2), k_num => key(1), k_repeat => key(0));
    acia : entity work.vt_acia
        port map (clk => clk, n_reset => n_reset, n_wr => n_wr, n_rd => n_rd, reg_sel => reg_sel,
                  data_in => din, data_out => dout, n_int => n_int, tx_valid => tv, tx_data => td,
                  tx_ready => tr, rx_valid => rv, rx_data => rd, rx_take => rt, rx_flush => rf);
    core : entity work.vt_core
        port map (clk => clk, n_reset => n_reset, cfg_wide => '0', cfg_rows => "00",
                  cfg_vt220 => '0', cfg_bsdel => bsdel, tx_valid => tv, tx_data => td, tx_ready => tr,
                  rx_valid => rv, rx_data => rd, rx_take => rt, rx_flush => rf, k_valid => key_z80,
                  k_kind => key(15 downto 13), k_code => key(12 downto 5), k_shift => key(4),
                  k_alt => key(3), k_ctrl => key(2), k_num => key(1), k_repeat => key(0), bell => open,
                  r_req => '0', r_addr => (others => '0'), r_cell => open, r_row => (others => '0'),
                  r_base => open, d_wide => open, d_rows => open, d_cx => cx, d_cy => cy,
                  d_cursor => open, d_blink => open, d_shape => open, d_reverse => open,
                  m_ready => m_ready, m_stuck => m_stuck, m_rreq => m_rreq, m_raddr => m_raddr,
                  m_rlen => m_rlen, m_rtake => m_rtake, m_valid => m_valid, m_last => m_last,
                  m_word => m_word, m_rdata => m_rdata, m_wreq => m_wreq, m_waddr => m_waddr,
                  m_wdata => m_wdata, m_wtake => m_wtake);
    memory : entity work.ddr3_client
        port map (clk => clk, ready => m_ready, stuck => m_stuck, rreq => m_rreq, raddr => m_raddr,
                  rlen => m_rlen, rtake => m_rtake, valid => m_valid, last => m_last, word => m_word,
                  rdata => m_rdata, wreq => m_wreq, waddr => m_waddr, wdata => m_wdata, wtake => m_wtake);
    vdu : entity work.ssp_vdu
        port map (clk => clk, n_reset => n_reset, show => show, tx_valid => s_tv, tx_data => s_td,
                  tx_ready => s_tr, rx_valid => s_rv, rx_data => s_rd, rx_take => s_rt,
                  bsdel => bsdel, key => key, r_req => '0', r_addr => (others => '0'), r_cell => open,
                  r_row => (others => '0'), r_base => open, disp => s_disp);
    uart : entity work.bufferedUART
        port map (clk => clk, n_wr => u_n_wr, n_rd => u_n_rd, n_int => u_nint, regSel => reg_sel,
                  dataIn => din, dataOut => u_dout, rxClock => u_div(2), txClock => u_div(2),
                  rxd => u_rxd, txd => u_txd, n_rts => u_rts, n_cts => u_cts, n_dcd => '0');

    u_div <= u_div + 1 when rising_edge(clk);

    -- the other end of the serial line
    line_rx : process
        variable b : std_logic_vector(7 downto 0);
    begin
        wait until falling_edge(u_txd);
        wait for BITT * 30 ns;                          -- middle of the first bit
        for i in 0 to 7 loop
            b(i) := u_txd;
            wait for BITT * 20 ns;
        end loop;
        if u_txd /= '1' then u_bad <= u_bad + 1; end if;
        u_sent(u_nsent mod 256) <= b;
        u_nsent <= u_nsent + 1;
    end process;
    line_tx : process
    begin
        wait until u_go'event;
        u_busy <= true;
        u_rxd <= '0'; wait for BITT * 20 ns;
        for i in 0 to 7 loop
            u_rxd <= u_feed(i); wait for BITT * 20 ns;
        end loop;
        u_rxd <= '1'; wait for BITT * 20 ns;
        u_busy <= false;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if tv = '1' and tr = '1' then
                shown <= shown + 1;
                sum   <= (sum * 7 + to_integer(unsigned(td))) mod 65521;
            end if;
            if reg_sel = '0' and dout(7) /= not n_int then agree <= false; end if;
        end if;
    end process;

    stim : process
        variable checks, fails : natural := 0;
        variable st : std_logic_vector(7 downto 0);

        procedure check(ok : boolean; msg : string) is
        begin
            checks := checks + 1;
            if not ok then
                fails := fails + 1;
                report "FAIL: " & msg severity warning;
            end if;
        end procedure;
        procedure clocks(n : natural) is
        begin
            for i in 1 to n loop wait until falling_edge(clk); end loop;
        end procedure;
        -- Z-80 cycles; the strobe is low for 15 clocks unless told otherwise
        procedure wr(sel : std_logic; d : std_logic_vector(7 downto 0); len : natural := 15) is
        begin
            reg_sel <= sel; din <= d;
            clocks(2); n_wr <= '0'; clocks(len); n_wr <= '1'; clocks(3);
        end procedure;
        procedure rdr(sel : std_logic; d : out std_logic_vector(7 downto 0); len : natural := 15) is
        begin
            reg_sel <= sel;
            clocks(2); n_rd <= '0'; clocks(len);
            d := dout;
            n_rd <= '1'; clocks(3);
        end procedure;
        procedure event(code : std_logic_vector(7 downto 0); ext, press : std_logic) is
        begin
            ps2_key <= not ps2_key(10) & press & ext & code;
            clocks(40);
        end procedure;
        procedure tap(code : std_logic_vector(7 downto 0); ext : std_logic := '0') is
        begin
            event(code, ext, '1'); event(code, ext, '0');
        end procedure;
        procedure expect(s : string; msg : string) is
            variable d : std_logic_vector(7 downto 0);
        begin
            for i in s'range loop
                rdr('0', d);
                check(d(0) = '1', msg & ": byte " & integer'image(i) & " waiting");
                rdr('1', d);
                check(d = std_logic_vector(to_unsigned(character'pos(s(i)), 8)),
                      msg & ": byte " & integer'image(i) & " is " & to_hstring(d));
            end loop;
            rdr('0', d);
            check(d(0) = '0', msg & ": more than expected");
        end procedure;
        procedure put(s : string) is
        begin
            for i in s'range loop
                wr('1', std_logic_vector(to_unsigned(character'pos(s(i)), 8)));
            end loop;
        end procedure;
        procedure drain is
        begin
            loop
                rdr('0', st);
                exit when st(0) = '0';
                rdr('1', st);
            end loop;
        end procedure;

        constant E    : character := character'val(27);
        constant DEL  : character := character'val(127);
        constant BSP  : character := character'val(8);
        type codes_t is array (natural range <>) of std_logic_vector(7 downto 0);
        constant LETTERS : codes_t(0 to 25) := (
            x"1C", x"32", x"21", x"23", x"24", x"2B", x"34", x"33", x"43", x"3B", x"42", x"4B", x"3A",
            x"31", x"44", x"4D", x"15", x"2D", x"1B", x"2C", x"3C", x"2A", x"1D", x"22", x"35", x"1A");
        constant OTHERS_C : codes_t(1 to 22) := (
            x"16", x"1E", x"26", x"25", x"2E", x"36", x"3D", x"3E", x"46", x"45", x"4E",
            x"55", x"54", x"5B", x"5D", x"4C", x"52", x"0E", x"41", x"49", x"4A", x"29");
        constant PLAIN   : string(1 to 22) := "1234567890-=[]\;'`,./ ";
        constant SHIFTED : string(1 to 22) := "!@#$%^&*()_+{}|:""~<>? ";
        constant PAD     : codes_t(0 to 9) := (
            x"70", x"69", x"72", x"7A", x"6B", x"73", x"74", x"6C", x"75", x"7D");
        variable n0, want : natural;

        -- the serial ACIA; skew: the data bus still holds 'before' when the
        -- strobe falls and settles 1 ns later
        procedure uwr(sel : std_logic; d : std_logic_vector(7 downto 0); len : natural := 15;
                      skew : boolean := false; before : std_logic_vector(7 downto 0) := x"FF") is
        begin
            reg_sel <= sel; din <= d;
            if skew then din <= before; end if;
            clocks(2); u_n_wr <= '0';
            wait for 1 ns; din <= d;
            clocks(len); u_n_wr <= '1'; clocks(3);
        end procedure;
        procedure urd(sel : std_logic; d : out std_logic_vector(7 downto 0); len : natural := 15) is
        begin
            reg_sel <= sel;
            clocks(2); u_n_rd <= '0'; clocks(len);
            d := u_dout;
            u_n_rd <= '1'; clocks(3);
        end procedure;
        procedure usend(d : std_logic_vector(7 downto 0)) is       -- wait for TDRE, write
            variable s : std_logic_vector(7 downto 0);
        begin
            for i in 1 to 400 loop
                urd('0', s);
                exit when s(1) = '1';
            end loop;
            check(s(1) = '1', "serial: transmitter stays busy");
            uwr('1', d);
        end procedure;
        procedure ufeed(d : std_logic_vector(7 downto 0); finish : boolean := true) is
        begin
            u_feed <= d; u_go <= not u_go;
            clocks(2);
            if finish then
                if u_busy then wait until not u_busy; end if;
                clocks(BITT);
            end if;
        end procedure;
        variable got : natural;
    begin
        clocks(5); n_reset <= '1';
        clocks(200); got := 200;            -- both pages are cleared
        while tr = '0' and got < 20000 loop clocks(10); got := got + 10; end loop;
        check(got < 12000, "the terminal is ready " & integer'image(got) & " clocks after the reset");
        report "ready after " & integer'image(got) & " clocks";
        clocks(8000);                       -- the serial ACIA and the monitor's terminal, too

        -- A ------------------------------------------------------------------
        rdr('0', st); check(st = x"02", "A: status at power-up " & to_hstring(st));
        n0 := shown;
        wr('1', x"41", 1); wr('1', x"42", 200); wr('1', x"43"); clocks(50);
        check(shown = n0 + 3 and cx = 3, "A: three writes, three characters");
        rdr('1', st); rdr('0', st); check(st = x"02", "A: reading an empty data register");

        -- B ------------------------------------------------------------------
        tap(x"1C");
        rdr('0', st); check(st = x"03", "B: key waiting");
        wr('0', x"03");
        rdr('0', st); check(st = x"00", "B: status in master reset " & to_hstring(st));
        n0 := shown;
        wr('1', x"58"); clocks(50);
        check(shown = n0, "B: data write ignored");
        tap(x"1C");
        wr('0', x"02");
        rdr('0', st); check(st = x"02", "B: after the reset " & to_hstring(st));
        wr('0', x"15");
        rdr('0', st); check(st = x"02", "B: after the driver's set-up " & to_hstring(st));

        -- C ------------------------------------------------------------------
        for i in 0 to 25 loop
            tap(LETTERS(i));                                            -- Caps Lock is on
            expect((1 => character'val(65 + i)), "C: letter " & integer'image(i));
            event(x"12", '0', '1'); tap(LETTERS(i)); event(x"12", '0', '0');
            expect((1 => character'val(97 + i)), "C: Shift and Caps Lock, " & integer'image(i));
            event(x"14", '0', '1'); tap(LETTERS(i)); event(x"14", '0', '0');
            expect((1 => character'val(1 + i)), "C: Ctrl, " & integer'image(i));
        end loop;
        tap(x"58");
        tap(x"1C"); expect("a", "C: Caps Lock off");
        event(x"59", '0', '1'); tap(x"1C"); event(x"59", '0', '0'); expect("A", "C: right Shift");
        for i in 1 to 22 loop
            tap(OTHERS_C(i));
            expect((1 => PLAIN(i)), "C: symbol " & PLAIN(i));
            event(x"59", '0', '1'); tap(OTHERS_C(i)); event(x"59", '0', '0');
            expect((1 => SHIFTED(i)), "C: symbol " & SHIFTED(i));
        end loop;
        tap(x"58");
        tap(x"16"); expect("1", "C: Caps Lock leaves digits alone");
        event(x"14", '1', '1');                                         -- right Ctrl
        tap(x"54"); expect((1 => E), "C: Ctrl-[");
        tap(x"5D"); expect((1 => character'val(28)), "C: Ctrl-\");
        tap(x"5B"); expect((1 => character'val(29)), "C: Ctrl-]");
        tap(x"36"); expect((1 => character'val(30)), "C: Ctrl-^");
        tap(x"4E"); expect((1 => character'val(31)), "C: Ctrl-_");
        tap(x"1E"); expect((1 => character'val(0)), "C: Ctrl-@");
        tap(x"29"); expect((1 => character'val(0)), "C: Ctrl-Space");
        tap(x"75", '1'); expect(E & "[1;5A", "C: Ctrl-Up");
        event(x"14", '1', '0');
        event(x"11", '0', '1'); tap(x"22"); event(x"11", '0', '0'); expect(E & "X", "C: Alt-x");
        tap(x"5A"); expect((1 => CR), "C: Enter");
        tap(x"0D"); expect((1 => HT), "C: Tab");
        event(x"12", '0', '1'); tap(x"0D"); event(x"12", '0', '0'); expect(E & "[Z", "C: Shift-Tab");
        tap(x"76"); expect((1 => E), "C: Esc");
        tap(x"75", '1'); expect(E & "[A", "C: Up");
        tap(x"72", '1'); expect(E & "[B", "C: Down");
        tap(x"74", '1'); expect(E & "[C", "C: Right");
        tap(x"6B", '1'); expect(E & "[D", "C: Left");
        tap(x"6C", '1'); expect(E & "[H", "C: Home");
        tap(x"69", '1'); expect(E & "[F", "C: End");
        tap(x"70", '1'); expect(E & "[2~", "C: Insert");
        tap(x"7D", '1'); expect(E & "[5~", "C: Page Up");
        tap(x"7A", '1'); expect(E & "[6~", "C: Page Down");
        tap(x"05"); expect(E & "OP", "C: F1");
        tap(x"06"); expect(E & "OQ", "C: F2");
        tap(x"04"); expect(E & "OR", "C: F3");
        tap(x"0C"); expect(E & "OS", "C: F4");
        tap(x"03"); expect(E & "[15~", "C: F5");
        tap(x"0B"); expect(E & "[17~", "C: F6");
        tap(x"83"); expect(E & "[18~", "C: F7");
        tap(x"0A"); expect(E & "[19~", "C: F8");
        tap(x"01"); expect(E & "[20~", "C: F9");
        tap(x"09"); expect(E & "[21~", "C: F10");
        tap(x"78"); expect(E & "[23~", "C: F11");
        tap(x"07"); expect(E & "[24~", "C: F12");
        for i in 0 to 9 loop
            tap(PAD(i)); expect((1 => character'val(48 + i)), "C: keypad " & integer'image(i));
        end loop;
        tap(x"71"); expect(".", "C: keypad .");
        tap(x"79"); expect("+", "C: keypad +");
        tap(x"7B"); expect("-", "C: keypad -");
        tap(x"7C"); expect("*", "C: keypad *");
        tap(x"4A", '1'); expect("/", "C: keypad /");
        tap(x"5A", '1'); expect((1 => CR), "C: keypad Enter");
        tap(x"77");
        tap(x"75"); expect(E & "[A", "C: keypad 8 without Num Lock");
        tap(x"73"); expect("", "C: keypad 5 without Num Lock");
        tap(x"77");
        tap(x"75"); expect("8", "C: Num Lock on again");
        tap(x"7E"); tap(x"1F", '1'); tap(x"7C", '1'); tap(x"77", '1');
        expect("", "C: Scroll Lock, Windows, Print Screen and Pause send nothing");
        event(x"1C", '0', '1'); event(x"1C", '0', '1'); event(x"1C", '0', '0');
        expect("AA", "C: repeat");
        put(E & "[?8l");
        event(x"1C", '0', '1'); event(x"1C", '0', '1'); event(x"1C", '0', '0'); tap(x"1C");
        expect("AA", "C: repeat off, two presses");
        put(E & "[?8h");

        -- D ------------------------------------------------------------------
        tap(x"66"); expect((1 => BSP), "D: Backspace");
        tap(x"71", '1'); expect((1 => DEL), "D: Delete");
        bsdel <= '1'; clocks(5);
        tap(x"66"); expect((1 => DEL), "D: Backspace, OSD 7F");
        tap(x"71", '1'); expect((1 => DEL), "D: Delete, OSD 7F");
        put(E & "[?67h");
        tap(x"66"); expect((1 => BSP), "D: Backspace, DECBKM set");
        tap(x"71", '1'); expect((1 => DEL), "D: Delete, DECBKM set");
        bsdel <= '0'; clocks(5);
        put(E & "[?67l");
        tap(x"66"); expect((1 => DEL), "D: Backspace, DECBKM reset");
        put(E & "[?67h");

        -- E ------------------------------------------------------------------
        for i in 1 to 62 loop tap(x"16"); end loop;
        tap(x"75", '1');                    -- three bytes, one free: dropped whole
        tap(x"1E");                         -- fills the last place
        tap(x"26");                         -- dropped
        for i in 1 to 62 loop
            rdr('1', st); check(st = x"31", "E: byte " & integer'image(i) & " " & to_hstring(st));
        end loop;
        expect("2", "E: the last one");

        -- F ------------------------------------------------------------------
        -- RIS keeps the core busy for 7000 clocks; fill the buffer meanwhile
        put(E & "c");
        n0 := shown; want := sum;
        reg_sel <= '1'; din <= x"30"; clocks(2);
        for i in 0 to 1023 loop
            din <= std_logic_vector(to_unsigned(48 + i mod 10, 8)); n_wr <= '0'; clocks(2);
            n_wr <= '1'; clocks(2);
            want := (want * 7 + 48 + i mod 10) mod 65521;
        end loop;
        check(shown = n0, "F: the core is still busy");
        rdr('0', st); check(st(1) = '0', "F: full after 1024 bytes");
        wr('1', x"58"); wr('1', x"58");     -- dropped
        clocks(20000);
        check(shown = n0 + 1024, "F: " & integer'image(shown - n0) & " bytes shown");
        check(sum = want, "F: in order");
        rdr('0', st); check(st(1) = '1', "F: room again");

        -- G ------------------------------------------------------------------
        drain;
        check(n_int = '1', "G: none enabled");
        wr('0', x"95"); clocks(2);
        check(n_int = '1', "G: receive enabled, nothing waiting");
        tap(x"1C");
        check(n_int = '0', "G: receive interrupt");
        rdr('0', st); check(st = x"83", "G: status " & to_hstring(st));
        reg_sel <= '1'; clocks(2); n_rd <= '0'; clocks(6);
        check(n_int = '1', "G: withdrawn during the read");
        check(dout = x"41", "G: data held during the read " & to_hstring(dout));
        n_rd <= '1'; clocks(3);
        wr('0', x"35"); clocks(2);
        check(n_int = '0', "G: transmit interrupt");
        wr('0', x"55"); clocks(2);
        check(n_int = '1', "G: bits 6:5 = 10");
        wr('0', x"75"); clocks(2);
        check(n_int = '1', "G: bits 6:5 = 11");
        wr('0', x"B7"); clocks(2);
        check(n_int = '1', "G: none in master reset");
        wr('0', x"15");
        reg_sel <= '0'; clocks(3);
        check(agree, "G: status bit 7 and the interrupt output differ");

        -- H ------------------------------------------------------------------
        show <= '1'; clocks(5);
        tap(x"32");
        rdr('0', st); check(st(0) = '0', "H: the Z-80 got the key");
        check(s_rv = '1' and s_rd = x"42", "H: the SSP did not");
        s_rt <= '1'; clocks(1); s_rt <= '0'; clocks(3);
        check(s_rv = '0', "H: key consumed");
        bsdel <= '1'; clocks(5);
        tap(x"66");
        check(s_rv = '1' and s_rd = x"7F", "H: Backspace, OSD 7F");
        s_rt <= '1'; clocks(1); s_rt <= '0'; clocks(3);
        bsdel <= '0';
        for i in 1 to 3 loop
            s_td <= x"53"; s_tv <= '1';
            loop
                wait until rising_edge(clk);
                exit when s_tr = '1';
            end loop;
            wait until falling_edge(clk); s_tv <= '0';
        end loop;
        clocks(50);
        check(unsigned(s_disp(13 downto 6)) = 3, "H: three characters on the SSP screen");
        show <= '0'; clocks(5);
        tap(x"1C"); expect("A", "H: keys back to the Z-80");
        check(s_rv = '0', "H: and not to the SSP");

        -- I ------------------------------------------------------------------
        -- a read that starts around the arrival of a byte either returns it or
        -- leaves it in the buffer
        for t in 0 to 24 loop
            ps2_key <= not ps2_key(10) & "10" & x"16";
            reg_sel <= '1';
            if t > 0 then clocks(t); end if;
            n_rd <= '0'; clocks(15); st := dout; n_rd <= '1'; clocks(40);
            event(x"16", '0', '0');
            if st = x"31" then
                rdr('0', st);
                check(st(0) = '0', "I: byte returned twice, " & integer'image(t));
            else
                expect("1", "I: byte lost, " & integer'image(t));
            end if;
            tap(x"1E"); expect("2", "I: next byte");
        end loop;

        -- J ------------------------------------------------------------------
        reg_sel <= '0'; din <= x"03"; clocks(2);
        u_n_wr <= '0'; clocks(15); u_n_wr <= '1'; clocks(5);
        u_n_rd <= '0'; clocks(3); u_n_rd <= '1'; clocks(2);
        check(u_dout = x"00", "J: serial status in master reset " & to_hstring(u_dout));
        din <= x"02"; clocks(2);
        u_n_wr <= '0'; clocks(15); u_n_wr <= '1'; clocks(5);
        u_n_rd <= '0'; clocks(3); u_n_rd <= '1'; clocks(2);
        check((u_dout and x"0E") = x"02", "J: serial status after it " & to_hstring(u_dout));

        -- K ------------------------------------------------------------------
        uwr('0', x"16"); clocks(12 * BITT);
        n0 := u_nsent;
        for i in 0 to 20 loop usend(std_logic_vector(to_unsigned(65 + i, 8))); end loop;
        clocks(25 * BITT);
        check(u_nsent = n0 + 21, "K: " & integer'image(u_nsent - n0) & " characters sent");
        for i in 0 to 20 loop
            check(unsigned(u_sent(n0 + i)) = 65 + i, "K: character " & integer'image(i));
        end loop;
        u_cts <= '1'; clocks(5);
        uwr('1', x"5A"); clocks(12 * BITT);
        urd('0', st);
        check(st(3) = '1' and st(1) = '0', "K: status with CTS off " & to_hstring(st));
        check(u_nsent = n0 + 21, "K: sent with CTS off");
        u_cts <= '0'; clocks(12 * BITT);
        check(u_nsent = n0 + 22 and u_sent(n0 + 21) = x"5A", "K: sent when CTS came on");

        -- L ------------------------------------------------------------------
        uwr('0', x"96");
        check(u_nint = '1', "L: interrupt with nothing waiting");
        for i in 1 to 66 loop
            if i = 9 then check(u_rts = '0', "L: RTS on with 8 characters"); end if;
            ufeed(std_logic_vector(to_unsigned(100 + i, 8)));
            if i = 1 then check(u_nint = '0', "L: receive interrupt"); end if;
            if i = 9 then check(u_rts = '1', "L: RTS off with 9 characters"); end if;
        end loop;
        got := 0;
        loop
            urd('0', st);
            exit when st(0) = '0' or got > 70;
            check(st = x"83", "L: status " & to_hstring(st));
            urd('1', st, 2 + got mod 14);
            got := got + 1;
            check(unsigned(st) = 100 + got, "L: character " & integer'image(got) & " " & to_hstring(st));
        end loop;
        check(got = 63, "L: " & integer'image(got) & " characters kept");
        check(u_rts = '0' and u_nint = '1', "L: RTS and interrupt when empty");

        -- M ------------------------------------------------------------------
        for t in 0 to 24 loop
            ufeed(x"31", false);
            wait until falling_edge(clk) and u_busy;
            got := 0;
            -- reads back to back until the character is complete, shifted by one
            -- clock each time
            clocks(9 * BITT + 40 + t);
            for i in 1 to 14 loop
                urd('1', st, 12);
                urd('0', st);
                if st(0) = '1' then
                    urd('1', st); got := got + 1;
                    check(st = x"31", "M: character " & to_hstring(st));
                end if;
            end loop;
            check(got <= 1, "M: returned twice, " & integer'image(t));
            if u_busy then wait until not u_busy; end if;
            clocks(BITT);
            ufeed(x"32"); ufeed(x"33");
            urd('1', st); check(st = x"32", "M: next character " & to_hstring(st));
            urd('1', st); check(st = x"33", "M: the one after " & to_hstring(st));
        end loop;

        -- N ------------------------------------------------------------------
        n0 := u_nsent;
        for i in 0 to 7 loop
            usend(x"A5");
            clocks((2 * i + 3) * BITT / 2);
            uwr('0', x"16", skew => true);
            clocks(12 * BITT);
            check(u_nsent = n0 + 1 + i and u_sent(u_nsent - 1) = x"A5",
                  "N: transmit, control write in bit " & integer'image(i));
            ufeed(x"5A", false);
            clocks((2 * i + 3) * BITT / 2);
            uwr('0', x"16", skew => true);
            if u_busy then wait until not u_busy; end if;
            clocks(BITT);
            urd('0', st); check(st(0) = '1', "N: received, control write in bit " & integer'image(i));
            urd('1', st); check(st = x"5A", "N: received " & to_hstring(st));
            urd('0', st); check(st(0) = '0', "N: only one, " & integer'image(i));
        end loop;
        check(u_bad = 0, "N: a stop bit was missing");

        -- O ------------------------------------------------------------------
        for i in 1 to 2 loop
            usend(x"41"); clocks(12 * BITT);
            n0 := u_nsent;
            uwr('0', x"03"); uwr('0', x"16"); clocks(12 * BITT);
            check(u_nsent = n0, "O: sent again after a master reset");
        end loop;
        usend(x"55"); clocks(3 * BITT);
        uwr('1', x"56");                    -- waits for the transmitter
        uwr('0', x"03"); uwr('0', x"16"); clocks(24 * BITT);
        n0 := u_nsent;
        clocks(24 * BITT);
        check(u_nsent = n0 and u_sent(n0 - 1) /= x"56", "O: the waiting character is dropped");
        usend(x"57"); clocks(12 * BITT);
        check(u_nsent = n0 + 1 and u_sent(n0) = x"57", "O: transmitting again");

        assert fails = 0 report "tb_terminal: " & integer'image(fails) & " of "
            & integer'image(checks) & " checks failed" severity failure;
        report "tb_terminal: all " & integer'image(checks) & " checks passed";
        done <= true;
        wait;
    end process;
end architecture tb;
