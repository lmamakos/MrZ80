-- ============================================================================
-- sdram_cdc_fake.vhd - SIMULATION-ONLY model of the exact CDC mechanism
-- under suspicion: MultiComp.sv's clk_sys<->clk_ram request/done
-- synchronizer (MultiComp.sv:260-320), driving a small behavioral stand-in
-- for the real sdram_32r8w controller's CPU-port handshake timing
-- (Components/SDRAM/sdram2.sv), instead of the real (gate-level,
-- altddio_out-based) SDRAM controller, which isn't needed since this
-- testbench targets the CDC/FSM race, not the SDRAM array's own data
-- integrity (already proven correct by testing/sdramtest.asm on real
-- hardware).
--
-- The synchronizer logic below (req_sync/req_seen/ram_req/ram_rnw/
-- ram_addr/ram_din/ram_byte/ram_done, done_sync/done_seen) is a
-- byte-for-byte translation of MultiComp.sv:266-320 -- KEEP IN SYNC with
-- that file if it is ever changed; this is not a sync-checked copy (unlike
-- the sim/*_sim.vhd files) because it is Verilog-to-VHDL, not a
-- language-identical copy, so no automated diff check is possible. Re-read
-- MultiComp.sv:260-320 by hand after any change there and mirror it here.
--
-- Controller timing, state for state as in sdram2.sv: a request is accepted
-- in STATE_IDLE when ack is low (the adapter still holds req high in the
-- cycle after ack, and that must not start a second access). STATE_WAIT,
-- STATE_WAIT1 and STATE_RW1 follow; ack rises after RW1 and stays high while
-- req does. DLY1..DLY4 then keep the controller busy after a write as well as
-- a read. For writes ready pulses with ack; for reads ready/dout come 4
-- cycles later.
--
-- Fake memory content: a 1 MB array indexed by byte address bits 19:0
-- (aliased every 1 MB), initialised to (byte address) mod 256 -- an
-- address-derived ramp, matching the pattern testing/backtoback.asm
-- already uses, so mismatches (a captured byte that does NOT equal the
-- byte address requested, mod 256) are trivially recognisable as
-- "captured a stale/wrong transaction's data". Writes are stored, so code
-- can also be copied into and executed from the fake SDRAM
-- (sim/tb_sdram_perf.vhd); tb_inir_race only reads, so it still sees the
-- ramp.
-- ============================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdram_cdc_fake is
    port(
        clk_sys       : in  std_logic;
        clk_ram       : in  std_logic;

        -- clk_sys-domain interface (matches MicrocomputerZ80CPM's
        -- sdram_addr/din/we/rd/dout/ready ports exactly)
        sdram_we_mux  : in  std_logic;
        sdram_rd_mux  : in  std_logic;
        sdram_addr_mux: in  std_logic_vector(26 downto 0);
        sdram_din_mux : in  std_logic_vector(7 downto 0);
        sdram_ready_mux : out std_logic;
        sdram_dout_mux  : out std_logic_vector(7 downto 0);
        sdram_line_mux  : out std_logic_vector(31 downto 0)     -- the 4 bytes around it
    );
    -- (clk_ram is supplied by the testbench; the real core runs it at
    -- 96.667 MHz with SDRAM_CLK_100 defined in MultiComp.sv.)
end entity sdram_cdc_fake;

architecture sim of sdram_cdc_fake is

    -- ---- clk_ram domain signals (mirrors MultiComp.sv:261-282) ----
    signal req_sync   : std_logic_vector(1 downto 0) := "00";
    signal req_seen   : std_logic := '0';
    signal cpu_req_level : std_logic;

    signal ram_req    : std_logic := '0';
    signal ram_rnw    : std_logic := '1';
    signal ram_byte   : std_logic_vector(7 downto 0) := (others => '0');
    signal ram_done   : std_logic := '0';
    signal ram_line   : std_logic_vector(31 downto 0) := (others => '0');
    signal ram_half2  : std_logic := '0';

    signal ram_addr   : std_logic_vector(26 downto 0) := (others => '0');
    signal ram_din    : std_logic_vector(7 downto 0)  := (others => '0');

    -- ---- fake controller state (clk_ram domain) ----
    signal ctrl_is_read : std_logic := '0';
    signal sdram_cpu_ack   : std_logic := '0';
    signal sdram_cpu_ready : std_logic := '0';
    signal sdram_dout16    : std_logic_vector(15 downto 0) := (others => '0');

    type mem_t is array (0 to 2**20-1) of std_logic_vector(7 downto 0);
    function ramp return mem_t is
        variable m : mem_t;
    begin
        for i in m'range loop
            m(i) := std_logic_vector(to_unsigned(i mod 256, 8));
        end loop;
        return m;
    end function;

    -- ---- back into clk_sys (mirrors MultiComp.sv:311-320) ----
    signal done_sync : std_logic_vector(1 downto 0) := "00";
    signal done_seen : std_logic := '0';

    -- Auto-refresh, as sdram2.sv: when 350 cycles have passed since the last
    -- refresh and the controller is idle, it refreshes (STATE_REFRESH +
    -- IDLE_7..IDLE_1 = 8 cycles) before accepting a request. A request
    -- arriving meanwhile waits, so an access occasionally takes longer.
    constant REFRESH_INTERVAL : integer := 350;

begin

    cpu_req_level <= sdram_we_mux or sdram_rd_mux;

    -- ================= clk_ram domain =================
    process(clk_ram)
    begin
        if rising_edge(clk_ram) then
            req_sync <= req_sync(0) & cpu_req_level;
            req_seen <= req_sync(1);

            if (req_sync(1) = '1') and (req_seen = '0') then
                ram_req  <= '1';
                ram_rnw  <= not sdram_we_mux;
                ram_addr <= sdram_addr_mux;
                ram_din  <= sdram_din_mux;
                -- Uncomment for per-transaction tracing:
                -- report "CDC: new request latched addr=" & to_hstring(sdram_addr_mux) & " rnw=" & std_logic'image(not sdram_we_mux);
            elsif sdram_cpu_ack = '1' then
                ram_req <= '0';
            end if;

            if sdram_cpu_ready = '1' then
                if ram_addr(0) = '1' then
                    ram_byte <= sdram_dout16(15 downto 8);
                else
                    ram_byte <= sdram_dout16(7 downto 0);
                end if;
                ram_done <= not ram_done;
                -- (second half of a line: below)
                -- report "CDC: ready seen ram_addr=" & to_hstring(ram_addr) & " dout16=" & to_hstring(sdram_dout16);
            end if;

            ram_half2 <= sdram_cpu_ready and ram_rnw;
            if (sdram_cpu_ready and ram_rnw) = '1' or ram_half2 = '1' then
                if (ram_addr(1) xor ram_half2) = '1' then
                    ram_line(31 downto 16) <= sdram_dout16;
                else
                    ram_line(15 downto 0) <= sdram_dout16;
                end if;
            end if;
        end if;
    end process;

    -- ---- fake sdram_32r8w CPU-port handshake (clk_ram domain) ----
    process(clk_ram)
        variable mem : mem_t := ramp;
        variable wa  : integer;
        variable second : boolean := false;  -- the burst's other word is due
        -- 0 idle; 1..3 WAIT, WAIT1, RW1; 4..7 DLY1..DLY4; 8..15 refresh
        variable st  : integer range 0 to 15 := 0;
        variable refresh_count : integer range 0 to 1023 := 0;
    begin
        if rising_edge(clk_ram) then
            sdram_cpu_ready <= '0';
            -- a burst of two words, the addressed one first; then nothing valid
            sdram_dout16 <= (others => 'X');
            if second then
                if (wa / 2) mod 2 = 0 then wa := wa + 2; else wa := wa - 2; end if;
                sdram_dout16 <= mem(wa + 1) & mem(wa);
                second := false;
            end if;
            if ram_req = '0' then
                sdram_cpu_ack <= '0';
            end if;
            if refresh_count < 1023 then
                refresh_count := refresh_count + 1;
            end if;

            case st is
                when 0 =>
                    if refresh_count >= REFRESH_INTERVAL then
                        st := 8;
                    elsif ram_req = '1' and sdram_cpu_ack = '0' then
                        ctrl_is_read <= ram_rnw;
                        st := 1;
                    end if;
                when 3 =>
                    sdram_cpu_ack <= '1';
                    if ctrl_is_read = '0' then
                        sdram_cpu_ready <= '1';  -- write completes with ack
                        mem(to_integer(unsigned(ram_addr(19 downto 0)))) := ram_din;
                    end if;
                    st := 4;
                when 7 =>
                    if ctrl_is_read = '1' then
                        sdram_cpu_ready <= '1';
                        wa := to_integer(unsigned(ram_addr(19 downto 1))) * 2;
                        sdram_dout16 <= mem(wa + 1) & mem(wa);
                        second := true;
                    end if;
                    st := 0;
                when 8 =>
                    refresh_count := 0;
                    st := 9;
                when 15 =>
                    st := 0;
                when others =>
                    st := st + 1;
            end case;
        end if;
    end process;

    -- ================= back into clk_sys =================
    process(clk_sys)
    begin
        if rising_edge(clk_sys) then
            done_sync <= done_sync(0) & ram_done;
            done_seen <= done_sync(1);
        end if;
    end process;

    sdram_ready_mux <= done_sync(1) xor done_seen;
    sdram_dout_mux  <= ram_byte;
    sdram_line_mux  <= ram_line;

end architecture sim;
