-- =====================================================================
-- FrontPanel_Subsystem
--
-- Top level of the front-panel LED subsystem. Owns the Z-80 I/O port
-- decoder, the dual-port LED-state RAMs (colour, chain-bit mapping,
-- framebuffer), and the WS2812/SK6812 PHY that shifts the final pixel
-- data out on a single GPIO pin.
--
-- Duty-cycle display (R-FP-duty, 2026-12): the capture chain is no
-- longer sampled once per LED frame. FP_Duty_Sampler shifts it out
-- continuously (one pass every CHAIN_BITS+2 clk plus jitter, ~130 kHz
-- for the shipped 384-bit chain) and counts, per chain position, how
-- many passes of the current window saw a '1'. Every refresh_tick
-- closes a window; the renderer (the Master Controller below) then
-- turns each LED's mapped duty cycle into a light level through the
-- selected LAMP MODEL and blends the LED's OFF and ON colours by it:
--
--     colour = (ON * L + OFF * (256 - L)) / 256 * brightness / 256
--
-- with L in 0..256. Lamp models (mode register +4 bits 3:2, or forced by
-- the osd_lamp input):
--   00 snapshot      L = 256 * (bit in the window's last pass): the
--                    instant on/off behaviour of earlier builds.
--   01 LED (reset)   L = 256 * duty: what an LED wired straight to the
--                    signal looks like, as the eye averages its light.
--   10 incandescent  a per-LED thermal state T follows the duty with a
--                    first-order lag, faster heating (K_UP) than cooling
--                    (K_DN); L = 256 * (T)^2, so a lamp at low power
--                    barely glows.
--   11              reserved, behaves as LED.
-- Framebuffer mode feeds duty 0 or 100% through the same model, and takes
-- each LED's ON/OFF colours from its own colour map instead of a profile's.
--
-- Clocking: a single clk (frequency = SYS_CLK Hz) clocks everything.
-- The PHY bit-time constants are derived from SYS_CLK so the WS2812
-- 1.25 us bit period is preserved regardless of clock frequency.
--
-- Colour storage/interface: colours are stored in FP_RAM_Store, and
-- streamed in/out over the +3 port, in plain R,G,B byte order. The
-- WS2812/SK6812 wire protocol actually wants G,R,B order; that
-- reorder happens only right before the PHY (see SCALE_BRIGHT below),
-- so software never has to deal with the LEDs' GRB quirk.
--
-- Profiles: there are 8 profiles (selected through port +7). Each
-- holds, for every physical LED, an ON colour, an OFF colour and the
-- capture-chain bit index that drives it (the "map"). Brightness (+0),
-- mode (+4), the framebuffer (+6) and the framebuffer's colour map are
-- global, not per-profile. While mode bit 0 is 1, +3 writes that colour
-- map; otherwise the Z-80 modifies the active profile's colours through
-- +3 (and its map, in either mode, through +5). Profile changes stay in that profile when another one is selected, and are
-- discarded by the next reset (see below).
--
-- Capture chain length: CHAIN_BITS (1..1024, default 256) is the total
-- number of bits in the capture chain. Only NUM_LEDS (256) LEDs exist,
-- so a profile's per-LED map selects which of the CHAIN_BITS chain bits
-- each LED displays; different profiles can show different parts of a
-- chain longer than the LED string. A map value >= CHAIN_BITS shows the
-- LED's OFF colour. Chain position 0 is the first bit shifted out of the
-- chain. The framebuffer mode (+4 bit 0 = 1) is still one bit per LED
-- (max NUM_LEDS).
--
-- A map entry is stored in ceil(log2(CHAIN_BITS+1)) bits (8..11): wide
-- enough to hold every valid index AND the smallest beyond-chain value
-- CHAIN_BITS itself, so the "map >= CHAIN_BITS shows OFF" rule survives
-- the RAM. Port +5 carries the low 8 bits; the Z-80 reaches bits 9:8
-- through port +1 (see the register map; port-written maps top out at
-- 1023, file maps saturate at the entry width instead of truncating).
--
-- OSD override: the osd_profile input can force the displayed profile
-- independently of the Z-80 (see its port comment); the Z-80's own
-- selection (+7) and its colour/map edits are unaffected.  Picking a
-- profile there also switches framebuffer mode off (+4 bit 0), so the
-- operator can get the signal display back from a program that left the
-- panel in bitmap mode.
--
-- Profile file: a file chosen from the MiSTer OSD (see the fp_dl_*
-- ports) holds the initial content of all 8 profiles; its format is
-- documented in README.md (16-byte header "FPPF" ... then 8 x 256
-- records of 8 bytes: map lo, map hi, onR, onG, onB, offR, offG, offB). A file
-- with a bad header or wrong length is ignored. With no valid file,
-- every profile is initialised to the defaults (identity map, red ON,
-- dim blue OFF). profile_loaded is sticky across Z-80 resets and is
-- cleared only by the profile_clear pulse (hard reset) or by the start
-- of another download.
--
-- Reset behaviour: FP_RAM_Store re-initializes color_ram/map_ram/
-- fb_ram (all 8 profiles, from the profile file or the defaults;
-- framebuffer all off, its colour map yellow ON / black OFF) every time reset is asserted, not just
-- once at FPGA power-up, so the front panel comes up in a reproducible
-- state after every Z-80 reset, with profile 0 selected. This takes
-- ~2050 clk cycles; the Master Controller (see IDLE state below) waits
-- for it to finish before starting the first refresh.
--
-- I/O register map (8 consecutive ports, aligned on a multiple-of-8
-- boundary, decoded relative to the io_cs chip-select input that the
-- external decoder drives):
--   +0   R/W  global brightness (0..255, 8-bit linear scale applied to
--              every channel of the LED's blended OFF..ON colour; see
--              SCALE_BRIGHT below).
--   +1   R/W  write: "map high" -- bits 1:0 are map bits 9:8 for
--              subsequent +5 writes (sticky; reset to 0; a combination
--              wider than the map entry saturates to all-ones, which
--              shows OFF). read: map bits 9:8 of the entry at
--              global_ptr (read it BEFORE the +5 read, which advances
--              the pointer). Replaces the old, inert fade-rate register.
--   +2   R/W  global pointer (LED index for +3, +5, +6)
--   +3   W    colour stream: 6 bytes per LED (on-R, on-G, on-B,
--                    off-R, off-G, off-B); auto-advances pointer. Goes to
--                    the framebuffer colour map if +4 bit 0 is 1, else
--                    to the active profile.
--   +4   R/W  mode register (bit 0: 0 = mirror chain, 1 = framebuffer;
--              bit 1: refresh hold-off, resets to 1 -- while rfsh_n is
--              low the external capture chain's capture registers are
--              frozen (capture_freeze), so no sample is taken of the
--              Z-80 refresh phase; see rfsh_n; bits 3:2: lamp model,
--              resets to 01 = LED -- see above. Reset value 0x06.
--              Bits 7:4 read 0.)
--   +5   R/W  mapping table entry at global_ptr (read or write
--              auto-advances the pointer).
--   +6   R/W  framebuffer bit at global_ptr (read or write
--              auto-advances the pointer).
--   +7   R/W  active profile number (low 3 bits; reads back 0..7; resets
--              to 0). Selects which profile's colours/map +3/+5 access
--              and (latched at the start of each refresh frame) which
--              profile drives the LEDs.
--
-- The pointer auto-advance on +3/+5/+6 wraps at NUM_LEDS back to 0
-- (rather than growing past it), so streaming exactly NUM_LEDS (or an
-- exact multiple of NUM_LEDS) accesses through any of those ports is
-- always well-defined and lands back at LED 0.
--
-- This module looks only at the low 3 bits of addr to pick a register
-- within the 8-port window. The integrator decides where the window
-- lives in the Z-80 I/O space via io_cs (same pattern as the MMU's I/O
-- decoder).
-- =====================================================================

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity FrontPanel_Subsystem is
    generic (
        NUM_LEDS   : integer := 256;
        CHAIN_BITS : integer range 1 to 1024 := 256;  -- capture chain length
        SYS_CLK    : integer := 50000000; -- 50MHz default
        -- Incandescent lamp model: per frame, the thermal state moves
        -- 1/2**K_UP of the way toward a higher target and 1/2**K_DN
        -- toward a lower one. At 75 Hz, K_UP = 1 reaches 90% light in
        -- ~60 ms and K_DN = 3 drops to 10% in ~115 ms.
        K_UP       : integer range 0 to 7 := 1;
        K_DN       : integer range 0 to 7 := 3;
        -- Sampler: idle clocks of random jitter between passes
        -- (0..2**JITTER_BITS-1); see FP_Duty_Sampler.
        JITTER_BITS : integer range 0 to 4 := 2
    );
    port (
        clk          : in  std_logic;
        reset        : in  std_logic;
        -- ~75 Hz pulse: closes the current duty-cycle window and starts
        -- an LED frame showing it. The window is at most 4095 sampler
        -- passes long (~31 ms for a 384-bit chain); keep the tick faster.
        refresh_tick : in  std_logic;

        -- Z80 bus refresh phase, active low (T80 RFSH_n: low during M1
        -- T3/T4 and HALT retries -- the cycles where the address bus
        -- carries the refresh address I:R). This is NOT the LED
        -- refresh_tick above. With mode register +4 bit 1 set (the reset
        -- default), an active phase drives capture_freeze so the external
        -- capture chain pauses its sampling; tie high (default) to
        -- disable the feature entirely.
        rfsh_n       : in  std_logic := '1';

        -- Z80 Bus Interface. io_cs is asserted by the external I/O
        -- decoder when an I/O cycle targets this block's 8-port
        -- window; this module then uses addr(2 downto 0) as the
        -- in-window offset.
        iorq_n       : in  std_logic;
        wr_n         : in  std_logic;
        rd_n         : in  std_logic;
        io_cs        : in  std_logic;
        addr         : in  std_logic_vector(7 downto 0);
        din          : in  std_logic_vector(7 downto 0);
        dout         : out std_logic_vector(7 downto 0);

        -- PISO capture-chain interface (to every chain segment), driven
        -- continuously by FP_Duty_Sampler.
        latch        : out std_logic;
        shift_en     : out std_logic;
        chain_in     : in  std_logic;
        -- Refresh hold-off (see rfsh_n and mode +4 bit 1): drives the
        -- `freeze` input of every external capture-chain segment. While
        -- high, the segments' capture registers hold their previous value,
        -- so a frame latch can never sample refresh-phase bus state.
        capture_freeze : out std_logic;

        -- Profile file download (from the MiSTer OSD "FC5" file).
        -- fp_dl_active is high for the whole download; fp_dl_we pulses
        -- for each byte, with the byte on fp_dl_data (same cycle).
        -- These are independent of `reset` (the core is held in reset
        -- while a download runs).
        fp_dl_active : in  std_logic := '0';
        fp_dl_we     : in  std_logic := '0';
        fp_dl_data   : in  std_logic_vector(7 downto 0) := (others => '0');
        -- One-clk pulse on a hard reset: forget the loaded profile file
        -- (revert to the built-in defaults). Not part of `reset`, so an
        -- ordinary Z-80 reset keeps the loaded profiles.
        profile_clear : in std_logic := '0';

        -- OSD profile override. Values 0..7 force that profile onto the
        -- LEDs; any value with bit 3 set ("1xxx", default) means "no
        -- override": the Z-80's port +7 selection is displayed. A change to
        -- a forced value clears mode bit 0 once (+4 reads it back; software
        -- may set it again). Sampled
        -- once per refresh frame, so changing it on the fly never stalls
        -- or resets anything (at worst one frame is shown with the old
        -- profile). It does not alter port +7 or where Z-80 colour/map
        -- writes land (those always use the Z-80's own selection).
        osd_profile  : in  std_logic_vector(3 downto 0) := "1111";

        -- OSD lamp-model override. "0mm" forces lamp model mm (00
        -- snapshot, 01 LED, 10 incandescent); "1xx" (default) means no
        -- override: mode register +4 bits 3:2 select. Sampled once per
        -- frame; +4 still reads back what the Z-80 wrote.
        osd_lamp     : in  std_logic_vector(2 downto 0) := "100";

        -- Physical LED Output (WS2812/SK6812 single-wire)
        led_serial   : out std_logic;

        -- Indicators of the video title line: 16 more lamps, each showing
        -- the light level of one chain position through the frame's lamp
        -- model. Independent of profiles, colours, brightness and the
        -- framebuffer. ind_cs selects their registers, a second 8-port
        -- window: +0 indicator number, +1 position bits 7:0, +2 position
        -- bits 9:8 (a write moves on to the next indicator).
        -- ind_level (0..255) and ind_used (position inside the chain)
        -- follow ind_sel by one clk.
        ind_cs       : in  std_logic := '0';
        ind_sel      : in  std_logic_vector(3 downto 0) := "0000";
        ind_level    : out std_logic_vector(7 downto 0);
        ind_used     : out std_logic
    );
end entity;

architecture rtl of FrontPanel_Subsystem is
    -- Width of a map entry: bits that store every valid chain index AND
    -- the smallest beyond-chain sentinel (CHAIN_BITS itself) --
    -- ceil(log2(n+1)): 8 bits for chains up to 255, 9 up to 511, 10 up
    -- to 1023, 11 for 1024. A width that merely covers indices 0..n-1
    -- (as this function once did: <=256 -> 8, <=512 -> 9) cannot store
    -- the sentinel: the write path truncated it onto valid low bits
    -- (map 513 -> bit 1 on a 512-bit chain), so "beyond the chain shows
    -- OFF" silently aliased to a live chain bit.
    function map_width(n : integer) return integer is
    begin
        if n <= 255 then return 8;
        elsif n <= 511 then return 9;
        elsif n <= 1023 then return 10;
        else return 11;
        end if;
    end function;
    constant MAP_W : integer := map_width(CHAIN_BITS);

    -- Saturating pack of a port-constructed map value into the entry
    -- width: any value above the largest representable clamps to
    -- all-ones, which map_width guarantees is >= CHAIN_BITS and
    -- therefore shows OFF -- instead of wrapping onto a valid bit.
    function map_sat(m : unsigned(9 downto 0)) return unsigned is
        variable r : unsigned(MAP_W-1 downto 0);
    begin
        if resize(m, 11) > to_unsigned(2**MAP_W - 1, 11) then
            r := (others => '1');
        else
            r := resize(m, MAP_W);
        end if;
        return r;
    end function;

    -- -----------------------------------------------------------------
    -- PHY timing constants derived from SYS_CLK. WS2812/SK6812 use a
    -- 1.25 us bit period (800 kHz); within each bit period the line is
    -- held high for either ~340 ns (T0H, encodes a '0') or ~700 ns
    -- (T1H, encodes a '1') and low for the remainder. Rounding to the
    -- nearest integer count of clk cycles is more than precise enough
    -- for the WS2812's >150 ns timing tolerance.
    -- -----------------------------------------------------------------
    constant T_BIT : integer := SYS_CLK / 800000;   -- ~1.25 us
    constant T_T0H : integer := SYS_CLK / 2941176;  -- ~340 ns
    constant T_T1H : integer := SYS_CLK / 1428571;  -- ~700 ns

    -- I/O Streaming Registers
    signal global_ptr    : unsigned(7 downto 0) := (others => '0');
    -- Wraps global_ptr's auto-increment at NUM_LEDS instead of letting
    -- it grow up to 255: without this, streaming exactly NUM_LEDS (or
    -- more) accesses through +3/+5/+6 would push global_ptr past the
    -- RAMs' valid 0..NUM_LEDS-1 index range -- undefined in synthesis
    -- (address truncation behaviour depends on how many bits Quartus
    -- actually implements) and a hard simulation failure under GHDL
    -- (out-of-bounds array index). Wrapping here keeps pointer
    -- behaviour well-defined and reproducible in both worlds.
    signal global_ptr_next : unsigned(7 downto 0);
    signal sub_ptr       : integer range 0 to 5 := 0;
    signal global_bright : unsigned(7 downto 0) := x"80";
    signal map_hi_wr     : unsigned(1 downto 0) := (others => '0');
    signal map_wr10      : unsigned(9 downto 0);
    signal dout_map_pad  : unsigned(9 downto 0);
    -- +4 mode register: bit 0 = mirror chain / framebuffer; bit 1 =
    -- refresh hold-off (freeze the capture chain while rfsh_n is low);
    -- bits 3:2 = lamp model. Resets to "0110": mirror chain, hold-off
    -- enabled, LED lamp model.
    signal mode_reg      : std_logic_vector(3 downto 0) := "0110";
    -- Profile selected by the Z-80 (port +7) and the profile latched
    -- for the refresh frame currently being sent to the LEDs.
    signal profile_sel   : unsigned(2 downto 0) := (others => '0');
    signal osd_profile_d : std_logic_vector(3 downto 0) := "1111";
    signal ctrl_profile  : unsigned(2 downto 0) := (others => '0');
    -- Mode bit 0 latched for the frame, and the colour pair it selects.
    signal ctrl_fb       : std_logic := '0';
    signal r_fbcol_b     : std_logic_vector(47 downto 0);
    signal led_col       : std_logic_vector(47 downto 0);
    signal color_buf     : std_logic_vector(47 downto 0);

    -- Edge detection for the Z-80 bus strobes. `clk` runs far faster
    -- than the (divided-down) Z-80 clock, so io_cs/iorq_n/wr_n/rd_n
    -- are level signals that stay asserted for several `clk` edges per
    -- Z-80 bus cycle. Side effects (pointer auto-increment, colour-
    -- stream byte collection, register writes) must fire exactly once
    -- per access, so they are gated on one-shot pulses derived here
    -- rather than on the raw signal levels.
    signal write_active, write_active_d : std_logic := '0';
    signal read_active,  read_active_d  : std_logic := '0';
    signal wr_pulse, rd_done_pulse       : std_logic;

    -- RAM Wrapper Interface
    signal we_col, we_map, we_fb : std_logic := '0';
    -- Deferred write-side pointer increment (see the write-path case
    -- statement below for why this can't just do
    -- "global_ptr <= global_ptr_next" directly).
    signal pending_incr : std_logic := '0';
    signal dout_map : unsigned(MAP_W-1 downto 0);
    signal dout_fb  : std_logic;
    signal ctrl_idx : unsigned(7 downto 0) := (others => '0');
    signal r_col_b  : std_logic_vector(47 downto 0);
    signal r_map_b  : unsigned(MAP_W-1 downto 0);
    signal r_fb_b   : std_logic;
    -- '0' while FP_RAM_Store's post-reset RAM initialization sequence
    -- is still running; the Master Controller waits for this before
    -- starting the first refresh (see IDLE state below).
    signal ram_init_done : std_logic;

    -- Profile file download state (see download process below).
    signal profile_loaded : std_logic := '0';
    signal dl_active_d    : std_logic := '0';
    signal dl_cnt         : integer range 0 to 16 := 0;   -- header bytes seen (saturates at 16)
    signal dl_k           : integer range 0 to 7 := 0;    -- byte within the 8-byte record
    signal dl_entry       : integer range 0 to 2048 := 0; -- records completed
    signal dl_shift       : std_logic_vector(55 downto 0) := (others => '0');
    signal dl_hdr_ok      : std_logic := '1';
    signal dl_over        : std_logic := '0';
    signal pri_we         : std_logic := '0';
    signal pri_addr       : unsigned(10 downto 0) := (others => '0');
    signal pri_data       : std_logic_vector(63 downto 0) := (others => '0');

    -- Master Controller (renderer) State Machine
    type state_t is (IDLE, DIVIDE, FETCH_MEM, WAIT_MEM, WAIT_MEM2, ACC_WAIT,
                     ACC_WAIT2, DUTY, LAMP, CURVE_WAIT, LEVEL, IND_STORE, MIX,
                     SCALE_BRIGHT, SEND_PHY);
    signal state : state_t := IDLE;

    -- Duty sampler interface (see FP_Duty_Sampler).
    constant ACC_W : integer := 12;
    signal frame_go    : std_logic;
    signal n_passes    : unsigned(ACC_W-1 downto 0);
    signal acc_idx     : unsigned(9 downto 0) := (others => '0');
    signal acc_count   : unsigned(ACC_W-1 downto 0);
    signal acc_last    : std_logic;

    -- Per-frame reciprocal of the window's pass count:
    -- recip = ceil(2**20 / n), so duty L = (count * recip) >> 12 is
    -- exactly 256 when count = n (n < 4096) and exactly 0 when count = 0.
    signal recip       : unsigned(20 downto 0) := (others => '0');
    signal div_n       : unsigned(ACC_W-1 downto 0) := (others => '0');
    signal div_num     : unsigned(20 downto 0) := (others => '0');
    signal div_rem     : unsigned(ACC_W downto 0) := (others => '0');
    signal div_i       : integer range 0 to 21 := 0;

    -- Lamp model selected for the current frame, and per-LED state.
    signal ctrl_model  : std_logic_vector(1 downto 0) := "01";
    signal beyond      : std_logic := '0';   -- map points past the chain
    signal duty_prod   : unsigned(ACC_W+21-1 downto 0) := (others => '0');
    signal tgt_l       : unsigned(8 downto 0) := (others => '0');  -- 0..256
    signal lvl         : unsigned(8 downto 0) := (others => '0');  -- 0..256
    -- Incandescent thermal state, one 16-bit word per physical LED.
    -- lamp_valid = '0' until the first complete frame after reset: that
    -- frame loads every lamp with its target instead of filtering
    -- whatever the RAM held.
    -- (0..255 the LEDs, from 256 the indicators)
    type lamp_mem_t is array (0 to 511) of unsigned(15 downto 0);
    signal lamp_ram    : lamp_mem_t;
    attribute ramstyle : string;
    attribute ramstyle of lamp_ram : signal is "M10K";
    signal lamp_q      : unsigned(15 downto 0);
    signal lamp_we     : std_logic := '0';
    signal lamp_wd     : unsigned(15 downto 0) := (others => '0');
    signal lamp_valid  : std_logic := '0';
    -- Incandescent light curve: L = round(256 * (T/255)^2), 0 -> 0 and
    -- 255 -> 256 exactly (so a lamp settles on exactly its ON/OFF colour).
    type curve_t is array (0 to 255) of unsigned(8 downto 0);
    function mk_curve return curve_t is
        variable c : curve_t;
    begin
        for i in 0 to 255 loop
            c(i) := to_unsigned((i * i * 256 + 32512) / 65025, 9);
        end loop;
        return c;
    end function;
    constant CURVE    : curve_t := mk_curve;
    signal curve_addr : unsigned(7 downto 0) := (others => '0');
    signal curve_q    : unsigned(8 downto 0) := (others => '0');

    -- Indicators: the chain position each shows and its level. At first, 0..7 are the
    -- first eight positions, bit 7 leftmost; 11..8, left to right, the cache's read hits,
    -- read misses, write hits and write misses (300..303); 12..15 nothing.
    type ind_map_t is array (0 to 15) of unsigned(9 downto 0);
    constant IND_MAP_INIT : ind_map_t := (
        "0000000111", "0000000110", "0000000101", "0000000100", "0000000011", "0000000010", "0000000001", "0000000000",
        "0100101111", "0100101110", "0100101101", "0100101100",
        others => (others => '1'));
    signal ind_map     : ind_map_t := IND_MAP_INIT;
    type ind_lvl_t is array (0 to 15) of unsigned(7 downto 0);
    signal ind_lvl     : ind_lvl_t := (others => (others => '0'));
    signal ind_ptr     : unsigned(3 downto 0) := (others => '0');
    signal ind_wr, ind_wr_d : std_logic := '0';
    signal ind_phase   : std_logic := '0';   -- the renderer is at the indicators
    signal lamp_addr   : unsigned(8 downto 0);

    -- Blended colour, per channel ON*L + OFF*(256-L) (16 bits each,
    -- R,G,B order); brightness-scaled and reordered in SCALE_BRIGHT.
    signal mix_r, mix_g, mix_b : unsigned(15 downto 0) := (others => '0');

    -- Final G,R,B value latched into the PHY shift register -- already
    -- brightness-scaled and byte-reordered by SCALE_BRIGHT.
    signal final_rgb : std_logic_vector(23 downto 0) := (others => '0');

    -- PHY Signals
    signal phy_start, phy_busy : std_logic := '0';
    -- One-word holding register between the master FSM and the shift
    -- register. phy_start copies final_rgb into phy_next and sets
    -- phy_pend; the PHY clears phy_pend when it moves phy_next into
    -- phy_shift. The FSM hands over a word only while phy_pend = '0',
    -- so the next LED's word is already waiting when the current one
    -- ends and the PHY goes straight from one LED's last bit into the
    -- next LED's first bit, with no idle clocks between them.
    signal phy_pend    : std_logic := '0';
    signal phy_next    : std_logic_vector(23 downto 0) := (others => '0');
    signal phy_timer   : integer range 0 to T_BIT := 0;
    signal phy_bit_idx : integer range 0 to 23 := 23;
    signal phy_shift   : std_logic_vector(23 downto 0);

begin
    -- 1. RAM Store Instance
    U_RAM : entity work.FP_RAM_Store
        generic map (NUM_LEDS => NUM_LEDS, MAP_W => MAP_W)
        port map (
            clk => clk,
            reset => reset,
            init_done => ram_init_done,
            profile_loaded => profile_loaded,
            pri_we => pri_we, pri_addr => pri_addr, pri_data => pri_data,
            profile_a => profile_sel,
            addr_a => global_ptr,
            fb_sel => mode_reg(0),
            we_color => we_col, we_map => we_map, we_fb => we_fb,
            din_color => color_buf, din_map => map_sat(map_wr10), din_fb => din(0),
            dout_map => dout_map, dout_fb => dout_fb,
            profile_b => ctrl_profile,
            addr_b => ctrl_idx,
            dout_color_b => r_col_b, dout_fb_color_b => r_fbcol_b,
            dout_map_b => r_map_b, dout_fb_b => r_fb_b
        );

    -- 1b. Continuous duty-cycle sampler: owns the chain handshake.
    U_DUTY : entity work.FP_Duty_Sampler
        generic map (CHAIN_BITS => CHAIN_BITS, ACC_W => ACC_W,
                     JITTER_BITS => JITTER_BITS)
        port map (
            clk => clk, reset => reset, refresh_tick => refresh_tick,
            latch => latch, shift_en => shift_en, chain_in => chain_in,
            frame_go => frame_go, n_passes => n_passes,
            rd_idx => acc_idx, rd_count => acc_count, rd_last => acc_last
        );

    -- 1c. Lamp state RAM (read at ctrl_idx, written back in LAMP) and the
    -- registered light-curve ROM.
    process(clk)
    begin
        if rising_edge(clk) then
            if lamp_we = '1' then
                lamp_ram(to_integer(lamp_addr)) <= lamp_wd;
            end if;
            lamp_q  <= lamp_ram(to_integer(lamp_addr));
            curve_q <= CURVE(to_integer(curve_addr));
        end if;
    end process;

    -- Bus-cycle-active levels, sampled combinationally every clk edge.
    write_active <= '1' when (io_cs = '1' and iorq_n = '0' and wr_n = '0') else '0';
    lamp_addr <= ind_phase & ctrl_idx;

    -- Indicator registers and read-out.
    ind_wr <= '1' when (ind_cs = '1' and iorq_n = '0' and wr_n = '0') else '0';
    process(clk, reset)
    begin
        if reset = '1' then
            ind_map  <= IND_MAP_INIT;
            ind_ptr  <= (others => '0');
            ind_wr_d <= '0';
        elsif rising_edge(clk) then
            ind_wr_d <= ind_wr;
            if ind_wr = '1' and ind_wr_d = '0' then
                case addr(2 downto 0) is
                    when "000" => ind_ptr <= unsigned(din(3 downto 0));
                    when "001" => ind_map(to_integer(ind_ptr))(7 downto 0) <= unsigned(din);
                    when "010" =>
                        ind_map(to_integer(ind_ptr))(9 downto 8) <= unsigned(din(1 downto 0));
                        ind_ptr <= ind_ptr + 1;
                    when others => null;
                end case;
            end if;
        end if;
    end process;
    process(clk)
    begin
        if rising_edge(clk) then
            ind_level <= std_logic_vector(ind_lvl(to_integer(unsigned(ind_sel))));
            if ind_map(to_integer(unsigned(ind_sel))) < CHAIN_BITS then
                ind_used <= '1';
            else
                ind_used <= '0';
            end if;
        end if;
    end process;

    read_active  <= '1' when (io_cs = '1' and iorq_n = '0' and rd_n = '0') else '0';

    -- Map entry being written through +5: {map_hi_wr, din}, saturated to
    -- the entry width at the RAM (see map_sat; beyond-chain values stay
    -- beyond-chain instead of wrapping). Map entry read back as 10 bits
    -- (zero padded; an entry saturated above 1023 reports 1023).
    map_wr10     <= map_hi_wr & unsigned(din);
    dout_map_pad <= (others => '1') when resize(dout_map, 16) > to_unsigned(1023, 16)
                   else resize(dout_map, 10);

    -- global_ptr's auto-increment target, wrapped at NUM_LEDS (see
    -- signal declaration above for why).
    global_ptr_next <= (others => '0') when global_ptr = NUM_LEDS-1 else global_ptr + 1;

    -- One-cycle-delayed copies used for edge detection below.
    process(clk, reset)
    begin
        if reset = '1' then
            write_active_d <= '0';
            read_active_d  <= '0';
        elsif rising_edge(clk) then
            write_active_d <= write_active;
            read_active_d  <= read_active;
        end if;
    end process;

    -- wr_pulse: one clk-wide pulse at the START of a write cycle (din
    -- is already stable by then, so side effects can commit safely).
    -- rd_done_pulse: one clk-wide pulse at the END of a read cycle
    -- (deferring the pointer bump until after the CPU has sampled dout
    -- avoids advancing the RAM read address mid-cycle).
    wr_pulse      <= '1' when (write_active = '1' and write_active_d = '0') else '0';
    rd_done_pulse <= '1' when (read_active = '0' and read_active_d = '1') else '0';

    -- Refresh hold-off (see rfsh_n and mode +4 bit 1): while the CPU is in
    -- its refresh phase (rfsh_n low, address bus carries I:R) and the
    -- enable bit is set (default on), freeze the external capture chain so
    -- its capture registers hold the last valid bus state. Purely
    -- combinational off two registers; the segments gate synchronously.
    capture_freeze <= mode_reg(1) and not rfsh_n;

    led_col <= r_fbcol_b when ctrl_fb = '1' else r_col_b;

    -- 2. Z80 I/O Streaming Port Decoder
    --
    -- NOTE: clk runs far faster than the (divided-down) Z-80 clock, so
    -- io_cs/iorq_n/wr_n/rd_n stay asserted for several clk edges per
    -- Z-80 bus cycle. All side effects below are gated on wr_pulse /
    -- rd_done_pulse (single-cycle strobes, see above) rather than on
    -- the raw signal levels, so each Z-80 access takes effect exactly
    -- once -- an earlier revision that gated directly on the levels
    -- caused every write and every pointer auto-increment to fire
    -- multiple times per access.
    process(clk, reset)
    begin
        if reset = '1' then
            global_ptr <= (others => '0');
            sub_ptr <= 0;
            global_bright <= x"40"; -- need to revisit this with real hardware
            map_hi_wr <= (others => '0');
            mode_reg <= "0110";
            profile_sel <= (others => '0');
            osd_profile_d <= "1111";
            color_buf <= (others => '0');
            we_col <= '0';
            we_map <= '0';
            we_fb <= '0';
            pending_incr <= '0';
            dout <= (others => '0');
        elsif rising_edge(clk) then
            we_col <= '0'; we_map <= '0'; we_fb <= '0';

            -- Always-defined dout default: outside of an I/O read cycle
            -- we drive zero so the bus consumer never sees stale data.
            dout <= x"00";

            -- Apply a pointer increment requested by a write on the
            -- *previous* cycle (see "pending_incr" below for why this
            -- has to be deferred by one cycle rather than happening
            -- in the same case statement that raises we_col/we_map/
            -- we_fb).
            pending_incr <= '0';
            if pending_incr = '1' then
                global_ptr <= global_ptr_next;
            end if;

            -- Write path (single-shot, see wr_pulse above). Offsets
            -- within the 8-port window:
            --   +3 collects 6 colour bytes per LED before committing
            --      and advancing the pointer.
            --   +5 / +6 auto-advance the pointer on every write.
            --
            -- IMPORTANT: the pointer increment for +3/+5/+6 is
            -- deferred by one cycle (via pending_incr, applied above)
            -- rather than updating global_ptr directly here. addr_a on
            -- FP_RAM_Store is wired straight to global_ptr, and
            -- FP_RAM_Store's actual RAM write happens one clk edge
            -- *after* we_col/we_map/we_fb become visible to it (the
            -- usual cross-entity registered-signal handoff latency).
            -- If global_ptr also advanced on this same edge, by the
            -- time FP_RAM_Store's write fires it would see the
            -- *already-incremented* address and write to the wrong
            -- slot. Deferring the increment by one extra cycle keeps
            -- global_ptr at its original value for the one cycle
            -- FP_RAM_Store needs to see it, and still advances the
            -- pointer in time for the next access.
            if wr_pulse = '1' then
                case addr(2 downto 0) is
                    when "000" => global_bright <= unsigned(din);
                    when "001" => map_hi_wr <= unsigned(din(1 downto 0));
                    when "010" => global_ptr <= unsigned(din); sub_ptr <= 0;
                    when "011" =>
                        color_buf <= color_buf(39 downto 0) & din;
                        if sub_ptr = 5 then
                            we_col <= '1'; sub_ptr <= 0; pending_incr <= '1';
                        else sub_ptr <= sub_ptr + 1; end if;
                    when "100" => mode_reg <= din(3 downto 0);
                    when "101" => we_map <= '1'; pending_incr <= '1';
                    when "110" => we_fb  <= '1'; pending_incr <= '1';
                    when others => profile_sel <= unsigned(din(2 downto 0)); -- +7
                end case;
            end if;

            -- A profile picked in the OSD asks for the signal display.
            osd_profile_d <= osd_profile;
            if osd_profile /= osd_profile_d and osd_profile(3) = '0' then
                mode_reg(0) <= '0';
            end if;

            -- Read data path: level-sensitive and unchanged for as
            -- long as the read cycle lasts, so dout stays valid no
            -- matter how many clk edges rd_n remains low.
            if read_active = '1' then
                case addr(2 downto 0) is
                    when "000" => dout <= std_logic_vector(global_bright);
                    when "001" => dout <= "000000" & std_logic_vector(dout_map_pad(9 downto 8));
                    when "010" => dout <= std_logic_vector(global_ptr);
                    when "100" => dout <= "0000" & mode_reg;
                    when "101" => dout <= std_logic_vector(dout_map_pad(7 downto 0));
                    when "110" => dout <= (0 => dout_fb, others => '0');
                    when "111" => dout <= "00000" & std_logic_vector(profile_sel);
                    when others => null; -- +3 (write-only) reads 0
                end case;
            elsif ind_cs = '1' and iorq_n = '0' and rd_n = '0' then
                case addr(2 downto 0) is
                    when "000" => dout <= "0000" & std_logic_vector(ind_ptr);
                    when "001" => dout <= std_logic_vector(ind_map(to_integer(ind_ptr))(7 downto 0));
                    when "010" => dout <= "000000" & std_logic_vector(ind_map(to_integer(ind_ptr))(9 downto 8));
                    when others => null;
                end case;
            end if;

            -- Read side effect (single-shot, see rd_done_pulse above):
            -- +5 and +6 auto-increment global_ptr once per read access
            -- (after the CPU has sampled dout) so software can stream
            -- contents out without managing the pointer manually.
            if rd_done_pulse = '1' then
                case addr(2 downto 0) is
                    when "101" => global_ptr <= global_ptr_next;
                    when "110" => global_ptr <= global_ptr_next;
                    when others => null;
                end case;
            end if;
        end if;
    end process;

    -- 2b. Profile file download. Collects the 8-byte records of the
    -- profile file into 64-bit words for FP_RAM_Store's pristine RAM
    -- and validates the file. Deliberately has NO reset: the core is
    -- held in reset while a download runs, and profile_loaded must
    -- survive ordinary (soft) resets.
    --
    -- File: 16-byte header, then 2048 records (8 profiles x 256 LEDs)
    -- of 8 bytes each: map lo, map hi, onR, onG, onB, offR, offG, offB.
    --   header bytes 0..7 = 'F','P','P','F', 0x02 (version),
    --   0x08 (profiles), 0x00,0x01 (LEDs per profile = 256, little
    --   endian); bytes 8..15 reserved (ignored). The file is accepted
    --   (profile_loaded <= '1') at the end of the download only if the
    --   header matches and exactly 16 + 2048*8 bytes were received.
    process(clk)
        variable hdr_expect : std_logic_vector(7 downto 0);
        variable rec        : std_logic_vector(63 downto 0);
    begin
        if rising_edge(clk) then
            pri_we      <= '0';
            dl_active_d <= fp_dl_active;

            if fp_dl_active = '1' and dl_active_d = '0' then
                -- Start of a download: forget any previously loaded file.
                dl_cnt <= 0; dl_k <= 0; dl_entry <= 0;
                dl_hdr_ok <= '1'; dl_over <= '0';
                profile_loaded <= '0';
            elsif fp_dl_active = '1' then
                if fp_dl_we = '1' then
                    if dl_cnt < 16 then
                        case dl_cnt is
                            when 0 | 3  => hdr_expect := x"46"; -- 'F'
                            when 1 | 2  => hdr_expect := x"50"; -- 'P'
                            when 4      => hdr_expect := x"02"; -- version
                            when 5      => hdr_expect := x"08"; -- profiles
                            when 6      => hdr_expect := x"00"; -- LEDs lo
                            when 7      => hdr_expect := x"01"; -- LEDs hi
                            when others => hdr_expect := fp_dl_data; -- reserved
                        end case;
                        if fp_dl_data /= hdr_expect then dl_hdr_ok <= '0'; end if;
                        dl_cnt <= dl_cnt + 1;
                    elsif dl_entry >= 2048 then
                        dl_over <= '1';
                    else
                        rec := dl_shift & fp_dl_data;
                        dl_shift <= rec(55 downto 0);
                        if dl_k = 7 then
                            pri_we   <= '1';
                            pri_addr <= to_unsigned(dl_entry, 11);
                            pri_data <= rec;
                            dl_k     <= 0;
                            dl_entry <= dl_entry + 1;
                        else
                            dl_k <= dl_k + 1;
                        end if;
                    end if;
                end if;
            elsif dl_active_d = '1' then
                -- End of download: accept only a complete, valid file.
                if dl_hdr_ok = '1' and dl_over = '0' and dl_cnt = 16
                   and dl_k = 0 and dl_entry = 2048 then
                    profile_loaded <= '1';
                else
                    profile_loaded <= '0';
                end if;
            elsif profile_clear = '1' then
                profile_loaded <= '0';
            end if;
        end if;
    end process;

    -- 3. Master Controller (renderer). One frame per FP_Duty_Sampler
    -- window (frame_go, i.e. the first pass boundary after each
    -- refresh_tick). The sampler owns latch/shift_en now; this machine
    -- only reads the frozen window.
    --
    -- Per LED (~25 clk of work; the PHY then needs ~1500 clk to send the
    -- 24 bits, so nothing here is time-critical):
    --   FETCH_MEM..WAIT_MEM2  map / colours / framebuffer bit of the LED
    --                         (FP_RAM_Store port B) and its lamp state
    --   ACC_WAIT..ACC_WAIT2   the mapped position's accumulator word
    --   DUTY                  target level L = duty (0..256)
    --   LAMP, CURVE_WAIT      thermal-state update and light curve
    --   LEVEL                 pick the light level of the lamp model
    --   MIX                   blend OFF..ON by the model's light level
    --   SCALE_BRIGHT          global brightness, G,R,B reorder
    --   SEND_PHY              hand the 24 bits to the PHY
    -- The 16 indicators follow the last LED (ind_phase): the same steps
    -- with their own map, up to LEVEL, which stores the result.
    process(clk, reset)
        variable want_on : std_logic;
        variable rem_v   : unsigned(ACC_W downto 0);
        variable prod_r, prod_g, prod_b : unsigned(23 downto 0);
        variable l_v     : unsigned(20 downto 0);
        variable tgt16   : unsigned(16 downto 0);
        variable t_old   : unsigned(16 downto 0);
        variable t_new   : unsigned(16 downto 0);
        variable on_c, off_c : unsigned(7 downto 0);
        variable inv_l   : unsigned(8 downto 0);
    begin
        if reset = '1' then
            state        <= IDLE;
            ctrl_idx     <= (others => '0');
            ctrl_profile <= (others => '0');
            ctrl_model   <= "01";
            ctrl_fb      <= '0';
            final_rgb    <= (others => '0');
            phy_start    <= '0';
            lamp_we      <= '0';
            lamp_valid   <= '0';
            recip        <= (others => '0');
            ind_phase    <= '0';
            ind_lvl      <= (others => (others => '0'));
        elsif rising_edge(clk) then
            phy_start <= '0';
            lamp_we   <= '0';

            case state is
                when IDLE =>
                    -- Wait for FP_RAM_Store's post-reset init sequence
                    -- to finish before ever reading it via addr_b, so
                    -- the very first refresh after reset only ever
                    -- sees fully-initialized RAM content. A window that
                    -- closes while a frame is still being sent is skipped.
                    if frame_go = '1' and ram_init_done = '1' then
                        -- Freeze the profile, mode and lamp model for this
                        -- whole frame so a switch can't mix two of them.
                        ctrl_fb <= mode_reg(0);
                        if osd_profile(3) = '0' then
                            ctrl_profile <= unsigned(osd_profile(2 downto 0));
                        else
                            ctrl_profile <= profile_sel;
                        end if;
                        if osd_lamp(2) = '0' then
                            ctrl_model <= osd_lamp(1 downto 0);
                        else
                            ctrl_model <= mode_reg(3 downto 2);
                        end if;
                        -- recip = ceil(2**20 / n) by restoring division of
                        -- 2**20 + n - 1, one quotient bit per clock.
                        div_n   <= n_passes;
                        div_num <= to_unsigned(2**20, 21) + resize(n_passes, 21) - 1;
                        div_rem <= (others => '0');
                        div_i   <= 21;
                        state   <= DIVIDE;
                    end if;

                when DIVIDE =>
                    if div_n = 0 then
                        recip <= (others => '0');      -- no window yet: dark
                        ctrl_idx <= (others => '0'); state <= FETCH_MEM;
                    elsif div_i = 0 then
                        ctrl_idx <= (others => '0'); state <= FETCH_MEM;
                    else
                        rem_v := div_rem(ACC_W-1 downto 0) & div_num(div_i-1);
                        if rem_v >= ('0' & div_n) then
                            rem_v := rem_v - ('0' & div_n);
                            recip(div_i-1) <= '1';
                        else
                            recip(div_i-1) <= '0';
                        end if;
                        div_rem <= rem_v;
                        div_i   <= div_i - 1;
                    end if;

                when FETCH_MEM =>
                    -- Address was driven into the RAMs via ctrl_idx; the
                    -- synchronous RAMs present valid data on the next clocks.
                    state <= WAIT_MEM;

                when WAIT_MEM =>
                    state <= WAIT_MEM2;

                when WAIT_MEM2 =>
                    -- led_col/r_map_b/r_fb_b and lamp_q are valid. Point
                    -- the sampler's read port at the mapped chain position.
                    if ind_phase = '1' then
                        beyond <= '1';
                        acc_idx <= (others => '0');
                        if ind_map(to_integer(ctrl_idx(3 downto 0))) < CHAIN_BITS then
                            acc_idx <= ind_map(to_integer(ctrl_idx(3 downto 0)));
                            beyond  <= '0';
                        end if;
                    elsif to_integer(r_map_b) < CHAIN_BITS then
                        acc_idx <= resize(r_map_b, 10);
                        beyond  <= '0';
                    else
                        acc_idx <= (others => '0');
                        beyond  <= '1';            -- beyond the chain: OFF
                    end if;
                    state <= ACC_WAIT;

                when ACC_WAIT =>
                    state <= ACC_WAIT2;

                when ACC_WAIT2 =>
                    -- acc_count/acc_last valid. Product registered here,
                    -- reduced in DUTY.
                    duty_prod <= acc_count * recip;
                    state <= DUTY;

                when DUTY =>
                    -- Target level L (0..256) for this LED.
                    if ctrl_fb = '1' and ind_phase = '0' then
                        want_on := r_fb_b;                  -- framebuffer
                        if want_on = '1' then tgt_l <= to_unsigned(256, 9);
                        else tgt_l <= (others => '0'); end if;
                    elsif beyond = '1' then
                        tgt_l <= (others => '0');
                    elsif ctrl_model = "00" then            -- snapshot
                        if acc_last = '1' then tgt_l <= to_unsigned(256, 9);
                        else tgt_l <= (others => '0'); end if;
                    else                                    -- duty cycle
                        l_v := duty_prod(32 downto 12);
                        if l_v >= 256 then tgt_l <= to_unsigned(256, 9);
                        else tgt_l <= l_v(8 downto 0); end if;
                    end if;
                    state <= LAMP;

                when LAMP =>
                    -- Thermal state update (always run, so switching to
                    -- the incandescent model starts from a sensible state).
                    if tgt_l = 256 then
                        tgt16 := to_unsigned(65535, 17);
                    else
                        tgt16 := resize(tgt_l(7 downto 0) & x"00", 17);
                    end if;
                    t_old := resize(lamp_q, 17);
                    if lamp_valid = '0' then
                        t_new := tgt16;
                    elsif tgt16 > t_old then
                        t_new := t_old + shift_right(tgt16 - t_old, K_UP);
                    else
                        t_new := t_old - shift_right(t_old - tgt16, K_DN);
                    end if;
                    lamp_wd    <= t_new(15 downto 0);
                    lamp_we    <= '1';
                    curve_addr <= t_new(15 downto 8);
                    state <= CURVE_WAIT;

                when CURVE_WAIT =>
                    -- curve_addr registered last clock; ROM output next.
                    state <= LEVEL;

                when LEVEL =>
                    if ctrl_model = "10" then
                        lvl <= curve_q;                     -- incandescent
                    else
                        lvl <= tgt_l;                       -- snapshot / LED
                    end if;
                    state <= MIX;
                    if ind_phase = '1' then state <= IND_STORE; end if;

                when IND_STORE =>
                    if lvl(8) = '1' then
                        ind_lvl(to_integer(ctrl_idx(3 downto 0))) <= x"FF";
                    else
                        ind_lvl(to_integer(ctrl_idx(3 downto 0))) <= lvl(7 downto 0);
                    end if;
                    state <= FETCH_MEM;
                    if ctrl_idx = 15 then
                        ind_phase  <= '0';
                        lamp_valid <= '1';
                        state <= IDLE;
                    else
                        ctrl_idx <= ctrl_idx + 1;
                    end if;

                when MIX =>
                    -- Blend the stored OFF and ON colours (R,G,B order, see
                    -- FP_RAM_Store.vhd) by lvl/256: exact ON at 256, OFF at 0.
                    inv_l := to_unsigned(256, 9) - lvl;
                    on_c  := unsigned(led_col(47 downto 40)); off_c := unsigned(led_col(23 downto 16));
                    mix_r <= resize(on_c * lvl + off_c * inv_l, 16);
                    on_c  := unsigned(led_col(39 downto 32)); off_c := unsigned(led_col(15 downto 8));
                    mix_g <= resize(on_c * lvl + off_c * inv_l, 16);
                    on_c  := unsigned(led_col(31 downto 24)); off_c := unsigned(led_col(7 downto 0));
                    mix_b <= resize(on_c * lvl + off_c * inv_l, 16);
                    state <= SCALE_BRIGHT;

                when SCALE_BRIGHT =>
                    -- Apply global brightness (0..255) to each channel:
                    -- out = mix * global_bright / 65536 -- for a pure ON or
                    -- OFF colour this is exactly the classic 8-bit "scale8"
                    -- (channel * bright / 256, e.g. FastLED's scale8()), and
                    -- a blend is rounded once, here, rather than twice.
                    -- Also reorders R,G,B into the G,R,B order the
                    -- WS2812/SK6812 wire protocol expects -- the only place
                    -- this reorder happens, so it's hidden from software.
                    prod_r := mix_r * global_bright;
                    prod_g := mix_g * global_bright;
                    prod_b := mix_b * global_bright;
                    final_rgb(23 downto 16) <= std_logic_vector(prod_g(23 downto 16)); -- G
                    final_rgb(15 downto 8)  <= std_logic_vector(prod_r(23 downto 16)); -- R
                    final_rgb(7 downto 0)   <= std_logic_vector(prod_b(23 downto 16)); -- B
                    state <= SEND_PHY;

                when SEND_PHY =>
                    -- Hand over once the holding register is free (the
                    -- PHY may still be shifting out the previous LED).
                    if phy_pend = '0' then
                        phy_start <= '1';
                        if ctrl_idx = NUM_LEDS-1 then
                          ind_phase <= '1';
                          ctrl_idx  <= (others => '0');
                          state <= FETCH_MEM;
                        else
                          ctrl_idx <= ctrl_idx + 1;
                          state <= FETCH_MEM;
                        end if;
                    end if;
            end case;
        end if;
    end process;

    -- 4. WS2812/SK6812 PHY. Counts in clk cycles using SYS_CLK-derived
    -- constants T_T0H, T_T1H, T_BIT so the protocol timing holds at
    -- any clock frequency >= ~10 MHz.
    process(clk, reset)
    begin
        if reset = '1' then
            led_serial  <= '0';
            phy_busy    <= '0';
            phy_pend    <= '0';
            phy_next    <= (others => '0');
            phy_timer   <= 0;
            phy_bit_idx <= 23;
            phy_shift   <= (others => '0');
        elsif rising_edge(clk) then
            if phy_start = '1' then
                phy_next <= final_rgb; phy_pend <= '1';
            end if;
            if phy_busy = '0' then
                led_serial <= '0';
                if phy_pend = '1' then
                    phy_shift <= phy_next; phy_bit_idx <= 23;
                    phy_timer <= 0; phy_busy <= '1'; phy_pend <= '0';
                end if;
            else
                phy_timer <= phy_timer + 1;
                if phy_shift(phy_bit_idx) = '1' then
                    -- "1" bit: high for T_T1H, low for the remainder
                    if phy_timer < T_T1H then led_serial <= '1';
                    else led_serial <= '0'; end if;
                else
                    -- "0" bit: high for T_T0H, low for the remainder
                    if phy_timer < T_T0H then led_serial <= '1';
                    else led_serial <= '0'; end if;
                end if;

                if phy_timer >= T_BIT - 1 then
                    phy_timer <= 0;
                    if phy_bit_idx = 0 then
                        if phy_pend = '1' then
                            -- Next LED's word is waiting: start its
                            -- first bit on the very next clock, so every
                            -- bit of the frame is exactly T_BIT long.
                            phy_shift <= phy_next; phy_bit_idx <= 23;
                            phy_pend  <= '0';
                        else
                            phy_busy <= '0';
                        end if;
                    else
                        phy_bit_idx <= phy_bit_idx - 1;
                    end if;
                end if;
            end if;
        end if;
    end process;
end architecture;
