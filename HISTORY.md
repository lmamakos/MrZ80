# Feature and capability Requirements

## Background

The existing repository starts as a port of Grant Searle's "MultiComp"
project, with multiple 8 bit CPUs (Z-80, 6800, 6502, 6809) that was ported
to run on the MiSTer FPGA game emulator platform.  The MiSTer project is
based on a Cyclone V FPGA with added SDRAM memory.

The overall goal of this project to host the RomWBW Z-80/Z-180 software
platform that includes CP/M 2.2, CP/M 3.0, and related 8 bit operating
systems to run on the MiSTer hardware.   The work here started with
modifying the MiSTer HDL code to be suitable for RomWBW.  There will also
be work done at a later time to add or modify the HBIOS in RomWBW to target
the Z-80 computer system and peripherals implemented in the FPGA.

## Features and Requirements

### MMU changes

Modify the MMU VHDL (in `Components/alancox/MMU.vhd`) to implement 4 x 16
KByte pages, rather than the 16 x 4K pages that are in that module.
Initially the MMU shall handle 4 MBytes of physical address space, which
makes each of the 4 mapping registers 8 bits wide (8 bit page-number
extension + 14 bits of in-page logical address = 22 bits of physical
address, with the upper 2 bits of the CPU logical address selecting one of
the 4 mapping registers).

The MMU's mapping-register I/O interface shall be compatible with the
"Z2" MMU commonly used by RomWBW systems: the 4 mapping registers shall
appear as 4 consecutive 8-bit I/O ports that directly back the registers,
with no selector mux. These 4 ports shall sit at the start of the MMU's
decoded I/O window, aligned on a multiple-of-4 boundary.

The MMU shall also expose 4 additional I/O ports immediately following
the Z2-compatible ports, which can be used to write the *next* 8 bits of
each mapping register should the physical address space later be widened
beyond 4 MBytes. The width of the mapping registers (and therefore of the
physical address bus) shall be parameterizable so this widening can be
opted into without further source edits to the MMU. When the parameter is
set to the default value (8-bit mapping registers / 4 MBytes physical),
these extension ports shall read as 0 and ignore writes.

Per-frame read/write/execute permission bits are not required and shall be
removed.

The MMU shall retain a "direct access" capability (previously called the
"17th page" in the socz80 source) that allows code to read or write
physical memory directly through an I/O port without remapping any of the
4 logical pages. This is useful for copying data between banks without
disturbing the current mapping. The direct-access mechanism shall consist
of:

- A pointer register sized to match the physical address bus, programmed
  through dedicated I/O ports (little-endian: low byte at the lowest
  offset).
- A separate I/O port whose read or write the MMU rewrites into a physical
  memory read or write at the pointer address.
- Automatic post-increment of the pointer after each access, so block I/O
  instructions can walk forward through physical memory.

All MMU I/O port decoding shall be relative to an external chip-select
signal (`io_cs`), so the placement of the MMU's I/O window within the Z80
I/O address space is decided by the external decoder rather than baked
into the MMU.

### Implement MMU

We need to implement the MMU in the system design, rather than directly
accessing memory.

### Z-80 custom FORTH `NEXT` instruction

To support the CamelFORTH implementation distributed with RomWBW, add a
custom Z-80 instruction that implements the FORTH direct-threaded `NEXT`
inner-interpreter primitive in a single opcode, replacing the 7-byte
inline macro emitted at the end of every CamelFORTH CODE word. The goal is
to shrink the FORTH dictionary and speed up inner-interpreter dispatch.

The instruction shall use the Z-80 register conventions of CamelFORTH:

- `BC` = TOS (top parameter-stack item)
- `HL` = W (volatile working register)
- `DE` = IP (interpreter pointer)
- `SP` = PSP, `IX` = RSP, `IY` = UP

It shall be encoded in the `0xED` ("Misc. Instructions") prefix space at
opcode **`ED 92`** (`0x92` / `10010010`), a previously-undefined slot in
the ED page.  Its operation:

```
PC <- (DE)          ; load the 16-bit cell at (IP) into the PC
DE <- DE + 2        ; advance the interpreter pointer
```

i.e. read the 16-bit cell `W` from memory at `(IP)`, advance `IP` by 2, and
jump (`PC := W`).  Flags are untouched and `HL` is left alone: in this
implementation `HL` is a volatile working register, so `NEXT` has no
obligation to leave anything useful in it (unlike the stock macro, which
shuttles the cell through `HL` because `JP (HL)` is the Z80's only
indirect jump).  See the progress entry "Z-80 custom FORTH `NEXT`
instruction (`ED 92`) — implemented, working" for the final implementation.

### Implement SDRAM

Use the 128 Mbytes of SDRAM (XSDS dual-AS4C32M16SB module, two 64 MB
parts wired in parallel on a shared bus with the second physical chip
select derived from board-side logic) for additional Z-80 system memory
beyond the existing 64 KB of FPGA block RAM.

Initial physical memory layout target:

| Physical address | Contents |
|---|---|
| `0x0000_0000 – 0x0000_FFFF` | Existing 64 KB FPGA block RAM (unchanged) |
| `0x0001_0000 – 0x07FF_FFFF` | 128 MB SDRAM (minus the bottom 64 KB which is shadowed by block RAM) |

This lets the system continue booting from the proven block-RAM image
while exposing SDRAM for testing. The MMU will eventually be inserted
between the Z-80 and this layout; until it is, the SDRAM controller runs
idle (no client) so that init/refresh of the parts can be verified
independently.


### Loadable Boot ROM and RAM disk images from the MiSTer OSD

We want the user to be able to specify two types of files in the MiSTer OSD
interface.

1. A binary files (with a `.BIN` extension) that will be loaded into
SDRAM memory, starting at physical address 0x0000.  This file can be
as long as 512KB.  This would replace the 8KB ROM image that overlays
the bottom of the address space, and when this file is loaded, the ROM
should be disabled and the 64KB of block RAM should also be disabled.
When this file is loaded, it is essentially the "Boot" image that's
started when the Z-80 CPU comes out of reset and starts executing at
address 0x0000.

2. One or more "RAM Disk" images, which would be 8MB in length and be
accessed as a memory/RAM disk device by RomWBW.  Minimally, we should
support one of these images, and it would be loaded (by default) in
the top 8MB of the 128MB SDRAM address space.  It should be possible
to easily extend this implementation to load additiona 8MB RAM disk
images at other starting addresses.  These RAM disk images would have
the file extension `.DSK` in their names.

Having this capability means that software upgrades no long require
regenerating an FPGA core with, e.g., updated boot monitor, etc.

The anticipated uses of this "boot ROM" capability are:

- load RomWBW 
- load the existing 8KB boot ROM that's part of the FPGA core so far.
- build alternative Boot ROMs and easily test and use them
- boot a standalone FORTH-based monitor capability

The 8MB RAM Disk file image would be used by RomWBW after it is loaded
and started.

This feature should use the MiSTer configuration string to specify the
options to load the Boot ROM and RAM disk images.

### Integrated Camel FORTH

A more powerful tool than BASIC is required for further testing of the
HDL changes, and more generally, Z-80 "monitor program" than can be
booted.  We are going to integrate Camel FORTH into the system, which
is present in the `forth` top-level directory.  This will enable
interactive testing.

The intent is to take advantage of the "ROM Boot" capability that was
recently added to the project, which can preload memory starting at
logical address 0x0000.  This will be used for a variety of purposes,
eventually intended to load and start RomWBW.  It can also be used to
load a FORTH interpreter as an alternative to the Basic / CP/M Boot
ROM that is built into the FPGA image.  Loading this from the ARM
processor's file system will enable easy updates of the code without
having to rebuild the FPGA image.

The FORTH interpreter presently runs.  The next feature to complete in
Camel FORTH is to give it access to the 8 MB "RAM Disk" that can be
preloaded from a specified file from the MiSTer OSD.  This image will
contain FORTH blocks with addtional FORTH word definitions than can
be used to extend the base interpreter.

## Progress

### MMU rework (`Components/alancox/MMU.vhd`) — design complete, GHDL-verified,

The MMU source file has been rewritten in place to match the requirements
above. GHDL (`ghdl -a --std=08`) accepts the file with no errors.
Elaboration of the entity also passes. The file is not yet referenced from
either Quartus revision (no `.qsf` entries) and is not yet instantiated
anywhere in the system, so the build is unaffected by the change.

What the file now provides:

- **Page geometry**: 4 logical pages of 16 KB each. Top 2 bits of the
  16-bit CPU address select a mapping register; low 14 bits are the
  in-page offset.
- **Parameterizable physical address width**: VHDL generic
  `physical_page_bits` (default 8). With the default, the physical address
  bus (`address_out`) is 22 bits wide (4 MB). Larger values widen the bus
  and enable the extension I/O ports.
- **I/O register window** — 16 consecutive ports, decoded relative to
  `io_cs` on the low 4 address bits:

  | Offset | Function |
  |---|---|
  | +0..+3 | Frame 0..3 mapping register, bits 7:0 (Z2-compatible) |
  | +4..+7 | Frame 0..3 mapping register, bits 15:8 (extension; reads 0 / ignores writes when `physical_page_bits = 8`) |
  | +8..+11 | Direct-access pointer bytes, little-endian (low byte at +8) |
  | +12 | Direct-access data port (R/W triggers a physical memory cycle at the pointer; pointer post-increments after the access) |
  | +13..+15 | Reserved (reads 0, writes ignored) |

- **Direct-access window**: retained. Mechanism (address rewrite,
  `req_mem_out` forced high, `req_io_out` forced low, one-cycle `cpu_wait`
  pulse, pointer post-increment) is unchanged from the original socz80
  design, just relocated to port offset +12 and renamed.
- **Permissions removed**: the `can_read`/`can_write` record fields and
  the `access_violated` output port have been deleted.
- **Selector mux removed**: the old "write to port +0 to choose what
  ports +3..+7 mean" mechanism is gone; each register has its own port.
- **Reset map**: placeholder identity map (frame K -> physical page K for
  K = 0..3, direct-access pointer = 0). Marked in source as TODO to be
  revisited once the physical ROM/SDRAM layout is decided.

### SDRAM controller (`Components/SDRAM/sdram.sv` + `sdram_z80.sv`) — in the build, currently idle

The 128 MB dual-chip SDRAM controller from the MiSTer N64 core
(`MiSTer-devel/N64_MiSTer rtl/sdram.sv`, GPLv3, Sorgelig) has been adopted
verbatim as `Components/SDRAM/sdram.sv`. The pre-existing 32 MB controllers
that shipped in `Components/SDRAM/` (a single-port `sdram.sv` and a
multi-port `sdram.v`) are no longer suitable for the 128 MB module and
have been replaced/removed.

Key behaviour of the adopted controller:

- 27-bit byte address per channel, covering the full 128 MB.
- Drives the single FPGA `SDRAM_nCS` from an internal `chip` register;
  the XSDS board derives the two physical device chip-selects from that
  line plus board-side routing. The controller selects device 0 vs 1 by
  copying the top address bit (`chN_addr[26]`) into `chip` for each
  ACTIVE/READ/WRITE, and walks `chip` 0 -> 1 during init and refresh so
  both devices are configured and refreshed.
- Three channels: ch1 (32-bit + byte enables), ch2 (32-bit), ch3 (16-bit).

A thin 8-bit wrapper, `Components/SDRAM/sdram_z80.sv`, exposes a simple
`addr/din/dout/we/rd/ready` interface and uses the controller's ch1
channel (the only one with proper per-byte enables, allowing clean 8-bit
writes). ch2 and ch3 are tied off. The wrapper also drives `SDRAM_CLK`
via `altddio_out` since the controller intentionally leaves that to the
integrator.

The wrapper is instantiated in `MultiComp.sv` (replacing the previous
`assign {SDRAM_*} = 'Z;` tri-state at line 225). For this phase the
client side of the wrapper is held idle (`we = rd = 0`); the SDRAM is
therefore initialized and refreshed but not yet read or written by the
Z-80. The Z-80 still boots from the existing 64 KB FPGA block RAM as
before.

`MultiComp.qsf` has been updated with `SYSTEMVERILOG_FILE` entries for
the two new files. The SDRAM controller
runs from the existing `clk_sys` (50 MHz from `rtl/pll.v`); the
AS4C32M16SB timing constants in the controller comfortably hold at this
frequency, so PLL regeneration is not required for first bring-up.

### Front-panel LED subsystem (`Components/FRONTPANEL/`) — wired into the CPM core for initial bring-up

The WS2812/SK6812-based blinkenlights front panel has been added to the
build of the Z-80 CPM core. Files are referenced from `MultiComp.qsf`;
the subsystem and capture chain are instantiated in
`MicrocomputerZ80CPM.vhd`.

Initial configuration:

- **I/O port 0x47** (`n_fpLatchCS`): 8-bit R/W latch. Software writes
  set the bit pattern displayed on the front panel; reads return the
  last-written value.
- **I/O ports 0xA0..0xA7** (`n_fpSubsysCS`): the `FrontPanel_Subsystem`
  8-port control window (brightness, fade rate, pointer, color stream,
  mode, mapping table, framebuffer, reserved).
- **`Transparent_Capture_Chain` (8 bits wide)**: sources its
  `combined_data` from the port 0x47 latch and delivers it on the
  serial chain into `FrontPanel_Subsystem`.
- **NUM_LEDS = 16** for first bring-up. The default identity mapping
  (mapping.mif) maps LED i to chain bit i; with an 8-bit chain only
  LEDs 0..7 mirror the port-0x47 latch, while LEDs 8..15 mirror chain
  bit positions that have not been written and therefore stay at
  reset value (0 = off color). Software can rewrite the mapping
  table at runtime to point any LED at any chain bit.
- **Refresh tick** generated locally at ~60 Hz from `clk` (50 MHz /
  833_333).
- **Physical output**: `MultiComp.sv` routes the WS2812 serial line
  through `USER_OUT[4]` of the MiSTer USER_IO port. The Basic core's
  matching pin is tied to `'0'` (no front panel in Basic mode for
  now); the existing cpu_type mux selects which core's signal reaches
  the pin.


### SDRAM controller: ported CoCo3 `sdram_32r8w` (`Components/SDRAM/sdram2.sv`)

We ported the SDRAM controller from the MiSTer **CoCo3** core
(`MiSTer-devel/CoCo3_MiSTer rtl/sdram/sdram2.sv`, module `sdram_32r8w`,
© Sorgelig / Stan Hodge), imported verbatim as
`Components/SDRAM/sdram2.sv`. It is written for **exactly** our board
(`Alliance AS4C32M16SB-7TIN (x2)`, 128 MB) and fixes byte writes with
a different, robust technique:

```verilog
assign {SDRAM_DQMH,SDRAM_DQML} = SDRAM_A[12:11]; // A12/A11 unused -> free for DQM
...
// fix byte writes [no new command until data is actually written]
if (~sdram_cpu_rnw)
  {cas_addr[12:9],SDRAM_BA,SDRAM_A,cas_addr[8:0]} <=
    {~sdram_cpu_addr[0], sdram_cpu_addr[0], 2'b10, sdram_cpu_addr[24:1]};
```

The DQM lanes are driven from the upper address-register bits, loaded
in the same register write as the column address. This guarantees the
mask is cycle-aligned with CAS. For `addr[0]=0` (even/low byte):
`{DQMH,DQML} = {1,0}` (write low, mask high); for `addr[0]=1`:
`{0,1}` (write high, mask low).

**Clock.** This controller runs at ~112 MHz (CAS_LATENCY=3, startup
timing assumes ~100 MHz), while the Z-80 CPM core's SDRAM client FSM
runs at 50 MHz (`clk_sys`). The controller derives the inverted
SDRAM chip clock internally via its own `altddio_out`, so only **one**
extra ~112 MHz clock (`clk_ram`) is needed.

> **PLL REGENERATION REQUIRED.** The current PLL (`rtl/pll.qip` →
> `rtl/pll/pll_0002.v`) only generates `outclk_0 = 50 MHz`
> (`number_of_clocks = 1`). It must be regenerated in MegaWizard to also
> expose `outclk_1 ≈ 112 MHz`. `MultiComp.sv` references `pll`'s
> `.outclk_1(clk_ram_112)`. The saved PLL parameter set in `rtl/pll.qip`
> already contains an `outclk_1 = 112 MHz` definition, so the
> multiply/divide is known-good. Per AGENTS.md, PLLs are generated IP and
> must be regenerated via MegaWizard rather than hand-edited.
> `derive_pll_clocks` in `sys/sys_top.sdc` will pick up the new clock
> automatically, and the existing clock-group constraint already covers
> `*|pll|pll_inst|...|divclk`.
>
> **What MegaWizard rewrites:** only files under `rtl/pll*` — `rtl/pll.v`
> (gains the `outclk_1` port), `rtl/pll.qip`/`.cmp`/`.ppf`/`.sip`/`.spd`,
> and `rtl/pll/pll_0002.*`. It does **not** modify `MultiComp.qsf` or
> `MultiComp.qpf`; the design references the PLL through the single
> `QIP_FILE rtl/pll.qip` line in `MultiComp.qsf`, which is unchanged.
>
> **100 MHz fallback.** If 112 MHz fails timing closure on the SDRAM
> paths, build with the `SDRAM_CLK_100` Verilog define (uncomment the
> `` `define SDRAM_CLK_100 `` line in `MultiComp.sv`'s CLOCKS section). In
> that configuration `clk_ram` is driven by `outclk_2 ≈ 100 MHz`, and the
> PLL must be regenerated with **three** outputs (`outclk_0` = 50,
> `outclk_1` = 112, `outclk_2` = 100). With the define OFF (default) only
> two outputs (`outclk_0`, `outclk_1`) are required. The CoCo3
> `sdram_32r8w` controller is unchanged for either frequency: its refresh
> interval constant (890 cycles, tuned for ~114 MHz) merely refreshes
> slightly more often than necessary at 100 MHz, which is harmless. As an
> even simpler alternative, you may instead set `outclk_1` itself to
> 100 MHz and leave the define OFF — no third tap needed.

**Clock-domain crossing (in `MultiComp.sv`).** The CPM FSM asserts
`we`/`rd` and holds it stable until it sees `ready`. The adapter:
1. 2-FF-synchronizes the held request level (`we|rd`) into `clk_ram`.
2. On its rising edge, latches addr/din/direction and raises `ram_req`
   to the controller; holds `ram_req` until `sdram_cpu_ack`, then drops
   it (the controller's STATE_IDLE accepts only while `req & !ack`).
3. On `sdram_cpu_ready`, byte-selects `sdram_dout16` by `addr[0]` into
   `ram_byte` and toggles a `ram_done` completion level.
4. 2-FF-synchronizes `ram_done` back into `clk_sys` and edge-detects it
   to produce the single-cycle `sdram_ready_mux` pulse the CPM FSM
   expects. `sdram_dout_mux = ram_byte`.
Because the request level is held stable for the whole transaction,
simple 2-FF synchronizers are sufficient; the read data is stable
before the completion flag crosses domains.

**Address mapping (full 128 MB).** The controller now takes the full
27-bit byte address and reaches the entire 128 MB module. The XSDS board
carries two AS4C32M16SB devices on a single shared 16-bit bus; device 1's
chip-select is the inverted copy of device 0's, so the single `SDRAM_nCS`
pin selects between them. (Note: `SDRAM2_*` in the MiSTer framework is a
separate physical expansion board, not the second device on this module.)
The 27-bit byte address decomposes as:

```
addr[26]    = chip   -> SDRAM_nCS (device 0 / 1)
addr[25:13] = row    (13 bits, 8192 rows)
addr[12:11] = bank   (2 bits, 4 banks)
addr[10:1]  = column (10 bits, 1024 columns)
addr[0]     = byte within the 16-bit word (DQM select)
```

Controller changes (`Components/SDRAM/sdram2.sv`, all marked `LOCAL MOD`):
- Address ports widened to `[26:0]`; the column/bank/row packing was
  rewritten from upstream's 24-bit (32 MB, wrong split) to the correct
  per-device decomposition above.
- `SDRAM_nCS` driven from a `chip` register loaded with `addr[26]` at
  command time (was hardcoded 0).
- **Two-pass init**: `STATE_STARTUP` runs the precharge/refresh/load-mode
  sequence once per device (driven by an `init_chip` bit) before entering
  `STATE_IDLE`.
- **Alternating refresh**: the refresh logic toggles `chip` each interval
  so both devices are refreshed. Because each device is then refreshed
  every *other* interval, `cycles_per_refresh` is halved to `14'd390`
  (`(64ms/8192 @ 100MHz)/2`) to keep each device within its 7.8 us row
  refresh period.

The CDC adapter in `MultiComp.sv` passes the full `sdram_addr_mux[26:0]`
(no truncation) into a 27-bit `ram_addr` and the controller's widened
`sdram_cpu_addr`. The video read port (`sdram_vid_*`) is tied off.

The 32 MB single-device configuration is preserved at git tag
`sdram-32mb-working` (commit `ff7a1a0`) as a rollback point.

`LED_USER` now follows `~sdram_busy` (lit when the controller is idle /
init complete). `sdram_simple.sv`, `sdram.sv`, and `sdram_z80.sv` remain
in the tree but are commented out of both `.qsf` files.

### MMU + SDRAM integration into the CPM core — done

The MMU has been instantiated inside `MicrocomputerZ80CPM.vhd` between
the Z-80 and the memory subsystem, and the SDRAM controller's client
side is now driven from that same core. Both Quartus revisions have
been updated.

Plumbing summary:

- **MMU instantiation**: `mmu1 : entity work.MMU` with
  `physical_page_bits => 8` (22-bit / 4 MB physical address space,
  Z2-compatible). Reset is `not N_RESET` (MMU is active-high).
- **I/O window**: 16 ports at **`0xB0..0xBF`** (`n_mmuCS`). Inverted
  to active-high `mmu_io_cs` for the MMU's `io_cs` input.
- **CPU bus**: active-low Z-80 strobes are inverted into the MMU's
  active-high `req_mem_in / req_io_in / req_read / req_write`.
- **Block RAM rewiring**: `InternalRam64K` is now addressed by
  `mmu_phys_addr(15 downto 0)` (physical) instead of `cpuAddress`
  (logical). Its chip select fires when `phys_in_blockram = '1'`
  (i.e. `phys_addr(21:16) = "000000"`), regardless of the boot-ROM
  overlay; writes through the ROM-overlay region still silently
  update the underlying block RAM.
- **Boot ROM overlay**: unchanged — `Z80_CPM_BASIC_ROM` continues to
  win on the `cpuDataIn` mux at logical `0x0000..0x1FFF` while
  `n_RomActive = '0'`, ahead of the physical-memory sources. The MMU
  is invisible until the ROM unmaps itself.
- **MMU read-back**: `mmu_dataOut` is selected on the `cpuDataIn` mux
  when `mmu_io_cs = '1'` **except** for port `+12` (the direct-access
  data port), where the cycle has been promoted to a physical memory
  access and the data must come from the block RAM / SDRAM path.
- **SDRAM client FSM**: a three-state machine (`S_IDLE`, `S_REQ`,
  `S_DONE`) in `MicrocomputerZ80CPM.vhd` issues `we`/`rd` to the
  SDRAM wrapper when the MMU's `req_mem_out = '1'` and
  `phys_in_sdram = '1'`. The Z-80 is stalled via `wait_n` from
  `S_REQ` until the controller pulses `ready`; `sdram_dout` is
  latched into `sdramReadData` for the `cpuDataIn` mux. The FSM
  returns to `S_IDLE` after the CPU releases `MREQ`.
- **`wait_n` to the t80s core**: `cpu_wait_n = (not mmu_cpu_wait) and
  sdram_wait_n`. The MMU asserts its one-cycle wait pulse on
  direct-access cycles to give synchronous memory a beat to respond;
  the FSM holds it for as many beats as the SDRAM controller needs.
- **Top-level wiring** (`MultiComp.sv`): six new ports on the CPM
  core (`sdram_addr`, `sdram_din`, `sdram_we`, `sdram_rd`,
  `sdram_dout`, `sdram_ready`) are fed through per-CPU arrays
  mirroring the `_fpLED_serial` pattern. The mux on `cpu_type` picks
  the active set; `we`/`rd` are additionally masked by
  `(cpu_type == cpuZ80CPM)` so selecting the Basic core leaves the
  SDRAM idle. The previously idle `sdram_z80_inst` is now driven by
  these muxed signals (the `27'd0` / `1'b0` tie-offs are gone).

Reset map (unchanged from the MMU's placeholder): frames 0..3 map
identically to physical pages 0..3. With block RAM covering physical
0x000000..0x00FFFF, this means the Z-80's first 64 KB of logical
address space sees the same block RAM it did before — boot and CP/M
behaviour are preserved. Remapping frame 3 to physical page 4 (or
higher) is the canonical way to reach into SDRAM.

### MMU widened to 13 bits (128 MB)

With the SDRAM data path proven on hardware, the MMU was widened from
`physical_page_bits = 8` (22-bit / 4 MB) to `physical_page_bits = 13`
(27-bit / 128 MB), covering the full XSDS module.

Changes (`MicrocomputerZ80CPM.vhd`):
- `mmu1` generic `physical_page_bits => 13`.
- `mmu_phys_addr` widened to `std_logic_vector(26 downto 0)` (27 bits).
- `sdram_addr <= mmu_phys_addr;` directly — no more zero-extension; the
  27-bit physical address now fills the controller's address port.
- Block-RAM decode tightened to `mmu_phys_addr(26 downto 16) =
  "00000000000"`, so high SDRAM pages cannot alias into the low-64 KB
  block RAM.

The MMU module itself needed no width edits — it is parameterised by the
generic. 8192 pages x 16 KB = 128 MB; pages 0..3 (physical
0x000000..0x00FFFF) remain block RAM, pages 4..8191 are SDRAM.

### Block RAM relocated above SDRAM + MMU widened to 14 bits (256 MB)

The 64 KB on-chip block RAM (`InternalRam64K`) used to occupy physical page
0 and shadow the bottom 64 KB of the 128 MB SDRAM, making that SDRAM
unreachable. It has been **relocated to its own physical page above the
SDRAM** so the full 128 MB of SDRAM is contiguously addressable with no
shadowing, and so the boot source is chosen purely by the MMU's default
mapping rather than by external "force block RAM on/off" control signals.

Note on terminology: the relocated component is the **64 KB read/write
block RAM**, not the 8 KB boot ROM (`Z80_CPM_BASIC_ROM`). The 8 KB ROM
overlay at logical `0x0000..0x1FFF` is unchanged.

Physical memory layout (28-bit / 256 MB space):

| Physical address | Contents |
|---|---|
| `0x0000000 – 0x7FFFFFF` | 128 MB SDRAM (pages 0..8191), now fully addressable |
| `0x8000000 – 0x800FFFF` | Relocated 64 KB block RAM (page 8192), just above SDRAM |
| `0x8010000 – 0xFFFFFFF` | Unmapped |

**MMU changes (`Components/alancox/MMU.vhd`):**
- New generic `block_ram_page` (default 8192): physical page of the
  relocated block RAM, used by the reset map.
- New input `bin_loaded`: selects the reset mapping of frame 0.
- **Reset map** is no longer identity. Frame 0 → `block_ram_page` (so the
  Z-80 boots from block RAM at logical `0x0000`) when `bin_loaded = '0'`,
  or → SDRAM physical page 0 when `bin_loaded = '1'` (a `.BIN` was loaded
  into SDRAM at physical `0x0000`). Frames 1..3 → SDRAM physical pages
  1..3 (logical `0x4000..0xFFFF` = SDRAM low memory).
- The module is still fully parameterised; the 4-byte direct-access pointer
  ports and `+4..+7` extension ports already guard against the wider
  register width, so no further width edits were needed. GHDL
  (`ghdl -a/-e --std=08`) analyzes and elaborates the widened MMU cleanly.

**Wrapper changes (`MicrocomputerZ80CPM.vhd`):**
- `mmu1` generics `physical_page_bits => 14, block_ram_page => 8192`
  (28-bit / 256 MB physical address space).
- `mmu_phys_addr` widened to `std_logic_vector(27 downto 0)` (28 bits).
- New **disjoint** physical decode: `phys_in_blockram` =
  `mmu_phys_addr(27 downto 16) = "100000000000"` (the 64 KB window at
  `0x8000000`); `phys_in_sdram` = `mmu_phys_addr(27) = '0'` (low 128 MB).
  The `bin_loaded`/`boot_to_blockram` terms were removed from
  `phys_in_blockram` — whether logical `0x0000` resolves to block RAM or
  SDRAM is now decided solely by the MMU's frame-0 mapping.
- `sdram_addr <= mmu_phys_addr(26 downto 0)` — SDRAM accesses always have
  bit 27 = 0, so the low 27 bits fully address the controller; the
  `MicrocomputerZ80CPM` `sdram_addr` port and the SDRAM controller stay
  27-bit/128 MB (unchanged).
- `mmu_bin_loaded <= bin_loaded and not boot_to_blockram`: the
  frame-0→SDRAM remap is suppressed in the block-RAM debug-boot path so
  frame 0 stays on the block RAM page (where the debug BIN was written).
- The block-RAM debug download path (`boot_to_blockram` / `dl_bram_*`) is
  retained as the known-good comparison path for SDRAM diagnostics.

The `MultiComp.sv` top level needed no port-width changes (the core's
`sdram_addr` port is still 27-bit); it only gained the SDRAM-boot fix
below.

### SDRAM boot-from-`.BIN` non-determinism — root cause and fix

**Symptom:** a `.BIN` booted from **block RAM** ran reliably, but the same
`.BIN` streamed into **SDRAM** booted non-deterministically — yet the
standalone Z-80 SDRAM memory test (`testing/sdramtest.asm`) passed both its
direct-access and MMU-paged phases. So the raw SDRAM array and both CPU
read/write paths are good; the fault was specific to the **OSD download
write path**, the one thing the memory test does not exercise.

**Root cause:** the imported `sdram_32r8w` controller
(`Components/SDRAM/sdram2.sv`) asserts its write completion
(`sdram_cpu_ready`, source of `sdram_ready_mux`) in `STATE_RW1` — the cycle
the `WRITE` command is issued — and only *then* walks `STATE_DLY1 →
STATE_DLY2 → STATE_IDLE`. "Ready" is therefore raised **before** the
write's auto-precharge / write-recovery (tWR/tRP) has elapsed and before
the controller can accept the next command. The Z-80 client never tripped
this because each CPU write is paced by a whole instruction, but the OSD
download FSM (`MultiComp.sv`) streams bytes back-to-back: it dropped
`dl_we` on `sdram_ready_mux` and re-raised it on the very next byte, so the
next `ACTIVE` could be launched before the previous write settled,
corrupting the loaded image.

**Fix (`MultiComp.sv` download FSM, low-risk — the imported controller is
left untouched):** after each streamed write completes, the FSM now holds
`dl_busy`/`ioctl_wait` for a short fixed **recovery cooldown**
(`DL_WR_COOLDOWN = 8` `clk_sys` cycles) before accepting the next byte.
At 50 MHz `clk_sys` vs ~100 MHz `clk_ram`, 8 cycles comfortably span the
controller's `DLY1/DLY2` + recovery window with margin, and they also
guarantee `dl_we` is low long enough for the `clk_ram` CDC edge-detector to
see two distinct write requests (closing a secondary back-to-back
edge-merge hazard). This keeps the CPU-paced client path — proven by the
memory test — unchanged.

**Diagnostic note (if boot still fails after this):** the next suspect is
the post-download `bin_loaded` / frame-0 switch-over. After a download the
top level pulses the CPU reset (`dl_reset_stretch`) while `bin_loaded`
latches; the MMU reset map reads `bin_loaded` (via `mmu_bin_loaded`) at the
reset edge, so frame 0 must already reflect the loaded BIN when reset
deasserts. To localize: have the block-RAM-resident memory test read back
the just-written SDRAM region via the direct-access port and compare — a
clean readback isolates the fault to the switch-over rather than the write
path.

### SDRAM *execution* test (`testing/sdramexec.asm`) — fetch-from-SDRAM diagnostic

After the relocation/widening and the download-FSM cooldown fix, a `.BIN`
still ran from **block RAM** but not from **SDRAM**, while the SDRAM
**memory** tests (`testing/sdramtest.asm`) continued to pass. The memory
tests only ever do **data** accesses (`LD (HL),A` / `LD A,(HL)`,
direct-access port) into a paged window while the test code itself keeps
running from block RAM. They never **fetch and execute instructions** out
of SDRAM — which is exactly what a boot image must do. `sdramexec.asm`
isolates that missing case.

It is built to a flat `.BIN` and loaded into **block RAM** (the known-good
path), then:

1. Maps SDRAM physical page 4 (physical `0x010000`) into **frame 1**
   (logical `0x4000..0x7FFF`) via `OUT (0xB1)` / `OUT (0xB5)`. Frame 1 is
   used so the test's own code (frames 0–2) and stack/scratch (frame 0)
   are undisturbed.
2. Copies a tiny self-contained subroutine into `0x4000` with `LDIR`
   (the proven data-write path).
3. Reads the copy back byte-for-byte and verifies it (data-path sanity —
   confirms the bytes really landed in SDRAM before trying to run them).
4. `CALL 0x4000` to **fetch and execute the routine straight out of
   SDRAM**, repeated `EXEC_RUNS` (16) times to catch intermittent /
   non-deterministic fetch failures. The routine sums a 5-byte table and
   adds a constant, returning a known value (`0xC3`); a correct return
   proves real multi-instruction fetch (including a `DJNZ` loop branch)
   from SDRAM, not a lucky single byte.

Each stage prints PASS/FAIL on the serial console.

**Position independence:** the Z-80 has no PC-relative `CALL`, so rather
than relocating the routine's self-references, the routine has *none*: its
only data (the sum table) lives at a **fixed block-RAM scratch address**
(`srctn_tab`, filled at runtime) that is identical whether the code runs
from block RAM or SDRAM. The copied body is just register ops, an
immediate-loaded pointer to that fixed table, a `DJNZ` loop, and `RET` —
all inherently relocatable.

**Interpreting the result:**
- *Copy+verify passes but EXECUTE fails (or is flaky)* → the fault is
  specifically in the **SDRAM instruction-fetch / wait-state path** (the
  `S_IDLE→S_REQ→S_DONE` SDRAM client FSM interacting with the Z-80 M1
  opcode-fetch cycle and `wait_n`), which is the same path a boot image
  depends on and the prime remaining suspect for the boot failure.
- *Both copy+verify and EXECUTE pass* → SDRAM fetch is sound, pushing the
  boot failure back toward the download write/handshake or the
  `bin_loaded`/frame-0 switch-over.

Build: `pasmo --bin testing/sdramexec.asm testing/sdramexec.bin` (≈1.8 KB
flat binary, entry at `0x0000`).

### Wait-line phase race: intermittent off-by-one on execute-from-SDRAM (RESOLVED)

> **Resolved** by the `S_DONE` wait-release phase guard — see "Session
> update — SDRAM reliability fixes" at the end of this file and
> `SDRAM-review-handoff.md`. The narrative below is kept for history.

**Symptom (after the S_GAP deadlock fix below).** `sdramexec.bin` loaded into
block RAM runs the routine out of SDRAM and *mostly* returns the correct
`0xC3`, but **intermittently** one run in ~16 returns `0xC4` (one too high),
e.g.:

```
EXECUTE from SDRAM: .....got=C4 ..........
RESULT: SDRAM EXECUTION FAILED (fetch path)
```

`0xC4 = 0xC3 + 1`: the routine's table sum came out `0x100` instead of
`0xFF` — i.e. exactly one instruction in the fetched-from-SDRAM routine
mis-executed on that run. The failure is non-deterministic (different run
each time), which points at a timing/CDC race rather than a logic error.

**Hypothesis (unconfirmed).** The SDRAM client FSM and the MMU run on the
fast 50 MHz `clk`, but the Z-80 (`t80s`) is clocked by `cpuClock` (a `clk/5`,
~10 MHz *derived clock*, not a clock-enable). The combined `cpu_wait_n` is
fed straight to the core, so the FSM can change it on the same `clk` edge
that is also a `cpuClock` edge, leaving little setup margin.

**ATTEMPTED FIX — REVERTED (regression).** A phase-aligned wait flop
(`cpu_wait_n_sync`) that applied stalls immediately but deferred wait
*releases* to the `cpuClock`-low phase was tried. On hardware it was a
**regression**: the CPU appeared to reset when loading/running
`sdramexec.bin`, and even the BASIC "ROM" no longer started. The change was
rolled back in full (`MicrocomputerZ80CPM.vhd` restored to feeding
`cpu_wait_n` directly to the core). **Do not re-apply that approach** without
understanding why it broke normal operation — most likely it interfered with
the MMU's own single-cycle `mmu_cpu_wait` handshake and/or the normal
(non-SDRAM) cycle timing the whole machine depends on, effectively stalling
or mis-timing every cycle, not just SDRAM ones.

This off-by-one remains **OPEN**. Next investigation should:
- Confirm the failing instruction with a targeted diagnostic (re-read the
  SDRAM bytes on mismatch; dump A/PC) before changing RTL.
- If it is the wait CDC, gate any phase-alignment to SDRAM cycles ONLY
  (`phys_in_sdram`), never touching MMU/normal-cycle wait behaviour, and
  prove it in simulation against a normal ROM/RAM cycle first.

### SDRAM client FSM: back-to-back request deadlock (root cause of the execute-from-SDRAM hang)

**Symptom.** With `sdramexec.bin` loaded into **block RAM** (frame 0 = block
RAM, the known-good boot path), the test prints `EXECUTE from SDRAM: ` and
then **hangs** — the `CALL 0x4000` into SDRAM never returns. No progress
dots, no `got=` value, no `RESULT:` verdict. Yet the preceding copy and
data-path **verify** of the very same SDRAM bytes pass.

**Root cause — a clock-domain-crossing deadlock on tightly spaced requests.**
The SDRAM request is handed from the 50 MHz `clk_sys` FSM to the 112 MHz
`clk_ram` controller through a level handshake in `MultiComp.sv`
(lines ~266-309): the request level `cpu_req_level = sdram_we_mux |
sdram_rd_mux` is passed through a 2-FF synchroniser (`req_sync`) and a new
transaction is launched **only on its rising edge** (`req_sync[1] &
~req_seen`). For that rising edge to be detectable, the request level must
first be observed **low** by the synchroniser between transactions.

A data-only test (`sdramtest.asm`, which copies with `LDIR`) always supplies
that low gap "for free": between any two SDRAM data accesses the CPU runs
many **non-SDRAM** cycles (opcode fetches and the source byte read, all from
block RAM), so `cpu_req_level` is low for a long time and the synchroniser
always re-arms.

**Instruction fetch from SDRAM removes the gap.** When code executes *out of*
SDRAM, consecutive M1 opcode fetches are back-to-back SDRAM reads with only a
short refresh phase between them. The old FSM dropped its strobe in `S_DONE`
and immediately allowed the next request from `S_IDLE`, so two successive
SDRAM accesses could merge into one **continuously-high** `cpu_req_level` as
seen by the 112 MHz synchroniser — it never observes the intervening low,
never detects a fresh rising edge, never launches the second transaction.
The controller therefore never pulses `ready`, the FSM is stuck in `S_REQ`,
`wait_n` stays low, and **the Z-80 hangs** mid-routine. This is exactly the
"runs fine from block RAM, hangs the instant it is CALLed in SDRAM" symptom,
and it is invisible to the data-only tests for the gap reason above.

**The fix — an explicit inter-request dead-time state (`S_GAP`).** A fourth
FSM state was added (`MicrocomputerZ80CPM.vhd`). After `S_DONE` (once the CPU
drops its read/write strobe) the FSM enters `S_GAP`, holding `sdram_we`/`rd`
**low** for a small counted number of `clk_sys` cycles (`sdram_gap_cnt`, 3
cycles) before returning to `S_IDLE` to accept the next request. Because
`clk_ram` (112 MHz) is ~2.24× `clk_sys` (50 MHz), 3 `clk_sys` cycles of
enforced low guarantee ≥2 `clk_ram` edges sample the request level low, so
the synchroniser re-arms and the next SDRAM access is always seen as a fresh
rising edge. The dead time is incurred only between SDRAM transactions and
does not affect non-SDRAM cycles.

State graph is now `S_IDLE → S_REQ → S_DONE → S_GAP → S_IDLE`.

### SDRAM client FSM hardened against the M1 opcode-fetch / refresh hazard

Investigation of the SDRAM **instruction-fetch** path (the one execution and
boot use but the data-only memory tests do not) also found a separate
structural hazard in the SDRAM client FSM (`MicrocomputerZ80CPM.vhd`) around
the Z-80 **M1 opcode fetch** (relevant specifically when frame 0 maps to
SDRAM, i.e. a `.BIN` booted directly into SDRAM).

**The hazard.** On an M1 fetch the T80 core asserts `MREQ` **twice** within
one machine cycle:
- **T2** — the data phase, with `RD` also asserted (the opcode read), and
- **T3** — the *refresh* phase, with `RD`/`WR` deasserted and the refresh
  address `I:R` driven on the bus (`Components/Z80/T80.vhd:411-415`,
  `T80s.vhd:163-165`).

With `I = 0` the refresh address `0x00:R` decodes to **frame 0**. When
frame 0 maps to **SDRAM** (the boot-from-`.BIN` case, where frame 0 = SDRAM
page 0), the refresh phase *also* decodes as SDRAM, so `mmu_req_mem_out`
stays continuously high from the T2 data phase straight into the T3 refresh
phase — there is **no clean `MREQ = 0` gap** between them. The old FSM keyed
its `S_DONE → S_IDLE` exit on `mmu_req_mem_out = '0'`; because the CPU runs
on the ~10 MHz `cpuClock` while the FSM samples at 50 MHz, whether the FSM
caught the momentary `MREQ` deassert at the T2→T3 boundary was
**clock-alignment dependent → non-deterministic**. This is exactly the
"runs from block RAM, fails non-deterministically from SDRAM" signature, and
it is invisible to `sdramtest.asm` (whose code runs from block RAM and only
*data*-accesses SDRAM, so it never issues an M1 fetch to SDRAM).

**The fix.** Key the FSM's `S_DONE` exit (and the `S_IDLE` re-arm) off the
actual **read/write strobe** (`mmu_req_read` / `mmu_req_write`) instead of
`MREQ`. Both strobes are deasserted in T3 (`RD_n = WR_n = 1`), so:
- the `S_DONE → S_IDLE` boundary is the clean RD/WR falling edge, immune to
  the T3 refresh `MREQ` pulse; and
- a refresh cycle (MREQ high, RD/WR low) can never start a spurious SDRAM
  access, even when frame 0 maps to SDRAM.

The strobe-based exit is also inherently safe against re-triggering the same
read inside a wait-stretched T2: while the CPU is still wait-stated, `RD`
remains asserted, so the FSM stays in `S_DONE` until the CPU actually
advances past T2 and drops `RD`. (A timing model across SDRAM-read latencies
of 2–25 `clk` cycles confirmed the fix introduces no data mismatch, no
spurious refresh-triggered request, and no same-cycle re-trigger.)

**Note on the execution test vs. the real boot.** In `sdramexec.asm` the
`.BIN` is loaded into **block RAM**, so frame 0 maps to block RAM and the M1
**refresh** address decodes to block RAM (not SDRAM) while the executed code
in frame 1 is fetched from SDRAM. That still exercises SDRAM M1 fetch (and
the hardened exit), but it does **not** reproduce the worst case where the
refresh address itself decodes to SDRAM. To stress that exact boot
condition, either load the `.BIN` into SDRAM (frame 0 → SDRAM) or extend the
execution test to map the SDRAM page into **frame 0** and run from there.

### Legacy SRAM device removed (`MicrocomputerZ80CPM.vhd`)

The dormant external-SRAM interface inherited from Grant Searle's original
MultiComp has been deleted. It was never connected at the top level
(`MultiComp.sv` left all `sram*` ports open) and its chip-select never
fired in the MMU/SDRAM memory map. Removed:

- Entity ports `sramData`, `sramAddress`, `n_sRamWE`, `n_sRamCS`,
  `n_sRamOE`, `n_sRamLB`, `n_sRamUB`.
- Signals `n_externalRamCS`, and the unused `internalRam2DataOut` /
  `n_internalRam2CS`.
- The `sramData when (n_externalRamCS = '0')` arm of the `cpuDataIn` bus
  isolation mux.

No `MultiComp.sv` change was needed (the ports were unconnected). This
addresses outstanding-work item #7 (clean-up legacy memory device).

#### Z2-compatible low-byte write (MMU.vhd)

Writing a frame's low byte (ports +0..+3) now clears the entire mapping
register first, forcing the high byte (bits 15:8) to 0. Rationale: Z2 MMU
software only ever writes the 8-bit page number via the low-byte ports;
without this, a stale high byte left by 128 MB-aware code could leave such
a write pointing at an unexpected high page. Clearing on low-byte write
guarantees a low-byte-only write always lands in the low 256 pages,
regardless of prior state. To select a page >= 256, write the low byte
first, then the high byte (+4..+7); the high-byte write does not disturb
the low byte. Implemented as two sequential signal assignments in the
register process (whole-register clear, then low-byte overwrite — the
later slice assignment wins for bits 7:0).

#### Stale-read-by-one fix (SDRAM client FSM, `MicrocomputerZ80CPM.vhd`)

The first SDRAM read after any change initially returned the *previous*
transaction's byte; the second/third reads were correct. Root cause: in
`S_REQ` the FSM latched `sdramReadData <= sdram_dout` **and** released the
CPU wait (`sdram_wait_n <= '1'`) on the *same* clock edge. Because
`sdramReadData` is a registered assignment, its new value is not visible
until after that edge, so the Z-80 sampled `cpuDataIn` (→ `sdramReadData`)
while it still held the previous value. Fix: hold the wait through `S_REQ`
and release it one cycle later in `S_DONE`, after `sdramReadData` is
stable (matching the FSM's own documented intent). This also explains the
earlier intermittent `FLAKY-READ` failures — retries "passed" because the
second read caught up. Verified by the 3-read and A/B/C/D BASIC tests and
a clean soak.

### SDRAM controller extended to full 128 MB (dual-device shared bus)

Commit `98bb963`. The XSDS expansion board carries two AS4C32M16SB devices
on a single shared 16-bit bus; **device 1's chip-select is the inverted
copy of device 0's**, so the single FPGA `SDRAM_nCS` pin selects between
them. (`SDRAM2_*` in the MiSTer framework is a *separate* expansion board,
not the second device on this module — an easy and important point to get
wrong.) The CoCo3 `sdram_32r8w` controller, which upstream reached only
32 MB of one device with the wrong row/bank/col split, was extended:

- Address ports widened 25 → 27 bits.
- Correct per-device decomposition (AS4C32M16SB = 4 banks × 8192 rows ×
  1024 cols × 16 bit = 64 MB/device):
  ```
  addr[26]    = chip   -> SDRAM_nCS (device 0 / 1)
  addr[25:13] = row    (13 bits)
  addr[12:11] = bank   (2 bits)
  addr[10:1]  = column (10 bits)
  addr[0]     = byte within the 16-bit word (DQM select)
  ```
- `SDRAM_nCS` driven from a `chip` register loaded with `addr[26]` at
  command time (was hardcoded 0).
- **Two-pass init**: `STATE_STARTUP` runs the precharge/refresh/load-mode
  sequence once per device (via an `init_chip` bit) before entering IDLE.
- **Alternating refresh**: refresh toggles `chip` each interval so both
  devices are refreshed; `cycles_per_refresh` halved to `14'd390`
  (`(64ms/8192 @ 100MHz)/2`) so each device still meets its 7.8 µs row
  refresh period.
- `MultiComp.sv` CDC adapter passes the full `sdram_addr_mux[26:0]` (no
  longer truncated to 25 bits) into a 27-bit `ram_addr` and the widened
  `sdram_cpu_addr`.

All `sdram2.sv` divergences from upstream are marked `LOCAL MOD`. The
prior 32 MB single-device config is preserved at git tag
`sdram-32mb-working` (`ff7a1a0`) as a rollback point.

### MMU direct-access window — verified on hardware

The MMU's "direct access" window (ports `0xB8..0xBC`: a 4-byte
little-endian physical-address pointer at `+8..+11` plus a data port at
`+12`) is now **proven on real DE10-Nano silicon**, covering the full
128 MB address space. The feature itself was already in the build
(committed in `ff7a1a0`); this entry records its hardware verification.

Verification was done with the BASIC test program
`testing/directaccess.bas` (a scratch test, not tracked in git), which
exercises:

1. **Single-byte R/W** — write a byte through `OUT &HBC`, reload the
   pointer, read it back through `INP(&HBC)`.
2. **Pointer post-increment** — write four consecutive bytes with a
   single pointer setup (relying on the auto-increment), reload, and read
   four bytes back. Confirms the post-increment fires on **both** reads
   and writes (it is triggered by the `+12` access ending, independent of
   direction).
3. **Direct write vs windowed read** — direct-write at a page's physical
   base, then read the same bytes through the normal frame-3 `PEEK`
   window. Confirms both paths address the same physical cells.
4. **Windowed write vs direct read** — the reverse cross-check (`POKE`
   through the window, `INP` through direct access).
5. **High address / upper device** — direct R/W at physical `0x04E20000`
   (page 5000, > 64 MB), exercising pointer bit 26 and the second
   AS4C32M16SB device.

All subtests pass. This validates the direct-access address rewrite
(`req_mem_out` forced high, `req_io_out` low, `address_out` driven from
the pointer), the one-cycle `cpu_wait` pulse for synchronous memory, the
exclusion of port `+12` from the MMU read-back mux (so data flows through
the block-RAM/SDRAM path rather than the MMU register file), and the
27-bit pointer reaching the upper SDRAM device.


### Loadable Boot ROM (`.BIN`) and RAM-disk (`.DSK`) images from the OSD — HDL implemented, hardware test pending

The OSD file-download feature is implemented across `MultiComp.sv` (top
level) and `MicrocomputerZ80CPM.vhd` (CPM core). The user can select a
`.BIN` boot image and one or more `.DSK` RAM-disk images in the MiSTer OSD;
both are streamed into SDRAM via the HPS `ioctl` download interface. No
`sys/` files and no `.qsf`/IP changes were needed (both edited files are
already in the build; `hps_io` is part of `sys.qip`).

**Config string (`MultiComp.sv`):** two generic load entries added —
`"F1,BIN;"` (load index 1) and `"F2,DSK;"` (load index 2). The explicit
index digits give deterministic `ioctl_index[5:0]` values for HDL decode.

**`hps_io` ioctl ports wired:** `ioctl_download`, `ioctl_index`,
`ioctl_wr`, `ioctl_addr` (27-bit byte offset within the file),
`ioctl_dout` (8-bit), and `ioctl_wait`. None were connected before.

**Target physical address mapping (`MultiComp.sv`):**
- `.BIN` (index 1): SDRAM physical `0x000000 + ioctl_addr` (≤512 KB). Boots
  at `0x0000`.
- `.DSK` (index 2): SDRAM physical `base + ioctl_addr`, where
  `base = 128MB - (slot+1)*8MB` and `slot = ioctl_index[15:6]`. The first
  RAM disk lands in the **top 8 MB** (`0x7800000`); each additional image
  is placed 8 MB lower. With the single `"F2,DSK;"` entry the slot is 0;
  adding more `F,DSK` entries (or HPS multi-load) increments the slot
  automatically — this is the **multi-DSK index decode** (`localparam`s
  `SDRAM_TOP`/`DSK_IMAGE_SIZE`, wires `dl_dsk_slot`/`dl_dsk_base`).

**Write path:** downloads reuse the **existing CPU-port SDRAM CDC adapter**.
During any download the whole CPM core is held in reset (the top-level
`reset` wire now includes `ioctl_download`), so the adapter is otherwise
idle and there is no contention. A small `clk_sys` handshake FSM latches
each byte on a synchronized `ioctl_wr` edge, drives the muxed
`sdram_addr_mux`/`sdram_din_mux`/`sdram_we_mux` (overriding the CPU client
while `ioctl_download` is high), **holds** the write-request level until the
adapter pulses `sdram_ready_mux`, and asserts `ioctl_wait` for the whole
in-flight window so HPS throttles the byte stream until each byte is
committed.

**Boot-source latch + auto-reset (`MultiComp.sv`):** a `bin_loaded`
register is set on the falling edge of a `.BIN` download and persists until
a genuine hard reset (`RESET`/OSD Reset/`status[0]`). A `dl_reset_stretch`
counter pulses the CPU reset for ~65 k cycles after any download completes
so the Z-80 restarts cleanly into the new image; this stretch does **not**
clear `bin_loaded`, so the freshly-loaded BIN boots.

**Critical detail — separate SDRAM init reset:** the SDRAM controller's
`.init` is driven by a **new, narrower** `sdram_init_reset` wire
(`RESET | status[0] | buttons[1] | reset_from_mount`) — explicitly NOT the
expanded `reset` — so the controller is not re-initialized during a
download (which would wipe the bytes being streamed in) or during the
post-download CPU-reset stretch.

**CPM core changes (`MicrocomputerZ80CPM.vhd`):** new input port
`bin_loaded` (defaulted `'0'`). When high:
- the boot ROM overlay decode (`n_basRomCS`) is forced inactive, and
- `phys_in_blockram` is forced low so the low 64 KB is served from SDRAM
  (where the BIN was written) rather than block RAM; `n_internalRam1CS`
  follows `phys_in_blockram`, so block RAM is deselected automatically and
  the `cpuDataIn` mux returns `sdramReadData` for `0x0000+`.

Net effect: with a BIN loaded, ROM and block RAM are disabled and the Z-80
boots the loaded image from physical/logical `0x0000` out of SDRAM, exactly
as required. With no BIN loaded (`bin_loaded = 0`) behaviour is unchanged
(built-in 8 KB ROM boot, block RAM at `0x0000`).

**Debug option — `.BIN` into block RAM (OSD `status[13]`).** Early
hardware testing showed a loaded `.BIN` printing its initial prompt but then
behaving unpredictably, suggesting either a faulty load or an SDRAM-path
problem. To isolate the two, a new OSD toggle `"OD,Boot Load Target,SDRAM,
Block RAM;"` (`status[13]`) routes a `.BIN` into the on-chip 64 KB block RAM
instead of SDRAM:
- `MultiComp.sv`: `dl_to_bram = ioctl_download & dl_is_bin & status[13]`.
  When set, the SDRAM download FSM is idled and a one-cycle-per-byte
  block-RAM write strobe (`dl_bram_we_r`/`dl_bram_addr_r`/`dl_bram_data_r`,
  address = `ioctl_addr[15:0]`) is driven into the CPM core. DSK images
  (8 MB) ignore this and always go to SDRAM.
- `MicrocomputerZ80CPM.vhd`: new inputs `boot_to_blockram`,
  `dl_bram_addr/data/we`. The block RAM's `address/data/wren` are muxed to
  the download port while `dl_bram_we = '1'` (CPU is in reset then, so no
  contention). When `boot_to_blockram = '1'`, `phys_in_blockram` is NOT
  forced off by `bin_loaded`, so block RAM stays enabled and serves the low
  64 KB; only the ROM overlay is disabled, so the BIN runs from `0x0000` out
  of block RAM. Note the BIN's low 64 KB only fits block RAM, so images
  larger than 64 KB cannot be fully tested this way — it is purely a
  diagnostic to confirm the load mechanics and CPU execution independent of
  SDRAM.

**Hardware test results (current state):**
- **Block RAM target (`status[13]=1`): WORKS reliably.** A `.BIN` loaded
  into block RAM boots and runs as expected. This confirms the OSD download
  mechanics (file streaming, `ioctl_*` decode, `bin_loaded` latch,
  auto-reset, ROM-overlay disable, and Z-80 execution from `0x0000`) are all
  correct, and isolates the remaining fault to the **SDRAM data path**.
- **SDRAM target (`status[13]=0`): DOES NOT WORK.** The same `.BIN` routed
  into SDRAM does not run correctly. Because the block-RAM path proves the
  load/decode/boot machinery is sound, the problem is specifically in
  reading and/or writing SDRAM (controller, CDC adapter handshake, address
  mapping, or byte lane/timing) — not in the download or boot logic.

**Next diagnostic step — SDRAM memory-test program.** To characterize the
SDRAM fault independently of the boot image, a standalone Z-80 SDRAM memory
test (`testing/sdramtest.asm`) is booted from **block RAM** (the known-good
path) and exercises the SDRAM through the CPU's normal MMU window. It writes
and reads back known patterns and reports pass/fail and the failing
address/bit, so we can tell whether the SDRAM is dead, stuck, mis-addressed,
or bit-laned wrong. See "SDRAM memory-test program" below.

**Verification status:** HDL edits are concurrent-assignment / FSM logic;
no local simulator is available for this design (`MicrocomputerZ80CPM.vhd`
pulls in Quartus IP and Synopsys `std_logic_arith`/`std_logic_unsigned`,
which the installed GHDL cannot analyze; `MultiComp.sv` has no SV linter in
the environment). Verification is via Quartus compile + DE10-Nano hardware.

**Open items for hardware bring-up:**
1. ~~Confirm a known-good `.BIN` boots from `0x0000`~~ — **done for block
   RAM; SDRAM path confirmed broken (see test results above).**
2. **Diagnose the SDRAM data path** using the block-RAM-booted memory test
   (`testing/sdramtest.asm`).
3. Confirm `.DSK` bytes land at physical `0x7800000` (e.g. via the verified
   MMU direct-access port / a BASIC PEEK through the frame-3 window). Likely
   blocked behind the SDRAM-path fix.
4. CDC nicety: `ioctl_wait`/`dl_busy` is generated in `clk_sys` and consumed
   in hps_io's `CLK_50M` domain (both ~50 MHz PLL taps). It is a slow level
   and held for the whole transaction, so a direct connection is acceptable
   for bring-up; revisit with an explicit synchronizer if any
   write-throttle glitches appear.
5. **Software (RomWBW side, not HDL):** the RAM-disk driver must access the
   8 MB image at physical `0x7800000` via the MMU (paging the window) or the
   MMU direct-access port. Out of scope for this HDL change.

### SDRAM memory-test program (`testing/sdramtest.asm`)

A standalone Z-80 diagnostic that exercises SDRAM independently of the boot
image, to localize the SDRAM-path fault described above. It is assembled to a
flat binary and **loaded into block RAM** (OSD "Boot Load Target = Block RAM",
the known-good path), then run from `0x0000`. It runs **two phases** that reach
SDRAM by the two different routes the hardware provides, so a pass/fail split
between them localizes the fault.

Results are printed on the serial console (6850 ACIA, `io2`): status/control
at `0x82` (bit1 `0x02` = TX-ready/TDRE), data at `0x83`.

#### Phase 1 — direct-access port (small region) — PASSES on hardware

The CPU's low 64 KB of *physical* space is the on-chip block RAM, where the
test itself runs; SDRAM only exists at physical `0x010000`+. Phase 1 touches
SDRAM through the **MMU direct-access port** so it never disturbs its own code:
- `0xB8..0xBB` — 27-bit physical pointer, little-endian (write low byte first).
- `0xBC` — data port: each `IN`/`OUT` performs a physical memory cycle at the
  pointer and then **post-increments** the pointer by 1. The CPU is auto
  wait-stated until the access completes, so no polling is needed.

Region: configurable via `SDB0..SDB3` (base) and `TEST_PAGES`; default 256
256-byte pages from physical `0x010000` → the first **64 KB** of SDRAM, kept
small so it finishes quickly. **This phase PASSES on hardware** — the raw SDRAM
array and the direct-access read/write path are good.

#### Phase 2 — MMU-paged sweep (the path real software uses)

Because Phase 1 passes, the remaining suspect is the **normal paged-access
path** that CP/M / RomWBW actually use. Phase 2 maps each 16 KB *physical*
SDRAM page, in turn, into the unused top 16 KB of the Z-80's logical space
(**frame 3, logical `0xC000..0xFFFF`**) via the MMU mapping registers, then
tests that page with ordinary CPU memory accesses (`LD (HL),A` / `LD A,(HL)`):
- Map page `N` into frame 3: `OUT (0xB3),N_lo` (low byte — clears the whole
  map register first, then sets page bits 7:0) then `OUT (0xB7),N_hi` (high
  byte — page bits 12:8; `physical_page_bits = 13`).
- Sweeps every 16 KB SDRAM page above the block-RAM overlap, `PAGE_FIRST=4`
  (physical `0x010000`) .. `PAGE_LAST=8191` (top of the 128 MB / 27-bit space).
  Both configurable.
- Prints a **running per-page progress line** `page NNNN  errs=EEEE` ending in
  a bare CR so it overwrites in place on a serial terminal, plus a **running
  16-bit byte-error tally** (`perrcount`).

The program runs from frames 0–2 (`≤0xBFFF`) and the stack/scratch live in
frame 0, so remapping frame 3 never touches its own code.

#### Tests (comprehensive pattern set, used by both phases)

Each writes the whole region/window then reads it back and verifies:
1. **Stuck-data fills** `0x00`, `0xFF`, `0xAA`, `0x55` — stuck-at / shorted
   data bits.
2. **Address-in-data** — Phase 1: byte = `addr_lo XOR addr_mid`. Phase 2: byte
   = `logaddr_lo XOR logaddr_hi XOR page_lo`, mixing in the page number so it
   also catches **page-to-page aliasing** (a page wrongly mapped to another
   page's storage reads back the wrong value).
3. **Walking-ones** `01,02,04,…,80` repeating — bit-to-bit shorts / swapped
   bit lanes.

On the first mismatch of each Phase-1 test it prints
`MISMATCH @XXXXXX exp=EE got=GG` (physical address, low 24 bits). On the first
mismatch *per page* in Phase 2 it prints
`PAGE pppp @LLLL exp=EE got=GG` (physical page number and the LOGICAL window
address `0xC000..`), then suppresses further detail lines for that page (the
tally still counts every bad byte). A combined summary prints the Phase-1
failed-test count and the Phase-2 byte-error count.

#### Build

```sh
pasmo --bin testing/sdramtest.asm testing/sdramtest.bin
```
Produces a ~1.8 KB flat binary (entry `DI; LD SP,0x0A00; …` at `0x0000`).
`pasmo` is the assembler used (installed from the distro package); no Z-80
assembler ships in this repo's toolchain otherwise.

#### Interpreting the output

- *Phase 1 passes (confirmed) but Phase 2 fails* → the fault is in the
  **paged-access path**, i.e. the MMU frame-map → `sdram_addr` translation or
  the read mux for paged (non-direct) cycles — NOT the raw SDRAM array. This is
  the same path the boot-from-SDRAM image uses, so it is the prime suspect for
  the original failure.
- *Both phases pass* → SDRAM and both access paths are good; the boot-from-
  SDRAM failure is then most likely in the **download write FSM / CDC
  handshake** (`dl_we` hold vs `sdram_ready_mux`), the
  **`bin_loaded`/`phys_in_blockram` switch-over** that re-routes `0x0000` to
  SDRAM, or **timing** of the streamed write vs the auto-reset.
- *Stuck-data fails (all same bit)* → dead/stuck data lane or the controller
  never completing the cycle.
- *Address-in-data fails but fills pass* → address-line / decode / aliasing
  fault (within a page, or page-to-page in Phase 2).
- *Walking-ones fails* → adjacent data-bit short or swapped byte lanes.

### Known issues (acknowledged, not blocking)

#### Pre-existing setup-timing violation in `SBCTextDisplayRGB`

After the MMU/SDRAM integration, Quartus reports a setup violation on
the system PLL output (`clk_sys`, 50 MHz):

- **Worst-case setup slack**: -2.359 ns
- **TNS (Total Negative Slack)**: -264.109 ns across ~20 paths
- **Failing clock**: `emu|pll|pll_inst|...|PLL_OUTPUT_COUNTER|divclk`
- **Fmax achieved**: 40.46 MHz (against 50 MHz constraint)

All failing paths are inside the legacy `SBCTextDisplayRGB` text-mode
video controller. Specifically:

- **From**: `SBCTextDisplayRGB:io1|startAddr[5..6]` — the scroll-offset
  register, updated in a `falling_edge(clk)` process (`Components/TERMINAL/SBCTextDisplayRGB.vhd:410`).
- **To**: `DisplayRam2K:\GEN_2KATTRAM:dispAttRam|...|porta_address_reg0`
  — the attribute RAM's port-A address input, clocked on the rising
  edge of `clk`.
- **Launch-to-latch budget**: 10 ns (half a 20 ns period, because the
  launch is on the falling edge and the latch is on the rising edge).
- **Combinational delay**: 12.138 ns through ~30 logic levels.

The combinational chain is dominated by `Mod0|auto_generated|divider`
— a synthesized restoring divider implementing the `mod
CHARS_PER_SCREEN` operation in this concurrent assignment at
`SBCTextDisplayRGB.vhd:401`:

```vhdl
dispAddr <= (startAddr + charHoriz + (charVert * HORIZ_CHARS)) mod CHARS_PER_SCREEN;
```

**This violation pre-dates the MMU work.** None of the failing-path
nodes touch the MMU, SDRAM client FSM, block RAM rewiring, or any
other recent additions; the path is wholly inside legacy code that
has been in the build since the initial commit. The pre-MMU baseline
(`f4d6ab2`) almost certainly fails timing in exactly the same way.

The bitstream still builds, loads, and the legacy core has been
working on real DE10-Nano silicon, which suggests the actual silicon
delay at the operating temperature is comfortably below the slow-1100mV-100C
timing-model worst case used for sign-off.

**Decision: ignore for now.** Possible future fixes if it ever causes
real-world misbehaviour:

1. Register `dispAddr` (or its inputs) in a synchronous process so
   the `mod` operation has a full clock period to settle.
2. Replace `mod CHARS_PER_SCREEN` with conditional subtraction
   (cheap since the sum naturally wraps near `CHARS_PER_SCREEN`).
3. Add a `set_multicycle_path` constraint covering this specific
   register-to-RAM path. Cannot be added to `sys/sys_top.sdc` (that
   file is externally maintained). A project-level `MultiComp.sdc` now
   exists; this path is intentionally left unconstrained there so it
   stays visible until fixed in RTL (it is now the only setup
   violation in the design).

### Outstanding work toward the requirements above

1. **Hardware bring-up of the SDRAM controller**: **DONE.** The full
   128 MB is verified on real DE10-Nano silicon — byte-accurate writes,
   correct reads (after the stale-read fix), both devices initialised and
   refreshed. Verified via BASIC POKE/PEEK soak tests: a full-range soak
   (pages 4–2047) ran 76+ clean passes, and a 128 MB soak (pages 4–8191,
   crossing the device boundary at page 4096) plus a device-1 retention
   test all passed.
2. **Hardware bring-up of the front panel**: compile and load,
   confirm the WS2812 string lights up with the default identity map
   when software writes patterns to port 0x47, exercise the color
   stream at port 0xA3 (six bytes per LED, on-G/R/B then off-G/R/B),
   confirm the brightness scaler at port 0xA0 dims/brightens, and
   confirm the framebuffer mode at port 0xA4 + 0xA6.
3. **Widen `physical_page_bits`** from 8 to 13 once SDRAM access is
   proven, to expose the full 128 MB of physical address space.
   **DONE** — see "MMU widened to 13 bits (128 MB)" below.
4. **Revisit the MMU reset map** once experience with SDRAM access
   suggests a better default than identity (e.g. frame 3 pointing
   into SDRAM as a default "high memory window").
5. **Expand the front-panel capture chain**: once the basic 8-bit
   chain proves out, add a wider `Transparent_Capture_Chain` (or a
   `Universal_Capture_Chain` with `STRETCH_MASK` set on a few control
   bits) sourced from CPU/MMU/SDRAM control signals to drive a real
   blinkenlights display.
6. **Optional**: move the SDRAM to a dedicated higher-frequency clock
   (e.g. 100 MHz from a regenerated PLL) once basic operation is proven.
   **DONE** — the SDRAM controller runs on a dedicated `clk_ram`. 112 MHz
   showed marginal read-data capture (occasional first-read bit flips on
   DQ 7/3/1, data stored correctly); 100 MHz (`SDRAM_CLK_100` define) is
   clean over 356+ soak passes and is the shipping configuration.
7. **Clean-up legacy memory device** in `MicrocomputerZ80CPM.vhd` - 
   remove references to externalRam (`n_externalRamCS` and varous 
   `internalRam2` related signals. **DONE** — the external-SRAM entity ports
   (`sramData`, `sramAddress`, `n_sRam*`), `n_externalRamCS`, the unused
   `internalRam2DataOut` / `n_internalRam2CS`, and the SRAM arm of the
   `cpuDataIn` mux have been removed. See "Legacy SRAM device removed" above.
8. **Loadable Boot ROM (`.BIN`) / RAM-disk (`.DSK`) from OSD hardware
   bring-up**: HDL implemented across `MultiComp.sv` and
   `MicrocomputerZ80CPM.vhd` (see the progress entry above). Quartus-compile
   and test on silicon: (a) load a known `.BIN`, confirm it boots from
   `0x0000` after the auto-reset and that `bin_loaded` clears on OSD Reset;
   (b) load a `.DSK`, confirm bytes land at physical `0x7800000`; (c) wire
   the RomWBW RAM-disk driver to that physical base (software).

---

## Session summary / current state (end of 2026-06 SDRAM bring-up)

This captures where the project stands after the SDRAM bring-up and MMU
widening work, for whoever picks it up next.

### What works (verified on hardware)

- **128 MB SDRAM** fully functional: byte writes, reads, both AS4C32M16SB
  devices initialised and refreshed. See the soak-test results above.
- **MMU** widened to `physical_page_bits = 13` (27-bit / 128 MB physical
  address). Pages 0–3 = on-chip block RAM, pages 4–8191 = SDRAM.
- **Z2-compatible** low-byte mapping-register writes (clears the high
  byte).
- **MMU direct-access window** (ports `0xB8..0xBC`) verified on hardware:
  pointer R/W, post-increment on both reads and writes, agreement with
  the windowed `PEEK`/`POKE` path, and access to the upper SDRAM device
  via the 27-bit pointer. See "MMU direct-access window" above.
- **Front-panel LED subsystem** is in the build and instantiated, but
  **not yet bring-up-tested on hardware** (item 2 above).
- **CP/M 2.2 / 3.0 and BASIC** run as before (block RAM boot path
  unchanged).

### Build configuration

- **Single Quartus revision** `MultiComp` (the stale `MultiComp-lite`
  revision was removed — commit `bfd0cbc`).
- Build: `quartus_sh --flow compile MultiComp -c MultiComp` →
  `output_files/MultiComp.rbf`.
- **Clocks**: `clk_sys` = 50 MHz (Z-80 + CPM FSM); `clk_ram` = **100 MHz**
  (SDRAM controller), selected by the `SDRAM_CLK_100` define in
  `MultiComp.sv` (currently **enabled** — this is the shipping config).
  The PLL emits outclk_0=50, outclk_1=112, outclk_2=100 MHz. 112 MHz was
  rejected for marginal SDRAM read-capture timing.
- The SDRAM controller runs in its own clock domain; a 2-FF-synchronizer
  CDC adapter in `MultiComp.sv` bridges the 50 ↔ 100 MHz boundary.

### Key facts / gotchas for the next session

- **Dual-SDRAM topology**: one shared 16-bit bus, device 1's CS = inverted
  device 0 CS, so `SDRAM_nCS` (single pin) selects the device.
  `SDRAM2_*` = a *different* expansion board, NOT the second chip.
- **`SBCTextDisplayRGB` setup-timing violation** is pre-existing and
  ignored (see Known Issues) — not caused by any recent work.
- `sys/` files must never be modified (externally maintained ARM
  interface).
- PLLs are generated IP — regenerate via MegaWizard, never hand-edit.
  Regeneration touches only `rtl/pll*` files, not the `.qsf`/`.qpf`.
- Rollback tag `sdram-32mb-working` (`ff7a1a0`) = last 32 MB single-device
  config.

### Git state at session end

- Branch `louie`. The SDRAM/MMU bring-up commits are pushed to
  `origin/louie` (notable: `bfd0cbc` remove lite, `98bb963` 128 MB SDRAM,
  `ff7a1a0` MMU 128 MB + Z2 + stale-read fix, `cfcc8fc` 100 MHz, `2a88f1c`
  PLL regen, `c531ead` SDRAM bring-up summary).
- This direct-access verification update is committed on top and tagged
  `mmu-direct-access-working`.
- Incidental Quartus housekeeping churn (`MultiComp.qsf`, `build_id.v`)
  remains uncommitted by design.

## Suggested next steps (priority order)

1. **Implement "RAM Disk" access inside of Camel FORTH. 
2. **Front-panel hardware bring-up** (outstanding item 2) — the subsystem
   is wired but never lit on real hardware.  THe subsystem needs to be
   modified to shift data out starting with the most significant bit (MSB)
   first. 
3. **MMU reset map** (item 4) — decide on a sensible default beyond the
   placeholder identity map now that SDRAM is real.
4. **Legacy memory cleanup** (item 7) — remove dead `externalRam` /
   `internalRam2` signals from `MicrocomputerZ80CPM.vhd`.
5. **Begin the RomWBW port** — the original project goal. The 128 MB
   paged-memory foundation (MMU + SDRAM, with a verified direct-access
   window for inter-bank copies) is now in place to host it.

---

## Session update — sustained/back-to-back SDRAM access re-investigation

This picks up the two OPEN items from the sections above ("Wait-line phase
race: intermittent off-by-one on execute-from-SDRAM" and "SDRAM client FSM:
back-to-back request deadlock"). Despite the `S_GAP` dead-time state and the
stale-read-by-one fix already in the tree, the underlying symptom is still
present and was re-reported directly against current hardware:

- SDRAM **passes** discrete/data-only tests (`testing/sdramtest.asm`, both
  the direct-access phase and the MMU-paged sweep) and code executes fine
  from **block RAM**.
- SDRAM **execution still fails/hangs or is flaky** (consistent with the
  documented `0xC3`→`0xC4` off-by-one).
- **Back-to-back memory cycles corrupt data**, specifically reported for a
  rapid, repeated read of SDRAM through the MMU direct-access port (an
  `INIR`-style access pattern) — a new, more specific report than the
  earlier general "execute from SDRAM" symptom.

### Architecture recap (for a fresh reader)

The read/write path a Z-80 memory or direct-access cycle takes:

```
Z-80 (t80s, clocked by cpuClock ~10 MHz, a /5 divider off clk_sys)
  -> MMU (Components/alancox/MMU.vhd, clk_sys 50 MHz)
       - frame-mapped access: address_out = mmu_frame(sel) & offset
       - direct-access (+12): address_out = pointer; single 1-cycle cpu_wait
  -> SDRAM client FSM (MicrocomputerZ80CPM.vhd:664, clk_sys 50 MHz)
       S_IDLE -> S_REQ -> S_DONE -> S_GAP -> S_IDLE
       stalls the CPU (sdram_wait_n) until the controller reports `ready`
  -> CDC adapter (MultiComp.sv:260-320, clk_sys 50 MHz <-> clk_ram)
       level+edge-triggered handshake: cpu_req_level is 2-FF synced into
       clk_ram and a new transaction is launched ONLY on its rising edge —
       this requires the request level to go LOW between accesses, which is
       exactly what S_GAP is there to guarantee.
  -> sdram_32r8w controller (Components/SDRAM/sdram2.sv, clk_ram)
       CAS_LATENCY=3, dual AS4C32M16SB devices, alternating refresh.
```

### New concrete finding: PLL frequency mismatch vs. documented intent

`MultiComp.sv:491` has `` `define SDRAM_CLK_100 `` **enabled**, routing
`clk_ram = clk_ram_100 = outclk_2`. But the actual generated PLL
(`rtl/pll/pll_0002.v`) emits:

```
output_clock_frequency1("111.538461 MHz")   -- outclk_1 ("112 MHz" tap)
output_clock_frequency2("96.666666 MHz")    -- outclk_2 ("100 MHz" tap)
```

i.e. the "100 MHz" fallback is actually running at **96.67 MHz**, not 100,
and the "112 MHz" tap is 111.54 MHz. This is close enough that
`CAS_LATENCY=3` and the refresh-interval constant (`cycles_per_refresh =
390`) still hold with margin, and the `S_GAP` dead-time (3 `clk_sys` cycles)
is still comfortably long enough for the `clk_ram` 2-FF synchroniser at
either frequency. So this mismatch is probably **not** the root cause, but
it should still be corrected (regenerate the PLL to the documented 112/100
MHz) so the `clk_ram`:`clk_sys` ratio the gap arithmetic assumes is actually
true, removing one variable from future debugging.

### Ranked hypotheses for the sustained-access fault

1. **Stale-read / wait-release race between the 50 MHz control logic and the
   10 MHz derived `cpuClock` (most likely).** `cpuClock` is a free-running
   `/5` counter (`MicrocomputerZ80CPM.vhd`, `cpuClkCount`/`cpuClock`
   process), not a clock-enable — the T80 core's `CEN` is hardwired to `'1'`
   in `T80s.vhd:115` and the real gating happens via the derived clock
   itself. `sdramReadData` and `sdram_wait_n` are both driven at 50 MHz
   (`clk_sys`), but the Z-80 only samples them at `cpuClock` edges
   (10 MHz, 3/5 duty cycle). Under a **single, isolated** access there is
   comfortable slack (this is why discrete probes and the paged sweep
   pass). Under **back-to-back** access, successive transactions complete
   at different phases of the 5-cycle `cpuClock` window, and if a
   transaction's data-latch/wait-release lands unfavourably relative to the
   next `cpuClock` sampling edge, the CPU can capture a stale (previous
   transaction's) byte. This exactly matches the documented `0xC3`→`0xC4`
   off-by-one and the newly reported `INIR` corruption. A previous attempt
   to fix this by deferring the wait release to the `cpuClock`-low phase
   was **reverted as a regression** (it applied to *every* cycle, not just
   SDRAM ones, and broke normal boot) — see "Wait-line phase race" above.
   The fix must be re-attempted **gated strictly to `phys_in_sdram`** so
   non-SDRAM cycles are provably untouched.
2. **`S_GAP` dead-time margin under real `INIR` cadence.** The gap (3
   `clk_sys` cycles low) was sized against consecutive M1 opcode fetches
   from SDRAM. `INIR`'s cadence (read, write, decrement/branch) has not been
   specifically measured against the gap; if the *effective* low-time seen
   by the `clk_ram` synchroniser is shorter than assumed under this
   instruction's real timing, the request-level rising edge could still be
   missed (dropped request → stale/repeated data rather than a hard hang,
   depending on exactly where in the sequence it happens).
3. **Direct-access (I/O port `+12`) sustained-read path may differ from the
   frame-mapped sustained-read path.** The MMU's direct-access mechanism
   issues only a single `cpu_wait` pulse itself (`MMU.vhd:230`) and relies
   entirely on the SDRAM FSM's `sdram_wait_n` for the rest of the stall;
   worth confirming this behaves identically under sustained access to the
   normal frame-mapped memory path used by `LD (HL),A`/`LDIR` (which is
   known to pass in `sdramtest.asm` Phase 2).
4. **`ram_done` toggle-handshake fragility under tightly-spaced
   completions** (`MultiComp.sv:285-320`). The completion flag is a level
   that toggles once per transaction and is recovered on the `clk_sys` side
   via a 2-FF sync + XOR edge detector. This is a standard, generally robust
   pattern, but has not been proven against the *specific* cadence `INIR`
   produces; listed for completeness / SignalTap confirmation rather than as
   the leading suspect.

### New diagnostic: `testing/backtoback.asm`

To convert "we think it's the sustained-read path" into a definitive,
hardware-runnable, localized result, a new standalone test was added
(modeled on `sdramtest.asm`/`sdramexec.asm`'s structure and print helpers).
It runs from **block RAM** (OSD "Boot Load Target = Block RAM") and reports
PASS/FAIL with the first bad byte's offset/expected/got, per phase, over the
serial console (ACIA `io2`, `0x82`/`0x83`).

Layout: frame 0 (block RAM, physical page 8192) holds the code, scratch, a
1024-byte golden ramp buffer (`GOLD_BASE = 0x2000`) and a 1024-byte LDIR
work buffer (`WORK_BASE = 0x2400`); frame 1 is mapped to SDRAM physical page
`TESTPAGE = 4` (physical `0x010000`) at logical `0x4000`, matching the
direct-access pointer base (`SDB2 = 0x01` → physical `0x00010000`).

- **Phase 0 (setup):** build a 1024-byte ramp (`GOLD[i] = i mod 256`) in the
  block-RAM golden buffer, then write the *same* ramp into the SDRAM region
  via the direct-access port (the proven single-touch write path).
- **Phase A — direct-access SUSTAINED READ:** a tight `IN (0xBC)` loop reads
  1024 consecutive SDRAM bytes (pointer auto-increments in hardware) and
  compares each against the golden ramp. Directly reproduces the reported
  `INIR`-via-direct-access corruption using the I/O-port read path.
- **Phase B — `LDIR` SDRAM → block RAM (native read path):** copies the
  SDRAM region into the work buffer with a single `LDIR`, then verifies the
  buffer against the golden ramp. Exercises the same *native* memory-read
  path that M1 instruction fetch from SDRAM depends on.
- **Phase C — `CPIR` sentinel search (read-only sustained):** see the
  "Phase C bug fix" note immediately below — this phase was originally
  specified incorrectly and has been corrected.
- **Phase D — `LDIR` block RAM → SDRAM (sustained write) + verify:** writes
  the golden ramp into SDRAM with a single `LDIR`, reads it back with a
  second `LDIR`, and verifies — exercising sustained SDRAM *write*
  (`tWR`/write-recovery) as a separate axis from the read-side hypotheses
  above.

**Interpreting the pass/fail matrix:**

| Result | Localization |
|---|---|
| A fails, B/C/D pass | Direct-access (I/O-port) SDRAM read path specifically. |
| B and/or C fail | Native SDRAM read path (M1-fetch/execute + `CPIR`'s own microcode); consistent with the stale-read-race hypothesis (#1 above). |
| D fails | Sustained SDRAM *write* path (`tWR`/write-recovery, or the LDIR/direct-access write path). |
| Multiple phases fail | Shared request-level CDC (#2/#4 above) is the common root cause, not a path-specific issue. |
| All pass | The fault is narrower than this test exercises (e.g. specific to real M1 opcode fetch timing, or the refresh-phase hazard when frame 0 itself maps to SDRAM) — extend `sdramexec.asm`-style execution testing next, or map the SDRAM page into **frame 0** to reproduce the M1-refresh-hazard worst case described earlier in this document. |

Build: `pasmo --bin testing/backtoback.asm testing/backtoback.bin`. Assembles
cleanly (2312-byte flat binary; verified with `pasmo` in this session; code +
messages end at `0x4C4`, well clear of `SCRATCH = 0x900` and the
`GOLD_BASE`/`WORK_BASE` buffers at `0x2000`/`0x2400`).

#### Phase C bug fix: `CPIR` does not compare two memory regions

The first version of Phase C was written as `ld de,GOLD_BASE` / `ld
hl,SDRAM_WIN` / `ld bc,REGION` / `cpir`, intending a DE-vs-HL block compare
(mirroring `REQUIREMENTS.md`'s own wording, "check whether block-compare
fails the same way block-copy does"). **This is not what `CPIR` does.**
Per the Z-80 instruction set, `CPI`/`CPIR` compares the accumulator (`A`)
against `(HL)` only; it never reads `DE`, and `DE` is not advanced by the
instruction. The original code left `DE` unused by the hardware and `A`
holding whatever value preceding code happened to leave in it — the phase
never validated anything and would have reported false confidence.

**Fix — use `CPIR` for what it actually does.** Rather than deleting the
phase, it was adapted into a genuine, correct sustained *search*: the golden
ramp (`GOLD[i] = i mod 256`) naturally places the byte value `0xFF` at every
256-byte boundary within the 1024-byte region (offsets 255, 511, 767, 1023).
Phase C first de-duplicates this — using three isolated, single-touch
direct-access writes (the already-proven, non-sustained write path) to
overwrite the SDRAM copies at offsets 255/511/767 with `0xFE` — leaving
offset `LASTOFF` (1023) as the *only* `0xFF` left in the region. A plain
`cpir` searching for `0xFF` (`ld hl,SDRAM_WIN / ld bc,REGION / ld a,0FFh /
cpir`) must then scan every one of the 1024 bytes back-to-back (no software
instructions between reads — they all happen inside the single `CPIR`
opcode) before it can find the match at the very end. Per the documented
`CPI`/`CPIR` semantics (each iteration: compare `A` to `(HL)`, `HL++`,
`BC--`, `Z` set iff `A==(HL)`; `CPIR` repeats while `BC!=0` and `Z=0`):

- `Z=1` and `BC=0` → sentinel found on the **last** iteration exactly as
  expected — the whole region was read back-to-back with no early false
  match and no missed match. **PASS.**
- `Z=1` and `BC!=0` → sentinel found **early** (some other offset read back
  as `0xFF`) — a corrupted/stale read produced a false match. **FAIL**
  (offset reported as `LASTOFF - BC`).
- `Z=0` (`BC=0`) → sentinel never found — the true last byte itself did not
  read back as `0xFF`. **FAIL.**

This keeps the diagnostic value `REQUIREMENTS.md` was asking for (a second,
*different* sustained instruction exercising the SDRAM read path — `CPIR`'s
microcode/timing in the T80 core differs from `LDIR`'s, see
`Components/Z80/T80_MCode.vhd`) while being technically correct about what
the instruction does. The `pc_first` scratch flag from the old design was
removed (this phase is single-shot: one `cpir` call, one pass/fail
determination, not a per-byte loop needing a "first mismatch" latch).

### Next steps for whoever picks this up

1. **Assemble and run `testing/backtoback.asm`** (Boot Load Target = Block
   RAM) and record which phase(s) fail, per the matrix above.
2. If SignalTap is available, capture (triggered on the first bad byte):
   `sdram_state`, `sdram_we_reg`/`sdram_rd_reg`, `sdram_wait_n`,
   `cpu_wait_n`, `n_RD`/`n_WR`/`n_MREQ`, `mmu_req_mem_out`, `phys_in_sdram`,
   and the CDC-side `cpu_req_level`/`req_sync`/`ram_req`/`sdram_cpu_ready`/
   `ram_done` in `MultiComp.sv`.
3. Apply the fix matching the localized hypothesis (see the ranked list
   above); if it is the stale-read/wait-release race, gate any
   phase-alignment change strictly to `phys_in_sdram` so the regression from
   the earlier reverted attempt cannot recur.
4. Regenerate the PLL (`rtl/pll.qip`) to the documented 112 MHz / 100 MHz
   taps so `clk_ram` matches what the `S_GAP` arithmetic and comments
   assume.
5. Regress with **both** `testing/sdramtest.asm` (discrete) and
   `testing/backtoback.asm` (sustained) before moving on.
 6. Once sustained access is solid, proceed to the arbiter + BRAM-cache
    architecture described in `REQUIREMENTS.md` ("Memory subsystem:
    sustained-access failures + new arbitrated/cached architecture").

### Proposed speculative fixes (advance review)

> **Superseded — do not apply.** `SDRAM-review-handoff.md` section 6 shows
> these fixes are a no-op/multiple-driver error (Fix 1), unnecessary (Fix 2),
> a deadlock (Fix 3) or not behaviour-neutral (Fix 4). The actual fixes are
> in "Session update — SDRAM reliability fixes" at the end of this file.

The four fixes below are recorded here for future reference. After the
`backtoback.asm` run (see "Test result" immediately below), the plan is to
apply **Fix 1 first** (see the "Next action" note at the end of this section).
Each fix is scoped to one of the ranked hypotheses above so a single, targeted
change can be validated at a time (do not combine them until a result tells us
which one is needed; applying all of them at once would reintroduce the "changed
everything, don't know what fixed it" problem, and the earlier `cpu_wait_n_sync`
attempt *did* combine phases and became a regression).

#### Test result of `testing/backtoback.asm` (run on hardware)

The `backtoback.bin` image (2312-byte flat binary, built with
`pasmo --bin testing/backtoback.asm testing/backtoback.bin`) was loaded into
**block RAM** (OSD "Boot Load Target = Block RAM") and run. **All four
functional phases failed**, with the very first byte of the SDRAM region
(offset `0000`) reading back as `0x44` instead of the golden `0x00`:

```
MultiComp SDRAM back-to-back (sustained) test
region
PHASE 0: build golden ramp + fill SDRAM (direct-access)
  PHASE 0 OK

PHASE A: direct-access SUSTAINED READ
    FAIL @0000 exp=00 got=44

PHASE B: LDIR SDRAM->BRAM (native read path)
    FAIL @0000 exp=00 got=44

PHASE C: CPIR sentinel search (read-only sustained)
    FAIL sentinel found EARLY @0001

PHASE D: LDIR BRAM->SDRAM (sustained) + verify
    FAIL @0000 exp=00 got=44

==== VERDICT ====
RESULT: FAILURES DETECTED (see phases above)
```

**Observations on the result:**

1. **Phase 0 (the proven single-touch direct-access *write* path) passed** —
   so the write path into the SDRAM region works for the direct-access port,
   and the block-RAM golden ramp built there is fine.
2. **Every read-back of the first SDRAM byte returns `0x44`, not the golden
   `0x00`** — in Phase A (direct-access read), Phase B (`LDIR` native read),
   and Phase D (`LDIR` read-back after write). The failing offset is `0000` in
   all three, and the failing value is the **same** `0x44` — i.e. the first
   byte of the region is consistently corrupted to a *fixed* value independent of
   the three different read paths.
3. **Phase C** (`CPIR` search for the `0xFF` sentinel) reports the sentinel
   found **early at offset `0001`** — i.e. the second byte read back as `0xFF`
   when it should have been `0x01`. Combined with #2, this points at a
   *read-side* corruption of the first byte(s) of the region rather than a
   write-path corruption (the writes themselves are what Phase 0 exercised and
   it passed).

**Interpretation against the pass/fail matrix (this document, "Interpreting the
pass/fail matrix" table):** the row for "Multiple phases fail" states:

> Multiple phases fail → **Shared request-level CDC (#2 / #4 above) is the
> common root cause, not a path-specific issue.**

That is the matrix-consistent reading: the fault is *not* isolated to one read
path (not just the direct-access port — that would be "A fails, B/C/D pass"),
and it is *not* a sustained-write fault (that would be "D fails"), but a
**shared** defect on the request-level CDC handshake that corrupts the first
byte of a sustained read sequence. This maps to ranked hypotheses **#2**
(`S_GAP` dead-time margin under sustained cadence — a *dropped* request on the
first sustained access, which would leave the read data latched at a stale/
fixed value) and **#4** (the `ram_done` toggle-handshake under tightly-spaced
completions). Hypothesis #1 (stale-read / wait-release race, the `0xC3`→
`0xC4` off-by-one) is the *most likely* per the earlier ranking and is the
natural first fix to try, and is in fact the one chosen next (see below); but
note the matrix evidence leans toward the *shared* CDC (#2/#4) rather than
strictly the phase-race (#1), so if Fix 1 does not clear offset `0000`,
Fix 2 (and then the Fix 2b `MultiComp.sv` escalation) is the fallback path.

The common, fixed `got=44` at offset 0 is notable: a constant wrong value on
the *first* byte of a sustained read is a classic signature of the **first
request after the FSM/`S_GAP` re-arm being dropped or reading a stale latch**,
i.e. the request-level synchroniser in `MultiComp.sv` (`req_sync`/`req_seen`,
`:266-301`) not re-arming for the very first sustained access — exactly the
condition the `S_GAP` dead time exists to prevent.

#### Next action

Per the decision to proceed: **implement Fix 1** (the SDRAM-gated,
phase-aligned wait release shown in "Fix 1" below) as the first attempt,
**gated strictly to `phys_in_sdram`** (the property the reverted
`cpu_wait_n_sync` lacked), and validate against a normal ROM/RAM cycle in
simulation before flashing. If Fix 1 does not clear the offset-`0000`
`0x44` failure, escalate to **Fix 2** (`S_GAP` widening, then the `2b`
`MultiComp.sv` `req_low_confirmed` path), which is the matrix-consistent
"shared CDC" fallback. Do **not** apply Fix 3 (direct-access-only) — the
result shows all paths failing, not just the direct-access one. Fix 4 (PLL
regeneration) remains an orthogonal clean-up to be done alongside, not as a
substitute.

All four fixes below (Fix 1, Fix 2 incl. 2a/2b, Fix 3, Fix 4) are retained in
this section verbatim for future reference regardless of which one clears the
fault.

---

**Fix 1 — SDRAM-gated phase-aligned wait release (Hypothesis #1: stale-read /
wait-release race).**

This is a *re-attempt* of the earlier reverted `cpu_wait_n_sync`, but this time
**strictly gated to `phys_in_sdram`** so non-SDRAM cycles are provably untouched
— the very property that the reverted attempt lacked (it applied to *every*
cycle and broke normal boot).

The idea: the 50 MHz FSM releases `sdram_wait_n` in `S_DONE` at an arbitrary
`clk` edge, but the Z-80 only samples `cpuDataIn` / `cpuWait_n` on the `cpuClock`
rising edge (a free-running `/5` of `clk`, `MicrocomputerZ80CPM.vhd:771-785`,
3/5 duty cycle). Under back-to-back SDRAM reads the `S_DONE` release can land
unfavourably relative to the next `cpuClock` sampling edge, so the CPU samples a
stale byte — the documented `0xC3`→`0xC4` off-by-one.

The fix holds a *second*, SDRAM-only wait line (`sdram_wait_n_phase`) that, after
the original `S_DONE` release, keeps the CPU stalled until the **next** `cpuClock`
rising edge. Important timing detail (from `MicrocomputerZ80CPM.vhd:775-785`):
`cpuClkCount` counts `0..4`, and `cpuClock` is high while `cpuClkCount >= 2` and
low while `cpuClkCount < 2`, so the **`cpuClock` rising edge is the `clk` edge
where `cpuClkCount == 2`** (not `0`). The phase line must therefore release on
`cpuClkCount == 2`, aligning the wait release with the edge the T80 actually
samples. Because it is computed only from `cpuClkCount` and applied only when
`phys_in_sdram = '1'`, ordinary ROM/RAM/I/O cycles never see it and the
`0xC3`/normal-boot path is unchanged.

Proposed shape (added near the `cpu_wait_n` combine at
`MicrocomputerZ80CPM.vhd:334-335` and the S_DONE block at `:717-727`):

```vhdl
-- New signal: an SDRAM-only, phase-aligned wait.
-- '0' means "still hold the CPU" for the rest of the cpuClock window.
signal sdram_wait_n_phase   : std_logic := '1';
signal sdram_phase_pending  : std_logic := '0';

-- Combined wait into the CPU. The phase line is ANDed in ONLY for SDRAM
-- physical addresses, so non-SDRAM cycles are provably untouched (this is the
-- property the earlier cpu_wait_n_sync lacked).
cpu_wait_n <= (not mmu_cpu_wait) and sdram_wait_n
              and (sdram_wait_n_phase when phys_in_sdram = '1' else '1');

-- In S_DONE, instead of releasing immediately, raise phase-pending so the
-- release is deferred to the next cpuClock rising edge.
--   (original line:  sdram_wait_n <= '1';  is replaced by:)
--   sdram_wait_n      <= '1';
--   sdram_phase_pending <= '1';
--
-- Phase-pending is cleared on the *next* cpuClock rising edge. From
-- MicrocomputerZ80CPM.vhd:781-785 cpuClock is high while cpuClkCount >= 2,
-- so the cpuClock rising edge is the clk edge where cpuClkCount == 2.
process(clk)
begin
  if rising_edge(clk) then
    if sdram_phase_pending and cpuClkCount = "000010" then
      sdram_wait_n_phase  <= '1';   -- release on the next cpuClock rising edge
      sdram_phase_pending <= '0';
    end if;
     -- (sdram_wait_n_phase is held '0' while pending; see below)
  end if;
end process;
```

Caveat to resolve before applying: `cpuClkCount` shares the same `clk`-driven
process that generates `cpuClock` (both at `:771-785`), so the "next rising
edge of `cpuClock`" is pinned to `cpuClkCount == 2` as above. If the FSM's
`S_DONE` happens to fall *on* that same `clk` edge, the phase line must instead
wait for the *following* `cpuClkCount == 2` (one full 5-cycle window later) —
otherwise it releases a beat early. This must be **validated against a normal ROM
cycle in simulation first** (the same regression guard the previous
`cpu_wait_n_sync` attempt missed, when it applied the stall to every cycle).

---

**Fix 2 — Widen / adapt the `S_GAP` dead time (Hypothesis #2: gap margin under
`INIR` cadence).**

The current `S_GAP` holds the `sdram_we`/`sdram_rd` request strobes low for
`sdram_gap_cnt = "10"` (3 `clk_sys` cycles, `MicrocomputerZ80CPM.vhd:742`).
That was sized against consecutive M1 opcode fetches, not against `INIR`'s
read/then-write/then-decrement cadence. If the *effective* low-time seen by the
112 MHz 2-FF `req_sync` synchroniser (`MultiComp.sv:285-301`) is shorter than
assumed under `INIR`, the request-level rising edge can be missed — producing a
*dropped* request (stale/repeated data) rather than a hang.

Two alternative, independently applicable sub-fixes:

**2a (cheap, first try): lengthen the gap.** Change the count at `:742` from
`"10"` (3 cycles) to `"11"` (4 cycles), or `"00"`/`"11"` depending on the
width of `sdram_gap_cnt` (currently `unsigned(1 downto 0)`, so max 3). If 4 is
needed, first widen the counter:

```vhdl
-- signal sdram_gap_cnt : unsigned(1 downto 0)  ->  unsigned(2 downto 0)
signal sdram_gap_cnt    : unsigned(2 downto 0) := (others => '0');
-- ...
-    sdram_gap_cnt <= "10";  -- 3 clk_sys cycles of dead time
+    sdram_gap_cnt <= "011"; -- 4 clk_sys cycles of dead time
```

At ~2.2× `clk_ram`:`clk_sys`, 4 `clk_sys` cycles still guarantee ≥9 `clk_ram`
edges sample the level low, so re-arm is safe; the only cost is one extra
`clk_sys` stall per SDRAM access (irrelevant at 10 MHz CPU speed).

**2b (robust, if 2a does not help): make the gap self-asserting off
`req_sync`/the synced level.** Rather than a fixed count, exit `S_GAP` only
when the *synchronised* request level in `clk_ram` has actually observed a low
— but `req_sync` lives in `MultiComp.sv`'s `clk_ram` domain and is not currently
exposed back to `clk_sys`. A minimal version: have `MultiComp.sv` pulse a
`req_low_confirmed` level (set when `req_sync(1) = '0'`), synchronise it back
into `clk_sys` (2-FF), and let `S_GAP` clear on that. This removes the
frequency-ratio assumption entirely. This is a larger change touching
`MultiComp.sv` and is listed as a *fallback*, not a first attempt.

---

**Fix 3 — Align the direct-access (`I/O port +12`) sustained-read path with the
frame-mapped path (Hypothesis #3: direct-access vs. frame-mapped divergence).**

The `INIR`-via-direct-access report suggests the MMU's `+12` direct-access
mechanism (single self-issued `cpu_wait` pulse at `Components/alancox/MMU.vhd:230`,
relying entirely on the FSM's `sdram_wait_n` for the rest of the stall) may
behave differently from the frame-mapped `LD (HL),A` / `LDIR` path (known good in
`sdramtest.asm` Phase 2). The likely divergence: the direct-access port may emit
its *own* single-cycle `mmu_cpu_wait` on top of (or racing with) the FSM's
`sdram_wait_n`, so on a back-to-back direct read the MMU's one-cycle wait
"pre-arms" the next access before the FSM's `S_GAP` has elapsed, collapsing the
gap.

The fix is to make the direct-access read path **defer to the SDRAM FSM's
wait entirely** when `phys_in_sdram = '1'`, i.e. suppress the MMU's own
`mmu_cpu_wait` pulse for SDRAM-targeted direct accesses so the FSM is the sole
authority on the wait line (the same single-source-of-wait the frame-mapped path
already has). Concretely, in `MMU.vhd` where the `+12` direct port drives
`cpu_wait`, gate that pulse with `not phys_in_sdram`:

```verilog
// (pseudo) in MMU.vhd direct-access cpu_wait driving logic:
// before:  mmu_cpu_wait <= (direct_access && !sdram_ready) ? 1 : 0;
// after:   mmu_cpu_wait <= (direct_access && !sdram_ready && !phys_in_sdram) ? 1 : 0;
```

This requires `phys_in_sdram` (or an equivalent "this access is SDRAM" flag) to be
available inside the MMU. If it is not, an alternative is to add such a flag to the
MMU input list (the physical decode already exists at
`MicrocomputerZ80CPM.vhd:332`). **This fix is distinct from Fix 1 and Fix 2 and
should only be applied if the `backtoback.asm` matrix shows Phase A (direct-access
sustained read) failing while B/C/D pass** — in which case the fault is
path-specific to the direct-access port, not a shared CDC issue.

---

**Fix 4 — Regenerate the PLL to the documented 112 MHz / 100 MHz taps
(orthogonal clean-up, not a data fix).**

`MultiComp.sv:491` has `` `define SDRAM_CLK_100 `` enabled, so `clk_ram` takes
`outclk_2`. But the generated PLL (`rtl/pll/pll_0002.v`) actually emits
`outclk_2 = 96.67 MHz` and `outclk_1 = 111.54 MHz`, not the documented 100 / 112.
This is *probably* not the root cause (the `S_GAP` math and refresh interval still
hold with margin at 96.67 MHz), but the `clk_ram`:`clk_sys` ratio the
`S_GAP` dead-time arithmetic assumes is the documented one. Regenerate
`rtl/pll.qip` via MegaWizard to the true 112/100 MHz taps so the ratio is
exactly what the comments and Fix 2a's "≥9 `clk_ram` edges" claim assume. This is
a no-behaviour-change-for-correct-data cleanup that removes one variable from
future debugging; it should be done alongside, not instead of, the targeted fix.

---

**Application policy for the above (do not deviate):**

1. Run `testing/backtoback.asm` first; do **not** apply any fix before the
   pass/fail matrix is recorded.
2. Apply **exactly one** fix, the one matching the matrix (A→Fix 3, B/C→Fix 1
   with Fix 2b as escalation, D→write-path investigation, multi-phase→Fix 2).
3. Verify the applied fix against a **normal ROM/RAM cycle in simulation**
   (or a block-RAM boot) before flashing — the `cpu_wait_n_sync` regression
   shows that an "SDRAM-only"-claiming change can still leak across to
   non-SDRAM cycles if the gating is wrong.
4. Regress with **both** `testing/sdramtest.asm` and `testing/backtoback.asm`
   after each single fix.
5. Keep each fix in its own commit so a regression can be isolated and reverted
   without touching the others.

## Session update — CamelFORTH CP/M port: block I/O, dynamic buffers, and
## a per-line `LOAD`/`EVALUATE` bug report investigation

Continuation of "Integrated Camel FORTH" (see above). This session's work is
entirely in `forth/`; no HDL was touched. Goal: get a CP/M 2.2/3.0-hosted
build of CamelFORTH (`io-cpm.azm`) able to use a real CP/M file as FORTH
block storage, on par with the embedded/bare-metal build (`io-multi.azm`),
and get rid of hand-picked absolute-address hacks in the block-buffer code.

### `io-cpm.azm`: CP/M 2.2 compatibility fix for multi-sector block I/O — done

**Problem.** The prototype `file$io` word used BDOS function 44
(`BD$SMSCNT`, "set multi-sector count"), which is a **CP/M 3.x-only**
call — it does not exist on CP/M 2.2, which was a hard requirement.

**Fix.** `file$io` (`forth/io-cpm.azm`) now moves a 1024-byte FORTH block as
**eight separate 128-byte CP/M records** in a loop, using only BDOS calls
available since CP/M 1.4/2.2 (`BD$SETDMA`=26, `BD$RDRND`=33, `BD$WRRND`=34,
`BD$WRRNDZ`=40):

1. `SWOP, file$seek` — seek once to the base record (`block# * 8`).
2. `LIT,8, LIT,0, XDO` — loop `I = 0..7` using the kernel's existing
   `(do)/(loop)` primitives (`XDO`/`XLOOP`, same idiom as `load$extend`).
3. Each pass: compute `buffer-adr + I*128` (`DUP, II, LIT,80h, STAR, PLUS`),
   `BD$SETDMA` to that address, do the single-record BDOS call (whichever
   `operation` was passed in), then bump the FCB's 16-bit random-record
   field (offset 33) by one for the next pass.
4. Return a placeholder `0` status (unused — `read-file`/`write-file` already
   `DROP` it).

`read-file`/`write-file`'s external signature
(`operation block# buffer-adr -- status` for `file$io`;
`block# buffer-adr --` for the callers) is unchanged, so nothing else needed
to be touched. `BD$SMSCNT` is left defined (for documentation) but marked
unused.

**Verification.** No Z80 hardware available in this environment; verified by
reassembling a CP/M variant (`um80 camel80.azm -D CPM`) and checking the
`.prn` listing byte-for-byte for the expected thread, then linking with
`ul80` to confirm no assembler/linker errors. See "Z-80 emulation harness"
below for how this was later exercised dynamically too (the `LOAD` word
built on top of this code was run end-to-end in emulation and correctly
round-tripped multi-line block content through this exact 8-record loop).

### Dynamic block-I/O transfer buffer (`BLKBUF`), replacing hard-coded `disk$buf` — done

**Problem.** Both `io-cpm.azm` and `io-multi.azm` used
`disk$buf EQU 8000h` — a hand-picked absolute address for the one-block
(1024-byte) scratch buffer used by the low-level bootstrap `LOAD` word,
already flagged in the source as "I know this is ugly, for now". This
address has no relationship to the actual dictionary size or target memory
map, and (not coincidentally) collides on purpose with `blocks.fth`'s own
`FIRST` buffer-pool base — a second instance of the same hack (see below).

**Fix — recommended mechanism (portable across CP/M, embedded, and a future
RomWBW/HBIOS target):** allocate the buffer once, at cold-start, using the
ordinary `HERE`/`ALLOT` dictionary-growth primitives — exactly what a Forth
programmer would type interactively (`CREATE X 1024 ALLOT`), just invoked
directly from the `COLD` thread since `HERE`/`ALLOT` need no input-stream
parsing (unlike `CREATE`). This works on every target because `HERE` reads
back the `DP` user variable, which every target already initializes to
`enddict` (the address immediately following that target's own compiled
dictionary, computed automatically by the assembler for each target/build) —
so the buffer always lands in free RAM just past the dictionary, with no
target-specific address to hand-pick, ever.

Implementation (`forth/camel80h.azm`, shared/portable core — used by every
target):

```
    head BLKBUF,6,'BLKBUF',dovar
        DW 0
BLKBUFSIZE EQU 1024
    head COLD,4,'COLD',docolon
        DW UINIT,U0,NINIT,CMOVE
        DW HERE,BLKBUF,STORE, LIT,BLKBUFSIZE,ALLOT
    IFDEF CPM
        DW LIT,80h,COUNT,INTERPRET
    ENDIF
        ...
```

`io-cpm.azm` and `io-multi.azm`: removed `disk$buf EQU 8000h`; every
`LIT,disk$buf` became `BLKBUF,FETCH` in `load$extend`. Verified by
reassembling both the `-D CPM` and default (embedded) targets cleanly and
confirming the `.prn` listings show `COLD` allocating the buffer and
`load$extend` fetching it correctly on both.

### `blocks.fth` / `forth/blocks/*.fth`: same fix applied to the `FIRST`/`LIMIT` block-buffer pool — done

**Important discovery:** `forth/blocks.fth` (the single monolithic file) is
**not actually used by any build** — its own header comment says it's "the"
reference copy, "manually split into multiple 16-line screens ... within the
`blocks` directory". The code that actually ships (built into
`blocks/forth.blk` by `forth/blocks/Makefile`, then loaded at runtime by both
targets) is the separately-maintained, slightly-diverged copy in
`forth/blocks/02-blocks.fth`, `03-blocks.fth`, `04-blocks.fth`, and (for a
derived constant) `10-editor.fth`. **Both copies needed the fix**; fixing
only `blocks.fth` would not have changed real runtime behaviour. Keep this in
mind for *any* future change to the block/editor code — check `blocks.fth`
*and* the matching `blocks/NN-*.fth` screen(s), and keep them in sync.

**The hack:** `8000 CONSTANT FIRST` / `FIRST B/REC #BUFF * + CONSTANT LIMIT`
— the `#BUFF`-buffer block-cache pool used by `BLOCK`/`BUFFER`/`FLUSH`, at
the same hand-picked `8000h` address as the old `disk$buf` (intentionally,
since the bootstrap `LOAD` only uses that memory transiently before
`blocks.fth`'s buffer pool takes it over — but still an address totally
disconnected from the real dictionary size).

**Fix (pure Forth, no OS-specific code needed at all — this file is loaded
identically on every target):** `FIRST` and `LIMIT` become `VARIABLE`s
(forward-declared early, like `BLKBUF`) instead of `CONSTANT`s with a
hard-coded value; every call site changed from bare `FIRST`/`LIMIT` to
`FIRST @`/`LIMIT @` (`+BUF`, `BUFFER`, `BLOCK`, `FLUSH`, `EMPTY-BUFFERS`,
`MAKE-BLOCKS`). `PREV`/`USE` are declared but no longer initialized inline
(their real value depends on `FIRST`, not known yet at that point). After
*every* word that references `FIRST`/`LIMIT` has been compiled, one small
one-time block does the real allocation:

```
HERE FIRST !
FIRST @ B/REC #BUFF * + LIMIT !
FIRST @ DUP PREV ! USE !
B/REC #BUFF * ALLOT
```

This must run exactly once (it's plain interpreted code at the end of the
file, *not* inside a re-callable word like `EMPTY-BUFFERS`/`OPEN-BLOCKS` —
calling `ALLOT` again on every `OPEN-BLOCKS` would leak dictionary memory
every time a block file is (re-)opened).

`forth/blocks/10-editor.fth`'s `ZZZ` scratch/working buffer
(`LIMIT 10 + CONSTANT ZZZ`) was updated to `LIMIT @ 10 +`, so it
automatically tracks wherever the now-dynamic pool ends up too. **Not fully
fixed / follow-up for later:** `ZZZ`'s own buffer memory (and the larger
buffer built on top of it via `PADDR` in later editor screens) is still
never `ALLOT`-protected — it just assumes free space past `LIMIT`. It no
longer depends on a hard-coded *address* (it tracks `LIMIT` dynamically
now), but the memory itself still isn't reserved. Apply the same
`HERE ... ALLOT` pattern there if this ever causes a real collision.

**`forth/blocks/*.fth` screen-format constraint to remember:** each `NN-*.fth`
file must stay within **16 lines × 64 columns** — `forth/blocks/Makefile`'s
per-file build rule enforces this with an `awk` check
(`length > 64` / `FNR > 16` → hard build error) before calling
`../mkblk.sh`. All the edits above were re-checked against this budget by
hand (e.g. shortening `( addr1-- addr2)` to `( a -- a)` in `+BUF`'s stack
comment on `02-blocks.fth` to make room). **Gotcha found incidentally (not
caused by this session's edits, pre-existing):** `forth/blocks/01-utils.fth`
line 4 is currently **65 characters** (one over the limit) —
`make -B 01-utils.blk` fails the `awk` check
(`01-utils.fth:4: line is 65 bytes (max 64)`). It didn't block this session's
work (only `02/03/04-blocks.fth` and `10-editor.fth` needed rebuilding, and
`make` without `-B` reused the existing, already-valid `01-utils.blk`), but
it means `forth.blk` cannot currently be regenerated from scratch
(`make -B forth.blk`) until that line is fixed or shortened. Flagging for a
future session — not fixed here since it's unrelated to the buffer-allocation
work and the offending character (in this specific case) is only a redundant
trailing space, so nothing is actually broken in the *currently checked-in*
`.blk` build products.

**Verification.** Rebuilt the affected screens with `mkblk.sh`/`make`
(`forth/blocks/Makefile`'s awk length/line-count checks all pass), and
visually diffed the assembled 1024-byte block content with `forth/blk2txt`.

### Z-80 emulation harness for dynamic testing (new capability for future sessions) — built, useful, kept in `/tmp` only

No Z80/CP/M emulator was preinstalled. Found and used the **`z80`** PyPI
package (`pip install --break-system-packages z80`; by Ivan Kosarev,
<https://github.com/kosarev/z80>) — a real, fast, well-documented Z80/8080
emulator with Python bindings (`z80.Z80Machine`), memory/IO
read/write/breakpoint callback hooks, and register access as Python
properties (`m.bc`, `m.pc`, `m.iy`, ...). This is a generically useful
capability worth remembering for any future "does this actually work"
question about the FORTH kernel that doesn't require real hardware.

**Harness technique that worked (documented here so it doesn't need to be
re-derived):**

- Assemble a CP/M variant of `camel80.azm` (temporarily stub out the two
  `call puts` / `call introdump` debug lines with `um80`/`sed`, since those
  are only defined in `io-multi.azm` and the code unconditionally calls them
  today — a pre-existing gap in `camel80.azm`'s `IFDEF CPM` separation, not
  something fixed in this session; see "Outstanding work" below).
  `um80 camel80.azm -D CPM -g -o out.rel -l out.prn`, then
  `ul80 -p 0 --sym -x -o out.hex out.rel`, `objcopy -I ihex -O binary` to get
  a flat image and a `.sym` symbol table (`ADDR NAME` per line, easy to
  `dict()`-ify in Python).
- Load the binary at `0x100` (the CP/M `org`) into a `z80.Z80Machine()`'s
  64 KB `memory` bytearray.
- **Do not bother running real `RESET`/`COLD`/`QUIT`.** For the CP/M build,
  `$ENDADDR EQU 8000h` is hard-coded (see "Outstanding work" below — this
  build does *not* probe CP/M's actual TPA size via location `0006h`), so
  `reset::`'s stack/user-area setup is fully deterministic:
  `SP=0x7F00` (param stack top), `IX=0x8000` (return stack top),
  `IY=0x7E00` (user-area base). Just poke these directly, and poke the
  18-byte user area (`UINIT`'s layout: `reserved@0, >IN@2, BASE@4,
  STATE@6, DP@8, 'SOURCE@10(2 cells), LATEST@14, HP@16`) with `DP=ENDDICT`
  (or `ENDDICT+BLKBUFSIZE` post-`BLKBUF`-alloc), `BASE=10`, `STATE=0`,
  `LATEST=<the LASTWORD symbol>`. All of `ENDDICT`/`LASTWORD`/`BLKBUF`/
  whatever word you want to call come straight out of the `.sym` file.
- To directly invoke *any* `docolon` word (e.g. `EVALUATE`, `LOAD$EXTEND`)
  without going through `QUIT`: push its Forth arguments the normal way
  (`BC` = TOS, rest on the Z80 hardware stack at `[SP]`, `[SP+2]`, ...), set
  `DE` (the Forth IP) to point at a 1-cell scratch thread containing
  `DW BYE` (`BYE` = `jp 0`, already in the kernel), set `PC` to the word's
  **CFA address** (the label itself, *not* its body) and `run()`. This works
  because a `docolon` word's CFA is `call docolon` — the Z80 `call`
  instruction's own return-address push (of the body's address) is exactly
  what `docolon`/`enter` expects to find on the Z80 hardware stack, so
  jumping to any docolon word's CFA "just works" as if it had been called
  from a running thread. When the word's `EXIT` eventually runs, it pops the
  old IP (which we set to the `DW BYE` cell) and continues there, hitting
  `BYE`'s `jp 0`. **Set a breakpoint at address `0` to detect clean
  completion**, and one at `ABORT`'s address to detect an interpreter error
  (undefined word / bad number) — no need to instrument `EMIT`/`TYPE`
  output at all for pass/fail detection, though capturing it (see next
  point) is useful for debugging.
- Stub BDOS (`mem[5] = 0xC9` i.e. `RET`) for a "don't care about I/O, just
  don't crash" run, **or** set a breakpoint at address `5` and manually
  handle just the functions needed (`6`=console char out, `15`=open,
  `26`=set DMA, `33`/`34`/`40`=random read/write — read the FCB's record
  number from `mem[fcb+33..34]`, serve 128 bytes from a canned in-memory
  "disk block", write to whatever the last `26` call set as the DMA
  address), then simulate the `RET` yourself
  (`pc = mem[sp] | mem[sp+1]<<8; sp += 2`) to resume. This is enough to run
  the *real* compiled `LOAD`/`open-file`/`read-file`/`file$io` code
  end-to-end against synthetic block content, which is exactly how the
  `io-cpm.azm` CP/M-2.2 8-record loop (above) and the per-line `LOAD`/
  `EVALUATE` investigation (below) were exercised.
- Watch out for the emulator's `run()` returning on an `_END_OF_FRAME` event
  (bit `1<<3`) even with no breakpoint hit and ticks remaining — it's a
  periodic/frame-boundary event unrelated to CPU halt state. Loop calling
  `run()` with a bounded `ticks_to_stop` per call, checking `pc` against
  your breakpoints after each call, until one hits or a generous chunk
  budget is exhausted (a full 16-line block `LOAD`, each line echoed via
  `TYPE`, needs on the order of 1000+ BDOS/breakpoint round-trips just for
  the character-by-character `EMIT` calls — size the chunk budget
  accordingly, e.g. 5000+ chunks of 200 000 ticks each was comfortably
  enough and still ran in well under a second).

The harness scripts themselves were exploratory/throwaway and were **not**
committed (kept under `/tmp/opencode/z80test/` only, outside the repo) —
recreate from the description above if needed again; the technique is the
useful, durable part.

### Investigated: reported subtle bug in per-line `LOAD`/`EVALUATE` — **not reproduced**; real limitation found and documented instead

**Report:** using the low-level bootstrap `LOAD` word (present in both
`io-cpm.azm` and `io-multi.azm`, which both interpret a 1024-byte FORTH
block **one 64-byte line at a time** via 16 separate `EVALUATE` calls), an
error was reported that seemed tied to whether the text on the *last line of
a block* runs all the way to column 64 or stops short of it (padded with
trailing spaces) — suspected off-by-one in `EVALUATE`/`WORD`/`INTERPRET`
(`forth/camel80h.azm`).

**Investigation performed (both static and dynamic):**

1. Fetched Bradford Rodriguez's original CamelForth-for-Z80/CP-M
   distribution (`http://www.camelforth.com/public_ftp/cam80-12.zip` — this
   project is a direct derivative; identical file names
   `CAMEL80.AZM`/`CAMEL80H.AZM`/etc.) and diffed `WORD`, `SCAN`, `SKIP`,
   `INTERPRET`, `EVALUATE` against this repo's `camel80.azm`/`camel80h.azm`.
   **They are byte-for-byte identical** to the original — nothing has been
   altered in this shared kernel code by this project.
2. Traced `WORD`'s algorithm by hand: `SKIP`/`SCAN` (`camel80.azm`, Z80
   `cpi`/`cpir`-based) are **strictly bounded by the Z80 `BC` count
   register** — they can never read past the `u` bytes handed to `WORD` by
   `SOURCE`/`/STRING`, regardless of whether a delimiter is found before the
   end of the given range or not (the "not found" case correctly falls back
   to "word extends to end of given range", consuming exactly the remaining
   length — verified this is exactly what the `DUP,qbranch,WORD1,ONEMINUS`
   dance in `WORD` computes). No over-read is possible by construction.
3. Built the Z80 emulation harness described above and dynamically tested,
   both via a single isolated `EVALUATE(addr,64)` call and via the *real*,
   fully end-to-end compiled `LOAD` word (16-line loop, real `BDOS`-served
   block content):
   - Words/numbers padded with trailing spaces vs. filling exactly to
     column 64 (both directions, many lengths).
   - A totally blank last line; an entire block of blank lines.
   - Colon definitions (`: NAME ... ;`) ending exactly at column 64 vs.
     short + padded.
   - `BASE`=10 and `BASE`=16 (blocks conventionally start `HEX`).
   - Real production block content (`forth/blocks/00-start.fth`,
     `01-utils.fth`) with the last line varied.
   - Two-block sequences via the real `INIT`/`bootextend` word
     (`LIT,0,load$extend, LIT,1,load$extend`), checking not just for a crash
     but final stack depth and `STATE` afterward (to catch a "silent"
     corruption that might only manifest later, not just an immediate `?`
     error).
   - **Every one of these passed correctly.** The only `?`/`ABORT` hits
     encountered were confirmed to be **bugs in the test's own crafted input
     text** (e.g. `DUP;` — no separating space before `;`, so it parses as
     one undefined token `DUP;` — correct interpreter behaviour, not a
     system bug), not spurious/incorrect failures.

**Conclusion:** could not reproduce the reported bug in
`EVALUATE`/`WORD`/`SCAN`/`SKIP`/`INTERPRET`; the code is provably unmodified
from the trusted original and behaves correctly across a wide, deliberately
adversarial battery of boundary conditions.

**One real, verified (but different-directioned) limitation *was* confirmed**
and is worth remembering: because `LOAD` calls `EVALUATE` **once per 64-byte
line**, no token (word/number) or multi-character construct (`( comment )`,
`S"`/`."`/`ABORT"` strings) can *span* a line boundary — each line is an
isolated source buffer with its own independent `>IN`/`'SOURCE`. If authored
text assumes it can "flow" past column 64 into the next line, the word gets
truncated at the boundary and (if the truncated fragment isn't a real word or
number) triggers the `?`/`ABORT` error path — but this requires the text to
*reach* column 64 (mid-token), which is the **opposite** of the reported
direction ("doesn't extend to the last character"). `io-multi.azm` already
has a `LOADLINES` `IFDEF` toggle specifically for this class of problem
(undefining it switches to whole-block `EVALUATE`, letting definitions span
lines, at the cost of losing the per-line echo); `io-cpm.azm`'s
`load$extend` has no such alternative at all currently — always per-line.

**Status: open, blocked on a reproducer.** Asked for (not yet received as of
this writing): the exact block/line content that triggers it, and what the
observed failure actually looks like (a `?` + `ABORT`? a hang? garbled
output?), plus confirmation this was tried against the *current*
`io-cpm.azm`/`io-multi.azm` (post the `BLKBUF`/multi-sector-loop changes
above) rather than an older build. **When a concrete failing case is
available, the harness technique documented above (real compiled `LOAD`,
synthetic canned block content, breakpoints at address `0` / `ABORT`) is the
fastest way to pin it down** — reproduce the exact reported block content in
the harness first, *then* start varying it, rather than guessing at
plausible-sounding variations as this session did.

### Outstanding / follow-up items noted during this session (not yet done)

- `camel80.azm`'s `COLD` unconditionally calls `puts`/`introdump`
  (debug/banner helpers), but those are only *defined* in `io-multi.azm`,
  not `io-cpm.azm` — a `-D CPM` assembly currently fails to link unless
  those two lines are commented out first. This is a pre-existing gap in the
  `IFDEF CPM` separation (flagged in-source: "XXX - this needs to move to a
  different file with all of the platform specific code in one spot"), not
  something fixed this session (worked around for testing by temporarily
  stubbing the two lines). Needs a real fix before a clean `-D CPM` build is
  possible without hand-patching.
- The CP/M build's `reset::` sizes the parameter/return stacks and user area
  off a hard-coded `$ENDADDR EQU 8000h` (`camel80.azm`), rather than probing
  CP/M's actual reported top-of-TPA via memory location `0006h`/`0007h` (the
  standard CP/M convention, and what the *embedded* build's `IFDEF
  $ENDADDR`/`ELSE` branch implies is the "normal" non-fixed-address path).
  This is yet another instance of the same "hand-picked `8000h`" pattern
  already fixed twice above (`BLKBUF`, `blocks.fth` `FIRST`/`LIMIT`) — worth
  applying the same treatment here if/when CP/M systems with a smaller TPA
  need to be supported, or if dictionary growth ever approaches `8000h`.
- `forth/blocks/01-utils.fth` line 4 is 65 characters (one over the 64-column
  block-screen limit) — see above. `make -B forth.blk` (full from-scratch
  rebuild) currently fails on this file; incremental `make forth.blk` works
  because the pre-built `01-utils.blk` is reused. Should be fixed (trim one
  character) before anyone next needs a truly from-scratch `forth.blk`
  rebuild.
- `forth/blocks/10-editor.fth`'s `ZZZ` working buffer (and the larger
  `PADDR`-based buffers built on it in later editor screens) still isn't
  `ALLOT`-protected — see "Not fully fixed / follow-up for later" above.

## Session update — custom FORTH `NEXT` instruction finalized (`ED 92`)

### Z-80 custom FORTH `NEXT` instruction (`ED 92`) — implemented, working

The CamelFORTH `NEXT` primitive is now a single custom Z-80 instruction,
`ED 92`.  An earlier attempt used a different `ED` slot and did not behave
correctly; it was removed and replaced by this `ED 92` implementation
(HDL and software together).  Nothing in the current design depends on the
abandoned encoding.

**Why `NEXT`.**  CamelFORTH is direct-threaded: every word in the dictionary
ends with a stub that fetches the address of the next word, advances the
interpreter pointer, and jumps.  That stub is the `NEXT` macro and it runs
once per word step, so a large fraction of both CPU time and dictionary byte
count is spent on it.  Register allocation is `BC`=TOS, `HL`=W (volatile
working register), `DE`=IP, `SP`=PSP, `IX`=RSP, `IY`=UP.

**Standard macro** (stock Z80, still in the source for portability):

```
; entry: DE = IP, HL = W
ex de,hl    ; DE = W (stashed), HL = IP — need IP to fetch
ld e,(hl)   ; E  = (IP)      low byte of next cell
inc hl      ; HL = IP + 1
ld d,(hl)   ; D  = (IP + 1)  high byte of next cell
inc hl      ; HL = IP + 2
ex de,hl    ; DE = IP + 2 (new IP), HL = next cell
jp (hl)     ; PC <- HL  (register value, no memory access)
```

Two points: `JP (HL)` loads the *value already in* HL into PC — it does not
dereference memory — so the sequence's real job is to get the 16-bit cell
into HL with the side effect of leaving the advanced IP in DE.  The two
`EX DE,HL` are pure register shuttling: HL must hold the IP while fetching,
then hold the cell so `JP (HL)` can jump on it, and DE must end as the new
IP.

**Custom operation.**  The instruction does the essential kernel of the
macro and nothing else:

```
PC <- (DE)        ; 16-bit read of the cell at the IP
DE <- DE + 2      ; advance the interpreter pointer
```

Flags are untouched and `HL` is not written.  Because `HL` is a volatile
working register here, `NEXT` has no obligation to leave the cell in it —
dropping that requirement is what lets the instruction stay small (a 16-bit
read plus a jump, not a read, a register load, and a jump).  Net effect: one
instruction and two bytes instead of seven at the hottest point in the
system, so the dictionary is smaller and per-step dispatch is cheaper.

### VHDL side (`Components/Z80/T80_MCode.vhd`)

The core is T80; the ISA is defined entirely by a microcode table that, per
opcode, emits a bundle of control signals (address-unit select,
register-file writes, ALU op, jump/call strobes) for each machine cycle.
Adding an instruction means adding one decode arm composed of signals the
core already has.  The arm sits in the `ED`-prefixed case next to
`RETI`/`RETN`, which it closely resembles since both load the PC from bytes
just read from memory:

1. Carve `0x92` out of the OR-list of "undefined ED opcode" arms and give it
   a dedicated arm.
2. Machine cycle 1 (the `ED` second-byte fetch): point the address unit at
   DE (`Set_Addr_To <= aDE`) so the data reads come from the IP.
3. Machine cycle 2: read the cell's low byte into the W/Z temporary area
   (`LDZ`) and, at end of cycle, increment DE by one via the shared 16-bit
   increment/decrement unit.
4. Machine cycle 3: read the high byte into the same area (`LDW`) and fire
   the ordinary `Jump` strobe (the one `RET`/`RETI` use) to latch PC from
   the freshly-read byte pair, with no register-file read hazard; DE is
   incremented a second time, ending as `DE + 2`.

Three machine cycles, two memory reads, standard jump path.  Only pre-existing
control signals are driven, so synthesis treats it like any other opcode — a
few extra rows of decode logic.  No other core file changes and the core's
port interface is untouched.

### CamelFORTH side

The change is a build-time switch so the *same kernel source* still assembles
for a stock Z80.  In `forth/camel80.azm` the `next` macro is wrapped in
`IFDEF CUSTNEXT`:

```
    IFDEF CUSTNEXT
next    MACRO
        DB  0EDh,092h   ; one custom instruction
    ENDM
    ...
    ELSE
next    MACRO
        ex de,hl
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        ex de,hl
        jp (hl)
    ENDM
    ENDIF
```

Two more adjustments:

- **`ENTER` (the `DOCOLON` entry point)** is re-plumbed for the custom build.
  Stock FORTH does `pop hl` + the `nexthl` variant because stock `NEXT` gets
  its target from HL.  Since the custom instruction reads its target from DE,
  the CUSTNEXT build does `pop de` + `next` — the parameter-field address is
  popped straight into the IP register and HL stays free for the word that
  follows.
- **The build system** keeps two kernel variants side by side: the Makefile
  assembles `camel80.bin` without the define (stock macro, plain Z80) and
  `camelf.bin` with `-D CUSTNEXT=1` (custom instruction, FPGA core).  The boot
  banner picks up a `", with custom NEXT instruction"` suffix in the custom
  build so the running kernel is identifiable at a glance.

### Results

Preliminary on-board timing shows FORTH code completing roughly **20%
faster** than the same code under the stock macro, and the custom build is a
noticeably more compact image.  `NEXT` runs on every word step, so its cost
is multiplied by program length; collapsing it buys back both execution time
and dictionary space at once.


## Session update — custom return-stack instructions `PUSHIX`/`POPIX`

### Summary

Two families of custom Z-80 instructions were added to the T80 core to
accelerate CamelFORTH's return stack, which lives in memory addressed by `IX`
(RSP) and grows downward, with `IX` pointing at the low byte of the top
item:

| Instruction | Encoding | Operation | T-states | Bytes |
|---|---|---|---|---|
| `PUSHIX BC` / `DE` / `HL` | `ED C5` / `ED D5` / `ED E5` | `(IX-1) <- high`, `(IX-2) <- low`, `IX <- IX-2` | 14 | 2 |
| `POPIX BC` / `DE` / `HL`  | `ED C1` / `ED D1` / `ED E1` | `low <- (IX)`, `high <- (IX+1)`, `IX <- IX+2` | 14 | 2 |

Each replaces a four-instruction stock sequence of 58 T-states and 10 bytes:

```
; stock push of DE              ; stock pop of DE
dec ix          ; 10 T          ld e,(ix+0)     ; 19 T
ld (ix+0),d     ; 19 T          inc ix          ; 10 T
dec ix          ; 10 T          ld d,(ix+0)     ; 19 T
ld (ix+0),e     ; 19 T          inc ix          ; 10 T
```

Flags and `A` are untouched; no register other than the target pair and `IX`
is written.  The memory image is exactly what the stock sequences produce,
so custom and stock code — and the `(IX+d)`-based words `R@`, `I`, `J`,
`(loop)`, `UNLOOP` — can be freely mixed on the same return stack.

### Design considerations

**Encoding: `ED` space rather than `DD`.**  The initial idea was to place the
instructions in the `DD`-prefixed (IX) space, e.g. `DD C0`–`DD CA`.  That was
rejected after studying how T80 handles the `DD` prefix:

1. *The microcode cannot see a `DD` prefix.*  `DD` only sets the internal
   `XY_State` register; the opcode is then decoded by the **unprefixed**
   table (`ISet = "00"`).  `T80_MCode` has no input that distinguishes
   `DD C0` from plain `C0` (`RET NZ`), so a new port would be needed and
   every `DD xx` slot would have to be carved out of an existing unprefixed
   instruction's arm.
2. *`DD` silently remaps `H`/`L` to `IXH`/`IXL`.*  While `XY_State /= "00"`,
   `T80.vhd` redirects every register-file access to H or L onto IX (this is
   what makes the undocumented `LD IXH,n` etc. work).  `PUSHIX HL` would
   therefore push IX instead of HL unless that logic were special-cased.
3. *`DD` + "address from HL" means `(IX+d)`.*  `Set_Addr_To = aXY` under a
   `DD` prefix automatically inserts the displacement-fetch machine cycle —
   the opposite of what a stack operation wants.

The `ED` page has none of these problems: it has its own fully decoded
microcode table (`ISet = "10"`), `XY_State` is cleared, and the slots chosen
were previously in the "undefined ED opcode" list.  On a real Z-80 (and on
earlier versions of this core) those opcodes execute as 2-byte NOPs, which
is what makes the runtime CPU check (below) possible.  The encodings mirror
`PUSH qq`/`POP qq` (`C5/D5/E5`, `C1/D1/E1`): opcode bits 5:4 select the
register pair, so the microcode reuses the same `DPAIR` decode.  The `AF`
slots (`ED F5`/`ED F1`) are deliberately left undefined (still NOPs).  This
is the same page as the custom `NEXT` (`ED 92`), so all of the project's
custom Forth instructions now live in one place.

**Datapath: two small additions to T80.**  The core had no way to (a) put
`IX` on the address bus *without* a displacement, nor (b) increment or
decrement `IX` outside of `DD` mode (the 16-bit inc/dec unit selects BC, DE,
HL or SP; it only reaches IX via the `XY_State` remap).  Both were added
with minimal, isolated changes:

- **New address source `aIX`** (`Set_Addr_To = "011"`, an encoding that was
  previously unused).  In `T80.vhd` it forces the register-file read port C
  (`RegAddrC`) to register 3 (IX), and the address latch takes `RegBusC`
  just as it does for `aBC`/`aDE`.  Note that it is hard-wired to `"011"`,
  **not** `Alternate & "11"`: the register file holds BC/DE/HL at 0–2, IX at
  3, the alternate BC'/DE'/HL' at 4–6 and IY at 7, so using the `EXX` bank
  bit would select IY whenever the alternate bank is active.  (This exact
  bug was injected as a mutation test and is caught by the testbench.)
- **New microcode output `IncDec_IX`.**  When asserted together with
  `IncDec_16 = "x110"` (the HL code) it redirects the inc/dec unit's
  register-file port (`RegAddrA`) to IX.  The existing write-enable,
  `ID16` adder and `Wait_n` gating are reused unchanged.

`T80_MCode.vhd` gained the two decode arms, the `aIX` constant and the
`IncDec_IX` port (default `'0'`); `T80_Pack.vhd` the matching component
port.  The `T80`/`T80s` external interface is unchanged.

**Timing: 14 T-states, 4/4/3/3.**  `PUSH qq` needs a 5-T opcode fetch
because SP is a separate register updated at T4.  IX lives in the register
file, whose inc/dec happens at T3 of M1, so the first decrement is complete
before the address is latched at the end of T4 and M1 stays at the default
4 T.  Sequence for `PUSHIX`: M1 (`ED`, 4 T) → M1 (opcode, 4 T: `IX--`,
`A <- IX`) → M2 (3 T: write high, `IX--`, `A <- IX`) → M3 (3 T: write low).
`POPIX` is the mirror image, with register writes happening through the
normal `Read_To_Reg` path exactly as in `POP qq`.  This matches the custom
`NEXT`, which is also 14 T.

**Other properties checked.**
- *Flags:* the ED arms leave `ALU_Op` at its default `0 & IR(5:3)`
  (`0000`/`0010`/`0100`, never the `1001` that forces a flag update) with
  `Save_ALU = '0'`, and the `Z16` path is not triggered, so F is untouched.
- *Interrupts:* T80 never accepts an interrupt between a prefix and its
  opcode, so each instruction is atomic.
- *Wait states:* the IX update happens once per machine cycle regardless of
  how long `WAIT_n` is held (verified with random wait states — relevant
  because this board inserts waits for SDRAM).
- *`EXX`:* the pushed/popped pair comes from whichever bank is current; IX is
  not banked.

### Comparison with the standard CamelFORTH code

T-state figures below were **measured on the T80 core in simulation** for
every sequence involving the custom instructions, `NEXT`, `CALL`, `POP` and
`PUSH`; they match the Zilog datasheet exactly.  (Correction to the `ED 92`
notes above and in the commit message: the stock `NEXT` macro is **38 T**,
not 40 T; `nexthl` is 34 T.)  The remaining instructions in `(do)` use
datasheet values.  Each primitive's cost includes its own trailing `NEXT`;
`ENTER` and `DODOES` include the 17 T `CALL` from the word's code field.

| Primitive | Stock Z-80 | Custom `NEXT` only | `NEXT` + `PUSHIX`/`POPIX` | vs. `NEXT` only |
|---|---:|---:|---:|---:|
| `ENTER` (docolon) | 119 T | 99 T | **55 T** | −44 % |
| `EXIT` | 96 T | 72 T | **28 T** | −61 % |
| `>R` | 106 T | 82 T | **38 T** | −54 % |
| `R>` | 107 T | 83 T | **39 T** | −53 % |
| `DODOES` | 152 T | 128 T | **84 T** | −34 % |
| `(do)` | 241 T | 217 T | **129 T** | −41 % |

The figure that matters most is the overhead of calling a colon definition:
the `NEXT` that dispatches to it, `ENTER`, the `NEXT` that dispatches to its
`EXIT`, and `EXIT` itself (the definition's body is excluded):

| | Stock Z-80 | Custom `NEXT` only | `NEXT` + `PUSHIX`/`POPIX` |
|---|---:|---:|---:|
| Colon call + return overhead | 291 T | 199 T | **111 T** |
| relative to stock | 100 % | 68 % | **38 %** |

So the return-stack instructions remove 88 T from every high-level call on
top of what the custom `NEXT` already saved: colon-call overhead drops to
about 56 % of the NEXT-only build and 38 % of the stock build.  Since
`ENTER`/`EXIT` run once per call of every colon definition, code built from
many small definitions (idiomatic Forth) benefits most; tight loops of code
primitives benefit mainly from `NEXT`.

Code size: each converted site shrinks from 10 bytes to 2.  Seven sites were
converted (`EXIT`, `ENTER`, `DODOES`, `>R`, `R>`, and both pushes in
`(do)`), saving 56 bytes of kernel.

Not converted, because they *peek* or *modify in place* rather than push or
pop: `R@` (`ld c,(ix+0)` / `ld b,(ix+1)`, 38 T), `I`, `J`, `(loop)`/`(+loop)`
(read-modify-write of the index via `(IX+d)`) and `UNLOOP` (four `inc ix`,
40 T).  These are candidates for further instructions (e.g. a non-popping
"fetch top of return stack" or `IX += 4`) if profiling shows they matter.

### CamelFORTH changes (`forth/camel80.azm`, `forth/Makefile`)

- **`CUSTRSP` build define.**  New macros `rpushbc`, `rpushde`, `rpushhl`,
  `rpopbc`, `rpopde`, `rpophl` expand to the custom 2-byte instructions when
  `CUSTRSP` is defined, and to the original stock four-instruction sequences
  otherwise.  The stock, CP/M and NEXT-only kernels assemble
  **byte-identical** to the previous build without the define (verified by
  binary comparison).  `rpophl` is defined for completeness but currently
  unused: no kernel code pops the return stack into HL (the `HL` loads in
  `(loop)`, `I` and `J` read the loop parameters in place with `(IX+d)`).
- **um80 listing quirk** (found while checking `rpophl`): on a line that has
  both a label and a multi-line macro call, the `.prn` listing shows the
  address of the macro's *last* expanded instruction, not the label's.  The
  label's actual value (in the symbol table) and the generated code are
  correct.  Use the `.sym` file, not the listing, to find label addresses.
- **Makefile:** `camelf.bin` is now assembled with
  `-D CUSTNEXT=1 -D CUSTRSP=1`.  **It requires an FPGA core containing the
  new instructions.**  `camel80.bin` (stock) is unchanged.
- **Boot banner** adds `", with custom PUSHIX/POPIX instructions"`.
- **Startup CPU check.**  When either `CUSTNEXT` or `CUSTRSP` is defined
  (helper symbol `CUSTCPU`), `reset::` verifies, right after the stacks and
  IX/IY are set up, that the CPU really implements the instructions the
  kernel was built for:
  - `NEXT`: `ld de,cpuck1` / `ED 92` must jump through the table entry;
    falling through means `ED 92` executed as a NOP.
  - `PUSHIX`/`POPIX`: with BC=0 and DE=1234h, `PUSHIX DE` / `POPIX BC` must
    leave BC=1234h.

  On failure a message naming the missing instruction(s) is printed; the
  CP/M build then exits with `jp 0` (warm boot) and the standalone build
  disables interrupts and halts (looping on `HALT` so an NMI cannot restart
  it).  Cost: about 230 bytes, mostly message text; non-custom builds are
  unaffected.  Verified in simulation (table below); the CP/M exit path
  assembles but has not been run, because the simulator provides no CP/M
  environment.

  | Core | Kernel | Result |
  |---|---|---|
  | new (this work) | NEXT + PUSHIX/POPIX | passes, boots, `1 2 3 + + .` → `6 ok`, `: SQ DUP * ; 7 SQ .` → `49 ok` |
  | new | PUSHIX/POPIX only, NEXT only | passes, boots |
  | previous (`ED 92` only) | NEXT + PUSHIX/POPIX | prints PUSHIX/POPIX message, halts |
  | previous | NEXT only | passes, boots |
  | original stock T80 | NEXT only, NEXT + PUSHIX/POPIX | prints NEXT message (first check to fail), halts |

### Verification (GHDL, `sim/`)

- **`sim/run_ixmin.sh`** (`tb_ixmin.vhd`) — minimal, one instruction per
  case: a tiny hand-assembled program sets registers, executes a single
  custom instruction and halts; registers are checked via the core's `REG`
  debug output (read with a VHDL-2008 external name, because `T80s` leaves
  that port unconnected) and stack bytes in RAM.  10 cases: each of the six
  instructions, other pairs left untouched, AF preserved by push and pop,
  and a push/pop round trip.  All pass on the new core; as a control, the
  same test run against the previous core (where these opcodes are NOPs)
  fails in exactly the expected way.
- **`sim/run_ixstack.sh`** (`tb_ixstack.vhd`/`.asm`) — broader regression:
  59 result bytes covering all pairs, flags, back-to-back use, the `EXX`
  bank, `POPIX DE` immediately followed by `NEXT` (the `EXIT` path), IX
  wrap-around at 0000h, stock `(IX+d)`/`INC IX`/`PUSH`/`POP` still working,
  IY/SP untouched and `ED F5`/`ED F1` still NOPs; M1-to-M1 timing checks
  (14 T each); and three runs with pseudo-random `WAIT_n` states.  Two
  injected faults (wrong IX register select under `EXX`; IX inc/dec
  disabled) were both caught.
- **`sim/tb_forth.vhd`** — boots a real kernel image with an emulated ACIA
  console (ports 82h/83h) and feeds it Forth source.  Used for the
  CPU-check matrix above.  It simulates only about 27 k CPU clocks/s and one
  interpreted line costs 1–2 M clocks (mostly dictionary search), so
  `sim/run_forth.sh`, which runs a long script on three kernels, needs a
  much shorter script before it is practical; it should not yet be treated
  as a benchmark.

### Status / next steps

- HDL simulated and verified as above.  **Built and run successfully on
  hardware:** the new FPGA core with the `camelf.bin` kernel (custom `NEXT`
  + `PUSHIX`/`POPIX`) works on the board.
- Benchmark on the board: `camel80.bin` vs a NEXT-only build vs `camelf.bin`,
  ideally on a call-heavy word (e.g. recursive `FIB`) and a primitive-heavy
  loop, to compare with the per-primitive figures above.
- Possible follow-ups: non-popping return-stack fetch for `R@`/`I`, and
  `IX += 4` for `UNLOOP`/`(loop)` termination.

---

## Session update — SDRAM reliability fixes and project timing constraints

Follows the independent review in `SDRAM-review-handoff.md` (which
supersedes the diagnosis and the four "proposed speculative fixes" in
`SDRAM-bug-handoff.md` and in the section of that name above — **do not
apply those**). Starting symptoms: `sdramexec.bin` passed when loaded into
block RAM but, like `camel80.bin`/`camelf.bin`, printed one or two garbage
characters and hung when loaded into **SDRAM**.

### Wait-line release phase guard (`MicrocomputerZ80CPM.vhd`) — commit `5be2112`

Root cause of the hang and of the old intermittent `sdramexec` `got=C4`
(the "Wait-line phase race ... (OPEN)" section above — now **resolved**).
The T80 is clocked by `cpuClock`, a register dividing `clk` by 5 that is
promoted to a global clock; it rises on the `clk` edge where (old)
`cpuClkCount = 2`. When the SDRAM client FSM released `sdram_wait_n` in
`S_DONE` on that same edge, individual T80 flip-flops (TState, IR/DI_Reg
load, PC, strobes) could capture a mixture of `Wait_n = 0` and `1`
(fast-corner hold violations up to -4.1 ns) — a mis-executed instruction.
Roughly 1 in 5 SDRAM accesses released on that edge, so code running
entirely from SDRAM crashed almost immediately. Fix: in `S_DONE`, release
only when `cpuClkCount /= "000010"` (at most one extra `clk`). The earlier
reverted `cpu_wait_n_sync` attempt released on exactly this edge (the
rise is at 2→3, not 1→2 as previously assumed).

Result on hardware: `sdramexec` passes from both block RAM and SDRAM;
`camelf.bin` starts from SDRAM.

### T80 INI/IND/INIR/INDR and OUTI/OUTD/OTIR/OTDR never updated HL (`T80_MCode.vhd`) — commit `93e13c8`

Real core bug present since the initial commit (Wallner 0242): MCycle 3
used `IncDec_16 = "0010"/"1010"`, and `T80.vhd` only writes the
incremented value back when bit 2 is set, so HL never changed. Ported the
upstream "0240mj1" fix (`"0110"/"1110"`). This — plus stale block-RAM
contents from earlier runs — fully explains `backtoback.asm` A2/A3's "one
mismatch at offset 0, got=FF" and `sim/STATUS.md`'s "HL never increments"
blocker (now marked resolved). The GHDL testbench (`sim/run.sh`) reports
0 mismatches with the fix. `forth/io-multi.azm` still uses the explicit
`IN`/`LD (HL)`/`INC HL` loops ("slower INIR to avoid SDRAM problem"); they
can go back to `INIR`/`OTIR`.

### SDRAM refresh starvation (`Components/SDRAM/sdram2.sv`) — commit `c4786c1`

`sdramsum.bin` showed that the image loaded into SDRAM was intact (the
only in-image difference, block 15, is `COLD` storing `BLKBUF`), yet
`camelf.bin` became corrupted after a lot of processing from SDRAM. Cause:
each refresh toggled the shared `chip` select, but every CPU access reloads
`chip` from `addr[26]`; with code running from device 0, `chip` was always
0 before each refresh, so every refresh went to device 1 and device 0 was
**never refreshed** (and each device was refreshed only every ~16 µs at
best). Fix (all `LOCAL MOD`):

- a dedicated `refresh_chip` toggle and a `STATE_REFRESH` state issue the
  AUTO_REFRESH to alternating devices independent of CPU traffic;
- `REFRESH_INTERVAL = 350` `clk_ram` cycles (3.62 µs at 96.67 MHz), so
  each device is refreshed every ~7.2 µs (< 7.8 µs required); refresh has
  priority over a pending request;
- `STATE_DLY3`/`STATE_DLY4`: two extra recovery cycles after every access
  so the next ACTIVE/AUTO_REFRESH cannot reach a bank still in write
  recovery + auto-precharge (tDAL). Read/write ready timing is unchanged.

Verified with the new `testing/sdramret.asm` (below): the previous core
shows retention errors, the fixed core runs every round with
`errors=0000`. CamelFORTH (stock and custom-instruction kernels) then ran
the benchmark from SDRAM successfully over multiple runs.

### New diagnostics — commit `988ae33`

- `testing/sdramsum.asm` + `testing/binsums.py`: per-256-byte checksums,
  re-read check and hex dump of SDRAM page 0, to compare an OSD-loaded
  image (SDRAM is not cleared by a later download) against the `.bin` on
  the host.
- `testing/sdramret.asm`: fills 256 KB of device 0, hammers another
  device-0 page (the starvation trigger) for ~0 s / 1 s / 9 s / 70 s /
  280 s, then verifies and prints error counts and the first failures.
- `sim/`: the GHDL INIR testbench, `run.sh` now assembling with
  `tools/z80asm.sh` (um80/ul80) instead of pasmo.

### Project timing constraints (`MultiComp.sdc`)

New project-level SDC, added to `MultiComp.qsf` after `sys/sys.qip` so it
is read after `sys/sys_top.sdc` (which must not be edited). It:

- defines `cpuClock` as generated clock `cpuClk` (`-edges {1 7 11}` on the
  `clk_sys` PLL output: period 100 ns, high 60 / low 40), so every path
  into and out of the T80 is now analysed;
- relaxes the `clk_sys` → `cpuClk` **hold** check by one `clk_sys` period
  (`-hold -start 1`) only for registers that provably never change on the
  `cpuClk` rising edge: `sdram_wait_n` (phase guard above),
  `sdramReadData` (only loaded while wait is asserted), the MMU
  `mmu_frame`/`direct_access_pointer`/`was_map_io_to_direct`, `fpLatch`,
  and the block RAM / boot ROM internal registers;
- `cpuClk` → block RAM / boot ROM: `set_multicycle_path -setup -end 4 /
  -hold -end 3` (address stable from T1, data used ≥ 1 cpuClk period
  later; writes are repeated every `clk` while `WR_n` is low, so the last
  write of the window stores settled data);
- false paths for the front-panel capture chain (display only), the
  quasi-static `bin_loaded`/`status[13]`, the `MultiComp.sv` SDRAM CDC
  (`req_sync[0]`, `ram_addr`/`ram_din`/`ram_rnw`, `done_sync[0]`,
  `ram_byte` → `clk_sys`) and `reset_from_mount` → SDRAM controller init.

Deliberately **not** relaxed: peripheral read registers (`sd_controller`
data/status, `FrontPanel_Subsystem` dout, ...) can change on any `clk`
edge, so an `IN` can race the T80 capture. These are real; with the
constraints in place the fitter now pads them and hold is met at all
corners, but the clean fix is the clock-enable conversion
(`REQUIREMENTS.md` item 4).

Result (all four corners): **hold met everywhere; setup met everywhere
except the pre-existing `SBCTextDisplayRGB` `startAddr` → attribute-RAM
path** (-2.5 ns, slow corners; "Known issues" above — a real violation,
left visible on purpose). Before: clk_ram -10.5 / -390 ns TNS and clk_sys
-8.9 ns, dominated by false CDC paths, with all T80 paths unanalysed.
Still unconstrained (pre-existing ripple/glitch clocks, harmless warnings
332060): `T80s|IORQ_n` (clocks `n_RomActive` and a UART register via
`n_ioWR`) and `serialClkCount[15]` (UART baud clock).

### Performance note

CamelFORTH benchmark: block RAM 13.0 s vs SDRAM 19.3 s (stock kernel);
9.0 s vs 13.4 s with the custom `NEXT`/`PUSHIX`/`POPIX` instructions —
SDRAM costs ~30%. Accepted for now; see `REQUIREMENTS.md` item 4 (T80
clock-enable conversion and/or an SDRAM cache).

---

## Session update — benchmark timer peripheral (`BenchTimer`, ports 0xC0-0xCF)

Added so the CamelFORTH block-RAM vs SDRAM benchmark (and the coming
clock-enable / cache work, `REQUIREMENTS.md` item 4) can be timed by the
machine instead of with a stopwatch.

- `Components/TIMER/BenchTimer.vhd`: free-running 32-bit µs and ms
  counters from the 50 MHz `clk` (µs prescaler /50, ms = 1000 µs), with
  power-up initial values only — no reset input, so they are monotonic
  across CPU/OSD resets. Four channels, four ports each: ch0 `C0-C3` and
  ch1 `C4-C7` latch the ms counter, ch2 `C8-CB` and ch3 `CC-CF` the µs
  counter. `OUT` (any data) to any port of a channel snapshots it once, on
  the first `clk` of the write strobe; `IN` returns the snapshot byte
  `addr(1:0)` (little-endian) with no side effects.
- Design choice: one port per byte rather than a single port with an
  auto-incrementing byte pointer, or a control/data port pair. A hidden
  pointer can be desynchronised by a second user (interrupt handler,
  monitor) with no indication; per-byte ports make reads idempotent and
  order-independent, and independent channels let separate programs time
  things concurrently. A shared "latch several channels at once" mask
  register was considered and dropped in favour of a fourth channel.
- Wired into `MicrocomputerZ80CPM.vhd` (`n_timerCS`, `timer1`,
  `cpuDataIn` mux), `MultiComp.qsf`, `sim/run.sh`. `MultiComp.sdc`: the
  snapshot registers (`BenchTimer:timer1|snap*[*]`) join the
  `-hold -start 1` list — they change only on the first `clk` after a
  `cpuClk`-launched write strobe, like `fpLatch`. (First build used an
  array signal, which Quartus flattened to `snap~N` names that the SDC
  filter did not match; now four separate signals.)
- Verified: GHDL unit test (ms/µs values, re-read stability, 1000 µs per
  ms); `sim/run.sh` unchanged (0 mismatches); full build OK, ~143 ALUTs /
  209 registers; setup unchanged apart from the known `SBCTextDisplayRGB`
  path.
- Timing note: this placement shows small clk_sys → clk_sys **hold**
  violations at the slow -40 °C corner only (worst -0.144 ns:
  `done_seen` → `sdram_state`, `dl_bram_addr_r` → block-RAM `we_reg`,
  `bin_loaded`/`reset_from_mount` → `mmu_frame`), none involving the
  timer. They are placement-dependent (absent in the previous build): the
  compile flow only analyses the slow 100 °C model, so the fitter does not
  close hold at every corner. Candidate fix: enable multi-corner
  optimisation/analysis in `MultiComp.qsf`.
- `testing/timertest.asm`: prints all four channels, checks re-read
  stability and that the µs counter strictly increases over 4096
  snapshots, calibrates 1000 ms against the µs counter three times
  (PASS within ±200 µs), and prints its own run time. Hardware test
  pending.
- Port map documented in `HARDWARE.md` (the `IOPORTS.md` references in
  `REQUIREMENTS.md` now point there — that file was renamed earlier).

### CamelFORTH `MS@` and `US@`

`forth/io-multi.azm` (embedded kernels only; `io-cpm.azm` has no timer):
`MS@ ( -- ud )` latches BenchTimer channel 0 (port `C0`) and `US@
( -- ud )` channel 2 (port `C8`), reads the four latched bytes with
immediate-port `IN A,(n)` and leaves the 32-bit count as a double (low
cell below, high cell on top; HL/A scratch only, DE/IX/IY preserved).
Channels 1 and 3 stay free for application use. Verified under GHDL with
a copy of `sim/tb_forth.vhd` that emulates ports `C0-C3`/`C8-CB` (known
ms = `A1B2C3D4`, us = `01020304`): correct cell order, old TOS preserved,
`DEPTH` 0 after use, on both `camel80.bin` and `camelf.bin`. The kernel
still has no `D+`/`D-`/`UD.`, so computing and printing an elapsed time
needs small helper words (see `REQUIREMENTS.md` item 5).

`forth/blocks/27-bench.fth` now carries the double-cell helpers the kernel
lacks (it must fit one 16 x 64 block): `D+` (`>R M+ R> +`, using the
kernel's unsigned `M+`), `D-` (`DNEGATE D+`), `UD.`, `timed`/`utimed`
( xt -- ud ) (elapsed ms/µs of one execution; end minus start as a 32-bit
difference, so correct across a counter wrap) and `times` ( xt n -- )
(prints each run and the total in ms). `bench` is now 50 timed runs of the
existing `outer` loop. Added to `blocks/Makefile` (`forth.blk`). Verified
under GHDL on `camel80.bin` and `camelf.bin` with fake timer ports that
step 500 per latch from `FFFFFE00` (so the difference spans the 32-bit
wrap): `' nop timed UD.` -> 500, `utimed` -> 500, `' nop 2 times` -> 500,
500, total 2500, `DEPTH` 0, BASE restored. (The block is compiled by
`LOAD` as a whole, so `times` may span two lines; the testbench, which
feeds lines one at a time and waits for `ok`, needed that definition joined
onto one line.)

Hardware check: the new kernels (`MS@`/`US@`) and `forth.blk` with the
`27-bench.fth` helpers were run on the MiSTer and work as expected.

---

## Session update — T80 clock enable, step 1 (`REQUIREMENTS.md` item 4.1)

The T80 is now clocked by `clk` (50 MHz) with a one-in-five clock enable
instead of the fabric-derived `cpuClock` register.

- `Components/Z80/T80s.vhd` (`LOCAL` change, noted in the file history):
  new `CEN` input, default `'1'` so the testbenches that instantiate `T80s`
  directly are unchanged. It is passed to the T80 core (already fully
  `CEN`/`ClkEn`-gated, no falling-edge logic) and now also gates the
  `RD_n`/`WR_n`/`IORQ_n`/`MREQ_n`/`DI_Reg` process.
- `MicrocomputerZ80CPM.vhd`: `cpu1` gets `clk_n => clk`, `cen => cpu_cen`.
  `cpu_cen` is a register set on the edge at which the old `cpuClkCount`
  is 1, i.e. high during the clk cycle with `cpuClkCount = 2`, so the T80
  updates on exactly the clk edges on which `cpuClock` used to rise:
  same 10 MHz, same wait-state timing, strobes change on the same edges.
  `cpuClock` is deleted; `cpuClkCount` gets an initial value (helps GHDL;
  the FPGA powers up at 0 anyway).
- `n_RomActive` (port `$38` boot-ROM disable) was clocked by the
  `n_ioWR` strobe; it is now a `clk`-domain register set while
  `n_ioWR = '0'` and the address is `$38` (the same pattern as `fpLatch`).
  The ROM is disabled at the start instead of the end of that `OUT`'s
  write strobe; no memory read can happen in between.
- The `S_DONE` wait-release guard (`cpuClkCount /= 2`) is kept for this
  step: with the enable, a release on that edge is simply sampled at the
  following `cpu_cen` edge, the same edge as the deferred release, so it is
  now redundant but harmless. Its comment is updated; it goes in step 2.
- `MultiComp.sdc`: removed the `cpuClk` generated clock, the
  `-hold -start 1` list (`sdram_wait_n`, `sdramReadData`, MMU, `fpLatch`,
  `BenchTimer` snapshots, block RAM / ROM) and the "accepted
  peripheral-read hold" note. Added `set_multicycle_path` setup 5 / hold 4
  from T80 to T80 registers (`T80s:cpu1|*`: both ends only change/sample on
  `cpu_cen` edges, 5 clk apart). Every other path into or out of the T80
  is now an ordinary one-period `clk_sys` path. Kept, retargeted to the T80
  registers: the `bin_loaded`/`status[13]` false paths, the front-panel
  `captured_bits` false path, and the T80 → block RAM / boot ROM setup 4 /
  hold 3 multicycle. That last one was meant to go, but the argument for it
  still holds (the T80 uses the RAM's output at least one T-state after
  launching the address) and the path needs it: 61 ns slack against 80 ns
  at the slow corner, i.e. ~19 ns of data path, too close to a single 20 ns
  period.
- Simulation: `sim/run.sh` (tb_inir_race) gives the same result as before
  (115 iterations in the 20 ms window, 0 mismatches). A VCD of the CPU bus
  (`cpuAddress`, `cpuDataOut`, `cpuDataIn`, `n_MREQ`, `n_IORQ`, `n_RD`,
  `n_WR`, `cpu_wait_n`, `sdram_state`, `n_RomActive`) over the first 3 ms is
  byte-identical to the one from the previous commit, confirming the
  conversion is cycle-identical. `run_ixmin.sh` and `run_ixstack.sh` (which
  use `T80s` with the default `CEN`) pass. `tb_inir_race.vhd` now reports
  `cpu_cen` instead of `cpuClock`.
- Full build OK. STA, all four corners (`tmp/sta_cen.tcl`):
  - **hold met at every corner** (worst +0.168 ns, fast -40 °C). The
    placement-dependent slow -40 °C hold violations from the previous
    build (-0.144 ns) are gone.
  - setup: the only failing paths are the known `SBCTextDisplayRGB`
    `startAddr` → attribute-RAM paths (-2.55 ns slow 100 °C, -2.98 ns
    slow -40 °C; none of the first 5000 failing paths is anything else).
  - worst T80 slacks (slow 100 °C): into the T80 +6.5 ns (`mmu_frame` →
    `IR`, one period), out of the T80 +7.7 ns (`A` → `mmu_frame`),
    T80 → T80 +82 ns of 100 ns.
  - Still reported as unconstrained ripple clocks (warning 332060, as
    before): `T80s|IORQ_n` (the `n_rd`/`n_wr` strobe-clocked registers in
    `SBCTextDisplayRGB`, `bufferedUART`, `sd_controller`) and
    `serialClkCount[15]` (UART baud clock). Follow-up: move those
    peripherals' strobe-clocked processes into the `clk` domain.
- Hardware: `sdramexec`, `sdramret`, `backtoback` and `timertest` pass;
  the CamelFORTH `bench` times are unchanged, from block RAM and from
  SDRAM (as expected for a cycle-identical change). CP/M boot, which
  exercises the reworked port `$38` ROM disable, could not be re-tested
  yet (that mechanism is to be retired with the RomWBW port anyway).

---

## Session update — SDRAM penalty reduction, step 2 (`REQUIREMENTS.md` item 4.1)

### New measurement testbench: `sim/tb_sdram_perf.vhd`, `sim/run_perf.sh`

- Same system as `tb_inir_race` (real `MicrocomputerZ80CPM` via its sim
  copy + `sdram_cdc_fake`), with `clk_ram` at the real 96.667 MHz
  (`-gCLK_RAM_KHZ=` to change it) and a new payload,
  `sim/sdram_perf.asm`: maps frame 1 to SDRAM, copies a routine there with
  `LDIR`, runs it from SDRAM (fills a 64-byte buffer, four passes of
  read/add/write plus `LDIR` copy-back, returns a checksum, expected
  `E0h`). A monitor counts, on every `cpu_cen` edge, whether `WAIT_n` held
  the T80, and prints a histogram of wait T-states per stalled cycle
  (memory read incl. opcode fetch / memory write / I/O) plus the total
  T-states to completion.
- `sim/sdram_cdc_fake.vhd` now stores writes (64 KB array aliased on
  address bits 15:0, initialised to the old address ramp, so
  `tb_inir_race`, which only reads, is unaffected). Its read/write
  latencies (ready 7 / 3 `clk_ram` cycles after the controller sees the
  request) match `sdram2.sv`'s `IDLE → WAIT → WAIT1 → RW1 → ready-delay`
  chain exactly.
- Baseline (step 1 = old FSM): every SDRAM read costs **2** wait T-states,
  every write **1**; 27854 T-states for the payload, ~28% of them waits
  (consistent with the ~30% SDRAM penalty measured on hardware).

Latency analysis (96.667 MHz, from the `cpu_cen` edge E at which RD_n /
WR_n fall, start of T2): the FSM raises the request at E+20 ns; the CDC
needs 3 `clk_ram` edges, the controller 8 more for a read (4 for a write),
so `ram_done` toggles at E+134..144 ns (read) / E+92..103 ns (write); the
2-FF `done_sync` adds two `clk_sys` edges before `sdram_ready`. The T80
samples `WAIT_n` at E+100, E+200, ... With the old registered release
(`S_REQ` → `S_DONE` → `sdram_wait_n`, two more clk) a read was released
just after E+200, so it was seen at E+300.

### Changes (`MicrocomputerZ80CPM.vhd`)

- **Early, combinational wait release**: `sdram_release` = (`S_REQ` and
  `sdram_ready`) is ORed into `cpu_wait_n`, so the T80 can see the end of
  the wait in the very cycle the completion pulse arrives; `S_REQ` also
  sets the registered `sdram_wait_n` on that edge so the release persists.
- **Direct read-data path**: `cpuDataIn` takes `sdram_dout` (the CDC's
  `ram_byte` register) directly; `sdramReadData` is gone. Safe because
  `ram_byte` is written on the `clk_ram` edge that toggles `ram_done`, and
  `done_sync` delays `sdram_ready` by two `clk_sys` edges, so the byte is
  stable well before the first `cpu_cen` edge that can capture it; it then
  only changes when the next SDRAM transaction completes. Covered by the
  existing `ram_byte` false path in `MultiComp.sdc`.
- **`cpuClkCount` wait-release guard removed** (redundant since step 1).
- **`S_GAP` re-derived, unchanged**: it never delays the CPU (the CPU
  cannot assert its next strobe until a T-state after dropping the last
  one, by which time `S_DONE` + `S_GAP` + `S_IDLE` have elapsed; the
  request level is low for >= 6 clk / 11 `clk_ram` edges). Kept as a
  margin; documented in the `S_GAP` state.
- **Earlier launch (one clk) not done**: by the analysis above it removes
  no further T-state for reads or writes.

### Results

- `run_perf.sh`: reads **1** wait T-state (was 2), writes 1 (unchanged);
  payload 27854 → **24218 T-states (-13%)**; waits are 18% of the
  T-states instead of 28%. Checksum OK. Same result with `clk_ram` at 94.3,
  100 and 112 MHz; at 82 MHz some reads take 2 waits (margin check).
- `sim/run.sh` (tb_inir_race): 0 mismatches; the port-`+12` `INIR` reads
  now take 1 wait T-state each.
- Full build OK. STA, all four corners: hold met everywhere; setup fails
  only on the known `SBCTextDisplayRGB` paths. New path `done_sync[1]` →
  T80 (via `sdram_release`/`cpu_wait_n`): +8.0 ns at slow 100 °C.
- **Hardware**: `sdramexec`, `sdramret`, `backtoback`, `timertest` pass.
  CamelFORTH `bench` (timed by the benchmark timer): block RAM
  **29271 ms** (unchanged); SDRAM **36942 ms**, down from 43692 ms with the
  step-1 core (and 43693 ms before the clock-enable work). The SDRAM
  penalty fell from +49% to +26%.

---

## Session update — speculative SDRAM reads and posted writes (`REQUIREMENTS.md` item 4.1, steps 3/4)

### Changes

- `Components/Z80/T80s.vhd` (`LOCAL`): new output `MRD_T1`, high for the
  whole of T1 of a bus cycle that will be a memory read (opcode fetch, or
  a non-I/O read with `NoRead = 0`, `Write = 0`), i.e. exactly the cycles
  for which `T80s` drives `RD_n`/`MREQ_n` low at the end of T1.
  Combinational from registered state (`TState`, `MCycle`, `IntCycle_n`,
  and the `MCode` decode). The T80 loads `A` on the edge that starts T1
  (`T_Res`), so the address is valid all through T1.
- `MicrocomputerZ80CPM.vhd`, SDRAM FSM rewritten (states `S_IDLE`, `S_REQ`,
  `S_HOLD`, `S_DONE`, `S_WPOST`, `S_GAP`; header comment describes it):
  - **Speculative read at T1**: on `MRD_T1` with an SDRAM address, `S_IDLE`
    starts the read straight away, a full T-state before RD_n falls. It
    completes (`sdram_ready` at about E+60..80 ns, E = end of T1) before
    the T80 samples `WAIT_n` at E+100, so it costs no wait state. When
    RD_n falls, `sdram_match` checks that the CPU really reads the latched
    physical address; only then is it released. On a mismatch (`S_HOLD`,
    not expected to happen) the CPU stays held and the access is redone
    from the strobe. The strobe-triggered read remains as the fallback
    (MMU port `+12` I/O reads, which are only recognisable once IORQ_n is
    low, and reads the FSM was too busy to start in T1).
  - **Posted writes**: on the first clk of WR_n the address and data are
    latched and the request raised without stalling the CPU (`S_WPOST`).
    A new SDRAM access while the write is in flight is held by `WAIT_n`
    and started afterwards, so accesses stay ordered. The dead time after
    a write (2 clk, >= 3 `clk_ram` edges) is counted from the request
    level falling, and the next access is started directly from
    `S_WPOST`, so the opcode fetch after a write can still be read
    speculatively.
  - `sdram_addr`/`sdram_din` now come from clk_sys registers latched when
    the request is raised (`sdram_addr_r`/`sdram_din_r`), not from the
    live address/data bus; covered by the existing `ram_addr`/`ram_din`
    false paths.
- `sim/sdram_cdc_fake.vhd` now models the controller's auto-refresh
  (every 350 `clk_ram` cycles, 8 busy cycles, priority over requests),
  so occasional refresh collisions show up.
- New `sim/sdram_stress.asm` (run by `sim/run_perf.sh` after
  `sdram_perf.asm`): from SDRAM with the stack in SDRAM — write then
  immediate read-back of the same address, PUSH/POP bursts, 12-deep
  recursion, `EX (SP),HL`, `RLD`, `LDIR`, `OTIR`/`INIR` through the MMU
  direct-access port; RESULT = number of failed checks. The testbench
  monitor now counts a wait state only when `WAIT_n` is low with RD_n or
  WR_n active (WAIT_n low during T1, while a speculative read is in
  flight, is ignored by the T80), and lists the first stalled cycles.

### Results (simulation, `clk_ram` 96.667 MHz)

| `sdram_perf.asm` | T-states | read waits | write waits |
|---|---|---|---|
| step 1 (old FSM) | 27854 | 2 each | 1 each |
| step 2 | 24218 | 1 each | 1 each |
| speculative reads + posted writes | **19993** | 47 in total (refresh collisions) | 0 |
| (all accesses with no wait state) | 19946 | | |

- Without the refresh model the result is exactly 19946 (no wait state at
  all) from 85 to 112 MHz `clk_ram`.
- `sdram_stress.asm`: 0 errors. As a check of the redo path, a sabotaged
  sim copy that latched a wrong speculative address produced 4131
  "speculative read not confirmed" redos and still 0 errors (just slower).
- `sim/run.sh` (tb_inir_race): 0 mismatches; `run_ixmin.sh`,
  `run_ixstack.sh` pass.
- Full build OK. STA, all four corners: hold met everywhere; setup fails
  only on the known `SBCTextDisplayRGB` paths. Tightest new paths at slow
  100 °C: into the T80 +4.1 ns (`mmu_frame` → `sdram_match` →
  `cpu_wait_n` → T80), into the FSM +4.5 ns (T80 `A` → MMU → FSM).
- **Hardware**: `sdramexec`, `sdramret`, `backtoback`, `timertest` pass
  from block RAM and SDRAM. CamelFORTH `bench`: block RAM 29271 ms
  (unchanged); SDRAM **29465 ms** (was 36942 ms after step 2, 43692 ms
  before item 4.1) — SDRAM is now within 0.7% of block RAM, so the SDRAM
  cache (item 4.2) is no longer needed for performance.

---

## Session update — hardware SDRAM stress test, direct-access block-RAM write fix

### `testing/sdramstress.asm` (new, in `testing/Makefile`)

Hardware counterpart of `sim/sdram_stress.asm`, for soaking the
speculative-read / posted-write SDRAM FSM on the real board (refresh
collisions and `clk_sys`/`clk_ram` phase drift are only partly modelled in
simulation). Load as a `.BIN` with Boot Load Target = Block RAM; output on
the serial console; any key stops it and prints the totals and a verdict.

- Each pass builds a 256-byte pattern in block RAM (pass mod 4: `i XOR
  pass`, `AAh/55h`, walking one, walking zero), then runs the same test
  image at logical 4000h twice: with frame 1 mapped to block RAM page 8193
  (reference) and to SDRAM page 4. Each run copies the image into frame 1,
  verifies the copy (test 0), and runs it 40 times, timed with the
  benchmark timer's µs channel. One line per pass:
  `pass N  blk T us  sdram T us  errors: blk E sdram E`; the first failure
  is reported with test number, run and value.
- Tests (code, stack at 7F00h and data all in frame 1): write + immediate
  read-back (256 bytes), PUSH/POP bursts, 64-deep recursion + SP check,
  `EX (SP),HL`, `RLD`/`RRD` round trips with pattern bytes, `LDIR` +
  compare, 64 bytes `OTIR` through the MMU direct-access port to logical
  6000h, read back normally, `INIR` back and compare.
- `-D SIM` builds a GHDL variant (REPS 1, no serial output, one pass, then
  results to 0900h-0905h); `sim/run_perf.sh` now runs it after the two
  simulation payloads, and `tb_sdram_perf` prints the extra result bytes.

### Bug found and fixed: direct-access port writes to block RAM were dropped

The new test's block-RAM reference run failed test 7 in simulation (126
errors): `OTIR` through the MMU direct-access port (`+12`) with the pointer
in block RAM (physical 0x8000000-0x800FFFF) never wrote anything. The
block RAM's write enable was `not (n_memWR or n_internalRam1CS)`, and
`n_memWR` is only low in ordinary memory cycles, whereas a port-`+12`
access is an I/O cycle that the MMU promotes to a memory cycle. Reads
worked (the read data path does not depend on MREQ). Fixed in
`MicrocomputerZ80CPM.vhd`: `bram_wren = mmu_req_mem_out and mmu_req_write
and not n_internalRam1CS`, identical to the old term for ordinary memory
cycles. Pre-existing (not caused by item 4.1); SDRAM was never affected
(the SDRAM FSM already used the MMU's promoted request).

### Toolchain gotcha: um80 ignores `.PHASE`

um80 accepts `.PHASE`/`.DEPHASE` but treats them as no-ops, so code
assembled "at" another address keeps its load address. Both stress payloads
now write intra-image absolute references as `label+IM` (`IM equ
WORK-image`) instead. Consequence for the earlier `sim/sdram_stress.asm`
results: its `CALL`s to `rec`, `fail` and `ptr6000` had been executing the
block-RAM copy of those routines (straight-line code and data were in
SDRAM as intended); re-run with the fix, still 0 errors. Noted in
`AGENTS.md`.

### Verification

- `sim/run_perf.sh`: `sdram_perf` 19993 T-states (unchanged),
  `sdram_stress` 0 errors, `sdramstress -D SIM` 0 errors in both runs
  (block RAM and SDRAM). `sim/run.sh`: 0 mismatches.
- Full build OK. STA: setup fails only on the known `SBCTextDisplayRGB`
  paths. Hold: three tiny slow -40 °C violations (worst -0.153 ns), all
  from `reset_from_mount` (into `mmu_frame`, `sdram_state`) — the same
  placement-dependent cold-corner reset paths seen in the BenchTimer build;
  harmless in practice (that reset is held for 65536 clocks and the CPU
  stays in reset 65536 clocks longer), still to be cleaned up (false path
  or multi-corner fitting). `n_memWR` is now unused (Quartus warning
  10036), kept for readability.
- `sdramstress.asm` now starts with a core check (writes through port
  `+12` to block RAM and reads back; prints `BROKEN - core predates the
  bram_wren fix` on old cores). Added after a first hardware run showed
  exactly the unfixed behaviour (126 test-7 errors per block-RAM run):
  the MiSTer had loaded an older, same-date `.rbf`.
- **Hardware** (fixed core): core check OK; 95 passes with 0 errors in
  both runs. Block RAM 303950 µs vs SDRAM ~306120 µs per 40 runs of the
  test image (+0.7%, the same SDRAM overhead as the CamelFORTH bench).

## Renaming to **MrZ80**

The name of the project has changed from `MultiComp` to `MrZ80`.  The
effect is to change the name of the artifacts that are produced.  It
also reflects the change to no longer support multiple microprocessors
within a single desigh, but to focus exclusively on the Z80 and an
environment that targets supporting RomWBW well.

## Fix: `FC` (auto-load) config-string entries hung the core at start

**Symptom.** With `FC` instead of `F` in `CONF_STR`, a core with saved
files (`config/MrZ80.f1`, `.f2`) never started normally and showed no
"Loading" progress bar. Loading the same files by hand from the OSD worked.

**Cause.** For `FC` entries the HPS (`Main_MiSTer` `parse_config()`) streams
the saved files immediately at core start, while it is still holding
`status[0]` (reset) high and *before* it restores the saved status word.
`sdram_init_reset` included `status[0]`, so the SDRAM controller sat in
`STATE_STARTUP`, never acknowledged the first download write, `dl_busy` /
`ioctl_wait` stayed asserted, and the HPS blocked inside its first 4 KB
SPI chunk (the progress bar is only drawn after that chunk).

**Changes (`MrZ80.sv`, `MrZ80.sdc`).**
1. `sdram_init_reset = RESET | buttons[1] | reset_from_mount`; `status[0]`
   removed. The controller still initializes at configuration and on a hard
   `RESET`/button/mount reset; an OSD Reset now only resets the CPU.
2. `bin_loaded` is now edge-triggered: set (with priority) on the falling
   edge of a `.BIN` download, cleared only on the rising edge of
   `RESET | status[0] | buttons[1]`. Previously the level-sensitive clear
   kept it 0 during an auto-load and wiped it when the HPS re-asserted
   `status[0]`, so the core booted the built-in ROM.

**Known limitation.** The "Boot Load Target" option (`status[13]`, Block
RAM) only works for manual OSD loads. During an `FC` auto-load the saved
status has not yet been applied, so the BIN always goes to SDRAM. SDRAM is
the default (`status[13]=0`); Block RAM is a debug aid only.

**Verification.** Not yet built or tested on hardware.

## Fix: OSD "Reset" menu item did not reset the CPU

`CONF_STR` had `"RE,Reset;"`, which makes the HPS pulse status bit `E`
(14), the same bit as the Flow Control option (`OE`). `status[0]`, the bit
the `reset` logic watches, was never driven, so the item did nothing useful
(and briefly toggled flow control). Changed to `"R0,Reset;"`, the MiSTer
convention for reset on bit 0. Not yet tested on hardware.

**Follow-up: OSD Reset restarts the loaded image.** `bin_loaded` no longer
clears on `status[0]`; only a rising edge of `RESET` or `buttons[1]` returns
to the built-in ROM. The OSD Reset item resets the CPU (via `status[0]` in
`reset`) and the loaded image in SDRAM is kept, since `sdram_init_reset`
also excludes `status[0]`. Not yet tested on hardware.

## HPS image-backed block device (`hps_blockdev`) alongside the SPI SD card

**Why.** The single `sd_controller` was switched between the physical SD
socket and an image file mounted from the OSD by emulating an SD card on
the SPI wires (`image_card.sv`, SPI/CMD/CRC protocol) and a `vsd_sel`
mux in `MrZ80.sv`. `image_controller.vhd` was an unused, non-functional
skeleton (no HPS ports, no data path). Both are removed.

**New arrangement: two independent devices, usable at the same time.**
- `sd_controller` at I/O `$88-$8F`: unchanged, now wired *only* to the
  physical SD pins (`SD_CS/SCK/MOSI/MISO` straight through, no mux).
- `hps_blockdev` at I/O `$90-$97` (`Components/SDCARD/hps_blockdev.vhd`):
  the same register layout as `sd_controller` (DATA / STATUS|CONTROL /
  LBA0-2, SDHC-style block numbers) but no SPI or SD protocol; it asks the
  HPS to move a 512-byte block through `hps_io`'s `sd_lba/sd_rd/sd_wr/
  sd_ack/sd_buff_*` interface. The OSD `S,IMG` entry mounts an image for
  this device. `hps_io` stays at `VDNUM=1`.

**Register map of `hps_blockdev`** (offsets from `$90`):

| Reg | Read | Write |
|---|---|---|
| 0 | DATA (sequential) | DATA |
| 1 | STATUS | CONTROL: `00` read block, `01` write block |
| 2-4 | - | LBA0, LBA1, LBA2 |
| 5-7 | image size in 512-byte blocks (24-bit LE, saturates at `$FFFFFF` = 8 GB; 0 with no image) | - |

STATUS: b7 write byte OK, b6 read byte available, b5 block busy, **b4 no
image mounted** (reads `$90`), **b3 image read-only**, **b2 last command
rejected** (no image, LBA >= size, or write to read-only; cleared by the
next accepted command). Typical values: `$80` idle, `$E0` read byte ready,
`$A0` ready for a write byte, `$20` waiting for the HPS. Sequences are as
documented in the header of `sd_controller.vhd`.

**Behaviour notes.**
- CPU strobes are edge-detected on `clk` (no gated clocks).
- The mounted-image info (present / read-only / size) is *not* cleared by a
  CPU reset or a hard reset; the HPS reports a mount only once, so clearing
  it would make the core disagree with the HPS. A mount event aborts any
  transfer in progress. "Reset after Mount" (`status[15]`) still applies.
- Sector buffer: one 512x8 simple-dual-port M10K (inferred), shared by the
  HPS and CPU sides in mutually exclusive states.
- Activity: `bd_activity` (busy plus a 20 ms stretch). `LED_DISK` is lit by
  `sd_controller`'s `driveLED` OR `bd_activity`. `LED_USER` keeps its
  existing "SDRAM alive" solid-on behaviour once SDRAM init completes and,
  before that, blinks with `sd_act` (SD-socket SPI line activity) OR
  `bd_activity`.

**Simulation.**
- New `sim/tb_hps_blockdev.vhd` + `sim/run_blockdev.sh`: self-checking
  testbench with a behavioural HPS model (unmounted, read, write+readback,
  out-of-range LBA, CPU reset mid-transfer, read-only image, size register
  incl. saturation and 2 GB, unmount, activity decay). PASS.
- New `sim/sim_blockdev_io.asm` (run from `sim/run_perf.sh`): Z-80 payload
  checking the top-level decode of `$90-$97`.
- `sim/MicrocomputerZ80CPM_sim.vhd` was already out of sync with the real
  top level (it lacked the DS12887 RTC from the previous commit, so
  `sim/check_sync.sh` failed); it is resynchronised, `ds12887.vhd` and
  `hps_blockdev.vhd` are added to the sim file lists, and
  `sim/sim_unused_io.asm` now skips `$70-$71` (RTC) and `$90-$97`.
- `sim/run_perf.sh`: `sdram_perf` 19993 T-states (unchanged), `sdram_stress`
  0 errors, `sdramstress -D SIM` 0 errors, `sim_unused_io` 0 errors,
  `sim_blockdev_io` 0 errors. `sim/run.sh` times out waiting for DONE_FLAG
  with 115 iterations / 0 mismatches, identical to before this change.

**Verification.** `tools/build.sh synth` (Analysis & Synthesis): 0 errors.
Not yet place-and-routed, timing-checked, or tested on hardware; no BIOS
driver for the new port block exists yet.

### Follow-up: LED_USER, HARDWARE.md and the end-to-end test program

- `LED_USER` is now simply `sd_act | bd_activity` (activity of either storage
  device); the "SDRAM alive" solid-on indication (`sdram_init_done`) was dropped
  as no longer needed.
- `HARDWARE.md`: new "Storage" section (register map, STATUS bits for both
  devices, programming sequence, mounting behaviour, LEDs) and the `0x90-0x97`
  row in the I/O port table.
- New `testing/blockdevtest.asm` (`make -C testing blockdevtest.bin`): boot it
  as a BIN with an image mounted. Output goes to both the video terminal and
  the serial console; the prompt accepts a key from either.
  - Phase 1, read-only tests: status, size registers, block 0 polled per byte
    and with `INIR` (must match), last block, blocks 2^n (every LBA bit),
    out-of-range LBA rejected and recovery afterwards.
  - Phase 2, only after a "y": backs up the 100 sectors at the top of the
    device to physical RAM at `0x400000` (verified), writes each with a
    per-sector pattern, reads back in the opposite order (catches aliasing),
    twice (second time inverted, alternating polled and block transfers),
    then restores the originals and verifies them. Skipped for read-only
    images or images smaller than 100 blocks.
  - Checksum shown for each block: 16-bit `s = rol1(s) + byte`; the host
    equivalent is in the source comment.
- New `sim/tb_blockdev_prog.vhd` + `sim/run_blockdev_prog.sh`: runs that program
  (assembled `-D SIM`: 2 sectors instead of 100, no console waits, the prompt
  answers `y`) on the real top level against a behavioural HPS block model, in
  parallel configurations: normal, read-only image, image mounted late, and two
  fault injections (HPS drops writes to the last block; HPS write address bit 0
  stuck) that the program must report as failures. The normal run also checks
  that the image is bit-identical afterwards.

### Fix: hps_io moved onto clk_sys (unsynchronised clock-domain crossing)

Symptom: with the block device in the tree, BIN images loaded from the OSD
(manual or `FC` auto-load) fell back to the boot ROM prompt, while the
committed build worked. A diagnostic build (identical except for LED logic)
booted BINs correctly, so the failure depended on the fit, not the logic.

Cause: `hps_io` was clocked by `CLK_50M` while all the core logic runs on
`clk_sys` (PLL output). `sys/sys_top.sdc` puts those clocks in separate
asynchronous groups, so every `hps_io` output used in `clk_sys`
(`ioctl_download`, `ioctl_index`, `status`, `buttons`, the `sd_*` block
interface feeding `hps_blockdev`) crossed with no synchroniser and no timing
check. The boot-source latch (`bin_loaded`) and the sector-buffer writes
depended on placement.

Fix (`MrZ80.sv`): `hps_io.clk_sys` is now `clk_sys`, as in standard MiSTer
cores, which makes all of those signals synchronous. The remaining genuinely
asynchronous input, the framework `RESET`, goes through a 2-FF synchroniser
(`RESET_sync`) before it is used in `reset`, `hard_reset_req` and
`sdram_init_reset`.

Hardware verification (DE10-Nano) of the build with `hps_io` on `clk_sys`:
BIN images auto-load at core start and load from the OSD and run; OSD Reset
restarts the loaded image; `testing/blockdevtest.asm` passes all read tests
(T1-T7, including INIR vs polled) and the write/restore tests (W1-W3) against
a 128 MiB image (262144 blocks), including the wait-for-mount path when the
program is started before an image is mounted. The T4 mismatches seen with the
`CLK_50M`-clocked `hps_io` are gone, consistent with the crossing being their
cause.

## SPI SD card controller: review, init retry, diagnostics

Prompted by `testing/sdcardtest.asm` reporting STATUS `90h` (init busy) forever,
with or without a card in the secondary SD socket.

**Review of `Components/SDCARD/sd_controller.vhd`.** New `sim/tb_sd_controller.vhd`
(`sim/run_sd_controller.sh`) runs the controller against a bit-level SPI SD
card model (CMD0/8/55/ACMD41/58/17/24, data tokens, write response and busy)
in 7 configurations (SDHC, slow/fast card, 200 ACMD41 polls, SDSC v1 card
without CMD8, late card insertion, no card). The init protocol, command
bytes/CRCs, response sampling, read and write block transfers are correct:
with a responding card the controller reaches idle (STATUS `80h`), reads and
writes blocks, and a block written reads back. So a stuck `90h` is not a
protocol error in the init FSM; it means the FSM never saw a response on
`SD_MISO` (no card, card not seen by the framework, wiring/pins), see below.

Defects found and fixed:
- `clkCount` was 6 bits but `CLKEDGE_DIVIDER` is 100, so the init clock was
  not the documented 250 kHz (the counter wrapped at 64 for 390 kHz, or at 36
  = 694 kHz in some libraries; both ends of the SD 400 kHz limit). It is now 7
  bits, with a power-up value, and measures 250 kHz in simulation.
- No recovery: after sending CMD0 the FSM waited forever for a response, so a
  card inserted after the core was loaded, or a card left in an odd state, was
  never initialised until a full reset. A response not seen within ~65 ms now
  restarts the init sequence (`rsp_to`, only while init busy).

Not changed (noted): a read or write past the end of the card still hangs the
controller until reset; the controller switches to 25 MHz (sample at the end of
the low phase) after init, which is tight with long wiring.

**Diagnostics.** Registers 5-7 of the SPI controller (they read 0 before) now
return the FSM state, the next step (which command a response is awaited for)
and a pin/status byte: live `SD_MISO`, `SD_CS`, `SD_SCK`, SDHC flag, the
framework's `SD_CD`, and the number of init restarts. `SD_CD` is a new
`sdCD` port on `sd_controller` and `MicrocomputerZ80CPM`, connected to `SD_CD`
in `MrZ80.sv`. `testing/sdcardtest.asm` prints them when init does not finish.
Simulation copies resynchronised; `run_perf.sh` results unchanged.
Not yet synthesised or tested on hardware.

### Hardware result and CD-ignore experiment

First hardware run of the diagnostics (micro SD card inserted in the IO board's
SD slot): `FSM state 10h next step 03h` (waiting for the CMD0 response),
`MISO=1 CS=0 SCLK=0 SDHC=0 CD=1`, 7 init restarts. So the controller sends CMD0
repeatedly and gets nothing, and the framework's card detect (`SD_CD`) reads 1
(no card): `sys/sys_top.v` then forces `SD_MISO` high and tri-states
`SD_SPI_CS/CLK/MOSI`. This is not a controller bug.

Experiment: `sys/sys_top.v` now takes the card-detect gating from `sd_cd_g`,
which is 0 when `MRZ80_SD_IGNORE_CD` is defined (set in `MrZ80.qsf`), so the SPI
pins are driven and MISO is not forced high whatever `SD_CD` says. The core still
receives the real `SD_CD` (register `8Fh` bit 3). With an IO board that has no
MCP23009 the SD signals are only routed to the SDIO pins when `SDCD_SPDIF` is low
or DE10-Nano `SW[2]` is on (line 136, unchanged), so `SW[2]` must be on there.
Remove the macro line from `MrZ80.qsf` to restore the stock framework behaviour.

### CD not wired; second experiment (MRZ80_SD_FORCE)

Schematic check of the I/O board: the micro SD socket's card-detect pin (9) is
not connected, so with no MCP23009 `SD_CD` is `SDCD_SPDIF`, which only has the
FPGA weak pull-up and always reads 1. Ignoring `SD_CD` (MRZ80_SD_IGNORE_CD) was
not enough: with `SW[2]` flipped (wired to W21 per the schematic) the diagnostics
were unchanged (MISO=1, init restarts=7). Remaining gates for the no-MCP routing
in `sys/sys_top.v` are `SW[3]` (`io_dig`), `VGA_EN` (pin AH27, weak pull-up only)
and `SW[2]`. `MRZ80_SD_FORCE` (MrZ80.qsf) bypasses all of them: with `mcp_en`=0
`{SDIO_CLK,SDIO_CMD,SDIO_DAT}` always carry `{SD_SCK,SD_MOSI,SD_CS,Z,Z,Z}` and
`SD_MISO` is `SDIO_DAT[0]`. Analog video on the shared pins is lost.

### SPI SD card: init works, reads corrupt at 25 MHz; data-phase clock now 6.25 MHz

With `MRZ80_SD_FORCE` the card initialised on the QMTech DE10 clone and its I/O
board (STATUS `80h`, SDHC detected, 0 init restarts) but `testing/sdcardtest.asm`
read garbage: block 0 had no MBR signature and read back differently each time
(T7), INIR and polled reads differed. The controller switched to a 25 MHz SPI
clock after init. It samples `SD_MISO` just before the rising edge of `SD_SCK`,
so the SCLK output path, the card's output delay (up to 14 ns) and the MISO
return path through the pins and the two boards must fit in half a clock period
(20 ns at 25 MHz); the data then arrives right at the sampling instant, which
the zero-delay simulation cannot show. New generic `HS_DIVIDER` (default 4):
SPI clock after init = 50 MHz / (2 * HS_DIVIDER) = 6.25 MHz (1 = 25 MHz,
2 = 12.5 MHz). The init clock is unchanged (250 kHz). `sim/tb_sd_controller.vhd`
checks the data-phase clock period and has `HS_DIV` and `MISO_NS` (card/board
output delay) generics; 7 of 7 configurations pass. Not yet tested on hardware.

### Front-panel profiles (8 profiles, OSD profile file, port +7)

`FrontPanel_Subsystem` now has 8 profiles, each holding a per-LED capture-chain
map and ON/OFF color (see `Components/FRONTPANEL/FEATURE.md` for the request and
`Components/FRONTPANEL/README.md` for the user-facing description). Port `+7`
selects the profile (0 at reset); the selection is latched at the start of each
refresh frame. `FP_RAM_Store` widened `color_ram`/`map_ram` to 2048 entries
(`{profile, led}`, all M10K) and gained a pristine copy `pri_ram` of the loaded
profile file; every reset copies it (or the built-in defaults when no valid file is
loaded) into the working RAMs, so Z-80 modifications are discarded on reset but
persist across profile switches. The framebuffer, brightness and mode register
stay global.

New OSD item `FC5,FPP,Front Panel Profiles` (`MrZ80.sv`). The SDRAM download FSM
used to run for every download regardless of index, which would have written a
profile file over the boot image at SDRAM address 0; it now runs only for indices
1-4 (`dl_to_sdram`). Indices 3 and 4 are reserved for future larger RAM-disk images
and use the DSK-style top-of-SDRAM slot mapping. The profile file bytes go straight
into `FrontPanel_Subsystem` (`fp_dl_*` ports), which validates the 16-byte header and
the exact file length and sets a sticky `profile_loaded` flag; it survives OSD Reset
and is cleared on the rising edge of a hard reset (`fp_profile_clear`), with a
completing download taking priority, like `bin_loaded`.

`Components/FRONTPANEL/tools/fpprofile.py` builds the file from a TOML description
(per-LED map, or an X by Y matrix with row/column-major, serpentine or uniform
chain order and strip wiring; refuses to write unless every profile has 256 LEDs,
or `--force`). `sim/tb_frontpanel.vhd` (run with `sim/run_frontpanel.sh`) decodes the
WS2812 output of the real subsystem and checks all 256 LEDs against a model for
defaults, Z-80 modification persistence, mid-frame profile switch, file load, soft
reset reload, hard reset, and invalid files (bad magic, truncated, too long, wrong
profile count). Not yet tested on hardware.

### Front-panel profile selectable from the OSD

New OSD item `OGJ,Front Panel Profile,Software,0..7` (`status[19:16]`). It drives a new
`osd_profile` input on `FrontPanel_Subsystem`; values 0..7 override the displayed profile,
"Software" (default) leaves port `+7` in control. The value is sampled together with the
profile latch at the start of each refresh frame, so there is no CPU reset, no stall and no
handshake with the Z-80 (`status` is already on `clk_sys`). Port `+7` readback and the
destination of `+3`/`+5` writes still follow the Z-80's own selection. `tb_frontpanel` T7
covers override, retarget, interaction with Z-80 selects/edits, and return to software control.

### CPU registers on the front-panel capture chain

A new 192-bit `Transparent_Capture_Chain` (`fpChainRegs`, chain positions 64-255) is
appended after `fpChainEnd` in `MicrocomputerZ80CPM.vhd`. It captures the T80s `REG` debug
vector via symbolic `dbgReg_*` signals in the order A F A' F' B C B' C' D E D' E' H L H' L'
IX IY PC SP, which fills the 256-LED string exactly. Bit offsets were checked against the
concatenation in `T80.vhd`; whole-core GHDL sim and Quartus synthesis pass. Not yet tested
on hardware.

### Built-in boot ROM disconnected

The 8 KB Grant Searle boot ROM (`Z80_CPM_BASIC_ROM`, `intMon.hex`) is no longer part of
the FPGA design. Boot software now comes only from the HPS "Boot Rom Image" (`FC1`, `.BIN`),
so choosing among bootable images needs no special case compiled into the core.

- `MicrocomputerZ80CPM.vhd`: removed the `rom1` instance, `basRomData`, `n_basRomCS`,
  `n_RomActive`, the port `$38` latch and the ROM term in the `cpuDataIn` mux. Port `$38`
  is now unmapped (`cbios128.asm` still writes it; harmless).
- `MrZ80.sv`: `reset` now includes `~bin_loaded`, so the Z-80 is held in reset until a `.BIN`
  has been loaded. `~bin_loaded` is deliberately not in `sdram_init_reset` (that would
  recreate the HPS auto-load deadlock). A hard reset (RESET / user button) still clears
  `bin_loaded`, so the boot image must be selected again from the OSD afterwards. OSD Reset
  still restarts the loaded image.
- The "Boot Load Target: Block RAM" debug option (`status[13]`, `dl_bram_*`) is kept; it still
  sets `bin_loaded` so the CPU is released after a block-RAM load.
- `MrZ80.qsf`: removed the `Z80_CPM_BASIC_ROM.qip` entry. `MrZ80.sdc`: removed the ROM from
  `mem_regs`.
- `sim/`: regenerated `MicrocomputerZ80CPM_sim.vhd`, removed the ROM stand-in from
  `behav_ram_rom.vhd`.
- The `ROMS/Z80/` files and the monitor sources are left in the repository, unused.
- Known: `MrZ80.qsf` references `output_files/status13-stp1.stp`, which is not present.

### Capture chain longer than 256 bits (CHAIN_BITS up to 1024)

`FrontPanel_Subsystem` gained a `CHAIN_BITS` generic (1..1024, default 256). The LED string
stays 256 LEDs, but profile maps may now select any chain bit, so profiles can show different
parts of a long chain. `shadow_reg`/the capture loop are `CHAIN_BITS` long; map RAM entries are
8/9/10 bits wide as needed (`MAP_W`); a map value beyond the chain shows OFF. The Z-80 reaches
map bits 9:8 via port `+1`, which replaces the inert fade-rate register (write = high bits for
`+5` writes, read = high bits of the entry at the pointer). The profile file is now version 2
with 8-byte records (16-bit map; 16400 bytes); the hardware rejects version 1 files, and
`fpprofile.py` writes version 2 (and can still `--dump` v1), adds `chain_offset` for matrices
and `--chain-bits`. `tb_frontpanel` takes a `CB` generic (`sim/run_frontpanel.sh [dir] [chain_bits]`)
and was run at 256 and 600 bits. Framebuffer mode remains 256 bits.

### User button is now a CPU-only reset

`buttons[1]` was removed from `hard_reset_req` and `sdram_init_reset` in `MrZ80.sv` (it stays in `reset`), so
the user button behaves like OSD Reset: the CPU restarts the loaded image (e.g. the SDRAM memory test) with
`bin_loaded`, the SDRAM contents and the front-panel profile file kept. Only the framework `RESET` (and mount
reset for SDRAM) is a hard reset. Reason: with no built-in boot ROM, a hard reset held the CPU until the boot
image was re-selected from the OSD.

### Reset after Mount is now a CPU-only reset

`reset_from_mount` was removed from `sdram_init_reset` in `MrZ80.sv` (it still resets the CPU for 65536
`clk_sys` cycles). SDRAM is now re-initialised only at power-up and on the framework `RESET` (core reload).

### Front-panel profile tool rework: YAML input, symbolic signals, run placement (`Components/FRONTPANEL/tools/`)

`fpprofile.py` was rewritten from scratch against the resolved spec in
`Components/FRONTPANEL/tools/NEW-REQUIREMENTS.md`. TOML input (retired), the matrix/`chain_*`/`strip_*`
model, per-LED `led:` overrides and `--force` are gone. The YAML schema instead has: one global `layout`
(wiring walk: `rows`/`cols`/`origin`/`major`/`serpentine`, `rows*cols` must equal `leds`); a `signals`
table of named chain groups built from ranges `a..b` (inclusive, first endpoint emitted first, either
direction; quoted `a:b`/`a-b` aliases), earlier symbols, and positional subsets `NAME[hi..lo]` emitted in
written order; and per-profile `runs` that paint a straight line from `start: [row, col]` in
`dir: right|left|up|down`, each run claiming exactly the cells its expanded data covers -- not the
bare edge to the panel -- so runs pack freely into one line (element count beyond the line's capacity,
and two runs claiming one cell, are errors with full diagnostics; unclaimed cells always fill as
blanks). `dir` is optional at run level and inherits the profile's `dir`,
then a top-level `dir`, defaulting to `right`. Colors attach to runs and to individual run elements
(`{sig: X, on: C, off: C}`), resolving per channel element > run > profile > `defaults` > built-in, and
accept CSS/HTML color names extended by a `colors` table. Unused cells are blanks: map chain position 0
with ON=OFF baked to the resolved OFF color so they are static whatever bit 0 does. PyYAML (`safe_load`)
is the input parser behind a `SafeLoader` subclass whose bool resolver accepts only `true`/`false` —
YAML 1.1 would otherwise turn every `on:`/`off:` key into a boolean. Errors report the config key path
with source line; rejected integers that look like YAML-eaten sexagesimal ranges (unquoted `16:23` = 983)
get a did-you-mean hint; output is deterministic. The binary remains version 2, unchanged for the
hardware. `example_profiles.yaml` (new) describes the development panel; `profiles.fpp` was regenerated
from it; `profiles.toml`/`example_profiles.toml` deleted. `test_fpprofile.py` rewritten: 57 tests
covering range/subset semantics, spans, overlaps, blanks, color precedence, the boolean-key trap, TOML
sniffing, encode/decode and the CLI, all passing; `sim/run_frontpanel.sh` unchanged and passing.

### Catch-up: project changes 2026-10-18 to 2026-11-02 that were not logged here

The entries immediately below were written on 2026-11-02 from the commit log, the commit messages
and the SSP documents, to fill a gap: nothing was added to this file between the profile-tool rework
(2026-10-18) and 2026-11-02, a period of about 115 commits. Dates are commit dates. The SSP is logged
round by round in `doc/SSP_DESIGN.md` section 17 and its state in `doc/SSP_STATUS.md`; the SSP entry
here is a summary and points there rather than repeating them.

### Documentation and build housekeeping (2026-10-22 to 2026-10-27)

- The README was refocused on what the core is now (a Z-80 MiSTer core built to host RomWBW, with the
  "Maximum Blinkenlights" front panel as the other headline feature) instead of its MultiComp origin.
  The reference material was split out: `HARDWARE.md` holds the authoritative memory and port maps, and
  the README gained a documentation map. Forth install paths followed the MultiComp to MrZ80 rename.
- A top-level `Makefile` was added: `make install` copies `output_files/MrZ80.rbf` to the MiSTer as
  `/media/fat/_Computer/MrZ80_YYYYMMDD.rbf` (date taken at run time). `build_id.v` is stamped with the
  synthesis date in its own commit each time. Python bytecode caches are ignored.
- `AGENTS.md` now says not to commit ephemeral or regenerable files (simulator work directories,
  waveform dumps, Quartus `db/` and `output_files/`) and to stage files explicitly. This followed a
  mistake: Verilator `obj_*` build directories and a 229 MB `p1a.vcd` had been committed, so the
  unpushed branch history was rewritten once to remove them (SSP round R26; hash map in
  `doc/SSP_STATUS.md` section 1.5).
- `tb_cpuregs` (2026-10-18) is a ground-truth bench for the 212-bit T80 `REG` debug export: eight
  hand-assembled programs load known values through every architectural path (including `EX AF,AF'` and
  an even and an odd number of `EXX`), then check each value against the fixed bit positions.
  `doc/t80_reg_debug_vector.md` documents the full layout.

### Front panel: 292-bit capture chain, profile tooling, refresh rate (2026-10-24 to 2026-11-01)

- The capture chain was reworked to 292 wired bits (`CHAIN_BITS` stays 384): `fpChainEnd` then
  `fpChainCPUctl`, `fpChainPhysAddrBus`, `fpChainRegs`, `fpChainStaticTest` and `fpChain`. It added the
  28-bit MMU physical address, the active-high CPU control signals, a stretched `/WR` `/RD` `/MREQ`
  `/IORQ` group and a copy of the `$FF` latch. **`SIGNAL-CAPTURES.md`** is the authoritative bit map and
  must be updated in the same change as any chain edit. (The stretch on that group did not actually
  work until 2026-11-02; see the `STRETCH_MASK` entry below.)
- `fpprofile.py` gained per-signal LED colors (`signal_colors`, global and per-profile): colors attach
  to chain signals instead of LEDs, with the cascade element, run, profile signal, global signal, profile,
  defaults, built-in. The output stays version 2 because the colors are baked into the per-LED records,
  so no core change was needed (with a 14-test precedence suite). A `Makefile` generates the `.fpp` files and installs them
  on the MiSTer; `profile.yaml` describes the development panel (8 rows by 32 columns, serpentine);
  `example_profiles.yaml` is the shipped example. `testing/fptest.asm` is a diagnostic that loads each
  register with `AA`/`55` and holds it so the matching LED group can be checked.
- The LED refresh rate was raised from 62.5 Hz to 75 Hz (`fpRefreshCount` compares against `666_666-1`
  instead of `800000-1`; 11-01). The docs that still said 62.5 Hz were corrected on 2026-11-02.

### SSP: the System Support Processor (2026-10-23 to 2026-11-02)

A RISC-V "system support processor" with a Forth monitor, so the machine has a PDP-11-ODT-style debug
console that can park the Z80 on an instruction boundary and examine and deposit memory, I/O and
registers. Full detail is in `doc/SSP_DESIGN.md` (decisions D-xx, rounds in section 17) and
`doc/SSP_STATUS.md`; this is the outline.

- **Design.** An ODT design set (2026-10-23) was renamed SSP in round R13. P0 was a core bake-off
  (FemtoRV32-gracilis, picorv32, VexRiscv shelved); **FemtoRV32-gracilis** was selected in R23 on cycle
  benchmarks and fit reports (`ADDR_WIDTH=30`). picorv32 stays vendored as a fallback in
  `Components/RISCV/`. Firmware is a Mecrisp-Quintus port in `ssp/fw/`; the register map is generated
  from `ssp/regs/ssp_regs.csv` (`doc/SSP_REGS.md`, never hand-edited). `Components/Z80/T80.vhd` gained a
  boundary-park gate (R25) so the bus is released only between instructions.
- **P1a "first light" (R25 to R35).** `z80_bus_mux`, `ssp_tramp`, `ssp_bridge`, `ssp_uart` (128-byte RX
  FIFO), the Verilator model lane and the GHDL integration benches (`integ-park`, `integ-mux`,
  `integ-core`) were built and integrated into `MrZ80.sv`; first light passed on hardware (escape, park,
  examine/deposit, resume). The factory ROM image `ssp/fw/forth_rom.mif` is a committed deliverable,
  recommitted whenever the firmware changes.
- **P1b monitor commands.** `E D G R F` (P1a), then `I O MAP PHY LOG` (R37), single-step **`S`** (R39:
  a hardware one-shot in the bridge, with `INT` masked for the whole sequence through `ssp_int_hold` and
  `n_INT_ssp`), physical SDRAM examine/deposit (R40, `ssp_mem_client`, SDRAM window only), **`U`**
  unassemble and `S` showing the next instruction (R41, R42; one Z-80 disassembler source shared with
  CamelFORTH, see below). Direct MMU frame taps and a `MAP_CHANGED` interrupt were shelved in R38 as
  unnecessary for a human-scale, parked-CPU-only view.
- **R43.** The monitor ROM grew from 64 to 128 KiB (dictionary window `0x5000..0x20000`) and can be
  loaded from the OSD (`SSP Monitor ROM`, `.MRZ`) without an FPGA rebuild; words compiled with
  `compiletoflash` survive **Reset SSP**. `tools/ssp_image.py` and `make -C ssp/fw` build the image and the
  factory ROM. **R44** put the monitor on its own screen and keyboard (see the next entry). **R45**
  colored it (operator input bright green, monitor output bright blue). **R46** added Mecrisp's
  cooperative multitasker (`multitask.fs`, vendored unchanged).
- **Hardware.** Owner-checked on hardware through R46 (2026-11-02), including M3/M4, `U`, the OSD ROM
  mount, the video console, colors and a background task blinking port `$FF`. Quartus at R44: 14,191
  ALMs (34 %), no negative slack. Not exercisable on hardware until now: real interrupt sources (the
  interval-timer entry below supplies one). Breakpoints, T-state stepping and the watchdog task are
  still planned or shelved; see `doc/SSP_STATUS.md`.

### Video terminal and serial port rework for RomWBW (R44, 2026-11-01)

RomWBW's ACIA driver detects a chip by its 6850 master-reset behaviour, so both console devices were made
to follow it. `SBCTextDisplayRGB` (both instances): the CPU register interface is sampled on `clk` (it
used `n_rd`/`n_wr` as clocks); a control write with bits 1:0 = 11 gives status 00 and empties the keyboard
buffer until the next control write; the keyboard buffer is 16 entries and drops keys when full (it was 8
and wrapped); Esc sends `1B` (was `03`); the arrows, Home/End, Ins, Page Up/Down and F1-F12 send
VT100/xterm sequences (the arrows used to send keypad digits). The serial `bufferedUART` got the same
status behaviour. A second, SSP-private terminal (`ssp/rtl/ssp_vdu.vhd`) lets the SSP monitor use the
screen and keyboard: OSD **Enter SSP Monitor** and **SSP Console** (Serial or Video) select it, and the
Z80 terminal's screen, escape state and unread keys are untouched while it is shown. A line feed on the
bottom row now blanks the whole recycled line (`d6f89ad`). Benches: `make -C sim vdu` and `terminal` (14
mutants killed). On hardware (owner, 2026-11-02), RomWBW runs with two consoles: serial is ACIA unit 0
and the screen and keyboard are unit 1.

### CamelFORTH, the shared disassembler and emulator wrappers (2026-10-22 to 2026-11-02)

- Kernel: ANS `DEFER`/`IS` and a `dodoer` code action; a `NOT` word; `QUIT` now discards a half-built
  definition (an error inside `:` used to leave the hidden word as `LATEST`, and `WORDS` then printed
  dictionary bytes as its name); for the bootable build the stacks, TIB and user area moved to the top of
  the first 32K (`$ENDADDR` `4000h` to `8000h`) because the dictionary was running into them once the
  block buffers and editor blocks were loaded, overwriting `DP`/`LATEST`/`STATE`. The CP/M build is
  unchanged. `doc/custom-forth-instructions.md` documents the custom `NEXT`/`PUSHIX`/`POPIX` instructions.
- Blocks: `OF` now drops the selector (every matched `CASE` branch used to leave it), `?OF` tests the
  flag rather than a copy of the selector, and `THRU` keeps nothing on the stack across `LOAD`, so a
  definition may span blocks (it used to crash with "Spurious interrupt / RST 38"). Found by reproducing
  the crash with the Python Z-80 emulator running the real block-load path.
- **`forth/disasm/z80dis.fth`** is the single hand-edited Z-80 disassembler, shared unchanged by CamelFORTH
  (generated blocks 30-49) and the SSP monitor (spliced in by `sim/ssp/dictbuild.sh`). It decodes every
  documented and undocumented instruction and the custom ones, and replaced hand-maintained blocks that
  a new assemble-it-back round-trip test (`make -C forth/disasm check`) showed to be wrong in many
  places (for example every opcode decoded as x=0, and `IM 1`/`IM 2` printed as 2/3).
- **`tools/z80sim.py`** boots the bootable kernel in the Python `z80` emulator with the console and
  RAM-disk MMU ports modelled, so a whole session takes seconds; **`tools/qforth.py`** drives the SSP
  firmware's Mecrisp REPL under `qemu-system-riscv32`. `AGENTS.md` documents both, their limits, and the
  porting facts that bit us (Mecrisp is case-insensitive, CamelFORTH is case-sensitive; Camel blocks are
  16 lines by 64 columns evaluated one line at a time).

### Interval timer and Z80 interrupt source at ports `$D0`-`$D3` (2026-11-02)

The first real source for `n_INT`, which had been tied inactive. `Components/TIMER/IntervalTimer.vhd`
counts milliseconds from the 50 MHz clock (independent of CPU speed and wait states) and raises a level
interrupt every INTERVAL ms. It is separate from the free-running benchmark timers (`$C0`-`$CF`) and the
DS12887 RTC (`$70`/`$71`). Requirement item 7 in `REQUIREMENTS.md`; register detail in `HARDWARE.md`.

- **Decisions (owner).** Z80 interrupt mode 1 with the handler polling the sources; mode 0 also works
  (the acknowledge read floats to `FFh`, which is `RST 38h`); no mode 2 or vector register.
- **Registers.** INTERVAL is 16 bits of milliseconds on two ports (1 = every ms, 0 counts as 1). CONTROL
  (RUN, IE, AUTO) and COMMAND (RESET, ACK, CLROVF strobes) are on separate ports so an acknowledge never
  restates the levels. STATUS (EXPIRED, OVERFLOW, RUNNING, INTREQ, IE, AUTO) reads from either. `INT` is
  EXPIRED and IE, released by ACK; OVERFLOW (a second expiry before ACK) is sticky until CLROVF. Periodic
  mode restarts on expiry with no drift. A Z80 reset clears it. `n_INT` now comes from the timer and the
  SSP single-step mask `n_INT_ssp` still gates it; the ACIAs' interrupt outputs remain unconnected.
- **Verification.** `sim/run_interval_timer.sh` is a unit bench (exact periods, ACK before, with and after
  an expiry, mutants killed). `sim/run_itimer_z80.sh` runs a Z-80 program in modes 0 and 1 through the real
  `MicrocomputerZ80CPM` fabric: wake from `HALT`, interrupts held while `DI`, OVERFLOW, one-shot, IE as a
  mask. On hardware, section 6 of `testing/timertest.asm` passed (owner, 2026-11-02): it times the timer
  against the BenchTimer microsecond counter and checks both interrupt modes.
- **Still to do at the time:** the full build timing report, wiring the ACIA interrupt outputs into `n_INT`,
  and using the timer as RomWBW's system tick (done the same day; see the `itim.asm` entry below).
- The same commit round recorded a planned stereo PSG (two YM2149 instances, `REQUIREMENTS.md` item 6),
  not started.

### Interrupt lamps on the capture chain, and `Universal_Capture_Chain` read its mask backwards

**Interrupt lamps.** `fpChainEnd` gained four stretched bits at chain 276-279, ahead of the
bus strobes: `INT_TMR` (`not n_int_itimer`), `INT_IO1` / `INT_IO2` (the two ACIA `n_int`
outputs, still unconnected to the CPU) and `INT_CPU` (`not n_INT_ssp`, `INT` after the SSP
single-step mask). Reserved filler shrank to 260-275. `SIGNAL-CAPTURES.md`, the front-panel
README, `profile.yaml` / `example_profiles.yaml` (new `INT_TMR` ... `INTS` symbols, placed at
row 6 columns 12-15) and both `.fpp` files were updated. The first version of the new
`combined_data` left `n_WR` un-inverted (the other three strobes had `not`), which would have
lit the `/WR` lamp permanently at idle; fixed before it reached hardware.

**The bug.** On hardware the timer lamp never showed while the CPU ran, although the pending
interrupt showed when the CPU was parked in the SSP monitor. The hold counters were not
holding. `STRETCH_MASK` is a bit-string literal given to an *unconstrained* generic, and such a
literal is ascending (`0 to N-1`, checked in GHDL: `M'left=0`, `M(8)='0'`, `M(20)='1'`). The
entity indexed the generic directly, `STRETCH_MASK(i)`, so the mask was mirrored: the intended
bits 8-15 stayed transparent and bits 16-23 (the reserved zeros) were "stretched". A transparent
bit is only sampled at the 75 Hz refresh, so a ~20 us timer pulse every 20 ms was almost never
seen; a parked CPU leaves the request asserted as a level, which is why that did show. The
original `x"0000_0F00"` mask and the README example `"00000011"` had the same flaw, so the bus
strobes had never been stretched either. The stretcher itself was never the problem: it watches
every bit on every `clk`, independent of the refresh rate.

**The fix.** `Universal_Capture_Chain` copies the generic into a `(TOTAL_WIDTH-1 downto 0)`
constant (`MASK_N`) by position and indexes only that, so the leftmost character of a literal is
the mask for the top bit however the caller declared it. `MicrocomputerZ80CPM.vhd` needed no
change. Quartus analysis and synthesis pass and build hold counters for exactly bits 8-15 of
`fpChainEnd`.

**Why it was missed.** The first capture-chain check in `sim/tb_itimer_z80.vhd` only asked
whether each bit was ever lit, which a transparent bit satisfies. It now requires the stretched
bits to stay lit while their raw input is low (`/IORQ`, `/WR`, `INT_CPU`, `INT_TMR`; `/MREQ` and
`/RD` toggle every few clocks even in HALT, so they are only required to light) and fails on the
old entity. New `sim/tb_universal_chain.vhd` (`sim/run_universal_chain.sh`, `make -C sim
universal-chain`, 81 checks) covers an ascending literal, a `downto` constant and the README
8-bit example, hold expiry, and that unmasked bits (including the old mirror-image indices) are
not stretched; it fails on the old entity.

Expect the timer lamps to look steadily on while RomWBW runs: its 50 Hz tick (20 ms) is shorter
than the ~50 ms hold. Needs a full FPGA compile and reload to see on hardware.

### RomWBW system tick from the IntervalTimer (`itim.asm`), and the `ACIAINTS` switch

RomWBW (`~/RomWBW`, platform `PLT_MRZ80`) now keeps time. It had run with `INTMODE=0`, so there
was no periodic interrupt, no `HB_TICKS`/`HB_SECS` and no boot timeout. The IntervalTimer
(`Components/TIMER/IntervalTimer.vhd`, ports `$D0`-`$D3`, the only source on the Z80 `INT` pin)
now supplies the tick. RomWBW commit `45cc5590`.

- **A new module, `Source/HBIOS/itim.asm`, not conditional code in `hbios.asm`.** Every RomWBW
  tick source (`sctim.asm`, `ctc.asm`, `ez80tmr.asm`) is its own module with PREINIT and INIT
  phases, and `hbios.asm` only includes it under a config switch, so `itim.asm` follows
  `sctim.asm`. The wiring is one `#IF (ITIMENABLE) #INCLUDE "itim.asm"` block in `hbios.asm`, a
  `TM_ITIM` system-timer type in `std.asm` (the keyboard drivers test `SYSTIM`), and
  `ITIMENABLE` / `ITIMIO` (`$D0`) in `cfg_MASTER.asm`, `cfg_TEMPLATE.asm` and `cfg_MRZ80.asm`
  (enabled there, with `INTMODE=1`).
- **PREINIT** stops the timer and acknowledges anything pending first, because a Z80 reset clears
  the timer but an HBIOS restart in place does not. It then probes the device by writing different
  patterns to the two INTERVAL bytes and reading them back (an empty bus cannot return both), and
  hooks `ITIM_INT` into the IM1 call list. **INIT** programs INTERVAL = `1000 / TICKFREQ` ms and
  starts the timer periodic (RUN + IE + AUTO, so no drift), printing `ITIM: IO=0xD0
  INTERVAL=20MS` or `NOT PRESENT`. **`ITIM_INT`** tests STATUS bit 3 (INTREQ), returns "not
  handled" if it is not set, otherwise writes ACK (releasing the level request before the return)
  and chains to `HB_TIMINT`. The build errors if `INTMODE` is not 1 or `TICKFREQ` does not divide
  1000 (so 60 Hz is impossible; the default 50 Hz is 20 ms), checked with a 60 Hz config. A missed
  tick (interrupts masked for more than one interval) sets the sticky OVERFLOW bit but is not made
  up, so `HB_TICKS` would lag slightly.
- **The `ACIAINTS` problem, found from the build log.** With `INTMODE=1` the stock ACIA driver
  switches to interrupt-driven receive: it takes characters only from its interrupt handler into a
  ring buffer, and its "character waiting?" test looks only at that buffer. On the MrZ80 that cannot
  work. The ACIAs' `n_int` outputs are not connected to `INT`, and the IM1 call list is walked only
  until a handler claims the interrupt, so the 50 Hz timer would claim every one. The console would
  have printed but never received. The build had printed `ACIA: IO=130, INTERRUPTS ENABLED`, which
  was missed at first. A new `ACIAINTS` setting in `acia.asm` uses interrupt-driven receive only
  when `ACIAINTS` is TRUE and `INTMODE` is 1. It defaults to TRUE in `cfg_MASTER.asm`, so every
  other platform is unchanged (an RC2014 ROM built with and without the change is byte-identical),
  and `cfg_MRZ80.asm` sets it FALSE, so the ACIAs are polled exactly as under `INTMODE=0` (the ACIA
  module drops from 752 to 520 bytes). Set it back to TRUE when the ACIA interrupt outputs are one
  day wired to `INT`. The other `INTMODE==1` users (DS12RTC, MD, romldr) only bracket bank copies
  with DI/EI and needed nothing.
- **Hardware result (owner):** the `ITIM` banner at boot, SYSGET TIMER advancing at 50 Hz, console
  input on both consoles, and HPS / SD transfers with interrupts enabled all passed.
- **Stale RomWBW `AGENTS.md` corrected:** it still said 512K RAM / 8 RAM-disk banks (the build
  reports 2048 KB RAM, 64 RAM banks, 48 of them the 1536 KB RAM disk, 16 ROM banks of which 12 are
  the 384 KB ROM disk, 11 application banks) and "no RTC driver" (the stock DS12RTC driver on
  `$70` has been in use).

**`doc/OVERVIEW.md` section 9, "RomWBW on the MrZ80"** records the MrZ80-specific parts of the
port in one place: build and loading (`ROM_PLATFORM=MRZ80 ROM_CONFIG=std bash Build.sh`; the 512 KB
`MRZ80_std.rom` is the `.BIN` the core loads), the `MM_Z2` memory layout and why no enable write is
needed, a table of every driver with its ports (ACIA consoles, MD, `mrz80sd.asm` HPS and SPI-SD
disks including the `MRZ80SD1BLKS` caveat, DS12RTC, FP LEDs, ITIM), the tick design and limits, the
`ACIAINTS` gotcha, and status. "Where to read more" became section 10, and the stale "HBIOS
platform driver is still to be written" text and the status rows were updated.

### Dual YM2149 PSG sound at `$50`/`$51` and `$68`/`$60` (2026-11-03)

`REQUIREMENTS.md` item 6. Two YM2149 / AY-3-8910 sound chips, mixed to stereo on the MiSTer audio
output. Full programming detail is in `HARDWARE.md`, "PSG sound".

- **Basis.** The vendored `Components/YM2149` (epsilon537's `YM2149_PSG_system`, jt49 with
  BrianHG/nockieboy enhancements, imported unmodified in `89fd2c1`) already contains two PSGs, a
  left and a right `BHG_audio_filter_mixer` that each sum all six channels, and a fractional clock
  divider. It has no AY bus: one flat 8-bit address (high nibble 0/1 = PSG A/B, 8/9 = left/right
  mixer) with level-sensitive writes. The new wrapper `Components/PSG/MrZ80_PSG.sv` adds the two
  SELECT latches, steers that bus, and runs a small mix sequencer. The CPU always wins the bus; the
  sequencer writes only in idle clocks.
- **Ports, chosen for existing software rather than a window.** Device 1 at `$50` SELECT / `$51`
  DATA is RomWBW's `AYMODE_COLECO`, so the stock `ay.asm` works unchanged (its probe writes R2 and
  reads it back from `$51`). Device 2 had to be a pair vibetune's dual-card mode can name. Its
  table offers MSX `$A0`/`$A1` (the front panel), RC `$D8`/`$D0` (`$D0` is the interval timer),
  Coleco (device 1) and **EB `$68`/`$60`**, the only free one. Both ports of each pair read the
  selected register, so both the Coleco (read DATA) and EB (read SELECT) conventions work. A SELECT
  value above 15 deselects the chip, as on a real AY. Device 1's SELECT `$80`-`$89` and `$90`-`$99`
  reach the left and right mixer registers, a MrZ80 extension that legacy software cannot hit.
  TurboSound "module" select (`$FF`/`$FE` on one pair) was considered and left out (owner):
  vibetune only uses it when reads are Hi-Z, which would break `ay.asm`'s probe.
- **Stereo (owner: an OSD option).** Both chips feed both mixers, so panning means per-side gains.
  The OSD "PSG Stereo" option (`status[26:25]`) chooses Mono, ABC (A left, B centre, C right, the
  Spectrum 128 / CPC convention) or ACB (A left, C centre, B right, Pentagon / demoscene), with
  device 2 panned like device 1. Side channels are mixed 3:1 (gains 96/32 of 256) rather than hard,
  and the per-side gain sum stays at 384 in every mode, so the loudness does not change. The
  sequencer writes the gains after reset and on every OSD change; an OSD change rewrites only the
  gains, so software's master volume, invert, bass and treble survive it. `AUDIO_S` = signed,
  `AUDIO_MIX` off.
- **Silent out of reset (owner).** The PSG registers reset to 0, so all volumes are 0. Simulation
  showed the mixer would still thump: the silent DAC level is not centred, the DC clamp engages and
  the RC filter takes about 12 ms per time constant to centre it. The sequencer mutes both master
  volumes in the first idle clocks after reset and restores them only after 200 ms (about 17 time
  constants). The output is exactly 0 for that window and afterwards a flat -8 LSB (-72 dBFS, the
  filter's resolution floor) with no AC.
- **Build options as macros.** The vendored `YM2149_PSG_system.sv` ships with `USE_STEREO` and
  `USE_DUAL_PSG` commented out, because upstream sets them from its build manifest. `MrZ80.qsf`
  defines both as `VERILOG_MACRO`s and `sim/run_psg.sh` passes the same macros, so the vendored file
  stays as imported. A local edit that enabled them inside the vendored file was dropped in favour
  of this (owner). As a control, the bench fails without the macros (no device 2, no right mixer).
- **Quartus 17.0.** The first synthesis failed in the vendored `BHG_jt49_exp_lut.vh` (Error 10748:
  a variable initialised from other variables; upstream used Quartus 20.1). `Components/YM2149`
  stays unmodified. `tools/gen_bhg_lut.py` generates `Components/PSG/BHG_jt49_exp_q17.sv`, the same
  module with the tables as packed constants, used by both the build and the simulation in place
  of `BHG_jt49_exp.sv`. Every measured value in the bench was identical with either file.
  Analysis & Synthesis then passed. The remaining critical warnings are jt49's "power up to High"
  async-reset registers, harmless because the core starts in reset. The VHDL core instantiates the
  SystemVerilog wrapper through a component declaration (mixed language).
- **Verification.** `make -C sim psg` (`sim/tb_psg.sv`, Verilator, about 25 s) checks: silence
  through and after the mute window; the `ay.asm` probe and readback at both ports of each pair;
  device independence; that out-of-range SELECTs drop writes and read `$FF`; AY read masks; ABC,
  ACB and Mono gains, and that an OSD change keeps software's master volume; and a tone on each
  chip at the programmed pitch (44 and 88 crossings per 100 ms for 437 and 874 Hz), left-heavy
  (device 1 A) and right-heavy (device 2 C) under ABC. The GHDL lanes compile
  `sim/MrZ80_PSG_stub.vhd` (an absent device) in its place.
- **`testing/psgtest.asm`** probes both chips, prints the mixer gains and the OSD mode, and plays
  the five-note *Close Encounters of the Third Kind* motif (G4 A4 F4 F3 C4, periods 285 254 320 641
  428) on device 1 channel A, then device 2 channel C, leaving both silent. Run under the Python
  `z80` emulator with a register-level PSG and BenchTimer model, it produced the right notes,
  durations and channel enables, and detected all three OSD modes.
- **Found on the way.** `sim/MicrocomputerZ80CPM_sim.vhd` had drifted from the real core since
  `6dc802c` (INT wiring, IFF/IM chain bits), and `sim/check_sync.sh` reported it. Resyncing it
  exposed that `tb_itimer_z80` still treated chain 268-271 as reserved. It now requires IFF1 to
  light and the IM field to show IM 1. `run_perf.sh`'s `sim_unused_io` payload had been reporting
  `checksum 10 WRONG` since the interval timer arrived (16 = its four ports `$D0`-`$D3` x the four
  frame settings tried), but the lane printed the result and still exited 0. The skip list now
  includes `$D0`-`$D3` and the PSG ports, and the lane fails on any WRONG checksum. Separately,
  vibetune's forced `-coleco` configuration swaps
  the Coleco SELECT and DATA ports (`$51`/`$50`), unlike its own card-2 table, its README and
  RomWBW. Its automatic HBIOS path is correct.
- **Full build:** successful, timing met on every clock (`clk_sys` setup slack +2.04 ns; worst
  +0.77 ns on the HDMI PLL). 15,435 of 41,910 ALMs (37 %, up from 34 %), 39 DSP blocks.
- **RomWBW** (`~/RomWBW`): `cfg_MRZ80.asm` sets `AYENABLE=TRUE`, `AYMODE=AYMODE_COLECO` and
  `AY_CLK=1789772`. The stock `ay.asm` needs no change. The ROM builds and reports `AY:
  MODE=COLECO, IO=80, CLOCK=1789772 HZ` (80 decimal = `$50`), with about 21 KB of HBIOS space
  left. RomWBW's `AGENTS.md` records the decision and the ports.
- **Still to do at the time:** the hardware test (`psgtest.bin`; the RomWBW `AY:` boot line and
  `TUNE.COM`; vibetune single-chip and dual-card EB), and the GPL-3.0 licence reconciliation that
  `REQUIREMENTS.md` item 6 asks for.

### PSG sound on hardware (2026-11-04)

The core, `testing/psgtest.bin` and a new HBIOS boot on the board, and RomWBW plays audio
(owner). Both PSGs answer at `$50`/`$51` and `$68`/`$60`, the mixer gains and the OSD pan mode
read back as designed, and the motif comes out of the MiSTer audio output. Two findings:

- **`TUNE.COM` needs `-coleco`.** RomWBW's `ay.asm` finds the chip at boot (it reads the probe
  value back from `$51`, which answers), but `TUNE.COM` has its own AY detection and reads the
  register back at **`$52`** - the RC Sound Module's read port in its Coleco table, and a port
  this core does not decode - so its auto path reports no sound hardware. Its `-coleco` switch
  skips that probe and drives `$50`/`$51`, which works. A platform-29 row in `TUNE.COM`'s
  `CFGTBL` was added, which is the right place to fix it; with the third column (RIN) at `$51`
  instead of `$52` the default, no-switch path would work too.
- The `-coleco` quirk is specific to `TUNE.COM`. **vibetune**'s forced `-coleco` is the opposite
  problem (it swaps SELECT and DATA), so for vibetune the automatic HBIOS path remains the one
  to use.

Left: vibetune single-chip and dual-card (EB) on hardware, the OSD Mono/ABC/ACB modes by ear,
and the GPL-3.0 licence reconciliation (`REQUIREMENTS.md` item 6).

### TUNE.COM auto-detect for the MrZ80 (2026-11-04)

RomWBW `d6deabae`, a follow-up to the platform-29 row it gained in `80ecf98f`. That row copied the
RC Sound Module's Coleco entry, whose read port is `$52`; the MrZ80 does not decode `$52` (its PSG
answers reads on both ports of the select/data pair), so `TUNE.COM`'s own detection - select R2,
write `0AAh`, read it back at RIN - still saw the floating bus and reported no hardware. The row
now reads back at `$51`, which is how `ay.asm`'s `AYMODE_COLECO` probe finds the chip at boot, so
the plain `TUNE file.pt3` path should detect it as well; playback is unaffected either way, since
the player only writes to the chip. The row also gets its own banner string,
`HWSTR_MRZ80 = "MrZ80 YM2149 PSG (50H/51H)"`, replacing the misleading "RCBus Coleco Ports".
`COLECOPORTS` (the `-coleco` switch) is unchanged: `$52` is right for the RC module there, and the
forced path never probes. `uz80as` builds all three variants, and `tune.com` was checked byte-wise
for the entry `1D 50 51 51 FF FF FF` and the descriptor resolving to the new string.

Quirk count, for the record: `TUNE.COM` and vibetune each have their own Coleco notion. TUNE's is
a read port this core lacks, fixed above; vibetune's forced `-coleco` swaps SELECT and DATA
outright, so for vibetune the automatic HBIOS path stays the one to use.

To check on hardware: run `TUNE FOO.PT3` with no switch on the new `TUNE.COM`
(`RomWBW/Binary/Apps/tune.com`) and confirm it names the MrZ80 entry and plays.

### The new TUNE.COM never reached the disk (2026-11-04)

After RomWBW `d6deabae`, plain `TUNE file.pt3` still reported no hardware on the
board. The core was fine: byte-searching the disk images on the SD card found
seven `TUNE    COM` directory entries in `hd1k_all.img` (five in
`hd1k_combo.img`) and seven copies of the *old* description string, but no copy
of the new one. The installed binary was the pre-fix program, whose probe reads
`$52`.

Why: RomWBW's `Source/Images/Makefile` built the aggregate images with
`hd1k_%.img: %.def` and worked the slice list out inside the recipe, so make
never saw the slices as prerequisites. The same `make` refreshed every 8 MB slice
with the new `TUNE.COM` and left the aggregates at their previous content, then
copied those stale aggregates to `Binary/` with a fresh timestamp. Fixed in
RomWBW `7017ab05` by deriving the slice list at parse time and hanging it on the
targets (the recipes grep `$<` now, since `$^` includes the slices). Both
aggregates rebuilt here contain the new binary in all seven and five copies and a
second run is a no-op.

Deploy: the images on the card were moved to `games/MrZ80/pre-tune-fix-20261104/`
rather than overwritten, since the core holds a mounted image open, and the
rebuilt images copied in their place.

Then plain `TUNE VICTORY.PT3`, with no switch at all, printed
`MrZ80 YM2149 PSG (50H/51H), timer mode` and played (owner). Auto-detect at
`$51` works on hardware, as do `-coleco` and `--hbios`. A quick way to tell the
two binaries apart from CP/M: `DIR TUNE COM` shows 41 records (5152 bytes) for
the old one and 46 records (5179 bytes) for the new.

`cpm.img` on the card was searched too; it holds no `TUNE.COM` at all and is
unrelated.

## A diagram set for the core (2026-11-04)

`doc/ARCHITECTURE.md` plus Graphviz sources in `doc/architecture/` now describe
the machine that has accumulated in this repo, deliberately excluding the
`sys/` MiSTer framework, which appears as one grey box with its interfaces
labelled: `sys_top` is the top-level entity and instantiates `emu`, and `emu`
holds the glue, the Z-80 computer, the SSP and the sound.

It is hierarchical: `overview` (nine boxes) over six subordinate sheets -
`z80` (T80, `z80_bus_mux`, `ssp_tramp`, MMU, block RAM, SDRAM client, wait
generation), `peripherals`, `iomap` (port map plus the MMU, front-panel and PSG
register windows), `psg` (wrapper, vendored jt49 cores, mute/pan sequencer),
`ssp` (FemtoRV32, memory map, bridge, the seam), and `clocks` (domains, reset
tree, every clock-domain crossing). The port map, memory map, clock/reset and OSD
status-bit tables are also in text there, so the facts are greppable, not only
drawable.

Everything was read off the RTL rather than recalled: the chip-select block in
`MicrocomputerZ80CPM.vhd`, the download router and reset tree in `MrZ80.sv`, the
MMU generics (`physical_page_bits => 14`, `block_ram_page => 8192`, hence a
28-bit physical space with block RAM at page 8192), the front-panel window
(`NUM_LEDS => 256`, `CHAIN_BITS => 384`), the two `MrZ80.qsf` sound macros, and
the SSP memory map in `ssp/rtl/ssp_top.v`.

`make -C doc/architecture` regenerates the images; graphviz is a new build
dependency (only for docs). The `.dot` sources and the rendered `.svg`s are
committed, PNGs are gitignored. `AGENTS.md` gained a note to edit the source and
not the picture; `doc/OVERVIEW.md` §10 links the new document.

## The diagram set gets a front page (2026-11-04)

Feedback on the set above: much more detailed than anyone needs, and it read like
a CAD plot. What was actually wanted is one picture of the major functional
elements joined by a common interconnect, with no implementation detail except the
numbers a user looks up — the I/O ports and the memory ranges — and looking more
like a slide than a schematic.

`doc/architecture/block.dot` is that picture, and it is now the front page of
`doc/ARCHITECTURE.md`: the MiSTer board as a band across the top, one rounded
container for the FPGA image, five blocks above the Z-80 bus bar and six below it,
each block labelled with its function and its port range and nothing else. The
seven sheets from the previous entry did not change and are now an appendix
labelled as implementation detail.

Getting the slide to sit still took more Graphviz than expected, and the traps are
worth recording because they cost time:

- the container is only drawn if the subgraph's name starts with `cluster`;
- an edge naming a cluster as an endpoint silently invents a stray node unless the
  graph sets `compound = true`, after which `lhead = cluster_core` stops the arrow
  at the container's border instead of reaching through to a node inside it;
- HTML-like labels (`<<b>text</b>>`) must not be quoted, and a literal `>` inside
  one has to be written `&gt;`;
- `rank = same` across nodes that are already constrained inside a cluster made
  `dot` segfault, so the rows are level by rank sets that stay inside the
  container and left-to-right order comes from invisible weighted edges;
- uniform blocks need `fixedsize = true` with explicit width and height, which then
  *warns* ("size too small for label") rather than clips when a label outgrows the
  box — so the warning is the thing to watch after any label edit.

The document itself was rewritten to lead with the picture and a plain-language
tour of the blocks, keeping only the port table and the on-screen file-load
targets as reference, and dropping the clock/reset and OSD status-bit tables that
had become the tail of the previous version — `HARDWARE.md` is where that detail
lives. `AGENTS.md` now says `block.dot` takes a port only if a user of the
machine needs to know it exists, and `doc/OVERVIEW.md` points at the diagram from
both its opening and its further-reading table.

## One diagram is enough (2026-11-04)

The seven implementation sheets built earlier today are deleted; `block.dot` is the
whole diagram set. The reasoning is the same that produced the block diagram: the
detail those sheets carried is already written down, in more precise form, in
`HARDWARE.md` and in the RTL, and a second place to keep it current is a second
way for it to go stale. `doc/ARCHITECTURE.md` is now the picture, a plain-language
tour of the blocks, the port table and the on-screen file-load targets. `AGENTS.md`
and `doc/architecture/Makefile` say the same: no subordinate sheets, on purpose.

While checking a clock frequency for the text, a stale statement turned up in
`AGENTS.md`: it claimed *no* conditional compilation macros are active in this
build. Four are:

| Macro | Effect |
|-------|--------|
| `USE_STEREO`, `USE_DUAL_PSG` (`MrZ80.qsf`) | two PSGs and two mixers in the vendored `Components/YM2149` cores |
| `MRZ80_SD_IGNORE_CD`, `MRZ80_SD_FORCE` (`MrZ80.qsf`) | SD card-detect ignored, SD signals always routed to the SDIO pins (costs analog video on those pins) |
| ``` `define SDRAM_CLK_100 ``` (`MrZ80.sv`) | SDRAM controller on the PLL's 100 MHz tap, not the 112 MHz tap |

The last one is the interesting one: because `SDRAM_CLK_100` is defined,
`clk_ram` is 100 MHz today, not the 112 MHz the CoCo3 controller was ported for —
the timing-closure fallback is what runs. `AGENTS.md` now lists the active macros
as well as the ones that must stay commented out, and `doc/ARCHITECTURE.md` states
the SDRAM clock as it actually is.

## What the build actually compiles conditionally (2026-11-04)

While writing one sentence about the SDRAM clock for `doc/ARCHITECTURE.md` it came
out that `AGENTS.md` was wrong: it stated there were no active conditional
compilation macros in this build. Enumerating every `ifdef` in the tree, excluding
`sys/`, gave the real picture, now documented in a new `HARDWARE.md` section
("Build configuration: conditional compilation") and summarised in `AGENTS.md`:

- **Active:** `USE_STEREO`, `USE_DUAL_PSG` (dual PSG and stereo mixer pair in the
  vendored `YM2149_PSG_system`; `sim/run_psg.sh` passes the same two, which is
  what keeps the simulation lane testing the shipped configuration),
  `MRZ80_SD_IGNORE_CD`, `MRZ80_SD_FORCE` (SD pin routing in `sys/sys_top.v`), and
  ``` `define SDRAM_CLK_100 ``` in `MrZ80.sv`.
- **Inert:** `ARCADE_SYS`, `USE_FB`, `USE_SDRAM`, `USE_DDRAM`, `DEBUG_NOHDMI` in
  `MrZ80.qsf`. They are stock MiSTer boilerplate and *no source in this tree tests
  those names* — the framework names `sys/` and `MrZ80.sv` really consult are
  `MISTER_*` (`MISTER_FB`, `MISTER_DUAL_SDRAM`, `MISTER_DEBUG_NOHDMI`, …), which
  come from the MiSTer build system, or from `sys_dual_sdram.tcl` that
  `MrZ80.qsf` never sources. So the commented lines are not "features held off",
  they are dead switches.
- **Simulation-only, off in synthesis:** `SIMULATION` (jt49 delay-RAM zeroing),
  `verilator`/`QUIET`/`VERBOSE`/`BENCH` (RISC-V testbench plumbing),
  `DEBUG*`/`FORMAL`/`RISCV_FORMAL*` in `Components/RISCV/picorv32.v` — a file that
  is in the tree for the CPU bakeoffs but is *not compiled* (the SSP uses
  `femtorv32_gracilis.v`) — and the `SSP_REGS_VH` include guard.
- `MISTER_DUAL_SDRAM` off, meaning one SDRAM device and the SD routing above.

The interesting one is `SDRAM_CLK_100`: because it is defined, `clk_ram` is the
PLL's 100 MHz tap rather than the 112 MHz the CoCo3 `sdram_32r8w` controller was
ported for, and nothing has re-measured whether that fallback is still needed since
the reliability and wait-release work. Owner decision today: leave it, no work now.
Recorded as deferred in `REQUIREMENTS.md` item 4 with the recipe for revisiting it
(comment the define, confirm the PLL really emits the 112 MHz tap, STA on the
read-capture paths, re-run the FORTH benchmark), and `AGENTS.md` now warns against
"fixing" it as a drive-by. Note that this macro sits in `MrZ80.sv`, not the `.qsf`,
so the build's configuration is split across two files — worth knowing before
hunting for it in the wrong place.

`doc/ARCHITECTURE.md` keeps the clocking to one outline sentence and points at
`HARDWARE.md` for the numbers and macros, its memory paragraph now matching
`HARDWARE.md`'s own map (SDRAM in the low 128 MB, on-chip RAM at `0x0800_0000`,
frame 0 coming from block RAM until a boot image lands in SDRAM page 0), and
`HARDWARE.md` notes that the VHDL half of the project has no preprocessor at all:
its tunables are generics, listed with the blocks they belong to.

## Edge-strobe capture chain and the `fpChainStrobe` segment (2026-11-13)

- New front-panel capture entity `Strobe_Capture_Chain`
  (`Components/FRONTPANEL/Strobe_Capture_Chain.vhd`): the third member of
  the PISO family, same `latch` / `shift_en` / `chain_in` / `chain_out`
  handshake and MSB-first order as the `Transparent_` and `Universal_`
  chains, so all three interleave in one chain. For **narrow strobes**: a
  `0 -> 1` transition on a `STROBE_MASK`-selected bit is an event; the event
  sets a sticky flag that survives until the next `latch` has snapshotted it
  (no event can be missed by the 75 Hz refresh) and loads a per-bit counter,
  so the bit stays lit for *at least* `HOLD_CYCLES` (default 1 000 000 =
  20 ms @ 50 MHz). A level that merely stays high is one event, not a lit
  lamp; a new edge during the hold reloads it; an edge on the same clock as
  `latch` is reported by the next latch instead of being lost. Unlike the
  level-based stretch in `Universal_Capture_Chain` — which keeps a lamp
  permanently lit on a dense bus like `/MREQ` — this gives one flash per
  event with a guaranteed width.
- The core chain grew from 292 to **300 wired bits**: `fpChainStrobe`, an
  8-bit segment of all-strobe bits at [292–299], duplicated onto the far end
  of the chain (its `chain_out` feeds `fpChainEnd`'s `chain_in`, which used
  to be tied `0`). The eight signals are exactly those of [276–283], in the
  same order, so bit N is the edge-strobe comparison copy of bit N−16 and
  the two stretching schemes can be watched side by side. `CHAIN_BITS` stays
  384; positions 300–383 remain headroom. `SIGNAL-CAPTURES.md` is updated
  with the new rows; `doc/SSP_DESIGN.md` §3 and `doc/SSP_STATUS.md` renumber
  the reserved `SSP_CHAIN` window to 300–355.
- `profile.yaml` gained `eINT_*` / `eWR` / `eRD` / `eMREQ` / `eIORQ` signal
  symbols and an `eIORQ, eMREQ, eRD, eWR` run at [6,0] of profile 0;
  `profile.fpp` regenerated (bit-identical size, map now carries 296–299).
- Coverage: `sim/tb_strobe_chain.vhd` + `sim/run_strobe_chain.sh`
  (`make -C sim strobe-chain`), 16 checks — sticky-until-latch, edge vs
  level, hold across latches, expiry, retrigger, latch-coincident edge,
  mask orientation (`HOLD_CYCLES` 0/2/300 instances). The core chains in
  `MicrocomputerZ80CPM.vhd` and its sim copy both gained the segment; the
  sim-copy compile lists (`run.sh`, `run_perf.sh`, `run_blockdev_prog.sh`,
  `run_integ_core.sh`, `run_itimer_z80.sh`) pick up the new file.
  `tb_inir_race` elaborates and runs with the new segment (0 mismatches over
  115 iterations, cut off by its 20 ms stop-time).
- Owner-confirmed on hardware (2026-11-13): full Quartus compile of the
  reworked chain, bitstream installed on the MiSTer and tested on the bench;
  the profile-0 edge-strobe row (`eIORQ` `eMREQ` `eRD` `eWR` at [6,0]) and
  the sticky/hold behaviour work as designed on the panel. Timing closed with
  the chain extension; see `build_id.v` (261113) for the stamp of the tested
  build.

## User-port front-panel links activated: 500 kHz clock out, switch-register in (2026-11-13)

- The last two spare USER_IO lines are now live (`MrZ80.sv`), reserved for
  the upcoming front-panel board:
  - **`USER_IO[5]` (IO10/DSR, AF15) — output, 500 kHz square wave.**
    Derived in the fabric from `clk_sys` (50 MHz): a mod-50 tick toggles an
    output register (`clk_sys/100`). Because the framework drives the user
    port open-drain (`sys/sys_top.v` drives low on 0, high-Z on 1), the
    high half-cycle rests on the FPGA's **weak internal pull-up** already
    enabled on `USER_IO[*]` in `MrZ80.qsf` — owner's choice; a stiff
    pull-up on the target board is recommended for cabled runs. Output
    register is `reset`-cleared low, so the line idles driven low during
    reset/bin-load.
  - **`USER_IO[4]` (IO11/DTR, AG16) — input, switch shift register data.**
    Named (`user_sw_sr` / synchronised level `user_sw_sr_in`) and
    two-flop-synchronised into `clk_sys` as the interface contract; the
    consumer arrives with the front-panel work (synthesis prunes the flops
    until then). Pin assignments needed no `.qsf` change — `USER_IO[*]`
    location, LVTTL, pull-up and drive-strength assignments already cover
    all seven lines.
- Board requirement recorded in `HARDWARE.md`: DIP **SW[1] must stay OFF** —
  on, the framework hijacks `USER_IO[4]`/`[5]` for HDMI I2S and forces
  `USER_IN[4]` to a constant 1. `README.md` gained a pin-by-pin table of
  current user-port usage.
- Verilator lint clean on `MrZ80.sv`; pin behaviour to be confirmed with a
  scope on the next bitstream (build required: this change is not in the
  261113 .rbf).

## Fix: the 500 kHz clock never reached USER_IO[5] (2026-11-13)

The entry above shipped the divider and output register but left the
`USER_OUT` concat entry for bit [5] constant `1'b1` -- the pin only ever
floated on the pull-up, never oscillated. Owner spotted it on review;
`clk_500k_q` is now connected (commit `18b37e4`).

Owner-verified on hardware (2026-11-13): rebuilt bitstream installed, a
frequency counter on `USER_IO[5]` reads **499.99721 kHz** against the
fabric's exact 500000.000 Hz division of `clk_sys` -- **--5.58 ppm**, which
is the MiSTer oscillator's own accuracy, not the divider's. The weak-pull-up
high half-cycle drove the counter's input fine at 500 kHz.

## Breakpoints and the front-panel engine; panel switch interface stubbed (2026-11-16)

SSP round R50 (`doc/SSP_DESIGN.md` §17 R50, decision D-43).  Simulation-green, not
yet on hardware.

- **Breakpoints.** Four slots, each an execute / data-read / data-write breakpoint
  on a 28-bit physical address (`ssp/rtl/ssp_bp.vhd`, in the CPM core after the
  reset-vector trampoline).  Execute slots stop before the instruction (a `JR $` is
  fed to the T80 in its place); data slots stop after the instruction that made the
  access.  The T80 gained one output, `insn_start`, so a slot never stops on the byte
  after a DD/FD/CB/ED prefix.  Monitor commands `B` and `BC`; a hit brings the monitor
  up with a `BREAK ...` line.
- **Front panel.** The switch interface (`ssp/rtl/fp_capture.v`) frames the board's
  74HC165 chain on `USER_IO[5]`/`[4]`, rejects frames from a missing board, debounces
  every input (~5 ms) and decodes the encoder; the macro sequencer
  (`ssp/rtl/fp_engine.v`) runs the levers in hardware, also with the SSP firmware dead.
  **`localparam FP_LIVE = 1'b0` in `MrZ80.sv`** keeps the panel inputs inactive and the
  free-running 500 kHz clock on `USER_IO[5]` until the board exists.
- **Z80-visible change:** reads of ports `$F8`-`$FF` now return the panel sense
  switches (all 0 without a board); `$FF` *writes* still drive the front-panel latch,
  but `$FF` no longer reads it back.
- Found along the way: the SSP bridge's `IRQ_EN`/`IRQ_PENDING` registers read 0 since
  P1a (fixed); `sim/check_seam.py` had not parsed the CPM entity since its
  `RX_BUFFER_SIZE` generic was added (fixed); after a park the T80's register export
  shows a value loaded from memory only one instruction later (documented, unchanged);
  the simulation copy `sim/MicrocomputerZ80CPM_sim.vhd` had never received the R48
  Dazzler changes, so the CPM-level GHDL benches ran without it (re-synced; their file
  lists and `sim/sim_unused_io.asm` updated).

## A virtual front panel driven by the SSP (2026-11-21)

SSP round R51 (`doc/SSP_DESIGN.md` §17 R51, decision D-44).  Simulation-green, not
yet on hardware.

Until the front-panel board exists, the SSP can stand in for it.  New bridge
registers hold a complete switch frame in the board's own layout (`FP_VFRAME0-2`:
toggles, escape toggle, encoder, levers, signature); with `FP_VCTRL.EN` set, the
switch interface (`ssp/rtl/fp_capture.v`) scans those registers instead of the
`USER_IO[4]` data pin -- same burst timing, same frame checks, debounce and encoder
decoding -- so the panel engine, the bridge mirrors and the Z80's sense ports
`$F8`-`$FF` behave exactly as they will with the real board.  The scanner is now in
every build; `FP_LIVE` = 0 only means the pin is ignored.

- **Monitor command `PANEL`:** `PANEL ON` / `OFF`, `PANEL SW xxxxxxxx` (the 32
  toggles), `PANEL F1+` .. `PANEL F9-` (flick a lever, optionally setting the toggles
  first, then show what the engine did: `F1+ EXAMINE DONE AR=1234 DR=26 PR=00`),
  `PANEL ENC [+|-]n`, `PANEL PUSH`, `PANEL ESC`.  Since 2026-11-23 every lever
  also answers to its function's name, typed in full: `EXAMINE`, `EXNEXT`,
  `DEPOSIT`, `DEPNEXT`, `INPUT`, `INNEXT`, `OUTPUT`, `OUTNEXT`, `ADDRESS`, `PORT`,
  `RESET CPU`, `RESET SYSTEM`, `RUN`, `STOP`, `STEP`, `STEPCYC`, `MMUEX`, `MMUDEP`
  (F1+ through F9-), so `PANEL ADDRESS 1234` then `PANEL EXAMINE` reads like the
  panel's own labels.
- **Safety:** the virtual escape toggle disables the monitor and so takes the console
  away from the firmware that set it; the hardware turns it off again after ~2 s.
  Switching between the real and virtual board counts as unplugging one and plugging
  in the other, so held levers never fire.
- **Diagnostics for bring-up:** `FP_SCAN` (frame counter, valid, present, virtual) and
  `FP_RAW0-2` (the last raw frame, before checks and debounce), useful when the real
  board is first connected.
- The p1a Verilator lane now includes `fp_capture`; its debounce counters became one
  flat vector (an unpacked array had cost that lane ~50 % in speed; ~28 % remains).

## Interval timer tick counter (2026-11-28)

Owner request. The interval timer ($D0-$D3) grew a 32-bit tick counter and
its window widened to $D0-$D7 ($D5-$D7 reserved, read 0). Simulation-green,
not yet on hardware.

- **TICK** increments once per expiry, independent of IE and ACK -- it
  counts expiries, not delivered interrupts; a masked or one-shot expiry
  counts, an OVERFLOW expiry counts once.
- Zeroed by **any** write to INTERVAL, including a write of the same value,
  and by reset; RUN stop/start, RESET, ACK and CLROVF leave it alone.
- **Latch at $D4:** a write freezes the count; reads then return it least
  significant byte first through an internal byte pointer that advances after
  each $D4 read and wraps (the MMU direct-access port $BC idiom), frozen
  while the timer keeps running. The entity gained an `rd_n` input so the
  pointer advances exactly once per `IN`, not once per clock.
- Coincident-clock rulings, both pinned by unit-bench sweeps: an INTERVAL
  write landing on the expiry clock wins (that expiry is not counted); a $D4
  latch write includes a same-clock increment.
- No rollover sticky bit (owner): at 1 ms ticks the counter wraps after
  ~49.7 days.
- Touched: `Components/TIMER/IntervalTimer.vhd`; its decode and instance in
  `MicrocomputerZ80CPM.vhd` (sim copy resynced); `sim/tb_interval_timer.vhd`
  (now 345 checks), `sim/tb_itimer_z80.asm` (check codes 12/13),
  `testing/timertest.asm` (test 6i). Docs: `HARDWARE.md` (summary map,
  reference row, window detail) and `REQUIREMENTS.md` item 7. The stale
  "SSP mailbox reserved $D0-$D3" note in `HARDWARE.md` is withdrawn (owner).

## Front-panel refresh hold-off: the capture chain ignores Z-80 refresh cycles (2026-11-29)

Owner request. During refresh (M1 T3/T4, and HALT retries) the Z-80 puts
the refresh address I:R on the address bus, so a 75 Hz frame latch landing
in that window painted refresh addresses on the address LEDs. Now the
capture chain freezes its input registers for as long as the T80 asserts
its (previously unconnected) `RFSH_n` output, and every frame reports the
last pre-refresh bus state. Controlled by a new mode-register bit 1
(port `$A4`, resets to 1); writing 0 restores the old raw sampling
bit-for-bit. Simulation-green and confirmed working on hardware.

- The three chain components gained an optional `freeze` input (default
  '0'): a clock enable over the capture stage only; latch/shift/PHY paths
  and the subsystem's own I/O logic are never affected.
- `FrontPanel_Subsystem` gained `rfsh_n`/`capture_freeze` ports and a
  two-bit mode register (+4 read-back reports both bits).
- In the Strobe chain the `latch` sticky-clear stays active while frozen,
  so a delivered event is never reported twice by a freeze; a rising edge
  arriving inside the window is detected at release if the line is still
  high then. Only a pulse starting *and* ending inside one window
  (~200 ns at 10 MHz) would be missed -- impossible for this chain's CPU
  strobes and ms-granular interrupt sources.
- Dual Z80/SSP access comes for free: `OUT $A4` from running code, and the
  monitor's `O A4 02` / `O A4 00` (engine-driven port writes over the
  parked bus, the same path the F9± levers use for $B0/$B4). No bridge,
  register-map or firmware changes.
- Touched: `Components/FRONTPANEL/{Transparent,Universal,Strobe}_Capture_Chain.vhd`,
  `Components/FRONTPANEL/FrontPanel_Subsystem.vhd`; `RFSH_n` wiring, the
  freeze fan-out and all seven segment port maps in
  `MicrocomputerZ80CPM.vhd` (sim copy resynced). Tests: new
  `sim/tb_fp_freeze.vhd` + `sim/run_fp_freeze.sh` (default-on and
  round-trip, hold across the window, resume at release, legacy behaviour
  when disabled, re-enable, strobe edge semantics); `sim/tb_frontpanel.vhd`
  extended (+4 default and round-trip). Docs: `HARDWARE.md` ($A4 row),
  `Components/FRONTPANEL/README.md` (+4 and *Refresh hold-off*),
  `doc/SIGNAL-CAPTURES.md` (*Refresh hold-off*).

## Fix: front-panel map entries too narrow to store the beyond-chain sentinel (2026-11-29)

Found while stress-running `tb_frontpanel` at `CHAIN_BITS=512` during the
refresh hold-off work (the failure reproduced identically at pristine
HEAD, so it predates that feature). The spec says a map value ≥ CHAIN_BITS
shows the LED's OFF color, but `map_width` returned the bits needed for
the *indices only* (≤256 → 8, ≤512 → 9), and both write paths truncated:
on a 512-bit chain the sentinel 513 wrapped to bit 1 and lit instead of
showing OFF (11 LEDs, all `map=513`, each got exactly its ON color).
CB=256 had passed for months by pure luck -- mkpat's chain bits 0..2
happen to be 0, so the wrapped sentinels (mod 2^8) displayed OFF
anyway. Latent on the shipped CB=384: maps 384..511 honoured the rule,
but anything ≥ 512 -- writable via the `+1` page register or the file's
16-bit map field -- wrapped onto a valid bit.

- `map_width` is now ceil(log2(CHAIN_BITS+1)) (8/9/10/11 for ≤255/511/
  1023/1024): always wide enough to store the sentinel CHAIN_BITS itself.
- Truncating stores became **saturating** stores: `map_sat` in the port
  path (`+1`+`+5`) and `map_sat16` in `FP_RAM_Store`'s file-download
  init clamp oversized maps to all-ones -- ≥ CHAIN_BITS by the width
  guarantee, so oversized still means OFF. `+1/+5` read-back clamps at
  1023 (the port's 10-bit granularity); CB=1024's sentinels are
  file-only, since +1 carries only bits 9:8.
- TB hardened so luck cannot mask a regression: mkpat forces chain bits
  0..2 high (the truncation landing zone), and T1b now round-trips the
  smallest sentinel through `+1/+5` (map=CB stored and read back exactly,
  guarded to CB ≤ 1023 where the ports can express it).
- Stress checkpoints should henceforth include powers of two: 256, 512
  and 600 run green after the fix (512 previously died at its first
  beyond-chain display test and never reached T7). Verified on hardware.
- Touched: `Components/FRONTPANEL/FrontPanel_Subsystem.vhd`,
  `Components/FRONTPANEL/FP_RAM_Store.vhd`, `sim/tb_frontpanel.vhd`.
  Docs: `Components/FRONTPANEL/README.md` (+1 row, *Long capture
  chains*, file-record row).

## Instruction history and the monitor's `T` command (2026-12-02)

The SSP monitor can now show what the Z80 was doing before it stopped.  New hardware
(`ssp/rtl/ssp_hist.v`) records, for every instruction the Z80 starts, the logical and
physical address of its first opcode byte; the monitor's **`T [n] [R]`** lists the last
`n` instructions, oldest first, with their bytes and disassembly.

- **No cost to the CPU.**  It is a passive copy of what the breakpoint unit already sees
  on the Z80's own bus; nothing in the T80 changed, and nothing waits on it.  It records
  once per instruction, not per bus cycle: prefix bytes, interrupt acknowledges, the
  re-fetches while halted, the SSP's own bus cycles and the reset trampoline are not
  entries.  The history survives `RESET CPU`, so it is still there after a crash and
  restart.
- **Waiting loops are one line.**  An instruction that repeats in place -- `JR $`,
  `DJNZ $`, one `LDIR` -- is a single entry with a repeat count (`X1023`), instead of
  flushing the buffer.  A loop of several instructions is not collapsed.
- **Registers for the recent past.**  The newest 1024 entries (of 4096) also keep
  `A F BC DE HL SP IX IY` as they were when the instruction started; `T R` prints them
  under each line.  Both depths are parameters (`HIST_AW`, `HIST_RW` on the `ssp_top`
  instance in `MrZ80.sv`) so they can be tuned with experience; the registers for all
  4096 would cost about 64 M10K blocks.
- **Proved on the real CPU model.**  `make -C sim bp` runs the event stream and the
  registers against the real T80 and MMU: prefixed and `DDCB` instructions, `DJNZ` and
  `LDIR` iterations, HALT and the interrupt that wakes it, a remapped page seen through
  two frames, and a program that sets every register in turn (including `LD IY`, `XOR A`,
  `SCF` and `EXX` immediately before the sample).  Mutants of the filters are caught.
  The buffer has its own unit bench (`make -C sim hist`) and the monitor path is smoke
  Part M.  Not yet run on hardware.
- It replaces the planned jump-history ring (`J`), which needed a T80 change and only saw
  jumps.

## Breakpoint hooks: a Forth word run on a hit (2026-12-02)

Owner request: let a breakpoint call a Forth word instead of trapping into the
monitor, so a hit can be counted or logged without a human and the Z80 carries on.

- **Syntax:** `B n aaaa [t] [WORD]`. `WORD` is looked up when `B` is typed and called,
  with the Z80 parked, as `WORD ( n type paddr pc by -- )`: slot, type (`BP-X`/`BP-R`/`BP-W`
  or'd), physical address, where the Z80 stopped, and the instruction that made a data
  access. The listing shows `HOOK WORD`. `BP-STOP` inside the word keeps the Z80 parked and
  gives the operator the console with the usual `BREAK` line, so "count, then stop" works.
- **Why one register in the bridge:** while `CONSOLE_OWN` is set the Z80's serial TX is cut
  off and received bytes are pushed into the monitor's FIFO, so a hook that took the
  console on every hit would corrupt the Z80's console traffic. New `BP_HOOK` (`0x184`, one
  bit per slot): a hit of only hook slots parks the Z80 but leaves `CONSOLE_OWN` clear. A
  hit that includes any non-hook slot hands the console over as before, and the hook slots
  that hit with it still have their words run first.
- **Firmware:** the idle wait in `mon` now also polls the breakpoint event bit and runs
  the hooks (`m-hrun`): kick the park watchdog, read `BP_HIT`, call the words, step off an
  execute hit (execute matches are suppressed during the step; a hit made by the step is
  served in turn), release. The same hook dispatch is in `m-bphit?`, so the banner, `S` and
  `G`'s own step run hooks too and only report what is left. `init` clears `BP_HOOK`: the
  word table is RAM, so after Reset SSP every slot is an ordinary breakpoint again.
- **Speed:** in the p1a lane an execute hook with an empty counting word holds the Z80
  about 1,670 clocks (~33 us at 50 MHz) per hit, step-off included, against a 20 ms RomWBW
  tick. Held for the hook's duration the Z80 loses nothing; its INT stays pending.
- **Known limits:** hooks are served only while the monitor sits in its idle wait (not at
  the `F` prompt); the `^]` escape is not recognised while the Z80 is parked (`esc_hit`
  needs `!parked`), so a hook on an address hit nearly continuously makes it unreliable (the
  OSD "Enter SSP Monitor" and `BP-STOP` still work); an unknown word prints
  `? NO SUCH WORD`, which also covers a mistyped type letter now that `B 3 1234 Q` reads
  `Q` as a word; the type given to the word is the hit's types intersected with the slot's,
  approximate if two slots hit one instruction.
- **Verification:** smoke Part N (20 hits counted by an execute hook then `BP-STOP`; data
  hook context values; a hooked write hit during `G`'s own step; a hook slot beside an
  interactive slot on one address; `BP_HOOK` cleared by `BC`), and the 20 execute hits the
  hardware reported match the hook's count. Works on MiSTer hardware (owner, 2026-12-02).

## MrZ80 utilities disk: MZINFO and VibeTune (2026-12-02)

Breakpoints need a physical address, and the owner's DDT trace showed how easy it is to
type the wrong one: a logical address entered at the monitor is translated through the map
the Z80 is parked in (usually the HBIOS bank), not the CP/M program's.

- **`MZINFO.COM`** (`utils/mzinfo.asm`, assembled with um80/ul80): reads the four MMU frame
  registers (B0h-B7h) and the HBIOS bank information (`SYSGET` BNKINFO, MEMINFO) and prints
  each frame's page, 7-digit physical address and RomWBW bank (`RAM bank BEh +0100h`, user
  bank, HBIOS bank, common), then the program's own physical address and the `PHY` / `B 0
  0270100 X` to type. Further commands: `ADDR`, `BANK`, `PANEL` (sense ports F8h-FFh, panel
  controller A0/A4/A7; `PANEL BRIGHTNESS n|+|-` writes A0, 0-255, +/- by 20; `PANEL PROFILE
  n|+|-` writes A7, 0-7, +/- by 1; clipped, trailing junk rejected, nothing written on error), `SYS`, `PSG` (both chips and the stereo mixers; subcommands `TONE d ch hz [vol]` (28-20000 Hz,
  period = (111861 + hz/2) / hz, R7 tone on / noise off for the channel, other R7 bits kept),
  `OFF [d [ch]]`, `MIX d ch TONE|NOISE|BOTH|OFF`, `PAN d ch LEFT|CENTRE|RIGHT|lg rg` (96/32,
  64/64, 32/96 as the OSD panning does, written through device 1's ports), `MASTER n [n]`;
  the OSD PSG Stereo option rewrites the pan gains when it changes), `TIMER` (benchmark
  uptime, interval timer status and tick count), `RTC`, `ALL`. Keywords shorten to any
  prefix. It refuses any HBIOS platform but 29 before touching a port, and reads the
  hardware only, with interrupts off around the PSG, RTC and tick-latch accesses.
- **Test:** `utils/test_mzinfo.py` runs the `.COM` in the `z80` emulator with a stub HBIOS
  and BDOS and a model of the hardware (MMU registers, panel ports, two PSGs, timers, RTC)
  and checks the output (193 checks). It cannot show what the real ports return.
- **Slice:** `Source/Images/hd_mrz80.txt` and `d_mrz80/` in the RomWBW tree build
  `hd1k_mrz80.img`, 8 MB: the Z3PLUS slice (same system image, same files in users 0, 10,
  15 and the rest; checked against `hd1k_z3plus.img`: only the label and user 5 differ)
  plus, all in user area 5, `MZINFO.COM`, `VTUNE.COM`, `VTUNECFG.COM`, `VTUNE.CFG`, the PT3
  tunes and a ReadMe. `make -C utils slice` does the whole chain. It is also the last slice
  of RomWBW's `all.def` (after the two blanks, so no existing slice moves): `hd1k_all.img`
  grew by exactly 8 MB.
- **VibeTune for MrZ80:** in `vibetune.asm`, `TS_PORTS_TRY_PROBE` on platform 29 now names
  the second YM2149 (`$68`/`$60`) as the second TurboSound chip, because RomWBW's AY driver
  enumerates only the first. `VTUNE.CFG` on the slice sets ANSI color 80x25, primary
  auto (the HBIOS-reported chip), dual-card with the second chip EB `$68`/`$60`.
  [Correction, same day: the first preset forced primary = Coleco, but vibetune's forced
  Coleco card uses `$51` as SELECT and `$50` as DATA, the opposite of the MrZ80
  (`HARDWARE.md`, PSG Software); the preset now leaves the primary on auto.] Assembled but not played on
  hardware.

## RTTTL ringtone player (2026-12-02)

- **Module:** `utils/rtttl.inc` is the player; `utils/mzlib.inc` now holds the helpers that
  `mzinfo` and the new `rtttl` share (console output, number printing, 32-bit divide,
  interrupt save/restore, argument parsing, and `mz_check`, which refuses anything but
  HBIOS platform 29 before a port is touched). `mzinfo.asm` was refactored onto it (its
  tests did not change). `PSG PLAY` in MZINFO and the standalone `rtttl.com`
  (`utils/rtttl.asm`) are both a few lines around `rt_run`.
- **Command:** `[d] [ch] [/vol] source`; source is a file (default type `.RTX`, first
  line, read through BDOS FCB calls into a 1 KB buffer) or RTTTL text (two colons).
  Settings d (1-32, power of two), o (2-8, widened from 4-7 for the low-octave tunes), b (4-999); `H` is accepted as `B`; notes `[dur]letter[#][.][oct][.]`
  or `P`, case-insensitive, blanks tolerated; a syntax error names the character and
  silences the channel; any key stops the tune.
- **Pitch and time:** PSG period of C4..B4 held x64 (`1789772/16` clock) and shifted for
  higher octaves with rounding. Whole note = 240000 / b ms, dotted x1.5, from the
  free-running ms counter (C0h-C3h, low 16 bits, so no note may exceed 65 s); 7/8 sounding,
  1/8 silent. The player takes the channel's R7 tone bit on and noise off and leaves the
  other R7 bits alone.
- **Disk:** `rtttl.com` and twenty-three `.RTX` tunes (`FRERE` and `CANOND`, Pachelbel's Canon in D at 4.2 KB and about three minutes, have three voices; the tune buffer grew to 5 KB for it) (later additions `MISSION`, `TAKEONME`, `YESTERDA`, `SWEETCHI`, `WEARETHE`, `DANCEOFT`, `MEXICANH`, `ODE2JOY`, `FURELISE`, `HAPPYBDA`; `TWOSHORT`, `LONG`, `SIREN`, `SCALEUP`, added later) in user 5 of `hd1k_mrz80.img` (written from
  memory; each parses and plays through in the emulator, but only by ear can they be judged).
- **Multiple voices:** a file with up to three non-blank lines, or inline text split by
  `|`, plays as that many voices on channels `ch`, `ch+1`, `ch+2` (an extension; RTTTL is
  monophonic). Each voice has its own state block (text pointer, default duration and
  octave, whole-note length, channel, 32-bit ms of its next note and of its pending
  silent last eighth); the scheduler runs whichever voice's event is soonest and waits
  the difference. Both timing modes now keep an absolute due time, so event-processing
  time no longer accumulates as drift (it did, slightly, in direct mode). Errors name the
  voice; stop/end/error silence every voice's channel. A one-line file plays as before;
  a file whose second line used to be ignored now plays it as a second voice. Buffer
  1 KB -> 5 KB. Tests: 340 checks (multi-voice in both modes, staggered tempos, channel
  limits, four voices refused, error and key abort). Not heard on hardware.
- **Fix: `/H` clicked instead of playing (2026-12-02):** the AY driver's play call writes
  period and volume but never the mixer (R7). The direct-port player used to leave a
  channel's R7 tone bit *off* when it finished, so a later `/H` run only stepped the volume
  of a chip outputting a constant level (clicks at note boundaries, no tone). Now `/H`
  starts with `SNDRESET` (the driver rewrites R7 = F8h: tones on) and the direct player
  leaves the tone enabled at volume 0 when it finishes. `PSG OFF` and `PSG MIX` can still
  switch a tone off in R7; `/H` repairs that on its next run. Reported on hardware; the fix
  is verified only in the emulator.
- **`/H` (HBIOS-only mode):** `RTTTL /H [d] [ch] [/vol] source` (also `MZINFO PSG PLAY /H ...`)
  times from `SYSGET TIMER` (DE:HL ticks, C = frequency) and plays through `SNDPRD` /
  `SNDVOL` (volume x17) / `SNDPLAY`, never touching a port or the R7 mixer. `d` is the sound
  unit (checked against `SYSGET SNDCNT`), the channel against `SNDQUERY` channel count. Each
  wait adds `ms*freq/1000` ticks to an absolute due time and carries the remainder, so the
  50 Hz quantization never accumulates (a 2000 ms tune is 100 ticks). The MrZ80 platform
  check moved from `mz_check` into `rt_run` (`mz_hbios` is the new HBIOS-only half) so that
  `/H` runs on any RomWBW; without `/H` another platform is refused with a hint. Tested with
  an HBIOS sound/timer stub (32 more checks). Not run on real hardware or an AY driver.
- **Test:** `utils/test_mzinfo.py` (283 checks at first) runs both programs with a virtual
  file system, a keypress source and a millisecond counter that advances per latch:
  periods against the ideal frequency, note-to-note times (250 / 1000 ms for the test
  tune), the 7/8 gap, chip/channel/volume selection, settings and dotted/sharp/octave
  forms, files (type, drive, empty, missing, over-long), key abort, 16 syntax errors,
  and the platform refusal. Real audio and the real BDOS keyboard poll are not tested.


## Front panel shows duty cycles: continuous sampling and lamp models (2026-12-04)

Owner request. The panel used to sample the capture chain once per 75 Hz LED
frame -- a 7.7 us look every 13.3 ms -- so any signal faster than the frame
rate was a random draw. Now the chain is sampled continuously and every LED
shows its signal's **duty cycle** over the frame, as an indicator wired to
the signal would look, through a selectable lamp model.

- New `Components/FRONTPANEL/FP_Duty_Sampler.vhd`: runs latch + shift back
  to back (one pass every `CHAIN_BITS`+2 clk plus 0..3 clk LFSR jitter; 386
  clk = ~130 kHz per bit for the shipped 384-bit chain) and adds each bit
  into a per-position accumulator in block RAM (pipelined read-modify-write,
  one bit per clock). Two banks: `refresh_tick` closes a window at the next
  pass boundary and freezes it for the renderer while the other bank fills.
  Each word also keeps the bit of the window's last pass (= the old
  snapshot). The jitter LFSR free-runs every clock; stepping it once per
  pass left neighbouring jitter values correlated and visibly noisier.
- `FrontPanel_Subsystem`: the Master Controller no longer drives the chain
  (`shadow_reg` and its 384 flops are gone); per frame it computes
  `ceil(2^20/n)` for the window's pass count once, then per LED reads the
  accumulator for its mapped position, forms L = duty (0..256, exact at 0
  and 100 %), runs the lamp model and blends `(ON*L + OFF*(256-L))`, then
  applies brightness with one rounding (identical to the old `scale8` for a
  pure ON or OFF color). Lamp models in `$A4` bits 3:2: `00` snapshot,
  `01` LED (reset default; register resets to `0x06`), `10` incandescent
  (per-LED 16-bit thermal state, faster up `K_UP`=1 than down `K_DN`=3 per
  frame, light = T^2 from a ROM). `11` acts as LED.
- OSD item **Front Panel Lamps** (`OST`, status[29:28]: Software /
  Snapshot / LED / Incandescent) forces a model on the fly, like Front Panel
  Profile; `$A4` reads back unchanged. Plumbed as `fp_osd_lamp` through
  `MrZ80.sv` and `MicrocomputerZ80CPM.vhd` (sim copy resynced) to the new
  `osd_lamp` port.
- Behaviour change for software: writing `$A4` with the old values `0x02` /
  `0x00` now also selects the snapshot model; `0x06` / `0x04` keep the LED
  model.
- Stretch and strobe segments are unchanged (owner: revisit in a later
  phase). They now show the duty cycle of their stretched signal, and the
  strobe chain's sticky flag lasts one pass instead of one frame; its hold
  counter is what keeps an event visible.
- Tests: new `sim/tb_fp_duty.vhd` + `sim/run_fp_duty.sh` (`make -C sim
  fp-duty`): duty accuracy of six signals incl. a 1-clk pulse train,
  snapshot is binary, incandescent rise/fall monotonic and settling
  exactly, cooling slower than heating, OSD override, LED model has no lag.
  `sim/tb_frontpanel.vhd`: +4 resets to 06; static pattern checked under
  snapshot, LED and settled incandescent. `sim/tb_fp_freeze.vhd`: checks
  the first pass latched after each check point; S3 looks inside the
  strobe hold. Seven sim scripts and `MrZ80.qsf` list the new file.
- Docs: `Components/FRONTPANEL/README.md` (*Duty-cycle display and lamp
  models*, +4, hold-off, strobe notes), `HARDWARE.md` ($A4 row),
  `doc/SIGNAL-CAPTURES.md`, `REQUIREMENTS.md` item 3 note.
- Build: full compile clean, timing met (worst setup slack +0.728 ns).
  Registers 22 097 -> 21 896, RAM blocks 381 -> 385, DSP blocks 39 -> 43.
  Confirmed working on hardware (owner); tuning for short, infrequent
  pulses is left to a later capture-chain phase.

## MZINFO: PANEL LAMP selects the front panel's lamp model (2026-12-04)

Owner request. `MZINFO PANEL LAMP SNAPSHOT|LED|INCANDESCENT` (any prefix, or
0-2, or `+`/`-` to step, clipped) sets the lamp model in `$A4` bits 3:2 by
read-modify-write, keeping the mirror/framebuffer and refresh hold-off bits;
`PANEL LAMP` alone reports it. The reserved value 3 shows as "reserved (as
LED)" and steps as LED. The plain `PANEL` report adds the model to the mode
line (`mode A4h = 06h (mirror, lamps LED)`). The OSD item Front Panel Lamps
can still override what the LEDs show; MZINFO cannot see that.

- `utils/mzinfo.asm`: `pnl_lamp`, `plname`, help and header text.
- `utils/test_mzinfo.py`: `$A4` writes are modelled; lamp names, prefixes,
  digits, stepping at both ends and from the reserved value, bit
  preservation, rejected arguments, the report line. 412 checks pass.
- Docs: `doc/OVERVIEW.md` (MZINFO paragraph).
- `utils/Makefile`: `make -C utils slice` also rebuilds `hd1k_all.img`
  and copies it to `RomWBW/Binary` with `hd1k_mrz80.img`.
- Confirmed working on hardware (owner, 2026-12-05).

## RomWBW port milestone retired (2026-12-20)

Owner decision: the RomWBW port is essentially complete, so the
"Next milestone: RomWBW port" section of `REQUIREMENTS.md` was removed.
Further changes to the port come with new features and are tracked as
numbered items there. The port itself is described in `doc/OVERVIEW.md` §9.

The section's "Legacy cleanup" list was already finished: the built-in boot
ROM and its port-`0x38` disable trigger (`n_RomActive`/`n_basRomCS`) are gone,
boot images come only from the HPS and the CPU is held in reset until one is
loaded; the OSD CPU selector and the non-Z-80 CPU cores and their muxes are
gone, and the Z-80 connects directly.

## Requirements items 1–7 (closed 2026-12-20)

Owner decision: items 1–7 of `REQUIREMENTS.md` were closed and their text moved
here unchanged, under the same numbers, so that older references to
"`REQUIREMENTS.md` item N" still resolve. State at closing:

1. **Memory subsystem.** The sustained-access failures were fixed in 2026-10.
   The BRAM cache is shelved, the block-transfer engine retired, and
   examine/deposit is done by the SSP. The optional `sd_arb` refactor and the
   third `sdramtest.asm` phase were never scheduled.
2. **Custom `NEXT` (`ED 27`).** Works: `camelf.bin` is built with
   `CUSTNEXT`/`CUSTRSP`, runs on hardware and is booted by
   `MrZ80-CamelFORTH.mgl`.
3. **Front-panel LEDs.** Fixed and working on hardware.
4. **SDRAM execution speed.** Steps 1–4 done and hardware-tested (SDRAM +0.7%
   against block RAM); the SDRAM cache is shelved. Raising `clk_ram` from the
   100 MHz fallback (`SDRAM_CLK_100`) back to 112 MHz stays deferred (owner,
   2026-11-04); the recipe for revisiting it is at the end of item 4 below.
5. **Benchmark timer.** Done; the hardware `bench` figures are in item 4.
6. **Stereo PSG.** Working on hardware. The GPL-3.0 licence reconciliation is
   still open and is carried as a bullet in `REQUIREMENTS.md`.
7. **Interval timer.** Tested on hardware (owner). Its remaining tasks were
   also done: the ACIA interrupts are wired into `n_INT`
   (`n_INT <= n_int_itimer and n_int1 and n_int2` in `MicrocomputerZ80CPM.vhd`),
   and every build reports timing at every corner (`0aafbc6`).

### 1. Memory subsystem: sustained-access failures + new arbitrated/cached architecture

**Status (2026-10): the sustained-access failures are resolved.** They had
three causes, none of them the request/gap handshake itself: a same-edge
race on the wait line into the derived-clock T80, a T80 core bug (INI/OUTI
family never updated `HL`), and SDRAM device 0 never being refreshed while
it was in use. With those fixed, `sdramexec`, `sdramret` and CamelFORTH run
from SDRAM pass repeated runs. See `HISTORY.md` ("Session update — SDRAM
reliability fixes") and `SDRAM-review-handoff.md`. The arbiter/cache
architecture below is no longer needed for correctness; it remains a
performance/feature item (see item 4).

**Traceability (2026-10).** The front-panel examine/deposit port
requirement of this item is subsumed by the debug-monitor design in
`doc/SSP_DESIGN.md` (v1.0-draft; the subsystem is now **SSP — System Support Processor**, renamed from the inherited "ODT" label at R13): the RISC-V support CPU
(FemtoRV32 + Mecrisp-Quintus Forth, selected at R23) drives a cycle-accurate
`ssp_bridge` mastering engine, a parked physical-memory client
(`ssp_mem_client`, borrowing the existing SDRAM client wiring without
disturbing Z80 state), and a hardware front-panel engine — delivering
independent logical and physical examine/deposit without a dedicated new
port in the arbiter sketched below.  **Status (R40):** logical and physical
(SDRAM window, `0000000`–`7FFFFFF`) examine/deposit work from the monitor
(`E`/`D`, `PHY`/`LOG`) on hardware; physical access to the block-RAM page is
deferred, and the front-panel engine is P2.

**Rework decisions (2026-10, round R9; full record
`doc/SDRAM_REWORK_PLAN.md`).** The arbiter/cache architecture below is
dispositioned as follows: the **BRAM cache stays shelved** (item 4 steps
3/4 cut the SDRAM penalty to +0.7% — no performance case; RomWBW hot
banks instead go in block-RAM page 8192 via the MMU high-byte ports).
The **block-transfer engine (reserved slot 3 below) is retired** —
RAM-disk/bank copies use CPU-driven `INIR`/`OTIR` through the MMU
direct-access port (ordinary CPU-class traffic). **No burst transfers**
(complexity/risk unjustified by demand), and **loader streaming mode is
deferred** (current mount throughput adequate). The **arbiter** itself is
approved as a useful refactor, staged **A-then-B**: additive
borrowed-wiring muxes first (monitor P1/P2), extraction of a formal
`sd_arb` module as a dedicated milestone after monitor P2. The monitor's
only concurrent-while-running access (vid-port background reads, lowest
priority) deliberately enters the existing controller rather than the
future arbiter.

**Original symptom.** Individual memory probes (discrete byte read/write via the MMU
direct-access port, or through a mapped frame) succeed, but sustained
access patterns fail: instruction fetch out of SDRAM is unreliable, and
block-move access via the direct-access port using `INIR`-style repeated
I/O also fails. This points at the request/handshake path (the SDRAM
client FSM and its clock-domain crossing into the SDRAM controller), not
the SDRAM array itself.

**Requirement.** Design a new memory-access architecture rather than
continuing to patch the existing single-client FSM. Proposed shape:

- A single **arbiter/cache module** sits between clients and physical
  memory (SDRAM controller + block RAM), replacing the current scheme
  where the CPU/MMU path talks to the SDRAM FSM directly.
- **Multiple ports**, arbitrated with the CPU (via the MMU) at the highest
  priority:
  1. **CPU port** — the existing MMU-driven physical read/write stream.
  2. **Front-panel examine/deposit port** — a new capability, in the
     spirit of a classic front-panel switch register (e.g. Altair-style
     STOP/EXAMINE/DEPOSIT), allowing physical memory to be read or written
     independently of the running CPU. Needs a bus-request/hold mechanism
     (akin to a DMA/HALT request) rather than sharing the CPU's cycle
     timing.
  3. Reserved slot(s) for future clients (e.g. a block-transfer engine for
     RAM-disk I/O) — the arbiter should be sized for more than 2 ports
     from the start rather than hard-coded for exactly one.
     *(Retired 2026-10, R9: a dedicated block-transfer client is not
     needed — block moves use `INIR`/`OTIR` via the MMU direct-access
     port; see `doc/SDRAM_REWORK_PLAN.md` D-S2.)*
- **BRAM cache layer**: a small write-through cache (direct-mapped or
  2-way set-associative, short lines — e.g. 16–32 bytes) sitting in front
  of the SDRAM controller. Goals:
  - Absorb repeated/sequential access (loops, hot code, re-read data) so
    the majority of traffic never touches the raw SDRAM request path.
  - Reduce — but not by itself eliminate — exposure to whatever remains
    fragile in the SDRAM handshake; a cold miss still goes through the
    real controller, so the arbiter's request/gap sequencing must still be
    correct on its own merits.
  - Direct-access and front-panel writes must invalidate/update the cache
    the same way CPU writes do, so no port can observe stale data through
    a different port.
- The existing `S_IDLE/S_REQ/S_DONE/S_GAP` handshake and the M1/refresh
  hazard workaround should be re-examined (ideally reasoned about formally
  or exercised in simulation) as part of this rework, rather than patched
  further ad hoc as new failure modes surface.

**Diagnostics to build alongside the redesign** — extend
`testing/sdramtest.asm` (currently direct-access + MMU-paged-sweep phases
only) with a third phase that stresses sustained/block access specifically:

- Generate a test pattern in block RAM (BRAM).
- Copy it to an SDRAM-resident page using `LDIR` (a sustained,
  back-to-back memory-access instruction — this is exactly the access
  pattern suspected of failing).
- Compare byte-by-byte to confirm the copy succeeded.
- Repeat the comparison using `CPIR` (a sustained *read-only* access
  pattern) to check whether block-compare fails the same way block-copy
  does.
- The test program is small enough to use **frame 2 (logical
  `0x8000-0xBFFF`) and frame 3 (logical `0xC000-0xFFFF`)** as the two
  movable windows, mapping block RAM and/or SDRAM pages into them in
  different combinations (BRAM→BRAM, BRAM→SDRAM, SDRAM→SDRAM, SDRAM→BRAM)
  so a pass/fail split across combinations localizes whether the fault is
  specific to SDRAM-as-source, SDRAM-as-destination, or independent of
  which side is SDRAM.
- Note: `sdramtest.asm`'s existing Phase 2 comments/OUT sequence assume
  13-bit MMU page numbers (`physical_page_bits = 13`); the MMU is now
  instantiated with 14 bits (256 MB) with block RAM relocated to
  `block_ram_page = 8192` — the test should be updated to match before
  being extended.

### 2. FORTH `NEXT` instruction (`ED 27`) does not work

The custom Z-80 opcode implementing CamelFORTH's direct-threaded `NEXT`
primitive (see `Components/Z80/T80_MCode.vhd`) analyzes and elaborates
cleanly under GHDL, but fails when exercised. It is not currently used by
the working FORTH build (`forth/camel80.azm` still emits the classic
7-instruction inline macro).

**Requirement.** Write a small, standalone Z-80 assembly test — independent
of CamelFORTH — that isolates the instruction:

- Set up `DE` (IP) pointing at a known 16-bit cell in memory and a known
  sentinel in `HL`.
- Execute `DB 0EDh,27h` and check, in isolation: `HL` equals the cell that
  was at `(IP)`, `DE` has advanced by exactly 2, and control transferred to
  the address that was read (i.e. `PC` after the jump equals that value).
- Cover both the block-RAM and SDRAM-resident cases once the memory-system
  work above is in place, and cover the case where the target cell straddles
  a page boundary.
- Report pass/fail per sub-check over the serial console (matching the
  style of `testing/sdramtest.asm` / `testing/sdramexec.asm`), so a failure
  localizes to a specific register or timing assumption rather than a bare
  "it fails".

Only once this passes standalone should the CamelFORTH `next` macro be
redefined to emit the opcode and the FORTH test suite re-run.

### 3. Front-panel LED subsystem outputs all zero bits

**Symptom.** Oscilloscope inspection of the WS2812 serial line shows
correct bit timing and the correct total bit count, but every bit is 0 —
no LED ever lights.

**Fixed in HDL, hardware re-verification pending:**

- **Capture-chain bit order.** The root-cause suspect was *not* the WS2812
  PHY shift direction inside `FrontPanel_Subsystem.vhd` (which already
  shifted each 24-bit color MSB-first, matching the WS2812 protocol), but
  the **capture-chain** components (`Transparent_Capture_Chain.vhd`,
  `Universal_Capture_Chain.vhd`) that feed it, which shifted their
  `combined_data` input out LSB-first — backwards from what a physical
  LED-strip layout wants. Both variants now shift `combined_data` out
  **MSB-first** (`chain_out <= shift_reg(TOTAL_WIDTH-1)`, with a matching
  left-shift), so an 8-bit source register's MSB reaches the first LED in
  the chain, matching left-to-right register-bit order under the default
  identity mapping (see `FP_RAM_Store.vhd`).
- **Color path simplified.** The per-LED gradual fade between
  programmable ON/OFF colors (`alpha_ram` ramp, `MATH_INIT`/
  `MATH_CHANNEL`/`MATH_BRIGHT` in `FrontPanel_Subsystem.vhd`) has been
  removed. Each LED now shows its RAM-stored on/off color directly and
  instantly, selected by the existing mapping-table/framebuffer logic
  (unchanged, fully retained). Global-brightness (`+0`) and fade-rate
  (`+1`) registers remain stored/readable for compatibility but currently
  have no effect; reintroduce fade/brightness incrementally once basic
  LED output is confirmed on hardware.

Both changes analyze/elaborate cleanly under GHDL `--std=08`. **Still
needed:** re-test on real hardware to confirm LEDs actually light; if they
still don't, the fault is elsewhere (PHY output enable, USER_IO pin
routing/muxing, or the WS2812 power/data wiring itself).

**Fixed: Z-80 I/O decoder re-triggering on every `clk` edge.** `clk` runs
far faster than the (divided-down) Z-80 clock, so `io_cs`/`iorq_n`/`wr_n`/
`rd_n` stayed asserted for several `clk` edges per Z-80 bus cycle. The
decoder's write/read blocks were gated on the raw signal *levels*, so a
single `OUT`/`IN` instruction caused pointer auto-increment, color-stream
byte collection, and register writes to fire several times instead of
once. Fixed by deriving one-clk-wide `wr_pulse` (rising edge of the
write-active condition — data is already valid then) and `rd_done_pulse`
(falling edge of the read-active condition — deferred until after the CPU
has sampled `dout`, avoiding a read-ahead hazard) and gating all the
side-effecting logic on those pulses instead of the levels. The read
*data* mux is unchanged/level-sensitive so `dout` stays valid for however
long the CPU holds `RD` low. Verified with a standalone GHDL testbench
that holds `wr_n`/`rd_n` low for 6 `clk` cycles (simulating the slow
Z-80 clock) and confirms `global_ptr` advances by exactly 1 per access.

**Fixed: `FP_RAM_Store` color/map RAM read back as zero on hardware.**
Root cause confirmed via `output_files/MrZ80.fit.rpt`: the Master
Controller's only consumers of the color/map RAM's read port
(`r_col_b`, `r_map_b`) had been temporarily replaced with hardcoded
literals for testing (now commented out, not deleted, for easy restore),
so Quartus's optimizer eliminated `color_ram` entirely (it never appeared
in the fitter's RAM table) and collapsed `map_ram` down to a single read
port. Restoring the real `r_col_b`/`r_map_b` usage brings both RAMs back
into the build — confirmed by a fresh build: `color_ram` now appears as a
64×48 M10K Simple Dual Port block.

**Fixed: RAM contents now re-initialize on every reset, not just once at
FPGA power-up.** `color_ram`/`map_ram`/`fb_ram` used to rely on either a
Quartus-only `ram_init_file` attribute (a no-op in a plain VHDL simulator
like GHDL) or a VHDL default value (applied once at elaboration, not on a
later reset pulse) — neither gives reproducible behaviour across
repeated Z-80 resets. `FP_RAM_Store.vhd` now has its own small init
sequencer: on `reset`, it steps through every address for `NUM_LEDS` clk
cycles, writing the default identity map / default on-off color /
all-off framebuffer, and holds a new `init_done` output low until it's
finished. `FrontPanel_Subsystem`'s Master Controller (`IDLE` state) waits
for `init_done` before starting the first refresh, so the very first
refresh after any reset only ever sees fully-initialized RAM. The old
external `colors.mif`/`mapping.mif` files were removed entirely — a
Quartus 17.0 build had already shown that once a signal has both a VHDL
default and a `ram_init_file` attribute, Quartus prefers the VHDL default
and auto-derives its own internal `db/*.hdl.mif` from it, never actually
reading the external `.mif` files — so `FP_RAM_Store.vhd`'s
`DEFAULT_COLOR` constant and `init` sequencer are now the single source
of truth for reset defaults.

**Changed: color interface is now R,G,B, not the LEDs' native G,R,B.**
The `+3` color-stream port and `color_ram`'s storage format used to
match the WS2812/SK6812 wire protocol's native G,R,B byte order directly,
requiring software to think in GRB. Both are now plain R,G,B (matching
how every other color API works); the GRB reorder the LEDs actually
need happens only in a new `SCALE_BRIGHT` pipeline state, immediately
before the PHY, so software never has to deal with the LEDs' GRB quirk.

**Re-implemented: global brightness (`+0`).** Removed during the initial
bring-up simplification along with the fade ramp; brightness is back as
part of the same new `SCALE_BRIGHT` state, using the standard 8-bit
"scale8" convention (`scaled = (channel * global_bright) / 256`, e.g.
FastLED's `scale8()`) applied independently to each of the selected
color's three channels. `global_bright = 0xFF` is ~full brightness (off
by <1 count vs. true /255 due to the `/256` convention), `0x00` forces
the LED fully off. The fade-rate (`+1`) register remains stored/readable
but inert; gradual fade *between* on and off colors is still future
work.

**Fixed while implementing the above: two write-path correctness bugs.**
- The `+3`/`+5`/`+6` pointer auto-increment updated `global_ptr` in the
  *same* cycle as the write commit (`we_col`/`we_map`/`we_fb` asserting),
  but `FP_RAM_Store`'s actual RAM write only takes effect one
  cross-entity clk edge later (the usual registered-signal handoff
  latency between two separate synchronous entities). By the time the
  write actually committed, `global_ptr` (and hence `addr_a`) had
  already advanced to the next value, so every auto-incrementing write
  silently landed one slot ahead of the address that was intended. Fixed
  by deferring the pointer update by one extra cycle (a new
  `pending_incr` signal) so `FP_RAM_Store` still sees the original
  address at the moment its write actually commits. The read-side
  auto-increment (`rd_done_pulse`, deferred until after the CPU samples
  `dout`) was already immune to this class of bug by construction.
- `global_ptr` could be driven past `NUM_LEDS-1` (trivially, e.g. by
  streaming exactly `NUM_LEDS` accesses through `+5`/`+6` in a loop),
  which is an out-of-bounds index into `color_ram`/`map_ram`/`fb_ram` —
  undefined address-truncation behaviour in synthesis, and a hard
  simulation failure under GHDL. The auto-increment now wraps at
  `NUM_LEDS` back to 0 instead.

All of the above (RAM re-init on a *second* reset, the RGB-in/GRB-out
color path, brightness scaling at full/half/zero, and a write landing
at the correct pre-increment address) was verified with a dedicated GHDL
testbench before being folded into the committed HDL.

**Fixed: shift-in capture chain landed each bit one LED late (and lost
the last bit entirely).** Reported on real hardware after extending the
chain to 64 bits (`fpChain` + `fpChainStaticTest` + `fpChainEnd`, the
latter two both fed by the port `0xFF` `fpLatch` register): writing a
value to `fpLatch` put its MSB one LED position later than expected at
the *head* of the chain (LED 1 instead of LED 0), and at the *tail* the
same value's LSB was missing entirely, with its MSB also one LED late.
Root cause: `FrontPanel_Subsystem`'s Master Controller moved directly
from `LATCH_ST` to `SHADOW_SHIFT` the same cycle `latch` was presented
to the capture chains, but a capture chain's parallel load only commits
to its `shift_reg` one `clk` edge later (`chain_out` is combinational
off `shift_reg`, but `shift_reg` itself is an ordinary registered
update) — the same cross-entity registered-signal handoff latency
already documented for `FETCH_MEM`/`WAIT_MEM` above, here applied to
`latch`/`chain_out` instead of RAM `addr`/`dout`. The same latency
applies separately to the *first* `shift_en`-driven shift (advancing
from bit 0 to bit 1). `SHADOW_SHIFT` started sampling `chain_in` one
cycle too early on both counts, so bit 0 was captured twice (once
against stale pre-load data, once as a duplicate of the true bit 0)
while the true final bit of the whole 64-bit chain was never sampled at
all. Fixed with a new `LATCH_WAIT` settle state between `LATCH_ST` and
`SHADOW_SHIFT` that also raises `shift_en` a full state ahead of
`SHADOW_SHIFT`'s own first iteration, so both the parallel load and the
first shift have already committed by the time real capturing begins.
The existing 64-cycle `SHADOW_SHIFT` loop bound needed no change.
Verified with a dedicated GHDL testbench instantiating the full 3-stage
chain topology (matching `MicrocomputerZ80CPM.vhd`'s wiring exactly) and
checking all 64 `shadow_reg` bit positions against four different bit
patterns, including back-to-back refresh cycles (steady-state, not just
post-reset) — all 256 checks (4 patterns × 64 bits) pass.

**Also fix while in this code:** `MrZ80.sv` currently declares
`user_fpLED_serial` from `USER_OUT[4]` (a stale comment/declaration left
over from before the LED output was moved to a different pin) and
separately drives it via `assign ... USER_OUT[6]` — a leftover duplicate/
conflicting driver from the pin-swap commit. Clean this up so there is a
single, correctly-commented signal path from `FrontPanel_Subsystem` to the
physical pin.

**2026-12-04: the once-per-frame snapshot and the missing fade are both
superseded.** The chain is now sampled continuously and every LED shows
its signal's duty cycle, through a selectable lamp model (snapshot, LED,
incandescent with warm-up/cool-down) that blends the OFF and ON colors —
the gradual fade this item deferred. See `HISTORY.md` (2026-12-04) and
`Components/FRONTPANEL/README.md`.

### 4. Future: SDRAM execution performance (CPU clock and/or SDRAM cache)

**Status.** SDRAM is now functionally reliable for sustained access and
code execution (wait-release phase guard, T80 INI/OUTI fix, refresh fix,
project SDC — see `HISTORY.md`, "Session update — SDRAM reliability
fixes"). It is, however, slow: a CamelFORTH benchmark takes 13.0 s from
block RAM vs 19.3 s from SDRAM (stock kernel), and 9.0 s vs 13.4 s with the
custom instructions — roughly 30% slower from SDRAM. Every SDRAM access
pays the `clk_sys` → `clk_ram` 2-FF request synchroniser, the controller
latency, the `clk_ram` → `clk_sys` completion synchroniser, the `S_DONE`
phase guard and the 3-cycle `S_GAP`, all rounded up to whole ~100 ns T80
T-states. Acceptable for now; revisit either or both of:

1. **Clock the T80 from `clk_sys` with a clock enable** instead of the
   fabric-derived `cpuClock` register (`SDRAM-review-handoff.md` step 3b):
   - expose `CEN` on `T80s` (currently tied `'1'`) and gate `T80s`' own
     strobe/`DI_Reg` process with it; generate a one-cycle `cpu_cen` pulse
     from `cpuClkCount`;
   - removes the derived clock and with it the whole class of same-edge
     races (the `cpuClkCount` wait-release guard, the hold relaxations and
     the residual peripheral-read hold violations in `MrZ80.sdc`); all
     CPU paths become single-domain and STA-checked, using
     `set_multicycle_path` (setup 5 / hold 4) where needed;
   - allows `WAIT_n` to be sampled on the exact enable cycle, so an SDRAM
     access no longer has to be rounded up to whole T-states plus a guard
     cycle, and the `S_GAP` dead time can be re-derived;
   - re-check the peripherals that use CPU strobes as clocks
     (`n_RomActive` on `n_ioWR`, `bufferedUART`, SD controller, front
     panel) and whether the MMU `cpu_wait` pulse is still needed.

   **Investigation findings (2026-10).**
   - The T80 core is already clock-enable ready: every clocked process in
     `T80.vhd` and `T80_Reg.vhd` is gated by `CEN`/`ClkEn`, with no
     falling-edge logic. Only `T80s.vhd` ties `CEN <= '1'`, and its
     strobe/`DI_Reg` process ignores `CEN`.
   - `SBCTextDisplayRGB`, `bufferedUART` and `sd_controller` clock
     registers on `n_rd`/`n_wr` edges, and `n_RomActive` is clocked by
     `n_ioWR`. Those strobes are T80 flip-flop outputs and remain so (now
     in the `clk` domain), so these peripherals keep working unchanged.
   - The MMU's one-`clk` `cpu_wait` pulse on port +12 is shorter than a
     T-state and is never seen by the T80, before or after this change.
     It is harmless (the SDRAM FSM wait does the real stalling); document
     it rather than change it.

   **Agreed plan (deferred until the benchmark timer peripheral, item 5,
   exists — now implemented — so runs can be timed precisely).**

   *Step 1 — straight conversion, cycle-identical behaviour:*
   - `T80s.vhd` (`LOCAL MOD`): add a `CEN` input port defaulting to `'1'`
     and wrap the strobe/`DI_Reg` process body in `if CEN = '1'`.
   - `MicrocomputerZ80CPM.vhd`: clock `cpu1` from `clk` with
     `CEN => cpu_cen`, where `cpu_cen` is a register high for exactly the
     `clk` cycle in which `cpuClock` rises today (`cpuClkCount = 2`), so
     the CPU still runs at 10 MHz with identical wait-state timing and
     the SDRAM/peripheral logic sees strobes change on the same `clk`
     edges. Delete the `cpuClock` register. Convert `n_RomActive` to a
     `clk`-domain edge detect. Keep the `S_DONE` guard for this step.
   - `MrZ80.sdc`: remove the `cpuClk` generated clock, all the
     `-hold -start 1` relaxations, the `cpuClk` → memory multicycle and
     the "accepted peripheral-read" note. Add a T80 → T80
     `set_multicycle_path` setup 5 / hold 4 (valid because both ends
     only change/sample on `cpu_cen`; covers paths through the address
     decode, MMU read-back and `cpuDataIn` mux). All other paths
     (peripheral data, `sdramReadData`, wait, block-RAM q → T80) become
     ordinary 20 ns single-clock paths with normal, skew-free hold
     checks. Retarget the front-panel `captured_bits` false path.
   - Re-sync `sim/MicrocomputerZ80CPM_sim.vhd`, run `sim/run.sh`.
   - Full build, STA at all corners, hardware regression (`sdramexec`,
     `sdramret`, `backtoback`, CamelFORTH benchmark — times should be
     unchanged).
   - Leave the strobe-clocked processes inside the component files as
     later clean-up (record them as follow-ups).

   *Step 1 status: implemented (HISTORY.md, "T80 clock enable, step 1").*
   GHDL bus trace identical to before; full build: hold met at all
   corners, setup only fails on the known `SBCTextDisplayRGB` path. The
   T80 → block RAM / ROM setup 4 / hold 3 multicycle was kept (still valid,
   and needed). Hardware: `sdramexec`, `sdramret`, `backtoback`,
   `timertest` pass; CamelFORTH `bench` times unchanged from block RAM and
   SDRAM; CP/M boot (port `$38` ROM disable) not yet re-tested. Follow-ups: the strobe-clocked
   processes in `SBCTextDisplayRGB`, `bufferedUART` and `sd_controller`
   (still reported as the `T80s|IORQ_n` ripple clock).

   *Step 2 — reduce the SDRAM penalty:* with `WAIT_n` sampled only on the
   enable cycle, remove the `cpuClkCount` guard, release wait on the
   cycle the read data arrives (combinational bypass) instead of one
   `clk` later, re-derive `S_GAP`, and consider launching the SDRAM
   request one `clk` earlier. Measure each change with the benchmark
   timer. The remaining SDRAM penalty sets the value of the cache
   (item 4.2).

   *Step 2 status: implemented (HISTORY.md, "SDRAM penalty reduction,
   step 2"); hardware tests pass. CamelFORTH `bench`: block RAM
   29271 ms (unchanged), SDRAM 43692 -> 36942 ms (penalty +49% -> +26%).* Combinational release on the
   completion pulse plus a direct `ram_byte` → `cpuDataIn` path: an SDRAM
   read now costs 1 wait T-state instead of 2 (writes still 1); guard
   removed; `S_GAP` re-derived (costs nothing, kept); a one-clk earlier
   launch was shown to gain nothing. Measured in simulation with the new
   `sim/run_perf.sh` (payload -13% T-states).

   *Steps 3/4 status (speculative reads + posted writes): implemented
   (HISTORY.md, "speculative SDRAM reads and posted writes"); hardware
   tests pass. CamelFORTH `bench`: SDRAM 29465 ms vs block RAM 29271 ms
   (+0.7%; was +49% before item 4.1). This removes the performance case
   for the SDRAM cache (item 4.2), which is shelved.* Cache shelving
   re-confirmed 2026-10 (R9), together with no-bursts and deferred
   loader-streaming — memory-subsystem rework roadmap:
   `doc/SDRAM_REWORK_PLAN.md`.

   Steps 3/4 as originally proposed:
   - *Speculative read at T1*: the T80's address is valid for the whole
     of T1, a full T-state before RD_n/MREQ_n fall. Starting SDRAM reads
     there (from the T80's `TState`/`MCycle`/`NoRead`/`Write`/`IORQ`
     decode, exposed by `T80s`; verifying the address when RD_n falls, and
     keeping the strobe-triggered path as a fallback) would complete a
     read before the T80 samples `WAIT_n` at the end of T2: 0 wait states,
     i.e. block-RAM speed for opcode fetches and reads apart from refresh
     collisions. Not applicable to writes (`DO` is only loaded at the end
     of T1).
   - *Posted writes*: release the CPU as soon as the write is registered
     (latching address/data in `clk_sys`), and make the next SDRAM access
     wait for completion: writes at 0 wait states except back-to-back
     SDRAM writes. This is the one-entry write buffer planned for the cache
     anyway.
   Together these would remove most of the SDRAM penalty and may make the
   cache (4.2) unnecessary; measure first.
2. **SDRAM cache** (block RAM), so that hits — loops, hot FORTH
   inner-interpreter code, the return/parameter stacks, the RomWBW common
   bank — complete at block-RAM speed without crossing into `clk_ram`.
   This is the cache part of the arbiter/cache architecture in item 1.
   **Do item 4.1 (clock enable) first**: the hit/miss decision must drive
   `WAIT_n` within the T-state, which is only safely STA-checkable once the
   T80 is in the `clk_sys` domain; 4.1 also determines the remaining miss
   penalty and therefore how much a cache is worth.

   Design direction (agreed, to be validated by a trace study):

   - **Physical cache, after the MMU.** Tagged by physical address, so MMU
     remapping / bank switching needs no flush.
   - **Write-through, no write-allocate, update-on-hit**, with a one-entry
     posted write buffer so most writes do not stall. SDRAM is therefore
     always up to date.
   - **Direct-access port (MMU +12) accesses bypass allocation.** The MMU
     already flags them (`map_io_to_direct`):
     - port *reads* go to SDRAM and never allocate a line (serving a hit
       from the cache is optional — write-through makes both correct);
     - port *writes* take the normal write path (write-through,
       update-on-hit, no allocate), so no separate invalidate path is
       needed.

     Bank-to-bank copies and disk-sector transfers done with `INIR`/`OTIR`
     through port +12 therefore do not pollute the cache. This is simpler
     than per-frame/per-page "non-cacheable" marking: no new
     software-visible state, and the snoop-on-write logic is needed anyway.
     The RomWBW MrZ80 platform code should use port +12 for
     `HB_BNKCPY`-style copies and RAM/ROM-disk sector moves to benefit;
     copies done through frame mapping still go through the cache (4-way
     LRU limits the damage). A per-page "don't cache" attribute can be
     added later if the trace study shows a need.
   - **Ordering:** any SDRAM read (miss fill or port read) first drains the
     posted write buffer.
   - **Never cached:** I/O and block RAM.
   - **Invalidate-all** on reset and on any OSD download into SDRAM (the
     download writes SDRAM directly, behind the cache). Hold the CPU in
     reset until the clear completes, or use a valid-generation scheme.
     Any future DMA / front-panel memory writer must snoop as above.
   - **Cache-disable control** (OSD option and/or a spare MMU port such as
     +13) for A/B benchmarking and debugging.
   - **Hits at 0 wait states** (block-RAM equivalent): tag and data M10K
     looked up in parallel, with hit/miss resolved before the T80 samples
     `WAIT_n`.
   - **Line fill:** 16-byte lines; use SDRAM burst length 8 (currently 2,
     `sdram2.sv`) or back-to-back accesses, optionally critical-byte-first.
     Refresh keeps priority over fills; the per-device refresh interval
     guarantee must still hold.
   - **Size / associativity:** start from 64 KB, **4-way set-associative**
     with LRU (~64 data + ~8 tag M10K). Under RomWBW, the user TPA bank,
     the HBIOS bank and the common bank are all hot at once and alias in a
     direct-mapped or 2-way cache, so a direct-mapped 64 KB cache is not
     adequate; 64 KB 4-way (or 128 KB 2/4-way) is expected to be. Budget
     against block RAM: 384 KB BRAM + 64 KB cache is ~528/553 M10K (tight);
     128 KB cache needs BRAM ≤ 256 KB.
   - **Validate before building:** capture physical-address traces (GHDL
     or a Z80 emulator running CP/M, CamelFORTH and RomWBW) and run a small
     cache simulator over size / ways / line size; measure the FORTH
     benchmark before/after on hardware.

   Alternative or complement for RomWBW: with a 384 KB block RAM, place
   the hot RomWBW banks (HBIOS, user, common, AUX — 128 KB) in block RAM
   and leave ROM image / ROM disk / RAM disk in SDRAM. Block RAM starts at
   page 8192, so the MrZ80 HBIOS memory-manager code must also write
   the MMU page high-byte ports (+4..+7).
3. Optionally reduce CDC latency on its own: run the SDRAM client FSM
   directly in `clk_ram` with a single request/acknowledge crossing, or
   pick `clk_ram` as an integer multiple of `clk_sys` so the crossing can
   be made synchronous (treat any `clk_ram` change as an SDRAM read-capture
   timing change — see `SDRAM-review-handoff.md` section 6.1).

Use the same FORTH benchmark (block RAM vs SDRAM, stock and custom-
instruction kernels) as the before/after measure, and regress with
`testing/sdramexec`, `sdramret`, `backtoback` and `sdramtest`.

**Recorded 2026-11-04, and deliberately not scheduled: the `clk_ram` tap.**
`MrZ80.sv` defines `SDRAM_CLK_100`, so the SDRAM controller runs on the PLL's
100 MHz tap, not the 112 MHz `outclk_1` the CoCo3 `sdram_32r8w` controller was
ported for — the timing-closure fallback. Whether the fallback is still needed has
not been re-measured since the reliability and wait-release fixes above. Undoing it
is a small job: comment the define, confirm the PLL actually emits the 112 MHz tap
(`rtl/pll.v` declares `outclk_0/1/2` today, but `MrZ80.sv` warns that the stock IP
emits only `outclk_0`, so regenerate in MegaWizard if it turns out to be missing),
check STA on the SDRAM read-capture paths, then re-run the benchmark. Expect part
of the per-access latency to shrink with the controller clock; the two CDC
synchronisers and `S_GAP` live on `clk_sys` and will not move. The controller
itself is fine at either frequency — its refresh constant is derived for 112 MHz,
so 100 MHz only makes it more conservative. Owner decision, 2026-11-04: leave as it
is, no work at this time. Current state of every build macro: `HARDWARE.md`
§"Build configuration: conditional compilation".

### 5. Benchmark timer peripheral (implemented 2026-10, hardware test pending)

Replace stopwatch timing of benchmark runs with an on-chip timer.
`Components/TIMER/BenchTimer.vhd`, I/O ports `0xC0`-`0xCF` (detail in
`HARDWARE.md`):

- free-running 32-bit millisecond and microsecond counters from the 50 MHz
  `clk`, never reset after FPGA configuration (monotonic across CPU
  resets);
- four independent channels of four ports each: ch0/ch1 = 1 ms/tick,
  ch2/ch3 = 1 µs/tick. `OUT` to any port of a channel snapshots its
  counter; `IN` reads the snapshot one byte per port (little-endian, no
  side effects, no hidden byte pointer, so concurrent users cannot
  corrupt each other's reads).

Done:
- `testing/timertest.asm` passes on hardware.
- `MS@`, `US@` and the `27-bench.fth` helpers (`D+`, `D-`, `UD.`, `timed`,
  `utimed`, `times`, `bench`) tested on hardware: work as expected.
- CamelFORTH words `MS@ ( -- ud )` and `US@ ( -- ud )` (`forth/io-multi.azm`,
  embedded kernels only, not the CP/M variant). Each latches a channel
  (ch0 / ch2) and returns the 32-bit count as a double, low cell below,
  high cell on top. ch1 and ch3 are left free for other programs. Tested
  under GHDL (fake timer ports) on both `camel80.bin` and `camelf.bin`.

- `forth/blocks/27-bench.fth` (added to `blocks/Makefile`) defines `D+`,
  `D-`, `UD.` (the kernel has none), `timed` / `utimed` ( xt -- ud )
  (elapsed ms / µs of one execution) and `times` ( xt n -- ) (prints each
  run and the total in ms); `bench` runs the loop benchmark 50 times
  through `times`. Verified under GHDL with fake timers that wrap, on both
  kernels.

Remaining:
- run `bench` on hardware from block RAM and from SDRAM, stock and
  custom-instruction kernels, and record the baseline numbers (replaces the
  stopwatch figures in item 4) before starting item 4.1.

### 6. Stereo PSG audio (two YM2149 instances) — implemented 2026-11-03, on hardware 2026-11-04

**Implemented 2026-11-03** (detail in `HARDWARE.md` "PSG sound"). Decisions
taken against the open points below:

- **Basis:** the vendored [epsilon537/YM2149_PSG_system](https://github.com/epsilon537/YM2149_PSG_system)
  (`Components/YM2149`, unmodified): two jt49-derived PSGs with 10-bit DAC
  tables and a programmable left and right mixer (BrianHG/nockieboy
  enhancements of jt49). Quartus 17.0 needed one replacement file
  (`Components/PSG/BHG_jt49_exp_q17.sv`, generated, identical tables).
  The GPL-3.0 licence reconciliation noted below is still open.
- **Z80 I/O:** one SELECT/DATA pair per chip, chosen for software
  compatibility rather than a window: device 1 at `$50`/`$51` (RomWBW
  `AYMODE_COLECO`), device 2 at `$68`/`$60` (vibetune's "EB" second card).
  No write mirroring; mono-only software uses device 1.
- **Stereo:** not one chip per side; both chips feed both mixers, and the
  OSD "PSG Stereo" option picks Mono, ABC or ACB panning (3:1 side split).
  Software can reprogram the mixers through device-1 SELECT `$80`-`$99`.
- **Clock and output:** 1.7897725 MHz from the 50 MHz `clk`; signed 16-bit
  `AUDIO_L`/`AUDIO_R`, DC filter in the mixers, `AUDIO_MIX` off. Both chips
  are silent out of reset (mixer output held at 0 for 200 ms while the DC
  filter settles).
- **Verification:** `make -C sim psg` (Verilator) covers the ports, readback,
  deselection, pan modes, reset silence and tone pitch/panning.
  **On hardware (owner, 2026-11-04):** the core boots, `testing/psgtest.bin`
  probes both devices and plays the motif, and RomWBW with the new HBIOS plays
  audio through `TUNE.COM`.
- **RomWBW:** `cfg_MRZ80.asm` enables the stock `ay.asm` (`AYMODE_COLECO`,
  `AY_CLK=1789772`); the ROM builds with `AY: MODE=COLECO, IO=80` and plays on
  hardware (`TUNE.COM` with `-coleco`, and with `--hbios` through the driver).
  `TUNE.COM` also probes the chip itself, reading the value back from the RIN
  column of its config table; every Coleco row there uses `$52`, the RC Sound
  Module's read port, which this core does not decode, so the platform-29 row
  added for the MrZ80 uses `RIN=$51` - and the plain, no-switch path does
  detect it, confirmed on hardware 2026-11-04 with
  `TUNE VICTORY.PT3` -> `MrZ80 YM2149 PSG (50H/51H), timer mode`.

Remaining: vibetune single-chip and dual-chip (EB), checking the OSD pan modes
by ear, and the licence point.

Original note (2026-11-02, owner): Two YM2149/AY-3-8910 sound chips, one per stereo
channel, so "chiptunes" player applications can use six voices with hard
left/right placement. Roadmap entry in `doc/OVERVIEW.md` (§ "Room to grow").

- **Basis:** [jotego/jt49](https://github.com/jotego/jt49) (Verilog, YM2149
  compatible, tested against an AY-3-8910 model for periods, noise and all 16
  envelope shapes), unless something better turns up; evaluate alternatives
  before committing (e.g. the YM2149 modules in other MiSTer cores) on
  accuracy, size and licence. jt49 is **GPL-3.0**; the repository's own
  licence terms (README "License") must be reconciled before it is vendored.
  Vendor it unchanged (as `ssp/fw/mecrisp/multitask.fs` was) and add its
  `.qip`/files to `MrZ80.qsf` per `AGENTS.md`.
- **Interface:** `jt49` (simple ports) or `jt49_bus` (AY-3-8910 `BDIR`/`BC1`
  bus, includes the two 8-bit I/O ports). `clk_en` must never be held at 1
  (at least one idle clock between enables), and the chip needs an input
  clock of about 1-2 MHz equivalent: derive `clk_en` from the 50 MHz `clk`,
  not from the CPU clock enable, so the pitch is independent of CPU speed.
- **Outputs:** per-channel `A`/`B`/`C` (8-bit) and the mixed `sound` (10-bit)
  from each instance. Left and right instances feed `AUDIO_L`/`AUDIO_R` in
  `MrZ80.sv` (currently tied to 0; `AUDIO_S` unsigned, `CLK_AUDIO` is
  24.576 MHz), so a clock-domain crossing, scaling to 16 bits and a DC block
  or mix with `AUDIO_MIX` are needed. Per-channel A/B/C panning (ABC vs ACB
  stereo, as on the ZX Spectrum 128K / Atari ST) is a design choice to make.
- **Z80 I/O:** a port window is needed (free windows: `$D0`-`$DF`,
  `$E0`-`$EF`, `$F0`-`$FE`; decide when starting, then record it in
  `HARDWARE.md`). Open: one register-select/data pair per chip (the usual
  AY style) vs. a combined window, and whether a write to a register is
  mirrored to both chips for mono compatibility.
- **Software:** a CamelFORTH/CP/M player (PT3/YM-style register-dump
  player) and an OSD or build option for the stereo mix. Verification: a
  GHDL/Verilator bench comparing register writes to expected waveform
  samples; no audio hardware in simulation, so the final check is by ear.

### 7. Programmable interval timer / interrupt source (implemented 2026-11-02, hardware test passed)

Requested 2026-11-02 (owner). A real-time interval timer that interrupts the
Z80 every *n* milliseconds: the first real source for `n_INT`, which was tied
inactive. `Components/TIMER/IntervalTimer.vhd`, I/O ports `0xD0`-`0xD7`
(register detail in `HARDWARE.md`). It is separate from the free-running
benchmark timers (`$C0`-`$CF`, item 5) and the DS12887 calendar RTC
(`$70`/`$71`).

Decisions (owner: Z80 interrupt mode 1, RomWBW polls the interrupt sources):

- **Mode 1, polled.** `INT` is a level; the handler at `0038h` reads STATUS
  (INTREQ) to see whether this timer is the source. Mode 0 also works
  (the acknowledge read floats to `FFh` = `RST 38h`); mode 2 and a vector
  register are not provided.
- **Registers:** INTERVAL (16 bits, ms, two ports); CONTROL (levels: RUN, IE,
  AUTO) and COMMAND (strobes: RESET, ACK, CLROVF) on separate ports so an
  acknowledge never has to restate the levels; STATUS (EXPIRED, OVERFLOW,
  RUNNING, INTREQ, IE, AUTO) read from either port. EXPIRED clears with ACK,
  which releases `INT`; OVERFLOW (a second expiry before ACK) clears with
  CLROVF.
- **Exact timing:** counted from the 50 MHz `clk` (`n * 50000` clocks per
  expiry, no drift when periodic), independent of CPU speed and waits.
- **Reset:** a Z80 reset clears the timer; the SSP monitor-only reset is not
  involved. The existing single-step mask `n_INT_ssp` gates the line; the
  timer keeps counting while masked.

Hardware (owner, 2026-11-02): section 6 of `testing/timertest.asm` passes on
the board. It times the timer against the BenchTimer microsecond counter
(periodic, one-shot, 16-bit interval, RESET, stop, OVERFLOW) and checks
interrupt modes 0 and 1, IE as a mask and the `HALT` wake.

Verified in simulation: `sim/run_interval_timer.sh` (unit bench, exact
periods, ACK before/with/after an expiry, mutants killed) and
`sim/run_itimer_z80.sh` (a Z80 program in modes 0 and 1 through the real
`MicrocomputerZ80CPM` fabric: wake from `HALT`, interrupts held while `DI`,
OVERFLOW, one-shot, IE as a mask).

Extension (owner request, 2026-11-28): a 32-bit **TICK** counter at `0xD4`
(window widened to `0xD0`-`0xD7`; `0xD5`-`0xD7` reserved, read 0). It counts
elapsed interval ticks: one increment per expiry independent of IE and ACK;
zeroed by any write to INTERVAL -- same value included -- and by a Z80
reset; a write to `0xD4` latches it and reads of `0xD4` then return the
latched bytes LSB-first through a wrapping byte pointer. No rollover flag.
Simulation: both lanes above extended (unit bench + tick sweep, fabric lane
codes 12/13) and `testing/timertest.asm` gained test 6i; not yet run on
hardware.

Remaining:
- Full build timing report.
- Wire the ACIA interrupt outputs (`n_int1`, `n_int2`) into `n_INT` (an AND
  with `n_int_itimer`) once RomWBW's ACIA driver is checked against it. They are
  still unconnected.
- RomWBW HBIOS: use the timer as the system tick (platform driver work).

---

## Reading the capacity of both storage devices (2026-12-22)

`sd_controller` could not tell software how big the card is, so RomWBW assumed
32 GB and `MKPART` could not check for room. Both devices now take control
command `$02` and return their size in 512-byte blocks, four bytes, least
significant first. The SD controller reads the card's CSD (CMD9) and decodes
it. A block count was chosen over the raw CSD because an SDHC-style CSD counts
in units of 1024 blocks and cannot describe a 2880-block floppy image.

The SD controller also stopped waiting forever: a rejected command, or a card
silent for 1 s after initialisation, sets STATUS bit 2, and silence restarts
the card's initialisation. Failed writes were still not detected; see the next
section.

Users: CamelFORTH `SDSIZE` (new) and `IMGSIZE` (`NOSIZE` removed), RomWBW
`mrz80sd.asm` (size registers and `MRZ80SD1BLKS` remain for older cores),
`testing/sdcardtest.asm` (T2, T8), `testing/blockdevtest.asm` (T2).

Verified in simulation (`sim/run_sd_controller.sh`, `sim/run_blockdev.sh`,
`sim/run_blockdev_prog.sh`) and emulation.

Hardware (owner): `sdcardtest` read a 32 GB SDHC card's capacity as 62333952
blocks and read its last block; all read and write tests passed. T8 also
showed the read of the block after the last one completing as if it had
worked. The likely cause is that the card accepted the command and sent an
error token, whose first 0 bit the controller took for the start of the data.
The controller now tells the two tokens apart by the position of that bit in
its byte, and reports the error. On the board that confirmed the error token,
but the read after it failed: the controller stopped the clock on the token's
first bit and sent the next command at once. It now gives the card a block's
worth of clocks after any refused command or error token before reporting the
error, which is what the card had received when the token was taken for data
(hardware, owner: `sdcardtest` passes, and block 0 reads back after the error).

RomWBW with the new driver also runs on the board (owner): it reports the card
as `0x03B72400` blocks (30436 MB) and boots CP/M from a slice on the card and
from the mounted image. CamelFORTH's `SDSIZE` and `MKPART` room check work.

---

## Failed SD card writes are reported (2026-12-22)

`sd_controller` ignored the card's data response, so a block the card refused
or could not program looked written. It now checks the response, waits until
MISO has been high for a whole byte after the busy signal, and reads the card
status (CMD13), the only place where a programming or write-protect error
appears. Any of these errors sets STATUS bit 2, after the same recovery clocks
as other errors. The card keeps errors until its status is read, so every write
starts with a CMD13 whose answer is discarded; without it, an earlier read past
the end of the card would make the next good write look failed.

Software: CamelFORTH's `IMGSEC!` and `SDSEC!` returned success as soon as the
last byte was sent; they now wait for the result. RomWBW's `mrz80sd.asm`
already waited, and now returns an I/O error rather than a range error.
`cbios128.asm`, the BIOS of the classic CP/M, compares STATUS with exactly
`$80`, so any error makes it wait forever.

Tests: `sim/run_sd_controller.sh` (failing writes of each kind, late busy
signal), `forth/storage/test/check.py` (failed writes in CamelFORTH).

Hardware (owner, 2026-12-22): `sdcardtest` passes, a CP/M file copy to the card
works, and CamelFORTH writes blocks to the card that read back after a restart.
A write just past the end of the card is reported as failed, and the next good
write works. A card that fails while programming a block was only simulated.

---

## The OSD menu in three pages (2026-12-22)

The menu had grown to 27 lines; the OSD shows 15 and the Exit line. It is now a main
page (files and disk images, Reset) with the pages **SSP Monitor** and **Settings**
(`P1` and `P2` in `CONF_STR`). Every item keeps its status bits and file index, so saved
settings, remembered files and the `.mgl` launchers are unaffected. Labels that did not
fit in 28 characters are shorter: Baud Rate, ESP Link, Panel Profile, Panel Lamps, Serial
Escape, and SSP Enable for the old SSP Monitor switch.

*Reset after Mount* is gone (owner: unused). `status[15]` is ignored, and may still be
set in saved settings. The reset stretch it shared with the SSP's RESET SYSTEM remains,
renamed `ssp_sys_reset`. The line about the CPU being held in reset was always shown; it
is now *Load a Boot ROM to start*, hidden through `status_menumask[0]` once a boot image
is loaded.

The first version had the file items *Front Panel Profiles*, *SSP Monitor ROM* and *SSP
Source File* on the pages, and on the board the launchers no longer started the machine
(owner). MiSTer releases before 20261203 look for a launcher's items on the main page
only. For one they do not find they use the first menu item, so `profile.fpp` and then
`mrz80-ssp.mrz` were loaded, and remembered, as the boot ROM. All file items are now on
the main page, and `sim/check_osd.py` (`make -C sim osd-check`) requires it.

The corrected core works on the board (owner, 2026-12-22).

---

## Standalone CamelFORTH asks for its console (2026-12-23)

The bare-metal kernel used the serial port only. It now prints its start-up messages
on the serial port and the video terminal, and the first to send a space or a carriage
return becomes the console; after ten seconds without an answer the serial port does
(owner). The other device is told which was chosen. The sign-on banner appears only on
the console. New word `CONSOLE` changes over later; `COLD` keeps the console and `bye`
asks again.

A start-up message waits at most 100 ms for a device to take a character. After that the
device gets no more messages, though a key on it still counts. Otherwise a serial port
with RTS/CTS on and nothing connected would stop the start.

`EMIT` tested `TXDONE OR nCTS` and so overwrote characters while the host held CTS off.
It now tests `TXDONE`, which already includes flow control. `HARDWARE.md` said nCTS was
tied low; it follows the CTS input when flow control is on. `ACCEPT` takes `7F` as
Backspace as well as `08`, on every platform.

Tests: `forth/console_check.py` (z80sim, which now models input on the video terminal),
`sim/run_forth.sh` (T80 under GHDL, answering the question on the serial port). That
bench's line `B4` needed 54 to 59 million clocks and the bench stops at 40 million, so
its last two lines never finished; `B4` now loops 30,000 times instead of 300,000.

---

## CamelFORTH in the RomWBW ROM (2026-12-23)

`F` in RomWBW's boot loader started the old CamelForth that RomWBW ships: no blocks, no
disks. The MrZ80 ROMs now start a build of our kernel that uses HBIOS
(`forth/plat-hbios.azm`), with a library on the ROM disk.

- A 1 MB ROM was considered for the library and rejected (owner): it moves the RAM banks
  and gains nothing the RAM disk does not already give. The essential words fit in the
  384 KB ROM disk as text without comments, once `FDU.COM` and `FLASH.COM` are left out.
- The kernel did not fit RomWBW's slot in ROM bank 2, whose layout is shared by all
  platforms, so it has a new one at the end of bank 3. ROMs of other platforms stay
  byte-identical (checked with `RCZ80_std.rom`).
- The kernel reads the CP/M directory of the ROM disk only to find where `FORTH.LIB`
  starts, and relies on the file being in one piece. The build puts it last and checks.
- The RAM disk is the one device not reached through HBIOS, which cannot address it.

Tests: `tools/wbwsim.py`, new, boots the real ROM in the Z-80 emulator with the MMU and
interrupts; `forth/romwbw/wbw_check.py` runs eight groups on it, among them the storage
scenario, which must match the bare-metal kernel.

It works on the board (owner, 2026-12-23).

---

## Groundwork for a faster Z-80 (2026-12-23)

An analysis of what limits the CPU (`REQUIREMENTS.md` item 14) found four things to
put right before the clock is raised. The CPU still runs at 10 MHz.

- **Serial ACIA** (`bufferedUART.vhd`). Its registers were clocked by the CPU strobes and
  by the divided baud clock, none of them constrained, and its master reset was decoded
  from the data bus without a clock. The bus changes together with the write strobe, so a
  control write of another value could reset the UART for a moment. Everything now runs on
  the system clock, with RXD and CTS through synchronisers.
  A second fault went with it: a master reset after an odd number of characters sent the
  last one again, because the reset cleared only one of the two "character waiting" flags.
- **SD card controller** (`sd_controller.vhd`). The address, data and command registers
  were clocked by the strobes too. They are sampled by the system clock now. Writes act
  at the start of the strobe, reads are acknowledged at its end.
- **Clock divider.** It is the constant `CPU_DIV` in `MicrocomputerZ80CPM.vhd`, and
  `MrZ80.sdc` reads the constant from that file for its multicycle constraints. They used
  to say 5 whatever the divider was, so a faster CPU would have passed timing analysis on
  paths that were too slow. Without the constant no path is relaxed.
- **SDRAM model** (`sim/sdram_cdc_fake.vhd`). It carried out every write twice, which does
  not matter at 10 MHz but gives false errors above it. It follows `sdram2.sv` state for
  state now. Only the simulation was wrong.

This closes the follow-up of the T80 clock enable, step 1, about strobe-clocked processes.

Tests: `make -C sim terminal` now drives the serial ACIA over its serial line: transmit
with CTS, receive with RTS and a full buffer, a character arriving during a read, control
writes in the middle of characters with the data bus settling 1 ns after the strobe, and
master reset. The old UART fails 19 of these checks, the new one none.
`sim/sim_unused_io.asm` still expected ports `A8`-`AF` to be unused, and so
`sim/run_perf.sh` had failed since the title line's indicators were added.

Full build: timing met at all corners (system clock setup slack 1.2 ns, HDMI 0.1 ns, both
at -40 C). TimeQuest reports no unconstrained clocks any more; there were two. In
simulation a Z-80 program sent and received characters through the looped-back serial
port at 10, 16.7 and 25 MHz.

On the board everything works as before, the serial console and SD card access from
RomWBW included (owner, 2026-12-23). RTS/CTS flow control could not be tried there.

---

## CPU speed option (2026-12-24)

The OSD's Settings page has **CPU Speed**: 10 (default), 16.7 or 25 MHz (status bits 33:32,
`CONF_STR` letter `o`). It may be changed while a program runs.

The divider in `MicrocomputerZ80CPM.vhd` decides the length of each T-state while it runs,
5, 3 or 2 clocks. Two decisions:

- **I/O strobes stay 5 clocks long.** The T-state with the strobe is stretched, rather than
  wait states added, so the devices see what they saw before. Without it the test program
  gets wrong data at 25 MHz.
- **The SSP works at 10 MHz.** While the CPU is parked, steps, loads its registers or starts
  through the reset vector, and while a data breakpoint is armed (owner: slow down rather
  than give up data breakpoints), every T-state is 5 clocks. At 25 MHz a data breakpoint has
  no clock to spare in `sim/tb_bp.vhd`; with 3 clocks more delay it stops one instruction
  late at 16.7 MHz, too. Execute breakpoints need no slowdown: the CPU spins on an injected
  `JR $` until it is parked.

`MrZ80.sdc` now takes the smallest divider, `CPU_DIV_MIN` = 2, for its multicycle constraints.

In simulation programs in SDRAM run 1.3 times as fast at 16.7 MHz and 1.5 times at 25 MHz
(`sdram_perf`, `sdram_stress`).

Tests: `make -C sim cpu-speed`, new, on the whole machine: the length of every T-state and
I/O strobe, random speed changes during SDRAM, I/O and interrupt traffic, the SSP cases above.
`run_integ_core.sh` also runs with 25 MHz selected.

The MMU's direct-access port (`$B8`-`$BC`) needed no change. Its strobe is an I/O strobe, so
it keeps its length, and the dead times of the SDRAM state machine are counted in `clk_sys`
cycles, not T-states. `make -C sim direct-port`, new, runs bursts, reads of a byte just
written, pointer carries and block RAM accesses through the port at all three speeds, from
block RAM and from SDRAM. The INIR race test (`sim/run.sh`) has no mismatches at 16.7 and
25 MHz either.

FPGA timing: at 25 MHz the paths inside the CPU, through memory decoding and back, have 40 ns
and need about 17. The first build missed one hold check in the framework's HDMI clock by
0.007 ns at -40 C, which has nothing to do with the CPU; so the placement seed is 3 now.

**Confirmed on the board (owner, 2026-12-24):** `sdramstress` without errors at various
speeds, on the serial port and the video terminal; RomWBW; speed changes while sound plays;
in the SSP monitor single-stepping, execute, read and write breakpoints; at 25 MHz, RomWBW
file copies from and to the same SD card with write verification.

---

## SDRAM cache (2026-12-24)

At 25 MHz a read from SDRAM cost three or four wait states, 38 % of all T-states. An 8 KB
cache (`Components/CACHE/sdram_cache.vhd`; behaviour in `HARDWARE.md`, "SDRAM cache") now
answers most of them. In simulation, against 10 MHz (T-states are the same up to 1 %):

| Program in SDRAM | 25 MHz, no cache | 25 MHz, cache |
|---|---|---|
| `sdram_perf` | 1.56x | 2.49x |
| `sdram_stress` | 1.48x | 2.47x |

These are small programs; larger ones miss more often.

- **Lines of 4 bytes cost nothing.** The controller always read a burst of two words and the
  adapter in `MrZ80.sv` kept one byte. It keeps all four now (`ram_line`).
- **The SDRAM state machine has two halves,** the request to the controller and the CPU's
  access, so that hits go on while a posted write is under way.
- **Coherence.** The CPU and the SSP's bus engine go through the state machine and update the
  cache. Everything else writes only while the CPU is parked or in reset, so the whole cache
  is cleared afterwards instead of following addresses.
- **At 10 MHz it is off** and reads start in T1 as before; the T-state counts of the test
  programs are unchanged. A look-up first would make some misses one wait state longer.

Tests: `make -C sim sdram-cache` (the storage against a reference memory) and `cache-sys`: a
program whose data, code and stack compete for lines runs while the bench changes the speed and
writes to its data as the SSP and an OSD file do; `sim/sdram_checker.vhd` compares every byte the
CPU reads. It finds the faults planted to test it: no update on a write, no clearing after SSP or
OSD writes. `tb_sdram_perf` has the same checker. The SDRAM model grew from 64 KB to 1 MB, so
that addresses with different tags are different bytes.

FPGA: 11 more block RAMs (457 of 553); all timing checks met, worst slack 0.089 ns. Not
simulated: the second word of the burst as the real controller and SDRAM deliver it
(`sim/sdram_cdc_fake.vhd` models it one `clk_ram` cycle after the first).

**Confirmed on the board (owner, 2026-12-24):** `sdramstress`, 674 passes without an error,
switching between the three speeds. Time of a pass:

| CPU speed | block RAM | SDRAM |
|---|---|---|
| 10 MHz | 303.9 ms | 306.0 ms |
| 16.7 MHz | 182.5 ms (1.67x) | 185.9 ms (1.65x) |
| 25 MHz | 121.8 ms (2.49x) | 126.2 ms (2.42x) |

---

## CPU speed port (2026-12-24)

Port `$D8` lets software read and select the CPU speed (`HARDWARE.md`, "CPU speed"). The
latest choice of the OSD and the software counts. It was put in before HBIOS support, which is
to use it (`REQUIREMENTS.md`, item 14).

- `MZINFO SPEED` shows and selects the speed; `MZINFO SYS` adds the real speed to what HBIOS
  believes.
- CamelFORTH: block 128 has `CPU!`, `CPU@`, `.CPU`; blocks 129-131 have `LIFE3`, the Life
  benchmark at the three speeds. Blocks 99-127 stay free for the block system.
- `tools/z80sim.py` models the port (time per T-state; no wait states).

Tests: `make -C sim speed-port` measures the real speed with the microsecond timer after each
selection; `utils/test_mzinfo.py`; `bench/life/forth/lifebench_check.py`.

FPGA: all timing checks met with placement seed 4, worst slack 0.021 ns. Seed 3 missed one in the
framework's HDMI clock by 0.148 ns at -40 C.

Found on the way, not changed: on the T80 a taken `DJNZ` takes 11 T-states and a `JR` 10, where a
Z-80 takes 13 and 12.

**Confirmed on the board (owner, 2026-12-24):** `100 LIFE3` with `camelf.bin`, in SDRAM,
milliseconds per generation; the final boards were the same at all speeds:

| Case | 10 MHz | 16.7 MHz | 25 MHz |
|---|---:|---:|---:|
| Dazzler soup | 259.7 | 155.0 (1.68x) | 105.4 (2.46x) |
| Dazzler R-pent | 225.6 | 134.7 (1.68x) | 91.6 (2.46x) |
| Panel soup | 39.0 | 23.3 (1.67x) | 15.9 (2.46x) |
| Panel R-pent | 26.9 | 16.1 (1.67x) | 11.0 (2.45x) |

So the cache holds what this Forth program uses: at 25 MHz it runs at 98 % of the clock ratio.
16.7 MHz gives a little more than the ratio of 1.67 because at 10 MHz, without the cache, reads
sometimes wait for a refresh. `10 LIFE3` gives the same figures at 10 MHz as before the cache
(289.6 / 222.2 / 43.4 / 28.8). `MZINFO SPEED` and `MZINFO SYS` under RomWBW show, select and give
back the speed.

An SSP source file loaded from the OSD twice during the 25 MHz part of `100 LIFE3`: the final
boards were still the same. The two Dazzler cases took 0.162 ms per generation longer, 16 ms in
all for each load; the other times did not change.

An SSP deposit into a variable that a Forth loop was reading and printing at 25 MHz: the loop
printed the new value after `G`, so the cache did not keep the old one.

---

## HBIOS and the CPU speed (2026-12-24)

RomWBW counted on 10 MHz whatever the speed was. Now HBIOS reads port `$D8` on its 50 Hz tick
and keeps the speed it reports, its delay routines and the timeouts of the disk driver right;
`SYSGET`/`SYSSET` `CPUSPD` report and select it (`doc/ROMWBW_PORT.md`, "The CPU speed"). RomWBW's
`CPUSPD.COM` works with it as it is. The serial drivers were not touched.

- Waiting for a missing SD card took 65, 39 and 26 ms at the three speeds in the emulator; now it
  takes the same time at each.
- The new RomWBW version is not expected soon, so this was done before it (owner).
- `tools/wbwsim.py` models the port and runs its clocks by the CPU speed; `wbw_check.py` has a
  test `speed`: start at each speed, changes in the OSD and by calls, delays, timeouts, and a core
  without the port. The old ROM fails it.
- The ROMs of three other platforms (RCZ80, SBC, SCZ180) are the same, byte for byte, with and
  without the changes.

Confirmed on the board (owner, 2026-12-24).

---

## 25 MHz by default (2026-12-24)

**CPU Speed** in the OSD now lists 25, 16.7 and 10 MHz, and `MrZ80.sv` turns the item's number
into the speed the machine takes. A setting that was never saved is 0, hence the order. A
configuration saved with 25 MHz before this now means 10 MHz, and the other way round; it has to
be set and saved once more. Port `$D8`, `MZINFO`, `CPUSPD` and Forth keep their numbers.

FPGA: all timing checks met, worst slack 0.047 ns. Confirmed on the board (owner, 2026-12-24). The user guide and
`doc/custom-forth-instructions.md` now say that their benchmark results were taken at 10 MHz.

---

## Performance counters, cache lamps and scrollback (2026-12-24)

Three additions, on the branch `perf-scrollback`. Confirmed on the board (owner, 2026-12-25).

**Performance counters.** Twelve 64-bit counters at port `$D9` (`PerfCounters.vhd`;
`HARDWARE.md`, "Performance counters"): the four cache events, T-states, instructions, I/O
reads and writes, wait states, 50 MHz clocks, M1 cycles and interrupts. One OUT latches all of
them, one `INIR` reads them. No reset clears them, only a command.

- Interrupt handlers are counted: that is part of what is to be measured (owner).
- "Read miss" means a line was replaced; a write miss replaces nothing, as the cache does not
  allocate on writes.
- The CPU does not count while the SSP has it parked, and an execute breakpoint's injected `JR`
  is left out, so that a measurement made with breakpoints equals one made without.
- The Forth words are one source for CamelFORTH and the SSP monitor (`forth/perf/`).
  `PERF-DELTA` fetches and subtracts, `PERF-STOP` also prints, `PERF-LAP` collects a series for
  its average and extremes (owner's design).
- A hook cannot print on the serial port: the Z-80 owns that console then. `BP-PERF-STOP` prints
  only on the SSP's own screen, and `BP-PERF-BREAK` stops first and prints after the `BREAK` line.

**Cache lamps.** Positions 300 to 303 of the capture chain: read hit, read miss, write hit,
write miss, 100 ns for each event. After a reset the title line's indicators 11 to 8 show them.

**Scrollback.** 48 lines at 80 columns and 8 at 132 in the Z-80 terminal, 48 in the SSP's screen;
Shift with Page Up, Page Down, Up and Down (`doc/TERMINAL_DESIGN.md` §17). These four
combinations are no longer sent to programs, and `terminfo/mrz80.ti` no longer lists them.

**FPGA:** all timing checks met at the first try with seed 4 as before, worst slack 0.070 ns
(hold), 0.311 ns for the HDMI clock's setup. 24,678 ALMs (59 %) and 476 of 553 RAM blocks (86 %),
up from 23,356 and 457. The counters take 653 ALMs, the scrollback 19 RAM blocks.

Found on the way:

- `T80s.vhd` declared the outputs `MC` and `TS` (machine cycle, T-state) and never drove them, so
  the SSP's `STATUS` fields of that name always read 0. They are driven now; the wait state
  counter needs them.
- In the block library, a hexadecimal byte such as `EB` is a word of the line editor if that is
  loaded, and `EB` blanks a block. Such bytes are written with a leading 0.

Limits to know about:

- 77 RAM blocks are left. The slack changes by tenths of a nanosecond from one placement to the
  next, so a later change to the core may need another seed.
- The Z-80 and the SSP share one set of latches: a hook that reads the counters in the middle of a
  program's `INIR` spoils that reading.
- At a breakpoint the counters stand still but real time does not: the hooks hold the Z-80 for 0.7
  ms (`BP-PERF-START`) and 1.9 ms (`BP-PERF-LAP`) in simulation, and timer ticks due meanwhile come
  afterwards.
- The monitor built into the core does not have the new words; `mrz80-ssp.mrz` does.

Checked on the board, all passed (owner, 2026-12-25):

1. Title line: at 25 MHz the four lamps left of the byte at `$FF` glow, read hits brightest; at 10
   MHz they are dark.
2. CamelFORTH: `0 LOAD 1 LOAD blocks perf`, then `: T PERF-START 1000 0 DO I DROP LOOP PERF-STOP ;`
   and `T`. The 50 MHz clocks are twice the T-states at 25 MHz and five times at 10 MHz, or a
   little more, as I/O keeps its timing.
3. The same from the RomWBW ROM (`F`, then `perf`). The ROM is rebuilt.
4. SSP monitor: hooks `BP-PERF-START` and `BP-PERF-LAP` on a loop, then `F` and `.PERF-LAPS`; and
   `BP-PERF-BREAK`.
5. Scrollback under CP/M: list a long file, Shift-Page Up and Down, Shift-Up and Down, any other
   key; the same at 132 columns, while text is still coming, and on the SSP's own screen.
6. An editor under CP/M and one that uses the second screen (`TERM=mrz80`): nothing changed.

Tests: `make -C sim perf-count perf-words`, `sim/ssp/p1a_smoke.sh` Parts S and T,
`vt220` (scrollback in directed and random streams and in pictures), `indicators`.

## CamelFORTH: INIT, text that ends like CP/M's, unit names (2026-12-25)

Asked for by the owner after reading `doc/FORTH-STORAGE.md`, which has been rewritten for
readers who know no Forth.

- **Text ends at a NUL or a Ctrl-Z on every platform**, in the shared loader. `LOAD-UNTIL` and
  `LIST-UNTIL` are gone: nothing used them, and a CP/M file had to be loaded with `26 LOAD-UNTIL`.
  There is no constant for the platform: such a file can be on any disk and has to load the same
  way everywhere. `forthdisk.py put --text` and `mkforthlib.py` cut a file at its Ctrl-Z.
- **`INIT` loads the whole block library**, not just blocks 0 and 1. It says so if the library is
  loaded already or is not there, and the sign-on says to type it. `0 LOAD 1 LOAD blocks` still
  works. The SSP monitor has no such word: `init` is what Mecrisp runs at the start.
- **`screen`, `see`, `disasm`, `editor` and `perf`** load from unit 0 whatever the current volume
  is (`LIB-THRU`), as in the RomWBW version. On another volume they used to load blank blocks and
  say `done`.
- **`.UNITS` names the units.** The names are in each platform file (`DEVNAME`). `DEVICES` is as it
  was, so a new kernel works with an older block library; an older kernel does not work with the
  new library, which needs `DEVNAME`.
- The guides told CP/M users to type `CAMEL80CPM`. That name is too long for CP/M, and `cpmcp`
  makes `CAMEL80C` of it, without `.COM`. They now say to copy it as `CAMEL80.COM`.

Tests: `forth/storage/test/init_check.py` (new), `check.py`, `lib_check.py`,
`forth/romwbw/wbw_check.py`, `sim/ssp/loader_test.py`, p1a smoke parts O to Q. The core is
unchanged; the kernels, `forth.ram`, `mrz80-ssp.mrz` and the RomWBW ROMs are new.

Works on the board in the standalone kernel (owner, 2026-12-25): `INIT` once and again, the names in
`.UNITS`, `see` loaded from another volume, and text that ends at a Ctrl-Z.

## CamelFORTH: no blocks on a disk that is not mounted (2026-12-25)

With the current volume on a disk, mounting another image and typing `1 MOUNT` left that
volume selected even if `MOUNT` found no Forth partition. The unit's first sector was then 0,
so `BUFFER ... UPDATE FLUSH` wrote into the new disk: on a RomWBW image, into its CP/M
partition. `VOL-BLOCKS` is now 0 for a volume that is not there, and `BLOCK`, `BUFFER` and
the loader say `NO SUCH VOLUME`. A disk that is exchanged without a `MOUNT` is still not
noticed, and `MOUNT` writes pending changes before it reads the disk; the guides give the
safe order. `doc/FORTH-STORAGE.md` also describes every unit, slice and volume word in one place.

Tests: `forth/storage/test/check.py` (new lines in the shared scenario, and an image that is
exchanged), `init_check.py`, `lib_check.py`, `forth/romwbw/wbw_check.py`. `forth.ram`,
`FORTH.LIB` and the RomWBW ROMs are new; the kernels are unchanged.

Works on the board in the standalone kernel (owner, 2026-12-25): with a RomWBW image mounted in place
of `forth.img`, `1 MOUNT` says `NO FORTH PARTITION` and `5 BUFFER` says `NO SUCH VOLUME`; with
`forth.img` back, the block written before is still there.

## Output latches at $F8 to $FE (2026-12-25)

Asked for by the owner: seven more output latches like the one at `$FF`, and all eight at the end
of the capture chain, with the earlier part of the chain unchanged.

- Writes to `$F8`-`$FF` set `fpLatches(0)` to `(7)`; `fpLatch` is the one at `$FF`. Reads of these
  ports are the sense switches, as before, so the latches cannot be read back.
- New segment `fpChainLatches` at positions 304-367, `$F8` first, bit 7 of each first. The second
  copy of `$FF` at 284-291 is gone and those positions read 0, so `$FF` is at 0-7 and 360-367.
  `CHAIN_BITS` stays 384 with 16 left at the end; no shipped profile showed 284-291. The planned
  SSP export needs a longer chain.
- `make -C sim indicators` writes a different value to each latch, reads the whole chain back from
  its serial output and checks the ports' reads and the neighboring port numbers.

FPGA: all timing checks met with placement seed 5, worst setup slack 0.483 ns. Seed 4 missed one in
the HDMI clock by 0.013 ns. Not yet run on the board.

## RomWBW v3.7.0-dev.28 (2026-12-26)

The RomWBW fork moved from upstream `bbe7fd84` (dev.15 plus 13 commits) to the tag
`v3.7.0-dev.28`, by a merge on its branch `MrZ80`; the tag `mrz80-before-dev28` (local) marks the
state before. Upstream reserved platform ID 29 for this port.

- Upstream changed the interface of the disk drivers: a standard data block for each device, which
  begins with the address of the driver's function table, and HBIOS status codes in it.
  `mrz80sd.asm` merged without a conflict but would not have worked; it is converted. `itim.asm`
  needed only its module header and two renamed routines.
- `ASSIGN`, `DEVLIST` and CBIOS now ask HBIOS for device names, so our entries in their tables are gone.
- `Build.sh` is replaced by a makefile. `make romwbw` uses it, and now builds `hd1k_combo.img` too.
- HBIOS reports each failed disk access on the console, as for all its disk drivers. New for ours.
- The boot loader's prompt asks HBIOS for the type of each console all the time; `tools/wbwsim.py`
  counts that as waiting for input.

Tests, all in the emulator: `forth/romwbw/wbw_check.py`; CP/M 2.2, CP/M 3, ZPM3, ZSDOS and the MrZ80
slice start from the new `hd1k_all.img`, on the image device or the SD card; files copied with `PIP`
under CP/M 2.2, CP/M 3 and ZPM3 are right when read back on the host; disk images of the old version start with
the new ROM. The ROMs of RCZ80, SBC and SCZ180 (SC126) are the same, byte for byte, as upstream's.

Confirmed on the board (owner, 2026-12-26).

## Serial input: polled ACIAs and a deeper UART buffer (2026-12-26)

With the RomWBW ROM, `RZ` failed at 115200 baud at any CPU speed, and text pasted at the CamelFORTH
prompt was damaged. The ACIA driver took each character by interrupt into a ring of 32 and discarded
the rest, while the UART's own buffer stayed empty.

- RomWBW fork: `ACIAINTS` is FALSE for the MrZ80, and the polled driver has its own block read.
- Core: `RX_BUFFER_SIZE` is 4096, it was 128. For pasted text, which Forth takes in more slowly than
  even 9600 baud: what counts is that all of it fits.
- RTS/CTS is not available in the owner's setup. The sender must then wait while `RZ` writes to the
  disk: `sz -l 1024`.

Measured in the emulator with a timed model of the UART: 60 KB received by `RZ` at 115200 baud
without flow control, 10 ms for each disk sector, the sender waiting for an answer after every 1,024
bytes; characters per second. The peer was a small ZModem program, not the real `sz`.

| Driver | UART buffer | 10 MHz | 25 MHz |
|---|---|---|---|
| interrupts, ring of 32, as before | 127 | not run | fails (disk 2 ms) |
| the same, but it leaves in the UART what does not fit | 127 | fails | 7,445 |
| the same | 4,095 | 4,437 | not run |
| ring of 128 with high and low marks, own block read | 127 | fails | 7,526 |
| the same | 4,095 | 5,755 | not run |
| polled, common block read | 127 | fails | 7,530 |
| **polled, own block read** | 127 | 6,839 | 7,529 |
| the same | 4,095 | 6,839 | not run |

A block write of our own made `SZ` slower at 10 MHz: it finds the transmitter busy sooner, so each call
sends less. 1,525 pasted characters are complete with a buffer of 4,095, damaged with 1,023.

Tests: `forth/romwbw/wbw_check.py`; upstream's `CIOBLK` with a loopback; `make -C sim terminal`, which
now also fills and empties the UART's buffer at the size the machine has (`sim/tb_uart_depth.vhd`).

FPGA: all timing checks met with placement seed 5, worst setup slack 0.497 ns; 479 of 553 memory
blocks, 3 more than before. Confirmed on the board, 2026-12-28: "Two serial ports", below.

## Two serial ports, three ACIAs (2026-12-27)

The HPS port (the MiSTer's Linux) and the user port used to share one ACIA at `$82`, and the OSD chose
the pins. Now each has an ACIA of its own, always present. The OSD item (**Serial Port**, now **Serial at $82**, same status bit and
meaning, so saved settings stay right) exchanges the chip selects `$82` and `$84`. RomWBW has the new one as unit 2.

- **Buffers stay with the pins.** The user port keeps 4,096 characters, because RTS/CTS is not available in the
  owner's setup. The HPS port has 1,024. It was to have 16, as Linux buffers and obeys RTS, but
  Quartus gave the 16 a memory block of their own, and 1,024 fill the same block. So a paste of some 1,000 characters survives without `crtscts`.
- **RTS to Linux is always driven.** Until now it was held off with **Flow Control** at None, so `crtscts` would have stopped
  the port for good. `screen` clears `crtscts` when it opens a port, whatever `stty` set before; `screen /dev/ttyS1 115200,crtscts` keeps it.
- **RTS stays on while the monitor reads the line.** Otherwise 128 characters waiting for a hung program would keep the operator
  from typing at the monitor.
- **CTS from Linux** counts only while a program has the device open (DTR), so that a port without a listener does not
  block the program, nor hide the ACIA from RomWBW's detection.
- **`rtl/serial_route.v`** has the routing that was spread over `MrZ80.sv`, so that it can be tested.
- **Both ports have the same baud rate.** A second OSD item and divider would change that.
- RomWBW fork: `acia.asm` takes `ACIACNT` 1 to 4. Nothing else had a limit in the way (`doc/ROMWBW_PORT.md`, "Three ACIAs").
- The documents named `/dev/ttyS0` as the device in Linux. MiSTer's documents say `/dev/ttyS1`; corrected, and confirmed on the board.

Tests: `make -C sim serial-ports` (a Z-80 program serves both ports by interrupt while the swap changes; CTS, RTS and
each buffer's own depth; every combination of the routing's inputs; four deliberate errors in the core are all
found), `make -C sim terminal` (both buffer sizes), `forth/romwbw/wbw_check.py` (three units, each as the console, output and input through HBIOS, a core with two). In
the emulator, CP/M 2.2 sends a file to `UP1:` and CP/M 3 takes `DEVICE AUX:=COM2`. The ROMs of RCZ80, RC2014, MECB and EZZ80 are the same, byte for
byte, with and without the change, and so is one of our own with two chips and interrupts; one with four chips and interrupts boots
and takes input.

FPGA: 24,937 ALMs (60 %) and 512 of 553 memory blocks; before, 24,781 and 511. Timing is met: worst setup slack 0.224 ns, hold 0.041 ns.
Confirmed on the board (owner, 2026-12-27 and 28), with the RomWBW ROM, all at 115200 baud:

- RomWBW finds three ACIAs, and each port takes the console: the loader wants the space bar twice in a row. **Serial at $82** can
  change while a CP/M prompt waits. `PIP PUN:=` with `UP1:` sends a file to the second port.
- HPS port, to the prompt of CamelFORTH: 6,000 characters (`testing/pastecheck.fth`, which adds up numbers so that a lost character shows) are
  complete with `crtscts` and damaged without it. `RZ` and `SZ` return 120 KB of random bytes unchanged.
- HPS port, **Flow Control** = RTS/CTS: a boot with no listener does not hang, and 24,000 characters are complete when Linux begins to
  read them after 20 seconds.
- User port without flow control: 3,900 characters pasted at once (`testing/pastecheck4k.fth`) are complete. `RZ` and `SZ` return
  120 KB of random bytes unchanged, with `sz -l 1024` on the PC. With the USB end of
  the adapter unplugged, the port is found and the boot is as fast as before. The lamps on the same connector are not disturbed by its output.
- Monitor: `^]` works on the port at `$82` for both settings, and is an ordinary character on the other. **Enter SSP Monitor** works on
  the HPS port when a program has stopped reading and Linux holds back what is typed.
- Two settings that look like faults. **Flow Control** = RTS/CTS with a cable that has no CTS wire: RomWBW does not list the User port.
  **Serial Escape** = On during a file transfer: the first `^]` in the file stops the Z80 in the monitor.

The MrZ80 utilities disk has `RZ` and `SZ` too, in user area 15 (RomWBW fork, `hd_mrz80.txt`); its file list was older than they are.

## Bitmap graphics page, MZSHOW and GFXDEMO (2026-12-28)

A picture of 320x200 or 320x180 pixels with 256 colors in place of the terminal, at ports `$DC`-`$DE`. It is in the
64 KB on-chip RAM, which got a second port to read it from; the Dazzler keeps its own 2 KB. Design, alternatives and
measurements: `doc/GRAPHICS_DESIGN.md`. Programming: `doc/GRAPHICS.md`.

- `testing/gfxdemo.azm`: test pictures and scrolling, one source for a boot image and a CP/M program.
- `utils/mzshow.asm`: shows PNG files, with four MrZ80 pictures drawn by the scripts in `utils/splash/`.
- `MZINFO DZOFF` turns the bitmap off as well as the Dazzler. MZINFO is now version 1.1; it had said 1.0 since the first
  one, so that an old copy on a disk image could not be told from a new one. The rule for it is in `AGENTS.md`.
- All three programs and the pictures are on the MrZ80 utilities disk (RomWBW fork, `hd_mrz80.txt`).

Tests: `make -C sim bitmap`, `make -C sim vt220`, `testing/test_gfxdemo.py`, `utils/test_mzshow.py`.

FPGA: 24,933 ALMs and 512 of 553 memory blocks, none more than before. Timing is met: worst HDMI setup slack 0.240 ns, smallest
slack of any kind 0.070 ns. Confirmed on the board (owner, 2026-12-28): `gfxdemo` as a boot image and from CP/M, `MZSHOW`
from CP/M, **Enter SSP Monitor** over a picture, and `MZINFO DZOFF` with a picture left on (`O DC 80` in the monitor).

## GLIFE: Life in color on the bitmap graphics page (2026-12-28)

Blocks 144-151 of the CamelFORTH library, beside the Dazzler's `LIFE!`, which is unchanged: `4000 1234 GLIFE!`. 160x100 cells of
2x2 pixels; green for a birth, gray for a cell that lives on, red for one generation after a death.

- **Machine code for the inner loops**, about 290 bytes in three words (`forth/life/glife.azm`), the rest in Forth.
- **The same three words in Forth**, 16 cells at a time, in blocks 152-156, to compare: `FLIFE!`, and `GCOMPARE`, which times both.
  In the emulator, first generations of 4,000 cells: 8.6 times as long as the machine code with `camelf`, 12.8 with `camel80`.
- **One board, with the previous generation beside each byte**, gives the colors and tells which bytes to draw again.
- **The picture is written through the MMU's direct-access port**, so the program may be anywhere in memory and no frame is
  remapped.

In the emulator, without memory wait states: about 200 ms a generation at 25 MHz at the start of `4000 1234`, 100 ms after 100
to 300 generations. Tests: `forth/life/glife_check.py`, board and picture after every generation, on both bootable kernels; tried in
the emulator with the CP/M version and in the RomWBW ROM with its timer interrupt. Confirmed on the board (owner, 2026-12-28).

## CamelFORTH for RomWBW and CP/M with the custom instructions (2026-12-28)

Until now only the bare-metal `camelf.bin` used them. The one in the RomWBW ROM (`camel80wbw.bin`) does now, and so does the new
`camelf.com` for CP/M, which is on the MrZ80 utilities disk with `FORTH.BLK` and replaces `camel80cpm.com` in `dist/`. The sign-on
says "custom instructions". `camel80cpm.com` is still built, for other machines.

RomWBW interrupts Forth, which bare metal does not, and no test had covered that. New: `sim/run_custint.sh`, threaded code on the T80
with interrupts at every point, IM 1 and IM 2, with and without wait states: over 10,000 interrupts, each custom instruction the
last one before more than 100 of them in every run, all results right. `tools/wbwsim.py` and `bench/life/cpmsim.py` carry out the
instructions. Confirmed on the board (owner, 2026-12-28).

## CamelFORTH: MrZ80 words in every version, HBIOS calls, PLATFORM (2026-12-28)

All versions were built for the MrZ80, but its hardware words were in the bare-metal platform file only: `27 LOAD` and `50 63 THRU`
failed under CP/M for want of `MS@` and `US@`. They are now in `forth/mrz80.azm`, in every version, and `-D MRZ80=0` leaves them
out for a port to another machine.

- **Renamed:** `RD>MEM` and `MEM>RD` are `PHYS>MEM` and `MEM>PHYS`; they reach all physical memory, not only the RAM disk.
- **Removed:** `RD-BASE`, `B/BLK`, `MMU-PTR` and `MMU-DAT`, which nothing used.
- **`PERF-READ`** is a kernel word instead of machine code typed in as hex. RomWBW's `MS@` reads the hardware timer, not HBIOS ticks.
- **CP/M** has the RAM disk as unit 1.
- **`forth/romwbw.azm`**, for CP/M and RomWBW: `SVC`, the name RomWBW's manual gives for HBIOS calls, although its Forth has only
  `API`; both names work here. `HBIOS?` looks for RomWBW's signature first, as CP/M can run without it.
- **Words RomWBW's own Forth adds** are in the shared kernel: `P@` `P!` `D+` `D.` `M*/` `2>R` `2R>`, and with them `D-` and `UD.`.
- **`PLATFORM`**: 1 bare metal, 2 CP/M, 3 RomWBW, and 4 in the SSP monitor, which shares Forth source; plus 64 with the custom instructions and 128 with the MrZ80's words.
- **One switch for the custom instructions**, `-D CUSTOM=1`, instead of `CUSTNEXT`, `CUSTRSP` and `CUSTCF`, which nothing shipped
  used apart. One error message on a CPU without them. All versions share one sign-on text, made from the switches.
- **Bare metal starts with the console question**: the "Hello world" line and the register dump before it are gone.
- **Fixed:** `camelf.bin` on a CPU without the custom instructions restarted for ever and said nothing. `call platputs` had been
  assembled as `call 0`, because um80 does not see the value of an `EQU` to a label further on when the use comes before it.
- **`make -C forth portable`** builds a CP/M and a RomWBW version without the MrZ80's words and custom instructions. Tried in the
  emulators only.

The new block library needs a new kernel: with an older one, `INIT` stops at `D+?` or `D-?`.

## TMS9918A, sharing the block RAM with the bitmap page (2026-12-29)

A TMS9918A at `$98`/`$99`: `vdp18` (Arnim Läuger) for the picture, with a new CPU interface and raster around it
(`Components/VDP18/tms9918.vhd`). Design and figures: `doc/TMS9918_DESIGN.md`. On the branch `tms9918`. The demo,
the OSD's Off and the bitmap page (`MZSHOW`) are confirmed on the board (owner, 2026-12-29).

- **The device turned on last is shown**, by the enable bits both have (`$DC` bit 7, VDP register 1 bit 6). The first version on the branch
  gave the memory to one device at a time, picked in the OSD; now both work at once and an arbiter shares the RAM's second port.
- **OSD Graphics Device** (`status[35:34]`): Auto, Bitmap, TMS9918A, Off. Off also clears the Dazzler, to get the terminal back.
- **No RomWBW driver**: the machine's own terminal is better than a 40-column one.
- **`vdp18` as it was would have lost bytes**: its CPU interface takes one about every 8 us, and `OTIR` writes one every microsecond.
- **Two errors in its sprites, found by comparing pictures and status with a second renderer:** the fifth-sprite flag was set only when
  the fifth sprite came next in the table, and one line of a magnified sprite at Y = 224 was missing.
- **`InternalRam64K`** can be written through its second port.
- **`MZINFO` 1.2:** `DZOFF` turns the TMS9918A's display off, too.
- **`testing/tmsdemo.azm`**, as a CP/M program and a boot image.
- **CP/M programs are only on the utilities disk now** (`TMSDEMO` and `BNKTEST` are new there), not in `games/MrZ80`, where CP/M cannot reach
  them. `make dist` stops if one gets there again.

FPGA: 25,411 ALMs and 513 of 553 memory blocks; before, 24,933 and 512. Timing is met: worst HDMI setup slack 0.250 ns, smallest
slack of any kind 0.073 ns.

## WASTE NOT, a game for the TMS9918A (2026-12-29)

`testing/wastenot.azm`, as a CP/M program on the utilities disk and as a boot image: a game that plays itself, and a tour of the
four display modes. The display stays on from the first scene to the last, because the terminal shows when it is off: text mode in
black on black hides the loading. The multicolor scene computes 64x48 blocks a frame and takes about 325,000 T-states of the 417,000 in a frame
at 25 MHz. Music and effects on the first YM2149: a player of three channels, called once a frame, with chords as fast arpeggios and
effects that borrow the third channel. The tunes are out of copyright, written down from memory; the tempo in the game follows its speed. At the end
the mixer register gets back what HBIOS had written to it, because the driver does that only once. Confirmed on the board (owner,
2026-12-29): the game works, the tunes sound right, and the multicolor scene moves smoothly.

## Joysticks, a floating point unit, and LUNAR LANDER (2026-12-30)

Tested in simulation and in the emulators. LUNAR LANDER works on the board (owner, 2026-12-31).

- **Joysticks:** the MiSTer's first two controllers as a Cromemco D+7A with two JS-1 consoles, `$18`-`$1C`
  (`Components/JOYSTICK/cromemco_d7a.vhd`), chosen over the MSX's because CP/M software for it exists and it is analog. The consoles'
  loudspeakers are left out. `CONF_STR` has `J` and not `J1`, which would take the keyboard for the joystick.
- **Floating point unit** (`Components/FPP`): the owner's `fpu_port`, IEEE single precision and the North Star FPB-A's decimal arithmetic, behind
  ports `$DA`/`$DB` (`fpp_io.vhd`) and not memory-mapped as on the original. The arithmetic needed no change: 6.7 million operations agree
  with the host's floating point hardware, and Quartus's own netlist with the model for 540,896.
- **The first test program of the unit failed at 25 MHz only, because of its bench:** the machine makes every I/O strobe 5 clocks long at any CPU speed, and
  the bench did not.
- **CamelFORTH:** `fp` (blocks 160-167) and `lander` (blocks 168-215). The game's flight is calculated in single precision from the time the millisecond
  counter shows. The kernels and the RomWBW ROM are unchanged.
- **`tools/gamedev.py`:** models of the TMS9918A, the joysticks, the floating point unit and the first PSG for all three emulators.
- **Two tests counted on these ports being free:** `sim/tb_bitmap.asm` read `$DB` as one with nothing there, now `$E0`, and
  `sim/sim_unused_io.asm` has the new ports in its table.

FPGA: 29,631 ALMs, 513 of 553 memory blocks, 53 DSP blocks; before, 25,411, 513 and 51. Timing is met: smallest slack of any kind 0.053 ns
(hold).

## North Star BASIC and FPBASIC for CP/M (2026-12-31)

`nsbasic/`: release 5.5, from the disk "DOS/BASIC 2.1.1", on a stand-in for North Star DOS (`nsdos.azm`). A North Star disk is a CP/M
file. The FP versions use the floating point unit's ports instead of North Star's board in memory. The programs belong to North Star:
the repository has only what makes them from a copy of the disk. `disasm.py` and `fpbasic.ann` make a commented source of the 8-digit
FPBASIC, which assembles to both copies on the disk byte for byte, and with `PORTS=1` to a version for the ports. That routine did 1,500
operations right on the simulated Z-80 and unit. No version for the boot loader's menu: ROM bank 3 has 2.8 KB free, and it needs 16.
Tried in the emulators only.

**Part of the project since 2027-01-01 (owner),** to preserve it, as North Star Computers no longer exists. `nsbasic/fpbasic.azm`, the
disassembled source of the 8-digit FPBASIC, is in the repository, and `FPBASIC.COM` is assembled from it, so the utilities disk has it
without a copy of North Star's disk. `fpbasic.sha256` has the checksums of both originals, for `make -C nsbasic verify`. The disk image and the
seven other programs are still not in the repository.

**One source for all eight programs (2027-01-01).** `nsbasic/nsbasic.azm`, with `DIGITS` = 8, 10, 12 or 14 and `FPU` = 0 or 1, gives
each program on the disk byte for byte, for `1000h` and for `0000h` (16 checksums, `nsbasic.sha256`). The precisions differ only
in the size of a number, in the constants, and in the polynomials for `EXP`, `LOG` and `SIN`; the software versions have about 750
bytes of decimal arithmetic in place of the routine for the board. Nothing needs the disk image any more. The source is now edited
itself: `disasm.py` and `fpbasic.ann`, which made the one for 8 digits, and the patches in `mknsbasic.py` are gone (last in `2bd665b`).
The image of North Star's system disk, `D01B02.NSI`, is in the repository since 2027-01-01 (owner).
Old and new programs print the same results for the functions, formats and errors in the emulator.

**Files of CP/M (2027-01-01).** The switch `CPMFIL` and `cpmfiles.azm` in place of `nsdos.azm`: `CNSBASIC`, `CNSBAS14`, `CFPBASIC`
and `CFPBAS14`, beside the four with North Star disks. The versions with 10 and 12 digits are not built for CP/M any more (owner): 8 and 14 are
enough to show it. `make verify` still requires all eight originals. A file is found, read and written in blocks of 256 bytes, so only the routines around BASIC's buffers and
`LOAD`, `SAVE`, `NSAVE`, `CREATE`, `DESTROY`, `CAT`, `FILE` and `OPEN` have another version. Data files grow (`EXTEND`), and everything new is
closed when BASIC says `READY`. BASIC begins at `0A00h`: 3 KB more free memory. `SAVE` writes `NAME.$$$` and renames it. `NSCOPY` copies from
North Star disks. Tested under CP/M 2.2, ZSDOS and CP/M 3 in the emulator (`check_cpm.py`), a full and a write protected disk included.

## Tektronix 4014 (2026-12-31 to 2027-01-01)

The video terminal is a Tektronix 4014 with the Enhanced Graphics Module as well (`Components/TEK4014/`), a second screen that `CSI ? 38 h`
switches to. Design, measurements and tests: `doc/TEK4014_DESIGN.md`. Built in six steps, each confirmed on the board (owner).

- **The picture is in the board's DDR3**, 1040 x 780 bytes, one for each dot, through the port every MiSTer core has (`Components/DDR3/ddr3_port.vhd`). It was the
  first use of that memory here, so the first step was a test core. In an hour under load the longest wait for data was 1.9 us,
  and 20 loads of the core in the middle of the traffic did no harm.
- **A byte for a dot holds its age:** a stroke is bright, settles to the stored picture, and a write-through one fades away. The text
  terminal keeps its screen and scrollback meanwhile.
- **GIN mode** with the crosshair, moved by the mouse or the cursor keys, and answers like the original's.
- **OSD:** **Tektronix Speed** (Full, or Original with the times of the real one) and **Erase Flash** (Tube, Explosion, Off).
- **Programs:** `TEKDEMO` on the utilities disk, and the boot images `tektest`, `tekgin`, `tekthru` and `galactica`. Two of the pictures use Monty
  McGraw's ship drawings (CC BY-NC 4.0, credit in `README.md`).

FPGA with all six steps: 31,454 ALMs, 521 of 553 memory blocks.

## The terminal's text in DDR3, and 458 lines of scrollback (2027-01-01)

The characters of the Z-80's terminal, both pages and the scrollback, moved from block RAM to the DDR3 (`Components/VT220/vt_text.vhd`), and the
scrollback grew from 48 lines at 80 columns and 8 at 132 to 458 in both widths. Design and tests: `doc/TERMINAL_DDR3_DESIGN.md`.

- **Each row is read ahead** into a small buffer while the one before it is shown. Writes go through a queue, and insertions work on a copy of the row.
- **One port for both:** `ddr3_port` is in `MrZ80.sv` now, and text comes before the 4014.
- **The SSP monitor's screen stays on the chip**, so that it works if the DDR3 does not.
- **Ctrl-Shift-Page Up and Ctrl-Shift-Page Down** go to the oldest line and to the live screen.
- **`diags/textmem.bin`** shows mistakes of this memory.

Tested on the board (owner, 2027-01-01): RomWBW and `textmem` under load before the long scrollback was added, and then the version
with 458 lines.

FPGA: 31,165 ALMs, 493 of 553 memory blocks; before, 31,454 and 521. Timing is met with placement seed 7: smallest slack of any kind
0.047 ns (hold). Seeds 5 and 6 missed one figure each, by 0.250 ns (HDMI) and 0.039 ns (the 50 MHz clock), both at -40 C.

## TEKDEMO 1.1: gallery, equations and files (2027-01-01)

`TEKDEMO` got three more parts (`testing/tekdemo.asm`, `testing/tekpics.py`; `doc/TEK4014_DESIGN.md` §7.7):

- **Gallery:** the Earth with coastlines from Natural Earth (public domain), a torus knot and a sea shell, with hidden lines removed.
- **Equations:** Maurer roses, the Lorenz attractor and two waves, computed with the floating point unit. Port `$DB` tells whether it is there.
- **Files:** it plays the `.TEK` files of a drive, which hold bytes for a 4014, also as `gnuplot` writes them. Seven are on the utilities disk.

Confirmed on the board under CP/M 2.2 (owner, 2027-01-01). Under Z3PLUS it did not fit: it wanted 4 bytes more than there are.

**1.2:** the battle computer's pictures are files, too (`BATTLE1.TEK` to `BATTLE3.TEK`), and the program is 35 KB instead of 50. Tested in the
emulator under CP/M 2.2, ZSDOS, NZCOM, CP/M 3, ZPM3 and Z3PLUS, and confirmed on the board (owner, 2027-01-01).
