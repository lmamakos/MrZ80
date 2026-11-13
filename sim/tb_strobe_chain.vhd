-- tb_strobe_chain.vhd -- unit bench for Components/FRONTPANEL/
-- Strobe_Capture_Chain.vhd (run with sim/run_strobe_chain.sh).
--
-- Three instances, same 16-bit chain, mask 0000_0000_1111_0000 (bits 7..4 are
-- strobes; bits 5 / 10 are mirror images, so a reversed mask shows up):
--   dut_s  HOLD=2    sticky flag only: an event survives until a latch has seen
--                    it, then clears; a level is one event, not a lit lamp
--   dut_h  HOLD=300  hold across several latches (the "20 ms" behaviour),
--                    expiry, and retrigger
--   dut_0  HOLD=0    an edge on the same clock as latch is not lost
library ieee;
use ieee.std_logic_1164.all;

entity tb_strobe_chain is
end entity tb_strobe_chain;

architecture sim of tb_strobe_chain is
    constant HOLD : integer := 300;
    constant MASK : std_logic_vector := b"0000_0000_1111_0000";

    signal clk      : std_logic := '0';
    signal reset    : std_logic := '1';
    signal latch    : std_logic := '0';
    signal shift_en : std_logic := '0';
    signal d_s, d_h, d_0 : std_logic_vector(15 downto 0) := (others => '0');
    signal co_s, co_h, co_0 : std_logic;
begin
    clk <= not clk after 10 ns;

    dut_s : entity work.Strobe_Capture_Chain
        generic map (TOTAL_WIDTH => 16, HOLD_CYCLES => 2, STROBE_MASK => MASK)
        port map (clk => clk, reset => reset, latch => latch, shift_en => shift_en,
                  combined_data => d_s, chain_in => '0', chain_out => co_s);

    dut_h : entity work.Strobe_Capture_Chain
        generic map (TOTAL_WIDTH => 16, HOLD_CYCLES => HOLD, STROBE_MASK => MASK)
        port map (clk => clk, reset => reset, latch => latch, shift_en => shift_en,
                  combined_data => d_h, chain_in => '0', chain_out => co_h);

    dut_0 : entity work.Strobe_Capture_Chain
        generic map (TOTAL_WIDTH => 16, HOLD_CYCLES => 0, STROBE_MASK => MASK)
        port map (clk => clk, reset => reset, latch => latch, shift_en => shift_en,
                  combined_data => d_0, chain_in => '0', chain_out => co_0);

    stim : process
        variable vs, vh, v0 : std_logic_vector(15 downto 0);
        variable checks : natural := 0;

        procedure ck(cond : boolean; msg : string) is
        begin
            checks := checks + 1;
            assert cond report "FAIL: tb_strobe_chain: " & msg severity failure;
        end procedure;

        procedure clks(n : natural) is
        begin
            for i in 1 to n loop wait until rising_edge(clk); end loop;
        end procedure;

        procedure pulse1 is   -- one-clock pulse on strobe bit 5, non-strobe bits 2 and 10
        begin
            wait until rising_edge(clk);
            d_s <= (5 | 2 | 10 => '1', others => '0');
            d_h <= (5 | 2 | 10 => '1', others => '0');
            d_0 <= (5 | 2 | 10 => '1', others => '0');
            wait until rising_edge(clk);
            d_s <= (others => '0'); d_h <= (others => '0'); d_0 <= (others => '0');
        end procedure;

        -- Snapshot, then shift every chain out MSB first (~35 clocks).
        procedure snap is
        begin
            wait until rising_edge(clk);
            latch <= '1';
            wait until rising_edge(clk);
            latch <= '0';
            wait for 1 ns;
            for n in 15 downto 0 loop
                vs(n) := co_s; vh(n) := co_h; v0(n) := co_0;
                shift_en <= '1';
                wait until rising_edge(clk);
                wait for 1 ns;
            end loop;
            shift_en <= '0';
        end procedure;
    begin
        clks(5);
        reset <= '0';
        clks(3);

        -- 1. sticky: a one-clock strobe is held until a latch sees it, then cleared
        pulse1;
        clks(100);                                     -- far longer than HOLD=2
        snap;
        ck(vs(5) = '1', "sticky: strobe bit 5 lost before the latch");
        ck(vs(4) = '0' and vs(6) = '0' and vs(7) = '0', "sticky: other strobe bits lit");
        ck(vs(2) = '0' and vs(10) = '0', "sticky: one-clock pulse on a transparent bit was held");
        snap;
        ck(vs = x"0000", "sticky: not cleared by the latch");

        -- 2. a level is one event: edge captured once, level does not keep it lit
        wait until rising_edge(clk);
        d_s(5) <= '1'; d_s(8) <= '1';
        clks(10);
        snap;
        ck(vs(5) = '1', "level: edge not captured");
        ck(vs(8) = '1', "level: transparent bit did not follow level");
        snap;
        ck(vs(5) = '0', "level: held high re-captured without a new edge");
        ck(vs(8) = '1', "level: transparent bit dropped while still high");
        d_s <= (others => '0');
        clks(2);

        -- 3. hold survives latches (dut_h), expires after HOLD, is not shorter
        snap;                                          -- drain anything pending
        clks(HOLD + 50);
        pulse1;
        snap;                                          -- t ~ 5   : sticky + hold
        ck(vh(5) = '1', "hold: not captured by first latch");
        snap;                                          -- t ~ 45  : sticky gone, hold still on
        ck(vh(5) = '1', "hold: dropped after the first latch cleared the sticky flag");
        ck(vh(2) = '0' and vh(10) = '0', "hold: transparent pulse bits held");
        clks(HOLD);
        snap;                                          -- t > HOLD
        ck(vh(5) = '0', "hold: did not expire after HOLD_CYCLES");

        -- 4. retrigger extends the hold
        pulse1;
        snap;                                          -- clear sticky
        clks(200);
        pulse1;                                        -- reload at t ~ 240
        snap;                                          -- clear sticky
        clks(200);                                     -- t ~ 500 > 300 from the first pulse
        snap;
        ck(vh(5) = '1', "retrigger: second edge did not reload the hold counter");
        clks(HOLD + 50);
        snap;
        ck(vh(5) = '0', "retrigger: did not expire");

        -- 5. an edge on the same clock as latch is delivered by the next latch (dut_0, HOLD=0)
        clks(10);
        wait until rising_edge(clk);
        d_0(5) <= '1'; d_s(5) <= '1'; d_h(5) <= '1';
        latch <= '1';
        wait until rising_edge(clk);
        d_0 <= (others => '0'); d_s <= (others => '0'); d_h <= (others => '0');
        latch <= '0';
        clks(3);
        snap;
        ck(v0(5) = '1', "latch-coincident edge lost (HOLD=0)");
        snap;
        ck(v0(5) = '0', "latch-coincident edge not cleared by the following latch");

        report "PASS: tb_strobe_chain (" & integer'image(checks) & " checks)";
        std.env.stop;
        wait;
    end process;
end architecture sim;
