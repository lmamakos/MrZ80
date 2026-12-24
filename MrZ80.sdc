# ============================================================================
# MrZ80.sdc - project-level timing constraints (MultiComp core).
#
# sys/sys_top.sdc (maintained externally, never edit) defines the board/PLL
# clocks and puts every output of the core PLL (emu|pll) in ONE clock group,
# so Quartus analyses the clk_sys <-> clk_ram crossing as if it were
# synchronous. This file adds what the core itself needs. It is read after sys_top.sdc (it is
# listed after sys/sys.qip in MultiComp.qsf), so the PLL clocks exist.
#
# See SDRAM-review-handoff.md sections 5 and 8 (step 5) for the analysis
# behind each constraint.
# ============================================================================

# ---- clocks ----------------------------------------------------------------
# clk_sys = PLL outclk_0 (50.000 MHz), clk_ram = PLL outclk_2 (96.667 MHz,
# SDRAM_CLK_100 in MultiComp.sv).
set clk_sys     [get_clocks {*|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]
set clk_ram     [get_clocks {*|pll|pll_inst|altera_pll_i|general[2].gpll~PLL_OUTPUT_COUNTER|divclk}]

set core "emu:emu|MicrocomputerZ80CPM:MicrocomputerZ80CPM"

derive_clock_uncertainty

# ---- T80 clock enable (REQUIREMENTS.md item 4.1) ----------------------------
# The T80 is clocked by clk_sys and advances only on clk_sys edges at which
# the register cpu_cen is high: one edge in 5, 3 or 2 (the
# speed is set in the OSD). The T80's registers are gated by that enable, except
# that the SSP's register load (DIRSet) writes them on any edge, while the CPU
# is parked; all CPU paths are ordinary clk_sys paths with normal, skew-free
# setup and hold checks.
set t80_regs [get_registers "$core|T80s:cpu1|*"]

# The number of clk_sys periods in the shortest T-state is the constant
# CPU_DIV_MIN in MicrocomputerZ80CPM.vhd; read it from there, so that the
# constraints cannot disagree with the divider. If it cannot be found, assume 1:
# no path is relaxed and the timing analysis fails, rather than passing paths
# that are too slow.
set cpu_div 0
foreach f [list MicrocomputerZ80CPM.vhd \
                [file join [file dirname [info script]] MicrocomputerZ80CPM.vhd]] {
    if {$cpu_div == 0 && [file exists $f]} {
        set fd [open $f r]
        set vhdl [read $fd]
        close $fd
        regexp -line {^\s*constant\s+CPU_DIV_MIN\s*:[^=\n]*:=\s*(\d+)\s*;} $vhdl -> cpu_div
    }
}
if {$cpu_div < 2} {
    post_message -type critical_warning "MrZ80.sdc: no CPU_DIV_MIN of 2 or more in MicrocomputerZ80CPM.vhd: CPU paths are not relaxed"
    set cpu_div 1
}
post_message -type info "MrZ80.sdc: CPU_DIV_MIN = $cpu_div"

# T80 -> T80: launched and captured only on cpu_cen edges, which are at
# least cpu_div clk_sys periods apart, so that many periods of setup are
# available; the hold check stays on the launch edge. This covers the paths that leave the
# core and come back through the address decode, MMU read-back and the
# cpuDataIn mux. Paths from other clk_sys registers into the T80
# (peripheral data, sdramReadData, sdram_wait_n, block-RAM q)
# are NOT relaxed: they can change on any clk_sys edge, including the one
# just before a cpu_cen edge, so they get the normal one-period check.
set_multicycle_path -setup -end $cpu_div -from $t80_regs -to $t80_regs
set_multicycle_path -hold  -end [expr {$cpu_div - 1}] -from $t80_regs -to $t80_regs

# Quasi-static configuration inputs: only change during download/reset
# while the CPU is held in reset.
set_false_path -from [get_registers {emu:emu|bin_loaded}] -to $t80_regs
set_false_path -from [get_registers {emu:emu|hps_io:hps_io|status[13]}] -to $t80_regs

# ---- T80 -> block RAM (setup) ------------------------------------
# Their input registers sample the T80 address/data/strobes on every clk_sys
# edge, but the T80 only uses the result at a later cpu_cen edge:
#   reads  - the address is driven at the start of a T-state and the data
#            captured at least one full T-state (cpu_div clk_sys periods)
#            later, so only the clk_sys samples from cpu_div - 1 periods
#            after the launch edge onwards matter;
#   writes - the address is stable from T1; WR_n/DO change together at a
#            cpu_cen edge and WR_n stays low for at least a full T-state,
#            so writes at the first clk_sys edges may store unsettled data
#            but the final write(s) of the window store the settled value;
#            when WR_n rises the address and data are unchanged until the
#            next T-state, and wren (n_memWR OR chip-select) is held low
#            by n_memWR whatever the address does.
# Allow cpu_div - 1 clk_sys periods for these paths; the hold check stays on
# the launch edge.
set mem_regs [get_registers [list \
    "$core|InternalRam64K:ram1|*" ]]
if {$cpu_div > 2} {
    set_multicycle_path -setup -end [expr {$cpu_div - 1}] -from $t80_regs -to $mem_regs
    set_multicycle_path -hold  -end [expr {$cpu_div - 2}] -from $t80_regs -to $mem_regs
}

# Front-panel LED capture chain: snapshots cpuAddress/cpuDataIn every clk
# purely for display on the LED string. A wrong sample is never used by the
# CPU and is overwritten on the next clk. With refresh hold-off ($A4 bit 1)
# the RFSH_n -> captured_bits freeze gate rides the same structure; a timing
# miss there is likewise display-only.
set_false_path -from $t80_regs -to [get_registers "$core|Transparent_Capture_Chain:*|captured_bits[*]"]

# ---- clk_sys <-> clk_ram CDC (MrZ80.sv SDRAM adapter) -----------
# Request level (sdram_we_mux | sdram_rd_mux) -> 2-FF synchroniser req_sync.
# Address/data/direction (ram_addr, ram_din, ram_rnw) are captured only on
# the synchronised rising edge of that level, >= 2 clk_ram cycles after the
# clk_sys side asserted it, and the clk_sys side holds them stable for the
# whole transaction. (The address comes combinationally from the T80
# address bus through the MMU.)
# Completion: ram_done toggle -> 2-FF done_sync; ram_byte is written on the
# same clk_ram edge as the toggle and is not sampled by clk_sys
# (sdramReadData) until >= 2 clk_sys cycles later.
set_false_path -to [get_registers {emu:emu|req_sync[0]}]
set_false_path -to [get_registers {emu:emu|ram_addr[*] emu:emu|ram_din[*] emu:emu|ram_rnw}]
set_false_path -from $clk_ram -to [get_registers {emu:emu|done_sync[0]}]
# ram_line (cache lines): its second word is written one clk_ram cycle after the
# toggle, still more than a clk_sys period before it is sampled.
set_false_path -from [get_registers {emu:emu|ram_byte[*] emu:emu|ram_line[*]}] -to $clk_sys

# SDRAM controller init: sdram_init_reset (the synchronised framework RESET)
# is registered in clk_sys (sdram_init_reset_r) and crosses into clk_ram through
# a 2-FF synchronizer (init_sync); only the first stage is a true asynchronous
# capture. sys_top.sdc puts all PLL clocks in one group, so without this the
# crossing would be analysed as a synchronous 0.688 ns path.
set_false_path -to [get_registers {emu:emu|init_sync[0]}]
