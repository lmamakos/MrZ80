-- =====================================================================
-- Strobe_Capture_Chain
--
-- Edge-triggered strobe catcher + parallel-in / serial-out (PISO) shift
-- register for the front-panel LED chain. Same interface and handshake
-- as Universal_Capture_Chain / Transparent_Capture_Chain, so instances
-- of all three daisy-chain interchangeably via chain_in / chain_out.
--
-- Universal_Capture_Chain stretches any '1' level it sees. This entity
-- is for NARROW STROBES (a one-clock pulse is enough): it looks for a
-- rising edge on a bit and remembers that the event happened.
--
-- For each bit in combined_data the STROBE_MASK selects between:
--   '0' = transparent  -- captured_bits(i) follows combined_data(i)
--                         through one register, exactly as in the other
--                         two chains.
--   '1' = strobe       -- a 0->1 transition on combined_data(i) is an
--                         event. The event
--                           (a) sets a sticky "seen" flag that stays set
--                               until the next latch has snapshotted it,
--                               so every event is delivered to the
--                               shift register at least once, and
--                           (b) (re)loads a per-bit hold counter with
--                               HOLD_CYCLES, so the bit stays lit for at
--                               least HOLD_CYCLES clocks even though
--                               latch clears the sticky flag (a frame
--                               every ~13 ms would otherwise blank it
--                               long before the eye could see it).
--                         The bit reads '1' while seen = '1' OR the hold
--                         counter is non-zero. A level that stays high
--                         is ONE event (its edge); it does not keep the
--                         bit lit. A new edge while holding reloads the
--                         counter (retrigger).
--
-- Latch interaction: latch snaps the lit state into shift_reg and clears
-- every sticky flag on the same clock edge. An edge sampled on the very
-- same clock as latch is NOT lost: it is too late for that snapshot, so
-- the set wins over the clear and the next latch reports it.
--
-- Refresh hold-off (MrZ80, 2026-11): `freeze` (optional, default '0' so
-- existing callers are unchanged) pauses the edge detection, the sticky set
-- and the hold countdown while asserted; the latch-driven sticky clear and
-- the shift register keep working, so an event already delivered by a frame
-- is never reported twice because of a freeze. A rising edge that arrives
-- while frozen is NOT lost if the line is still high when the freeze
-- releases (prev stayed low, so the edge is detected then); a pulse that
-- starts and ends entirely inside the freeze window is missed. The
-- integrator freezes the chain only during the Z-80 refresh phase (M1
-- T3/T4 and HALT retries), which carries no interrupt edges for the
-- ms-granular sources here -- see doc/SIGNAL-CAPTURES.md.
--
-- Edge detection samples combined_data on clk, so a strobe must be
-- present at one clk rising edge (>= 1 clk wide, synchronous to clk).
-- A strobe that is still high when reset is released counts as an edge.
-- Edge-detect prior-state flops exist only for strobe bits.
--
-- Resource use: if-generate, as in Universal_Capture_Chain; only bits
-- with STROBE_MASK(i) = '1' get a counter, an edge flop and a sticky
-- flop.
--
-- Handshake (identical to the other chains):
--   * latch = '1'      Snap lit state into shift_reg (and clear seen).
--   * shift_en = '1'   Advance shift_reg one bit, importing chain_in
--                      into the low end and exporting the current
--                      MSB (bit TOTAL_WIDTH-1) as chain_out.
-- latch takes priority over shift_en.
--
-- Bit order: MSB (bit TOTAL_WIDTH-1) leaves first, bit 0 last, as in
-- Transparent_Capture_Chain.
--
-- HOLD_CYCLES: default 1_000_000 = 20 ms @ 50 MHz. Set it to
-- (minimum time in s) x (clk Hz). 0 is legal: no hold, the bit is lit
-- only by the sticky flag (one latch).
--
-- STROBE_MASK is unconstrained and handled exactly as STRETCH_MASK in
-- Universal_Capture_Chain: re-based into (TOTAL_WIDTH-1 downto 0) by
-- position, so the leftmost character of a literal is the mask for the
-- MSB however the caller declared it. Length is asserted at elaboration.
-- =====================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity Strobe_Capture_Chain is
    generic (
        TOTAL_WIDTH : integer := 64;
        HOLD_CYCLES : integer := 1000000; -- Default 20 ms @ 50 MHz
        -- Mask: '1' = rising-edge strobe capture for that bit index,
        -- '0' = transparent. No default: the caller must say which bits
        -- are strobes. Must be exactly TOTAL_WIDTH bits wide.
        STROBE_MASK : std_logic_vector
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

architecture rtl of Strobe_Capture_Chain is
    -- STROBE_MASK re-based to (TOTAL_WIDTH-1 downto 0), MSB first. Always
    -- index this, never the generic.
    constant MASK_N      : std_logic_vector(TOTAL_WIDTH-1 downto 0) := STROBE_MASK;
    signal shift_reg     : std_logic_vector(TOTAL_WIDTH-1 downto 0);
    signal captured_bits : std_logic_vector(TOTAL_WIDTH-1 downto 0);

begin

    assert STROBE_MASK'length = TOTAL_WIDTH
        report "Strobe_Capture_Chain: STROBE_MASK width must equal TOTAL_WIDTH"
        severity failure;

    assert HOLD_CYCLES >= 0
        report "Strobe_Capture_Chain: HOLD_CYCLES must not be negative"
        severity failure;

    gen_capture : for i in 0 to TOTAL_WIDTH-1 generate

        -- Strobe bit: edge detect, sticky seen flag, hold counter.
        gen_strobe : if MASK_N(i) = '1' generate
            signal prev       : std_logic := '0';
            signal seen       : std_logic := '0';
            signal hold_count : integer range 0 to HOLD_CYCLES := 0;
            signal edge_det   : std_logic;
        begin
            edge_det <= combined_data(i) and not prev;

            -- Lit state seen by the snapshot (same value the latch sees
            -- on the clock edge, before seen is cleared by that latch).
            captured_bits(i) <= '1' when (seen = '1' or hold_count > 0) else '0';

            process(clk, reset)
            begin
                if reset = '1' then
                    prev       <= '0';
                    seen       <= '0';
                    hold_count <= 0;
                elsif rising_edge(clk) then
                    -- The sticky clear on latch stays active even while
                    -- frozen, so an event already delivered to a frame's
                    -- snapshot is never reported twice because of a freeze.
                    if latch = '1' then
                        seen <= '0';
                    end if;
                    if freeze = '0' then
                        prev <= combined_data(i);

                        if edge_det = '1' then
                            -- Set wins over a same-clock latch clear.
                            seen       <= '1';
                            hold_count <= HOLD_CYCLES;
                        elsif hold_count > 0 then
                            hold_count <= hold_count - 1;
                        end if;
                    end if;
                end if;
            end process;
        end generate gen_strobe;

        -- Transparent bit: one register, matching the other chains.
        gen_transparent : if MASK_N(i) = '0' generate
            signal q : std_logic;
        begin
            process(clk, reset)
            begin
                if reset = '1' then
                    q <= '0';
                elsif rising_edge(clk) then
                    if freeze = '0' then
                        q <= combined_data(i);
                    end if;
                end if;
            end process;
            captured_bits(i) <= q;
        end generate gen_transparent;

    end generate gen_capture;

    ---------------------------------------------------------------------
    -- Shift register. latch takes priority over shift_en.
    ---------------------------------------------------------------------
    process(clk, reset)
    begin
        if reset = '1' then
            shift_reg <= (others => '0');
        elsif rising_edge(clk) then
            if latch = '1' then
                shift_reg <= captured_bits;
            elsif shift_en = '1' then
                shift_reg <= shift_reg(TOTAL_WIDTH-2 downto 0) & chain_in;
            end if;
        end if;
    end process;

    chain_out <= shift_reg(TOTAL_WIDTH-1);

end architecture;
