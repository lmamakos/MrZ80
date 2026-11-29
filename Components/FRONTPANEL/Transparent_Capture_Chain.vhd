-- =====================================================================
-- Transparent_Capture_Chain
--
-- Minimal-footprint PISO shift register for the front-panel LED chain.
-- Identical interface to Universal_Capture_Chain but with no stretching
-- capability at all -- every bit of combined_data is captured
-- transparently. Use this for the bulk of signals (address bus, data
-- bus, register contents, etc.) that don't need pulse stretching, and
-- reserve Universal_Capture_Chain for the few blocks that mix
-- transparent and stretched bits.
--
-- Synthesizes to just TOTAL_WIDTH input registers + TOTAL_WIDTH shift
-- registers + an output mux. No counters, no STRETCH_MASK indexing,
-- no per-bit conditional logic.
--
-- Multiple instances of Transparent_Capture_Chain and
-- Universal_Capture_Chain can be daisy-chained interchangeably via
-- chain_in / chain_out as long as they share the same clk, reset,
-- latch and shift_en signals.
--
-- Handshake (same semantics as Universal_Capture_Chain):
--   * latch = '1'      Snap captured_bits into shift_reg.
--   * shift_en = '1'   Advance shift_reg one bit, importing chain_in
--                      into the low end and exporting the current
--                      MSB (bit TOTAL_WIDTH-1) as chain_out.
-- latch takes priority over shift_en if both are asserted.
--
-- Refresh hold-off (MrZ80, 2026-11): `freeze` (optional, default '0' so
-- existing callers are unchanged) clock-enables the capture stage. While it
-- is '1', captured_bits holds its previous value and ignores combined_data;
-- latch, shift_en and the shift register are unaffected, so an in-progress
-- serial frame continues normally. The integrator uses this to keep the chain
-- from sampling the Z-80 refresh phase (the I:R refresh address on the bus
-- during M1 T3/T4 and HALT retries); see FrontPanel_Subsystem (mode port +4
-- bit 1) and MicrocomputerZ80CPM.vhd.
--
-- Bit order: combined_data's MSB (bit TOTAL_WIDTH-1) is captured and
-- output FIRST, immediately after latch, followed by TOTAL_WIDTH-2,
-- TOTAL_WIDTH-3, ... down to bit 0 last. This lets a source register's
-- bit order correspond directly to physical LED order along the chain
-- (LED 0 = MSB) rather than being bit-reversed, which better matches a
-- left-to-right PCB layout.
-- =====================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity Transparent_Capture_Chain is
    generic (
        TOTAL_WIDTH : integer := 64
    );
    port (
        clk           : in  std_logic;
        reset         : in  std_logic;
        latch         : in  std_logic;
        shift_en      : in  std_logic;
        freeze        : in  std_logic := '0';  -- hold capture stage (see header)
        combined_data : in  std_logic_vector(TOTAL_WIDTH-1 downto 0);
        chain_in      : in  std_logic;
        chain_out     : out std_logic
    );
end entity;

architecture rtl of Transparent_Capture_Chain is
    signal captured_bits : std_logic_vector(TOTAL_WIDTH-1 downto 0);
    signal shift_reg     : std_logic_vector(TOTAL_WIDTH-1 downto 0);
begin

    -- Capture stage: one register per bit, transparent passthrough.
    -- This matches the timing of Universal_Capture_Chain's transparent
    -- path so the two can be safely interleaved in one logical chain.
    -- freeze (default '0', see header) holds the registers' previous value
    -- while asserted: the chain then never samples the source.
    process(clk, reset)
    begin
        if reset = '1' then
            captured_bits <= (others => '0');
        elsif rising_edge(clk) then
            if freeze = '0' then
                captured_bits <= combined_data;
            end if;
        end if;
    end process;

    -- Shift register stage. latch takes priority over shift_en.
    process(clk, reset)
    begin
        if reset = '1' then
            shift_reg <= (others => '0');
        elsif rising_edge(clk) then
            if latch = '1' then
                shift_reg <= captured_bits;
            elsif shift_en = '1' then
                -- Shift left: the MSB (already exported via chain_out)
                -- drops off the top, everything else moves up one
                -- position, and chain_in enters at the bottom.
                shift_reg <= shift_reg(TOTAL_WIDTH-2 downto 0) & chain_in;
            end if;
        end if;
    end process;

    chain_out <= shift_reg(TOTAL_WIDTH-1);

end architecture;
