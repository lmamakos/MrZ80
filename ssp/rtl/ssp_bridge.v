// ssp_bridge.v -- SSP debug bridge register file (D-33 RV side, Verilog).
// Canonical map: ssp/regs/ssp_regs.csv (D-29); symbolic constants come from
// the generated ssp/rtl/ssp_regs.vh, so offsets cannot drift from the CSV
// without regmap-check failing (R-45).
//
// P1a scope (SSP_DESIGN 15): ID/CTRL/STATUS/TICK_US/ESC_CHAR/IRQ_*,
// MEM_CTL/MEM_ADDR/MEM_DATA + SNAP/LIVE regs, boundary-aligned parking
// (D-25 rev R25), micro-op sequencer (D-30) for FW MEM/IO kicks, the
// two-tier watchdog (D-13, FW-sovereignty), and UART register routing.
// Regions whose function is phased (STEP assist, BP/trap eval, panel/LED/
// SD/MBX/MAP -- P1b/P2) still DECODE per the CSV and read zero / accept-
// and-discard, so the address map is complete (gap rows 0x118 and 0xFF4+
// are the DEC_ERR_COUNT domain).
//
// Read latency: launch+1 (D-36 fabric truth): selects captured at the
// rstrb launch edge, data muxed at launch+1 -- proven stub shape
// (the bake-off R21 gracilis stub, retired R43).
//
// Parking (D-25 rev R25): the boundary decision lives INSIDE the T80
// (freeze_ok gates the BusAck grant at the T_Res of the instruction-end
// branch).  The bridge simply holds FREEZE_req_n (z_busrq_n) low while a
// park is requested; grant confirmation is BusAck.  Park sources = FW hold
// (CTRL.Z_BUSRQ_N) | panel stop-latch (tied 0 pre-P1b).  No INT-level
// gating: a level INT pending at park time is simply still pending and is
// serviced after resume (nothing lost); edge NMI survives in the T80's own
// NMI_s flopper.  STATUS.at_boundary = would_boundary latched at grant
// (1 by construction for instruction parks; 0 only for future off-boundary
// step modes via FREEZE_any).
//
// Boot sovereignty / FW hang (owner ruling R25): with !ssp_active (OSD OK
// off) every Z80 control is force-inactive -- monitor-disabled is
// indistinguishable from monitor-absent (P-B).  Additionally, Z80
// controls, park holds and console ownership are released when the RV core
// is unwell: OSD rv_rst_n (host reset, sticky-pulsed at integration) and
// the WDG_RUN expiry (RV stalled on the bus ~1.3 ms) both assert
// rv_ctrl_ok=0.  A hung FW therefore cannot hold the Z80: parks
// auto-release (WDG_PARK, ~1 s, D-13) and the escape hatch (hardware
// escape + WDG_PARK expiry) works even with FW dead.
//
// Escape (uart esc_evt) parks AND hands over the console in hardware:
// CTRL.{Z_BUSRQ_N,CONSOLE_OWN} set, HALT_REASON=4 (D-14/R24).  A same-
// cycle CTRL write loses to the escape hand-over (operator sovereignty).
//
// Shared registers MD/AR/DR/PR (G-3): FW controller lands here in P1a; the
// panel engine joins as second controller at P1b (RCW shape already).
//
// R50 -- breakpoints and the front-panel engine:
//   * BP0..BP3 = {X, W, R, EN, ADDR[27:0]} (D-42) go out as bp_cfg to ssp_bp at
//     the CPM boundary, which compares physical addresses and injects JR $ for
//     execute slots.  bp_arm = SSP_ACTIVE and RV healthy -- the exact gating of
//     the firmware park request, so an injection is never made when no park
//     can follow (R49 B1).  bp_xsup = step_busy: a step (and so a "continue",
//     which is one step and a release) executes the instruction under an
//     execute breakpoint (R49 B5; BP_SKIP is retired).
//   * A hit hands over like the escape (R49 B6): CTRL hold + console set in
//     hardware, so the monitor's command loop wakes up as it does on ^]; the
//     hit latches BP_HIT/BP_HIT_ADDR/BP_HIT_PC and IRQ_PENDING.BPn, and the
//     park it causes reports HALT_REASON 2 (execute) or 5 (data).  A slot
//     marked in BP_HOOK still parks but does not take the console: the
//     monitor firmware runs that slot's Forth word and releases the Z80.
//   * fp_engine (instanced here) runs the panel levers on the same park
//     controller, engine and step sequencer.  Sovereignty is split by
//     originator (R49 / OQ-28a): firmware controls need SSP_ACTIVE AND a
//     healthy RV (rv_ctrl_ok), panel controls need SSP_ACTIVE only -- the
//     panel must work with the RV in reset (P2 exit criterion).

`timescale 1 ns / 1 ps
`include "ssp_regs.vh"

module ssp_bridge #(
    // R39: step phase watchdog (clk_sys cycles).  Default = the WDG_PARK budget;
    // the p1a simulation lane shortens it so the timeout path is testable.
    parameter [24:0] STEP_TIMEOUT_T = 25'd20_000_000,
    // R51: virtual-board ESC dead-man (clk_sys cycles, 2 s); shortened in sim
    parameter [26:0] VESC_T = 27'd100_000_000,
    parameter        HIST_AW = 12,       // instruction history: 2**AW address entries
    parameter        HIST_RW = 10        // ... of which the newest 2**RW also carry registers (0 = none)
) (
    input  wire        clk,
    input  wire        rst_n,

    // ---------------- gracilis local bus (D-34) --------------------------
    input  wire [31:0] mem_addr,
    input  wire [31:0] mem_wdata,
    input  wire [3:0]  mem_wmask,
    input  wire        mem_rstrb,
    output wire [31:0] mem_rdata,
    output wire        mem_rbusy,           // register file: never stalls
    output wire        mem_wbusy,
    output wire        is_bridge,          // 0x2000_0xxx page hit (to top)

    // ---------------- Z80 clock + bus view (via z80_bus_mux) -----------
    input  wire        cpu_clk_en,        // cpu_cen RAW (never CEN-gated,
                                          //   else the engine stalls itself)
    input  wire [7:0]  cpu_din,          // cpuDataIn (peripheral/RAM mux)
    input  wire        cpu_wait_n,
    input  wire        z_busack_n,
    input  wire        z_hold,           // SDRAM port taken: start no engine cycle
    input  wire        z_halt_n,
    input  wire        z_m1_n,
    input  wire [2:0]  z_mc,             // MCycle   (D-08 export)
    input  wire [2:0]  z_ts,            // TState   (D-08 export)
    input  wire        z_alt,            // Alternate (D-08 export)
    input  wire        z_would_boundary, // boundary qualifier (D-25 rev R25)
    input  wire [211:0] t80_reg,        // architectural REG vector

    // ---------------- OSD / panel policy inputs ---------------------------
    input  wire        ssp_active,       // OSD OK (P-B)
    input  wire        osd_esc_en,      // OSD bit 22: Serial Escape (OM)
    input  wire        s32_disable,     // frame bit 32 escape/disable toggle
    input  wire        rv_rst_n,        // OSD RV-reset (host domain, R25;
                                        //   integration sticky-pulses ~1 ms)
    input  wire        rv_stalled,     // RV core waiting on bus/ALU (top)
    input  wire        rv_alive,       // RV seen fetching (top liveness)
    input  wire        osd_enter,      // R44: 1-clk, OSD "Enter SSP Monitor"
    input  wire        osd_vid,        // R44: OSD "SSP Console" = Video

    // ---------------- Z80 control outputs -------------------------------
    output wire        z_busrq_n,       // = FREEZE_req_n at T80s
    output wire        z_reset_n,       // CTRL.Z_RST_N effect (integration:
    output wire        z_wait_n,       //   AND with CPM reset stretcher)
    output wire        z_cen_gate,
    output wire        sys_rst_req,     // R47: CTRL.SYS_RST_REQ effect -> MrZ80.sv
                                        //   whole-core reset latch (self-clearing)
    output wire        freeze_any,      // P1a constant 0 (step modes P1b)
    output wire        int_hold,        // R39: park INT at the CPM during the
                                       //   instruction-step sequence (owner
                                       //   ruling: a clock-tick INT must not
                                       //   hijack a single-step trace)

    // ---------------- engine bus master (to z80_bus_mux) ------------------
    output reg         eng_own,        // engine in-cycle mux select (D-26)
    output reg  [15:0] eng_addr,
    output reg  [7:0]  eng_dout,
    output reg         eng_mreq_n,
    output reg         eng_iorq_n,
    output reg         eng_rd_n,
    output reg         eng_wr_n,
    output reg         eng_m1_n,       // engine cycles are never M1 (D-26)
    output reg         eng_mrd_t1,     // speculative-read trigger, T1 reads

    // ---------------- parked physical memory client (M3, R40) ---------------
    // request level to ssp_mem_client at the CPM core: held until ph_done;
    // the client rejects not-parked / page >= 8192 / admission timeout.
    output reg         ph_req,
    output reg         ph_we,
    output reg  [27:0] ph_addr,
    output reg  [7:0]  ph_wdata,
    input  wire        ph_done,           // 1-clk: finished (or rejected)
    input  wire        ph_err,            // with ph_done: failed
    input  wire [7:0]  ph_rdata,

    // ---------------- console UART ------------------------------------------
    input  wire [15:0] baud_increment, // O9B table value (to uart direct)
    output wire        uart_en,
    output wire        uart_rx_clr,
    output wire        uart_tx_clr,
    output wire [7:0]  uart_tx_wdata,
    output wire        uart_tx_wr,
    output wire        uart_rx_pop,
    input  wire [7:0]  uart_rx_rdata,
    input  wire [7:0]  uart_rx_rnext,
    input  wire        uart_tx_ready,
    input  wire        uart_rx_avail,
    input  wire        uart_rx_overrun,
    input  wire        uart_rx_push,
    output reg  [7:0]  esc_char,
    output wire        uart_esc_eff,   // OM & CTRL.esc_break_en & ssp_active
    output wire        uart_relay_en,  // OM & ssp_active: RX via relay
    output wire        conn_out_snac, // CONN_ROUTE.out_snac (D-19, TX policy)
    output wire        conn_out_hdmi, // R44: CONN_ROUTE.out_hdmi
    output wire        conn_in_snac,  // R44: CONN_ROUTE.in_snac
    output wire        conn_in_kbd,   // R44: CONN_ROUTE.in_kbd
    output wire        vdu_show,      // R44: SSP terminal on screen + keys

    // ---------------- trampoline (G aaaa, D-02/D-39) ------------------------
    output wire        tramp_arm,      // CTRL.TRAMP_EN (effective) -> ssp_tramp
    output wire [15:0] tramp_target,   // TRAMP_ADDR -> ssp_tramp
    input  wire        tramp_done,     // 1-clk: 3 bytes injected -> clear arm
    input  wire        uart_esc_evt,

    // ---------------- console / park state (to top console mux) -----------
    output wire        console_own,    // fw_console_ok (D-01)
    output wire        parked,         // Z80 held by us (BusAck confirmed)

    // ---------------- breakpoints (R50; ssp_bp at the CPM boundary) ----------
    output wire [127:0] bp_cfg,          // slot n at [32n+31:32n]
    output wire        bp_arm,           // a park can follow a hit (R49 B1)
    output wire        bp_xsup,          // step running: no execute matches
    input  wire        bp_hit,           // 1 clk
    input  wire [3:0]  bp_hit_slots,
    input  wire [2:0]  bp_hit_type,      // {W, R, X}
    input  wire [27:0] bp_hit_addr,
    input  wire [15:0] bp_hit_pc,
    // ---------------- register write (D-48; T80 DIRSet at the CPM boundary)
    output wire [211:0] reg_dir,         // = WR_REG, the vector loaded
    output wire        reg_dirset,       // 1 clk: load every register from reg_dir
    output wire        reg_unhalt,       // with reg_dirset: leave the HALT state
    output wire        reg_nop_inj,      // settle step: opcode fetches read NOP
    // instruction history (ssp_hist): one pulse per instruction the Z80 starts
    input  wire        hist_ev,
    input  wire [15:0] hist_addr,         // logical address of its opcode fetch
    input  wire [27:0] hist_phys,         // physical address of the same
    input  wire [111:0] hist_regs,        // registers then: {A F B C D E H L SP IX IY}

    // ---------------- front panel (R50; fp_capture at the integrator) -------
    input  wire [27:0] file_base,        // OSD file window (ssp_filedl)
    input  wire [23:0] file_len,
    input  wire [31:0] file_stat,
    input  wire        fp_present,
    input  wire [31:0] fp_sw,
    input  wire [17:0] fp_fn,
    input  wire [7:0]  fp_enc_cnt,
    input  wire        fp_enc_commit,    // 1 clk
    input  wire        fp_enc_dbl,       // 1 clk
    // R51 virtual panel board (FP_VCTRL / FP_VFRAMEn) and scan diagnostics
    output wire        fp_ven,           // scanner reads fp_vframe, not the pin
    output wire [71:0] fp_vframe,
    input  wire [71:0] fp_frame,         // last scanned frame, raw
    input  wire        fp_frame_tick,    // 1 clk per completed burst
    input  wire        fp_frame_valid,   // with fp_frame_tick

    // ---------------- optional IRQ line (v1 FW polls, D-27) ---------------
    output wire        ssp_irq
);

    localparam CLK_HZ     = 50;        // TICK_US prescale (50 MHz)
    localparam WDG_RUN_T  = 25'd65536;      // ~1.3 ms  (D-13 WDG_RUN band)
    localparam WDG_PARK_T = 25'd20_000_000; // ~0.4 s (D-13 WDG_PARK band:
                                             //  conservative fast release --
                                             //  live FW refreshes by kicking)

    wire [9:0] widx     = mem_addr[11:2];
    assign is_bridge    = ((mem_addr ^ `SSP_BRIDGE_BASE) < 32'h1000);
    wire rd_fire = rst_n && mem_rstrb  && is_bridge;
    wire wr_fire = rst_n && (mem_wmask != 4'b0) && is_bridge;
    // Per-lane write data.  A 32-bit store (sw) delivers byte n of the value on
    // mem_wdata[8n+7:8n] with mem_wmask[n] set; lane n of a multi-byte
    // register MUST take lane n's data.  (R27: the bridge used lane 0 data
    // for every lane, so e.g. TRAMP_ADDR <= $0200 loaded $0000.)
    wire [7:0] w  = mem_wdata[7:0];
    wire [7:0] w1 = mem_wdata[15:8];
    wire [7:0] w2 = mem_wdata[23:16];
    wire [7:0] w3 = mem_wdata[31:24];

    assign mem_rbusy = 1'b0;
    assign mem_wbusy = 1'b0;

    // offset-known table: every CSV row decodes (function may be phased);
    // unknown word offsets inside the page raise DEC_ERR_COUNT (0xFF0).
    function offset_known; input [9:0] ix;
        case (ix)
        `SSP_RIDX_ID, `SSP_RIDX_CTRL, `SSP_RIDX_TRAMP_ADDR, `SSP_RIDX_STATUS,
        `SSP_RIDX_HALT_REASON, `SSP_RIDX_PC_LATCH,
        `SSP_RIDX_SNAP_REG0, `SSP_RIDX_SNAP_REG1, `SSP_RIDX_SNAP_REG2,
        `SSP_RIDX_SNAP_REG3, `SSP_RIDX_SNAP_REG4, `SSP_RIDX_SNAP_REG5,
        `SSP_RIDX_SNAP_REG6,
        `SSP_RIDX_LIVE_REG0, `SSP_RIDX_LIVE_REG1, `SSP_RIDX_LIVE_REG2,
        `SSP_RIDX_LIVE_REG3, `SSP_RIDX_LIVE_REG4, `SSP_RIDX_LIVE_REG5,
        `SSP_RIDX_LIVE_REG6,
        `SSP_RIDX_STEP_CTL, `SSP_RIDX_BP0, `SSP_RIDX_BP1, `SSP_RIDX_BP2,
        `SSP_RIDX_BP3, `SSP_RIDX_BP_HIT, `SSP_RIDX_BP_HIT_ADDR,
        `SSP_RIDX_BP_HIT_PC, `SSP_RIDX_FP_EVT, `SSP_RIDX_TRAP_CTL,
        `SSP_RIDX_TRAP_ADDR, `SSP_RIDX_TRAP_DATA, `SSP_RIDX_MEM_CTL,
        `SSP_RIDX_MEM_ADDR, `SSP_RIDX_MEM_DATA, `SSP_RIDX_MD, `SSP_RIDX_AR,
        `SSP_RIDX_DR, `SSP_RIDX_PR, `SSP_RIDX_ENG_STAT,
        `SSP_RIDX_ENG_LOG_ADDR, `SSP_RIDX_ENG_LOG_DATA,
        `SSP_RIDX_SD_ADDR, `SSP_RIDX_SD_WDATA, `SSP_RIDX_SD_RDATA,
        `SSP_RIDX_SD_CTL, `SSP_RIDX_WDG_RUN_KICK, `SSP_RIDX_WDG_PARK_KICK,
        `SSP_RIDX_WDG_STAT, `SSP_RIDX_IRQ_EN, `SSP_RIDX_IRQ_PENDING,
        `SSP_RIDX_CONN_ROUTE, `SSP_RIDX_MBX0, `SSP_RIDX_MBX1,
        `SSP_RIDX_MBX2, `SSP_RIDX_MBX3, `SSP_RIDX_MAP0, `SSP_RIDX_MAP1,
        `SSP_RIDX_MAP2, `SSP_RIDX_MAP3, `SSP_RIDX_SSP_CTRL,
        `SSP_RIDX_LED_ADDR, `SSP_RIDX_LED_DATA0, `SSP_RIDX_LED_DATA1,
        `SSP_RIDX_FP_SW, `SSP_RIDX_FP_FN,
        `SSP_RIDX_FP_ENC_CNT, `SSP_RIDX_FP_ENC_STAT, `SSP_RIDX_ESC_CHAR,
        `SSP_RIDX_FP_VCTRL, `SSP_RIDX_FP_VFRAME0, `SSP_RIDX_FP_VFRAME1,
        `SSP_RIDX_FP_VFRAME2, `SSP_RIDX_FP_SCAN, `SSP_RIDX_FP_RAW0,
        `SSP_RIDX_FP_RAW1, `SSP_RIDX_FP_RAW2,
        `SSP_RIDX_HIST_CTL, `SSP_RIDX_HIST_STAT, `SSP_RIDX_HIST_IDX,
        `SSP_RIDX_HIST_ENT0, `SSP_RIDX_HIST_ENT1, `SSP_RIDX_HIST_ENT2,
        `SSP_RIDX_HIST_ENT3, `SSP_RIDX_HIST_ENT4, `SSP_RIDX_HIST_ENT5,
        `SSP_RIDX_BP_HOOK,
        `SSP_RIDX_WR_REG0, `SSP_RIDX_WR_REG1, `SSP_RIDX_WR_REG2,
        `SSP_RIDX_WR_REG3, `SSP_RIDX_WR_REG4, `SSP_RIDX_WR_REG5,
        `SSP_RIDX_WR_REG6, `SSP_RIDX_REG_CTL,
        `SSP_RIDX_FILE_BASE, `SSP_RIDX_FILE_LEN, `SSP_RIDX_FILE_STAT,
        `SSP_RIDX_TICK_US, `SSP_RIDX_UART_TXDATA, `SSP_RIDX_UART_RXDATA,
        `SSP_RIDX_UART_STAT, `SSP_RIDX_UART_CTRL, `SSP_RIDX_DEC_ERR_COUNT:
            offset_known = 1'b1;
        default: offset_known = 1'b0;
        endcase
    endfunction

    // ------------------------------------------------ CTRL ---------------
    reg  [10:0] ctr;
    wire        ctrl_or_rst = rst_n && rv_rst_n;   // host-reset domain
    // rv_ctrl_ok: FW may exert Z80 control only while the RV core itself
    // is healthy (R25).  WDG_RUN expiry also drops it (sticky until the FW
    // is reset or kicks WDG_RUN_KICK).
    reg         run_expired_l;                     // 0 = expired (active-low)
    wire        rv_ctrl_ok = ctrl_or_rst && run_expired_l;
    wire [10:0] ctr_eff    = (ssp_active && rv_ctrl_ok) ? ctr : 11'd0;
    wire hold_fw     = ctr_eff[`SSP_BIT_CTRL_Z_BUSRQ_N];
    wire esc_brk_en  = ctr_eff[`SSP_BIT_CTRL_ESC_BREAK_EN];
    wire own_fw      = ctr_eff[`SSP_BIT_CTRL_CONSOLE_OWN];

    // ------------------------------------------------ park controller ------
    // (D-25 rev R25) boundary alignment is the T80's job; here the request
    // is just a level.  busrq_act additionally persists while the engine is
    // mid-cycle (R25/H4) so the mux never truncates an engine access.
    reg  busrq_act;                   // FREEZE_req asserted (line low)
    reg  park_act;                    // BusAck confirmed
    reg  at_boundary_q;
    reg  esc_pending;               // escape requested, park not yet taken
    reg  [3:0]  halt_reason;       // 1=fw-halt 2=bp 3=step 4=escape
                                    // 9=wdg_park expiry (CSV 0x010; 3 armed by
                                    //   the R39 step sequencer)
    reg  [15:0] pc_latch;
    reg  [211:0] snap_q;

    // R39 step sequencer (INSN one-shot, §7.2).  step_busy suppresses the
    // FW/panel park-request level while the sequencer drives busrq_act
    // itself; it still holds the request line asserted (busrq_keep) so a
    // sovereignty event (rv_ctrl_ok fall, P-B) releases the Z80 and the
    // sequencer abandons quietly (step_abort).  HALT_REASON=3 is qualified
    // by step_busy itself: at a step re-park's park-entry edge step_busy is
    // still 1 (it falls the cycle after park_act), so no separate qualifier
    // register is needed (review B4).
    reg         step_busy;
    reg         step_pnl;            // R50: the running step came from the panel
    reg  [13:0] step_rem;               // remaining steps (loaded at arm)
    reg  [24:0] step_to;              // per-phase watchdog counter
    reg         step_to_err;          // 1-clk: phase timeout -> STEP_ERR
    // R50: a panel step needs SSP_ACTIVE only; a firmware step also a live RV
    wire        step_abort = !ssp_active || (!rv_ctrl_ok && !step_pnl);
    reg  [10:0] step_ctl;            // {MODE, N} as written by FW (regfile)
    reg         step_go;             // 1-clk arm pulse (regfile decode)
    reg         step_err;            // sticky RC (CSV 0x50 bit 12, R39)
    reg         step_go_pnl;         // R50: the step being armed is the panel's
    wire        bp_take;             // R50: breakpoint hit accepted (below)
    localparam [2:0] s_idl = 3'd0,   // idle
                       s_rlk = 3'd1,  // released, awaiting BusAck drop
                       s_ras = 3'd2,  // re-assert request level
                       s_rpk = 3'd3;  // awaiting boundary re-park
    reg [2:0] step_st;              // (park controller reads these phases)
    reg         step_go_one;         // D-48: the step being armed is a settle (N=1)

    // D-48 register write.  The T80 overlaps the last write of an instruction
    // (ALU result, loaded byte, IM, the EI re-arm) with the next opcode fetch,
    // so at a park that write is still pending: REG shows the old value and
    // a register load would be overwritten when the CPU resumes.  SETTLE lets
    // it land by stepping one injected NOP, then loads the registers back with
    // the pre-step PC and R; after that nothing is pending, REG is exact, and
    // LOAD (allowed only on a settled park) is final.
    localparam [1:0] rs_idl = 2'd0,      // idle
                     rs_stp = 2'd1,      // NOP step running (reg_nop_inj)
                     rs_fix = 2'd2;      // step done: restore PC and R
    reg  [1:0]  rs_st;
    reg  [211:0] wr_reg;                 // WR_REG0..6 = reg_dir
    reg  [15:0] rs_pc;                   // PC and R before the NOP step
    reg  [7:0]  rs_r;
    reg         rs_settled;              // this park has been settled
    reg         rs_err;                  // REG_CTL.ERR (sticky, read-clear)
    reg         rs_load;                 // WR_REG final: DIRSet next clock
    reg         rs_dirset, rs_unhalt, rs_dirset_q;
    // R50 sovereignty split (OQ-28a): hold_fw is ctr_eff (SSP_ACTIVE and
    // rv_ctrl_ok already in it); the panel's STOP latch and transient hold
    // (pnl_park) and a panel-originated step or engine cycle need SSP_ACTIVE
    // only, so the panel works with the RV in reset.
    wire pnl_stop, pnl_hold;
    wire pnl_park   = pnl_stop | pnl_hold;
    reg  eng_pnl;                       // the engine cycle in flight is the panel's
    wire park_req   = (hold_fw | pnl_park) & ssp_active & ~step_busy;
    wire seq_busy;
    wire busrq_keep = park_req
                    | (step_busy & ssp_active & (rv_ctrl_ok | step_pnl))
                    | ((eng_own | ph_req) & ssp_active & (rv_ctrl_ok | eng_pnl));

    // ------------------------------------------------ watchdogs (D-13) -----
    // WDG_RUN: RV stalled on the bus (core hung on a peripheral that never
    // answers) for WDG_RUN_T -> run_expired_l <- 0 -> ALL Z80 controls
    // release (R25 sovereignty).  Refreshed while not stalled, by
    // WDG_RUN_KICK, or on any host-reset-domain transition.
    // WDG_PARK: a park held with no FW refresh for WDG_PARK_T releases the
    // Z80 (park_dead_l sticky; halt_reason=9).  A live FW kicks
    // WDG_PARK_KICK from its REPL loop each pass.
    reg  [24:0] wdg_run, wdg_park;
    reg         park_dead_l;                      // 0 = a park expired (sticky)
    reg         wdg_run_kick, wdg_park_kick;    // 1-cycle pulses from decode
    wire wdg_run_arm  = rst_n && rv_rst_n && rv_stalled;
    wire wdg_park_arm = busrq_act && park_act && rv_ctrl_ok;

    // single driver: park request line + grant tracking + watchdogs + park
    // stats latch (keeps every control signal one-owner, R25 review)
    always @(posedge clk) begin
        if (!rst_n) begin
            busrq_act <= 1'b0;  park_act <= 1'b0;  at_boundary_q <= 1'b0;
            wdg_run   <= 25'd0; run_expired_l <= 1'b1;
            wdg_park  <= 25'd0; park_dead_l   <= 1'b1;
        end else begin
            // ---- FREEZE request level
            if (park_req)    busrq_act <= 1'b1;
            // R39: while the step sequencer is armed it drives the request
            // level itself (park_req is suppressed); RLK releases, RAS/RPK
            // insist.  Abort still wins here (busrq_keep fall => release).
            if (step_busy && step_st == s_rlk) busrq_act <= 1'b0;
            if (step_busy && (step_st != s_rlk)) busrq_act <= 1'b1;
            if (!busrq_keep) busrq_act <= 1'b0;   // release / P-B / FW-dead
            park_act <= busrq_act & ~z_busack_n;
            // Grant was boundary-aligned by the T80 freeze gate: capture the
            // qualifier at the grant edge (D-25; constant 1 for P1a INSN
            // parks; FREEZE_any step modes arrive P1b).
            at_boundary_q <= park_act & (z_would_boundary | freeze_any);

            // ---- WDG_RUN
            if (wdg_run_kick) begin
                wdg_run       <= 25'd0;
                run_expired_l <= 1'b1;
            end else if (wdg_run_arm) begin
                if (wdg_run >= WDG_RUN_T) run_expired_l <= 1'b0;
                else                      wdg_run <= wdg_run + 25'd1;
            end else begin
                wdg_run <= 25'd0;                  // not stalled: refresh
            end

            // ---- WDG_PARK
            if (wdg_park_kick) begin
                wdg_park    <= 25'd0;
                park_dead_l <= 1'b1;
            end else if (!wdg_park_arm) begin
                wdg_park    <= 25'd0;              // no park held: refresh
            end else if (wdg_park >= WDG_PARK_T) begin
                park_dead_l <= 1'b0;               // dead FW console (D-13)
            end else begin
                wdg_park <= wdg_park + 25'd1;
            end
        end
    end
    // park force-release rides the rv_ctrl_ok/ssp_active gating above:
    // busrq_keep deasserts => request line drops; park_dead_l reports it.

    // ------------------------------------------------ STEP one-shot (R39) --
    // INSN single-step (D-08/D-25, §7.2c).  The T80's freeze gate (R25)
    // guarantees "run to the next insn_end"; this sequencer supplies the
    // other half of the contract: release, WAIT FOR BusAck TO DROP (never
    // a blind delay -- the mutation-test target), re-assert the request
    // level, and wait for the boundary re-park.  Snapshots refresh on every
    // park-entry edge (park controller), so each step lands with fresh
    // architectural state and HALT_REASON=3.  Timeout rides the WDG_PARK
    // constant (R39 ruling): on expiry the request stays ASSERTED (never a
    // half-asserted line), STEP_ERR latches, FW sees CPU_RUNNING and can
    // wait for a late park, G, or reset.  Sovereignty (!rv_ctrl_ok or
    // !ssp_active, P-B) abandons the sequence quietly and the Z80 is
    // released by busrq_keep; int_hold is gated the same way so a dead RV
    // can never leave INT masked on a running Z80 (review B8).  Escape is
    // NOT an abort: the monitor already owns the console, and the escape
    // recognizer only matches while the Z80 runs (ssp_uart: !parked), i.e.
    // inside the ~20-clk released window -- harmless, the step completes.
    // INT is held inactive for the whole sequence (int_hold -> CPM gating,
    // owner ruling: a 50-100 Hz clock tick must not hijack a trace).

    always @(posedge clk) begin
        if (!rst_n) begin
            step_st <= s_idl; step_busy <= 1'b0;
            step_rem <= 14'd0; step_to <= 25'd0;  step_to_err <= 1'b0;
            step_pnl <= 1'b0;
        end else begin
            if (step_go) step_pnl <= step_go_pnl;
            step_to_err <= 1'b0;                  // self-clearing pulse
            if (step_abort && step_busy) begin
                step_st   <= s_idl;
                step_busy <= 1'b0;
                step_to   <= 25'd0;
                // the request line resolves in the park process:
                // busrq_keep falls with rv_ctrl_ok/ssp_active => released.
            end else case (step_st)
            s_idl: if (step_go) begin
                       step_busy <= 1'b1;
                       step_rem  <= (step_go_pnl | step_go_one) ? 14'd1  // panel / settle: one
                                                : {5'd0, step_ctl[8:0]};   // N (decode-owned)
                       step_to   <= 25'd0;
                       step_st   <= s_rlk;
                   end
            s_rlk: if (z_busack_n) begin       // grant dropped: observed
                       step_to <= 25'd0;
                       step_st <= s_ras;
                   end else if (step_to >= STEP_TIMEOUT_T) begin
                       step_busy   <= 1'b0;
                       step_to_err <= 1'b1;
                       step_to     <= 25'd0;
                       step_st     <= s_idl;
                   end else begin
                       step_to <= step_to + 25'd1;
                   end
            s_ras: begin                      // request re-asserted (park
                       step_to <= 25'd0;     //   process drives the level)
                       step_st <= s_rpk;
                   end
            s_rpk: if (park_act) begin        // boundary re-park, snap fresh
                       step_to <= 25'd0;
                       if (step_rem != 14'd1) begin
                           step_rem <= step_rem - 14'd1;
                           step_st  <= s_rlk;
                       end else begin
                           step_busy <= 1'b0;
                           step_st   <= s_idl;
                       end
                   end else if (step_to >= STEP_TIMEOUT_T) begin
                       step_busy   <= 1'b0;
                       step_to_err <= 1'b1;    // -> STEP_ERR (regfile sets)
                       step_to     <= 25'd0;
                       step_st     <= s_idl;
                       // the request re-asserts the cycle after (park_req's
                       // FW hold level returns when step_busy clears): the
                       // line is never left floating; a late park still lands
                       // with fresh snapshots (R39 ruling).
                   end else begin
                       step_to <= step_to + 25'd1;
                   end
            default: step_st <= s_idl;
            endcase
        end
    end

    assign int_hold = step_busy & ssp_active & (rv_ctrl_ok | step_pnl);   // P-B (B8)

    // R50: the request line is held for firmware requests only while the RV
    // is healthy, for panel requests whenever the monitor is active
    wire pnl_ctl = pnl_park | (step_busy & step_pnl)
                 | ((eng_own | ph_req) & eng_pnl);
    wire pnl_vent, pnl_tramp, pnl_sysrst;
    wire [15:0] pnl_target;
    // R50: a breakpoint hit drives the request line at once (bp_hold_now)
    // until the CTRL hold it sets has come through busrq_act.  A data access
    // strobes in T2 and the T80 decides at the end of T3 on BUSRQ_n sampled at
    // the end of T2: the two-register CTRL -> busrq_act path arrives on that
    // very edge (found in sim/tb_bp.vhd, HOLD_LAT), so without the shortcut a
    // data breakpoint would stop one instruction late.  With it the line is
    // low one clk after the hit, four before the sample at cpu_cen 1-in-5.
    reg  bp_hold_q;
    wire bp_hold_now = bp_take | bp_hold_q;
    always @(posedge clk) begin
        if (!rst_n || busrq_act || !ssp_active || !rv_ctrl_ok) bp_hold_q <= 1'b0;
        else if (bp_take)                                    bp_hold_q <= 1'b1;
    end
    assign z_busrq_n   = ~((busrq_act | bp_hold_now) & ssp_active
                           & (rv_ctrl_ok | pnl_ctl));
    assign z_reset_n   = ~(ctr_eff[`SSP_BIT_CTRL_Z_RST_N] | (pnl_vent & ssp_active));
    assign z_wait_n    = ~ctr_eff[`SSP_BIT_CTRL_Z_WAIT_N];
    assign z_cen_gate  =  ctr_eff[`SSP_BIT_CTRL_CEN_GATE];
    assign tramp_arm    = ctr_eff[`SSP_BIT_CTRL_TRAMP_EN] | (pnl_tramp & ssp_active);
    assign sys_rst_req  = ctr_eff[`SSP_BIT_CTRL_SYS_RST_REQ]   // R47: RESET SYSTEM
                        | (pnl_sysrst & ssp_active);          // R50: panel F6-
    assign tramp_target = (pnl_tramp & ssp_active) ? pnl_target : tramp_addr;
    assign freeze_any  = 1'b0;          // P1a: step modes P1b (D-25)
    assign parked      = park_act;
    assign console_own = own_fw & ssp_active & rv_ctrl_ok;  // fw_console_ok

    // ------------------------------------------------ engine + arbiter -----
    // D-30 micro-op queue.  P1a primitives MEM_RD/MEM_WR/IO_RD/IO_WR,
    // FW-kick only (panel macro input joins P1b; simultaneity rule then:
    // panel wins, macros atomic).  Cycles are T80s-LITERAL (R25/H3,
    // production generics mode=1/t2write=1/iowait=0), advancing one T-state
    // per cpu_cen pulse (D-26).  R-42/R31: the waveform is the REAL T80's
    // (sim/ssp/golden_cycles.txt, captured by sim/tb_cycle_golden.vhd and
    // compared by sim/ssp/p1a_engine_golden.sh) -- all four cycle types have
    // the same shape, strobes in T2 only:
    //   T1: address + MRD_T1 (mem reads); strobes inactive
    //   T2 entry: MREQ_n or IORQ_n, together with RD_n or WR_n
    //   T2 exit (wait-sensed, T2 stretches while cpu_wait_n is low): READ
    //     DATA CAPTURED (T80 DI_Reg discipline) and ALL strobes release
    //   T3: bus still ours (address/data hold), no strobe; exit: ownership done
    // (R31: before this the strobes stayed asserted through T3, an I/O read had
    // IORQ without RD in T2 and RD alone in T3, and an I/O WRITE never asserted
    // WR_n at all.)
    reg         q_valid, q_rnw, q_isio;
    reg  [15:0] q_addr;
    reg  [7:0]  q_wdata;
    reg  [1:0]  st;                     // 0 IDLE, 1 T1, 2 T2, 3 T3
    reg  [7:0]  rd_cap;
    reg  [3:0]  eng_stat_last_op;      // 1 rd 2 wr 3 io-rd 4 io-wr 8 ph-rd 9 ph-wr (M3)
    reg  [21:0] ph_to;                 // bridge-side watchdog on a physical op
    reg         eng_err;               // sticky until ENG_STAT read
    reg  [27:0] ar_r;
    reg  [7:0]  dr_r, pr_r;
    reg         md_phys;

    assign seq_busy = q_valid | (st != 2'd0) | ph_req;
    wire kick     = wr_fire && (widx == `SSP_RIDX_MEM_CTL) && w[0];
    // R50 panel cycles: the engine (fp_engine) kicks with its own address,
    // data and mode; it waits for !seq_busy and a park first.  A firmware
    // kick while a panel macro runs is refused (macros are atomic, D-30).
    wire        pnl_kick, pnl_rnw, pnl_isio, pnl_phys, pnl_busy;
    wire [27:0] pnl_addr;
    wire [7:0]  pnl_wdata;
    reg         pnl_done, pnl_err;
    wire kick_rnw        = mem_wdata[1];
    wire kick_isio       = mem_wdata[2];
    wire kick_use_shared = mem_wdata[3];
    // R39 step kick: any full-word (both-lane) write to STEP_CTL arms or
    // rejects; N=0, MODE=0/2/3 and bad states raise STEP_ERR (see decode).
    wire step_kick = wr_fire && (widx == `SSP_RIDX_STEP_CTL)
                     && mem_wmask[0] && mem_wmask[1];
    // R50: the panel's STEP / RUN kick an INSN N=1 step (fp_engine)
    wire pnl_step;
    reg  pnl_step_rej;                   // 1 clk: the panel kick was refused
    // Padding below is explicit and lossless (integer values identical);
    // linters flag the self-determined concat against the 28-bit LHS.
    // verilator lint_off WIDTHEXPAND
    wire [27:0] io_saddr  = { {16{1'b0}}, pr_r };       // PR = 8-bit port
    wire [27:0] mem_saddr = md_phys ? ar_r                // AR PHYS28 mode (M3)
                                    : { {12{1'b0}}, ar_r[15:0] };  // AR LOG16 mode
    wire [27:0] sh_addr   = kick_isio ? io_saddr : mem_saddr;
    // verilator lint_on WIDTHEXPAND
    wire [27:0] kick_addr = kick_use_shared ? sh_addr : mem_addr_r;
    wire [7:0]  kick_wdat = kick_use_shared ? dr_r : mem_data_w;

    assign uart_esc_eff  = osd_esc_en & esc_brk_en & ssp_active;
    assign uart_relay_en = osd_esc_en & ssp_active;
    // D-19: monitor TX sink policy; HW fail-safe default = SNAC (reset 1).
    assign conn_out_snac = conn_route[0];
    assign conn_out_hdmi = conn_route[1];
    assign conn_in_snac  = conn_route[2];
    assign conn_in_kbd   = conn_route[3];
    // R44: the SSP screen is shown (and has the keyboard) only while the
    // monitor owns the console with video output routed; console_own already
    // folds in ssp_active and RV health, so a dead or reset monitor gives the
    // screen back to the Z80.
    assign vdu_show      = console_own & conn_route[1];

    always @(posedge clk) begin
        if (!rst_n) begin
            q_valid <= 1'b0; st <= 2'd0; eng_own <= 1'b0;
            eng_addr <= 16'hFFFF; eng_dout <= 8'h00;
            eng_mreq_n <= 1'b1; eng_iorq_n <= 1'b1; eng_rd_n <= 1'b1;
            eng_wr_n <= 1'b1; eng_m1_n <= 1'b1; eng_mrd_t1 <= 1'b0;
            rd_cap <= 8'h00; eng_stat_last_op <= 4'd0; eng_err <= 1'b0;
            ph_req <= 1'b0; ph_we <= 1'b0; ph_addr <= 28'd0; ph_wdata <= 8'd0;
            ph_to <= 22'd0;
            eng_pnl <= 1'b0;  pnl_done <= 1'b0;  pnl_err <= 1'b0;
        end else begin
            pnl_done <= 1'b0;  pnl_err <= 1'b0;
            // completion flag: read clears (CSV ENG_STAT), errors set below
            if (rd_fire && (widx == `SSP_RIDX_ENG_STAT)) eng_err <= 1'b0;
            // enqueue (one-deep macro queue; parked-only per 9.1).
            // MD=physical routes MEMORY kicks to the parked physical client
            // (ssp_mem_client at the CPM core, M3/R40): one outstanding op,
            // SEQ_BUSY until ph_done, ph_err (or the watchdog) -> ENGINE_ERR.
            // I/O kicks are exempt: ports are never MMU-translated, so the
            // addressing mode is moot (R37).  The client itself rejects
            // page >= 8192 and a Z80 that is not parked.
            if (pnl_kick) begin                     // R50: panel first
                if (!park_act || seq_busy) begin
                    pnl_done <= 1'b1;  pnl_err <= 1'b1;
                end else if (pnl_phys && !pnl_isio) begin
                    eng_pnl  <= 1'b1;
                    ph_req   <= 1'b1;
                    ph_we    <= ~pnl_rnw;
                    ph_addr  <= pnl_addr;
                    ph_wdata <= pnl_wdata;
                    ph_to    <= 22'd0;
                end else begin
                    eng_pnl <= 1'b1;
                    q_valid <= 1'b1;
                    q_rnw   <= pnl_rnw;
                    q_isio  <= pnl_isio;
                    q_addr  <= pnl_addr[15:0];
                    q_wdata <= pnl_wdata;
                end
                if (kick) eng_err <= 1'b1;          // same-cycle FW kick loses
            end else if (kick) begin
                if (!park_act) eng_err <= 1'b1;
                else if (seq_busy || pnl_busy) eng_err <= 1'b1;
                else if (md_phys && !kick_isio) begin
                    ph_req   <= 1'b1;
                    ph_we    <= ~kick_rnw;
                    ph_addr  <= kick_addr;
                    ph_wdata <= kick_wdat;
                    ph_to    <= 22'd0;
                end else begin
                    q_valid <= 1'b1;
                    q_rnw   <= kick_rnw;
                    q_isio  <= kick_isio;
                    q_addr  <= kick_addr[15:0];
                    q_wdata <= kick_wdat;
                end
            end

            // physical op completion (M3): ph_done is the client's 1-clk pulse
            if (ph_req) begin
                ph_to <= ph_to + 22'd1;
                if (ph_done) begin
                    ph_req <= 1'b0;
                    if (eng_pnl) begin
                        eng_pnl  <= 1'b0;
                        pnl_done <= 1'b1;
                        pnl_err  <= ph_err;
                    end
                    if (ph_err) begin
                        if (!eng_pnl) eng_err <= 1'b1;
                    end else begin
                        if (!ph_we) rd_cap <= ph_rdata;
                        eng_stat_last_op <= ph_we ? 4'd9 : 4'd8;
                    end
                end else if (ph_to == {22{1'b1}}) begin      // client never answered
                    ph_req  <= 1'b0;
                    if (eng_pnl) begin
                        eng_pnl  <= 1'b0;
                        pnl_done <= 1'b1;
                        pnl_err  <= 1'b1;
                    end else eng_err <= 1'b1;
                end
            end

            // engine FSM: one Z80 T-state per cpu_cen pulse (D-26)
            case (st)
            2'd0: if (q_valid && park_act && !z_hold) begin
                      eng_own    <= 1'b1;
                      eng_addr   <= q_addr;
                      eng_dout   <= q_wdata;
                      eng_m1_n   <= 1'b1;                      // never M1
                      eng_mrd_t1 <= ~q_isio & q_rnw;           // T1, mem reads
                      eng_mreq_n <= 1'b1; eng_iorq_n <= 1'b1;
                      eng_rd_n   <= 1'b1; eng_wr_n   <= 1'b1;
                      st         <= 2'd1;
                  end
            2'd1: if (cpu_clk_en) begin                  // T1 -> T2 entry
                      eng_mrd_t1 <= 1'b0;
                      if (q_isio) eng_iorq_n <= 1'b0;         // IORQ in T2
                      else        eng_mreq_n <= 1'b0;         // MREQ in T2
                      if (q_rnw)  eng_rd_n   <= 1'b0;         // RD   in T2
                      else        eng_wr_n   <= 1'b0;         // WR   in T2 (t2write)
                      st <= 2'd2;
                  end
            2'd2: if (cpu_clk_en && cpu_wait_n) begin         // T2 -> T3
                      if (q_rnw) rd_cap <= cpu_din;           // DI_Reg @EoT2
                      eng_mreq_n <= 1'b1; eng_iorq_n <= 1'b1;  // strobes are T2-only
                      eng_rd_n   <= 1'b1; eng_wr_n   <= 1'b1;
                      st <= 2'd3;
                  end
            2'd3: if (cpu_clk_en) begin                       // T3 -> done
                      eng_own    <= 1'b0;
                      q_valid    <= 1'b0;
                      if (eng_pnl) begin                       // R50: panel cycle
                          eng_pnl  <= 1'b0;
                          pnl_done <= 1'b1;
                      end
                      eng_stat_last_op <= q_isio ? (q_rnw ? 4'd3 : 4'd4)
                                                : (q_rnw ? 4'd1 : 4'd2);
                      st <= 2'd0;
                  end
            endcase
        end
    end
    // Strobes match production T80s (mode=1, t2write=1, iowait=0) exactly --
    // T2 only, for memory and I/O, reads and writes (proved against the real T80
    // by the golden compare above).
    // MRD_T1 for T1 of memory reads only (SDRAM speculative trigger, D-26);
    // M1_n never asserted by the engine (cycles are never opcode fetches).

    wire mem_data_out_is_rdcap = (eng_stat_last_op == 4'd1)
                              || (eng_stat_last_op == 4'd3)
                              || (eng_stat_last_op == 4'd8);
    wire [7:0] mem_data_out = mem_data_out_is_rdcap ? rd_cap : mem_data_w;

    // ------------------------------------------------ IRQ ----------------
    reg  [11:0] irq_pending;
    reg  [11:0] irq_en;
    wire        pnl_evt;
    wire [11:0] irq_set = ({12{uart_esc_evt}} & 12'h040)      // ESC bit 6
                        | ({12{uart_rx_push}}  & 12'h020)       // RX  bit 5
                        | ({12{bp_take}} & {8'd0, bp_hit_slots}) // BPn bits 3:0 (R50)
                        | ({12{pnl_evt | fp_enc_commit}} & 12'h100); // FP_DONE bit 8 (R50)
    wire [11:0] w1c     = mem_wdata[11:0];
    wire [11:0] w1c_mask = { {4{mem_wmask[1]}}, {8{mem_wmask[0]}} };

    always @(posedge clk) begin
        if (!rst_n)                irq_pending <= 12'd0;
        else if (wr_fire && (widx == `SSP_RIDX_IRQ_PENDING))
            irq_pending <= (irq_pending & ~(w1c & w1c_mask)) | irq_set; // W1C
        else                       irq_pending <= irq_pending | irq_set;
    end
    assign ssp_irq = |(irq_pending & irq_en);

    // ------------------------------------------------ TICK_US ------------
    reg  [5:0]  presc;
    reg  [31:0] tick_us;
    always @(posedge clk) begin
        if (!rst_n) begin presc <= 6'd0; tick_us <= 32'd0; end
        else if (presc == CLK_HZ - 1) begin
            presc   <= 6'd0;
            tick_us <= tick_us + 32'd1;
        end else presc <= presc + 6'd1;
    end

    // ------------------------------------------------ register file ------
    reg  [15:0] tramp_addr;
    reg  [31:0] bp0, bp1, bp2, bp3;    // {X, W, R, EN, ADDR[27:0]} (D-42, R50)
    reg  [3:0]  bp_hook;               // slots whose hit keeps the console with the Z80
    reg  [6:0]  bp_hit_r;              // BP_HIT: {W, R, X, SLOTS} sticky, RC
    reg  [27:0] bp_hit_addr_r;
    reg  [15:0] bp_hit_pc_r;
    reg         bp_pending;            // a hit since the last park entry ...
    reg         bp_pend_x;             // ... and it was an execute hit
    reg  [27:0] eng_log_addr;          // R50: last panel operation
    reg  [7:0]  eng_log_data;
    reg  [4:0]  fp_evt_code;           // FP_EVT (R50)
    reg         fp_evt_done, fp_evt_rej, fp_evt_err;
    reg  [7:0]  fp_enc_committed;      // FP_ENC_STAT (R50)
    reg         fp_enc_commit_evt, fp_enc_dbl_evt;
    reg  [2:0]  trap_ctl;
    reg  [7:0]  trap_addr_r;
    reg  [15:0] trap_data;
    reg  [27:0] mem_addr_r;
    reg  [7:0]  mem_data_w;
    reg  [27:0] sd_addr;
    reg  [7:0]  sd_wdata, sd_ctl;
    reg  [3:0]  conn_route;
    reg  [7:0]  mbx0, mbx1, mbx2, mbx3;
    reg  [3:0]  ssp_ctrl_r;
    reg  [7:0]  led_addr;
    reg  [9:0]  led_data0;
    reg  [23:0] led_data1;
    reg  [7:0]  dec_err;
    reg         uart_en_r;
    reg         uart_rx_clr_r, uart_tx_clr_r, uart_tx_wr_r;
    reg  [7:0]  uart_tx_wdata_r;

    assign uart_en       = uart_en_r;
    assign uart_rx_clr   = uart_rx_clr_r;
    assign uart_tx_clr   = uart_tx_clr_r;
    assign uart_tx_wdata = uart_tx_wdata_r;
    assign uart_tx_wr    = uart_tx_wr_r;
    assign uart_rx_pop   = rd_fire && (widx == `SSP_RIDX_UART_RXDATA)
                           && uart_rx_avail;
    // R26: RXDATA read data = the combinational FIFO head (uart_rx_rnext),
    // muxed through q_reg and captured by q_hold on the SAME launch edge
    // that pops it -> the CPU sees the popped byte at launch+1.  (R25/H5
    // registered the head into a hold reg on that edge and fed the hold to
    // q_reg, so q_hold latched the OLD hold: every KEY returned the byte
    // from the previous pop.)  Empty-FIFO read returns 0.

    // escape hand-over: park request + console taken (D-14 hardware, R24).
    // Ordered AFTER the CTRL write decode below => a same-cycle CTRL write
    // loses to the escape (operator sovereignty, G-8 spirit).
    wire esc_take = uart_esc_evt & ssp_active & rv_ctrl_ok;
    // R44: OSD "Enter SSP Monitor" = the same hand-over, independent of OM
    // (an operator act in the menu, not a byte on the wire), with the console
    // routed by the OSD "SSP Console" choice.  The serial escape routes serial.
    wire osd_take = osd_enter & ssp_active & rv_ctrl_ok;
    // R50 (R49 B6): a breakpoint hit is the same hand-over -- park + console
    assign bp_take = bp_hit & ssp_active & rv_ctrl_ok;
    // D-48: a register write needs a park on an instruction boundary that
    // nothing else is using (step, engine cycle, trampoline, settle)
    wire reg_ok = park_act && at_boundary_q && rv_ctrl_ok && ssp_active
                  && !step_busy && !step_go && !seq_busy && rs_st == rs_idl
                  && !ctr_eff[`SSP_BIT_CTRL_TRAMP_EN];
    // WR_REG0..5: bit offset of the word written (32 x its index)
    wire [9:0] wr_k    = widx - `SSP_RIDX_WR_REG0;
    wire [7:0] wr_base = {wr_k[2:0], 5'd0};
    wire pnl_run;                          // panel RUN: drop the FW hold + console
    wire        pnl_ar_we, pnl_dr_we, pnl_pr_we, pnl_md_we, pnl_md_v, pnl_log;
    wire [27:0] pnl_ar_v, pnl_log_addr;
    wire [7:0]  pnl_dr_v, pnl_pr_v, pnl_log_data;
    wire [4:0]  pnl_evt_code;
    wire        pnl_evt_done, pnl_evt_rej, pnl_evt_err;

    always @(posedge clk) begin
        if (!rst_n) begin
            ctr      <= `SSP_CTRL_RESET_11;
            tramp_addr <= 16'd0; step_ctl <= 11'd0;
            step_err <= 1'b0; step_go <= 1'b0;
            bp0 <= 32'd0; bp1 <= 32'd0; bp2 <= 32'd0; bp3 <= 32'd0;
            bp_hook <= 4'd0;
            hist_en <= 1'b1; hist_idx <= 16'd0;
            bp_hit_r <= 7'd0; bp_hit_addr_r <= 28'd0; bp_hit_pc_r <= 16'd0;
            bp_pending <= 1'b0; bp_pend_x <= 1'b0;
            eng_log_addr <= 28'd0; eng_log_data <= 8'd0;
            fp_evt_code <= 5'd0; fp_evt_done <= 1'b0; fp_evt_rej <= 1'b0;
            fp_evt_err <= 1'b0; fp_enc_committed <= 8'd0;
            fp_enc_commit_evt <= 1'b0; fp_enc_dbl_evt <= 1'b0;
            step_go_pnl <= 1'b0; pnl_step_rej <= 1'b0;
            trap_ctl <= 3'd0; trap_addr_r <= 8'd0;
            trap_data <= 16'd0;
            mem_addr_r <= 28'd0; mem_data_w <= 8'd0;
            ar_r <= 28'd0; dr_r <= 8'd0; pr_r <= 8'd0; md_phys <= 1'b0;
            sd_addr <= 28'd0; sd_wdata <= 8'd0; sd_ctl <= 8'd0;
            conn_route <= `SSP_CONN_ROUTE_RESET_4;
            mbx0 <= 8'd0; mbx1 <= 8'd0; mbx2 <= 8'd0; mbx3 <= 8'd0;
            ssp_ctrl_r <= 4'd0; led_addr <= 8'd0; led_data0 <= 10'd0;
            led_data1 <= 24'd0;
            esc_char <= `SSP_ESC_CHAR_RESET_8;
            dec_err  <= `SSP_DEC_ERR_COUNT_RESET_8;
            irq_en   <= `SSP_IRQ_EN_RESET_12;
            uart_en_r <= (`SSP_UART_CTRL_RESET & 32'h1) != 0;
            uart_rx_clr_r <= 1'b0; uart_tx_clr_r <= 1'b0;
            uart_tx_wr_r  <= 1'b0; uart_tx_wdata_r <= 8'd0;
            halt_reason <= 4'd0; pc_latch <= 16'd0; snap_q <= 212'd0;
            esc_pending <= 1'b0;
            step_go_one <= 1'b0;
            rs_st <= rs_idl; wr_reg <= 212'd0; rs_pc <= 16'd0; rs_r <= 8'd0;
            rs_settled <= 1'b0; rs_err <= 1'b0; rs_load <= 1'b0;
            rs_dirset <= 1'b0; rs_unhalt <= 1'b0; rs_dirset_q <= 1'b0;
            wdg_run_kick <= 1'b0; wdg_park_kick <= 1'b0;
        end else begin
            uart_rx_clr_r <= 1'b0;               // self-clearing strobes
            uart_tx_clr_r <= 1'b0;
            uart_tx_wr_r  <= 1'b0;
            wdg_run_kick  <= 1'b0;
            wdg_park_kick <= 1'b0;
            step_go       <= 1'b0;
            step_go_pnl   <= 1'b0;
            step_go_one   <= 1'b0;
            pnl_step_rej  <= 1'b0;
            rs_dirset     <= 1'b0;
            rs_dirset_q   <= rs_dirset;

            // R50 read-clear registers (a same-cycle event below wins)
            if (rd_fire && (widx == `SSP_RIDX_BP_HIT)) bp_hit_r <= 7'd0;
            if (rd_fire && (widx == `SSP_RIDX_FP_EVT)) begin
                fp_evt_code <= 5'd0;  fp_evt_done <= 1'b0;
                fp_evt_rej  <= 1'b0;  fp_evt_err  <= 1'b0;
            end
            if (rd_fire && (widx == `SSP_RIDX_FP_ENC_STAT)) begin
                fp_enc_commit_evt <= 1'b0;  fp_enc_dbl_evt <= 1'b0;
            end

            if (rd_fire && (widx == `SSP_RIDX_HALT_REASON))
                halt_reason <= 4'd0;             // RC per CSV
            if (rd_fire && (widx == `SSP_RIDX_STEP_CTL))
                step_err <= 1'b0;                // RC per CSV (R39)
            if (step_to_err)                   // step phase watchdog expired
                step_err <= 1'b1;

            if (busrq_act & ~z_busack_n & ~park_act) begin   // park entry
                pc_latch    <= t80_reg[79:64];  // REG PC field (vector doc 1.1)
                snap_q      <= t80_reg;
                // a settle step re-park keeps the reason the park had
                halt_reason <= (rs_st != rs_idl) ? halt_reason
                            : bp_pending ? (bp_pend_x ? 4'd2   // R50: execute bp
                                                       : 4'd5)  //      data bp
                            : step_busy ? 4'd3         // step re-park (R39)
                            : esc_pending ? 4'd4        // escape
                            : 4'd1;                     // fw hold/stop
                esc_pending <= 1'b0;
                bp_pending  <= 1'b0;
            end
            // D-48: the registers just loaded become the snapshot
            if (rs_dirset_q) begin
                pc_latch <= t80_reg[79:64];
                snap_q   <= t80_reg;
            end

            // ---- D-48 register write: settle sequence, load, read-clear
            if (rd_fire && (widx == `SSP_RIDX_REG_CTL)) rs_err <= 1'b0;
            if (!park_act) rs_settled <= 1'b0;      // any release ends it
            if (rs_load) begin
                rs_load   <= 1'b0;
                rs_dirset <= 1'b1;
            end
            case (rs_st)
            rs_stp: if (!step_busy && !step_go) begin   // the step has ended
                        if (park_act && !step_to_err) rs_st <= rs_fix;
                        else begin                       // timeout / abort
                            rs_err <= 1'b1;
                            rs_st  <= rs_idl;
                        end
                    end
            rs_fix: begin
                        wr_reg <= {t80_reg[211:80], rs_pc, t80_reg[63:48],
                                   rs_r, t80_reg[39:0]};
                        rs_unhalt  <= 1'b0;
                        rs_load    <= 1'b1;
                        rs_settled <= 1'b1;
                        rs_st      <= rs_idl;
                    end
            default: ;
            endcase

            // R50: not while the panel holds the park -- a panel STOP or step
            // with the RV in reset is legitimate and keeps its own reason
            if (!rv_ctrl_ok && park_act && !pnl_ctl)
                halt_reason <= 4'd9;             // wdg_park expiry (D-13)

            // G aaaa completion: the injector delivered all 3 bytes -> disarm.
            // Ordered before the CTRL write decode: a same-cycle FW write
            // (re-arm) wins.
            if (tramp_done) ctr[`SSP_BIT_CTRL_TRAMP_EN] <= 1'b0;

            // R50 panel step (one INSN step): needs SSP_ACTIVE, not the RV
            if (pnl_step) begin
                if (step_busy || step_go || !park_act || !ssp_active
                    || seq_busy || tramp_arm || rs_st != rs_idl)
                    pnl_step_rej <= 1'b1;
                else begin
                    step_go     <= 1'b1;
                    step_go_pnl <= 1'b1;
                end
            end

            if (wr_fire) begin
                if (step_kick && !pnl_step) begin
                    // R39 arm/reject (parked-only per §9.1; engine idle; no
                    // trampoline armed; sequencer idle).  N=0 and the
                    // reserved MCYCLE/TSTATE modes reject with STEP_ERR.
                    if (step_busy || step_go || !park_act || !rv_ctrl_ok
                        || !ssp_active || rs_st != rs_idl
                        || seq_busy || ctr_eff[`SSP_BIT_CTRL_TRAMP_EN])
                        step_err <= 1'b1;
                    else if (mem_wdata[`SSP_HI_STEP_CTL_MODE-:2] != 2'd1
                             || mem_wdata[8:0] == 9'd0)
                        step_err <= 1'b1;
                    else begin
                        step_ctl <= mem_wdata[10:0];   // {MODE, N}; sequencer
                        step_go  <= 1'b1;              //      loads N from here
                    end
                end
                case (widx)
                `SSP_RIDX_CTRL: begin
                    // lane0 covers bits 0..7 (used: 0..5); lane1 8..10
                    if (mem_wmask[0]) ctr[5:0]  <= w[5:0];   // CTRL lane 0
                    if (mem_wmask[1]) ctr[10:8] <= w1[2:0];  // CTRL lane 1
                end
                `SSP_RIDX_TRAMP_ADDR: begin
                    if (mem_wmask[0]) tramp_addr[7:0]  <= w;
                    if (mem_wmask[1]) tramp_addr[15:8] <= w1;
                end
                // STEP_CTL: written only by the R39 kick decode above
                `SSP_RIDX_REG_CTL: if (mem_wmask[0]) begin      // D-48
                    if (w[`SSP_BIT_REG_CTL_COPY]) wr_reg <= t80_reg;
                    if (w[`SSP_BIT_REG_CTL_SETTLE]) begin
                        if (!reg_ok) rs_err <= 1'b1;
                        else begin
                            rs_pc       <= t80_reg[79:64];
                            rs_r        <= t80_reg[47:40];
                            rs_st       <= rs_stp;
                            step_go     <= 1'b1;
                            step_go_one <= 1'b1;
                        end
                    end else if (w[`SSP_BIT_REG_CTL_LOAD]) begin
                        if (!reg_ok || !rs_settled) rs_err <= 1'b1;
                        else begin
                            rs_load   <= 1'b1;   // after a same-write COPY
                            rs_unhalt <= w[`SSP_BIT_REG_CTL_UNHALT];
                        end
                    end
                end
                `SSP_RIDX_WR_REG0, `SSP_RIDX_WR_REG1, `SSP_RIDX_WR_REG2,
                `SSP_RIDX_WR_REG3, `SSP_RIDX_WR_REG4, `SSP_RIDX_WR_REG5: begin
                    if (mem_wmask[0]) wr_reg[wr_base      +: 8] <= w;
                    if (mem_wmask[1]) wr_reg[wr_base +  8 +: 8] <= w1;
                    if (mem_wmask[2]) wr_reg[wr_base + 16 +: 8] <= w2;
                    if (mem_wmask[3]) wr_reg[wr_base + 24 +: 8] <= w3;
                end
                `SSP_RIDX_WR_REG6: begin                        // 20 bits
                    if (mem_wmask[0]) wr_reg[199:192] <= w;
                    if (mem_wmask[1]) wr_reg[207:200] <= w1;
                    if (mem_wmask[2]) wr_reg[211:208] <= w2[3:0];
                end
                `SSP_RIDX_BP0: begin                // 32-bit: lanes 0..3 (R50)
                    if (mem_wmask[0]) bp0[7:0]   <= w;
                    if (mem_wmask[1]) bp0[15:8]  <= w1;
                    if (mem_wmask[2]) bp0[23:16] <= w2;
                    if (mem_wmask[3]) bp0[31:24] <= w3;
                end
                `SSP_RIDX_BP1: begin
                    if (mem_wmask[0]) bp1[7:0]   <= w;
                    if (mem_wmask[1]) bp1[15:8]  <= w1;
                    if (mem_wmask[2]) bp1[23:16] <= w2;
                    if (mem_wmask[3]) bp1[31:24] <= w3;
                end
                `SSP_RIDX_BP2: begin
                    if (mem_wmask[0]) bp2[7:0]   <= w;
                    if (mem_wmask[1]) bp2[15:8]  <= w1;
                    if (mem_wmask[2]) bp2[23:16] <= w2;
                    if (mem_wmask[3]) bp2[31:24] <= w3;
                end
                `SSP_RIDX_BP3: begin
                    if (mem_wmask[0]) bp3[7:0]   <= w;
                    if (mem_wmask[1]) bp3[15:8]  <= w1;
                    if (mem_wmask[2]) bp3[23:16] <= w2;
                    if (mem_wmask[3]) bp3[31:24] <= w3;
                end
                `SSP_RIDX_TRAP_CTL:   if (mem_wmask[0]) trap_ctl  <= w[2:0];
                `SSP_RIDX_TRAP_ADDR:  if (mem_wmask[0]) trap_addr_r <= w;
                `SSP_RIDX_TRAP_DATA: begin
                    if (mem_wmask[0]) trap_data[7:0]   <= w;
                    if (mem_wmask[1]) trap_data[15:8]  <= w1;
                end
                `SSP_RIDX_MEM_ADDR: begin       // 28-bit: lanes 0..3
                    if (mem_wmask[0]) mem_addr_r[7:0]   <= w;
                    if (mem_wmask[1]) mem_addr_r[15:8]  <= w1;
                    if (mem_wmask[2]) mem_addr_r[23:16] <= w2;
                    if (mem_wmask[3]) mem_addr_r[27:24] <= w3[3:0];
                end
                `SSP_RIDX_MEM_DATA:   if (mem_wmask[0]) mem_data_w <= w;
                `SSP_RIDX_MD:         if (mem_wmask[0]) md_phys    <= w[0];
                `SSP_RIDX_AR: begin
                    if (mem_wmask[0]) ar_r[7:0]   <= w;
                    if (mem_wmask[1]) ar_r[15:8]  <= w1;
                    if (mem_wmask[2]) ar_r[23:16] <= w2;
                    if (mem_wmask[3]) ar_r[27:24] <= w3[3:0];
                end
                `SSP_RIDX_DR:         if (mem_wmask[0]) dr_r <= w;
                `SSP_RIDX_PR:         if (mem_wmask[0]) pr_r <= w;
                `SSP_RIDX_SD_ADDR: begin
                    if (mem_wmask[0]) sd_addr[7:0]   <= w;
                    if (mem_wmask[1]) sd_addr[15:8]  <= w1;
                    if (mem_wmask[2]) sd_addr[23:16] <= w2;
                    if (mem_wmask[3]) sd_addr[27:24] <= w3[3:0];
                end
                `SSP_RIDX_SD_WDATA:   if (mem_wmask[0]) sd_wdata <= w;
                `SSP_RIDX_SD_CTL:     if (mem_wmask[0]) sd_ctl   <= w & 8'h01;
                `SSP_RIDX_WDG_RUN_KICK:  wdg_run_kick  <= 1'b1;
                `SSP_RIDX_WDG_PARK_KICK: wdg_park_kick <= 1'b1;
                `SSP_RIDX_IRQ_EN:   begin
                    if (mem_wmask[0]) irq_en[7:0]   <= w;
                    if (mem_wmask[1]) irq_en[11:8]  <= w1[3:0];
                end
                `SSP_RIDX_CONN_ROUTE: if (mem_wmask[0]) conn_route <= w[3:0];
                `SSP_RIDX_MBX0:       if (mem_wmask[0]) mbx0 <= w;
                `SSP_RIDX_MBX1:       if (mem_wmask[0]) mbx1 <= w;
                `SSP_RIDX_MBX2:       if (mem_wmask[0]) mbx2 <= w;
                `SSP_RIDX_MBX3:       if (mem_wmask[0]) mbx3 <= w;
                `SSP_RIDX_SSP_CTRL:   if (mem_wmask[0]) ssp_ctrl_r <= w[3:0];
                `SSP_RIDX_LED_ADDR:   if (mem_wmask[0]) led_addr   <= w;
                `SSP_RIDX_LED_DATA0: begin
                    if (mem_wmask[0]) led_data0[7:0]  <= w;
                    if (mem_wmask[1]) led_data0[9:8]  <= w1[1:0];
                end
                `SSP_RIDX_LED_DATA1: begin
                    if (mem_wmask[0]) led_data1[7:0]   <= w;
                    if (mem_wmask[1]) led_data1[15:8]  <= w1;
                    if (mem_wmask[2]) led_data1[23:16] <= w2;
                end
                `SSP_RIDX_ESC_CHAR:   if (mem_wmask[0]) esc_char <= w;
                `SSP_RIDX_HIST_CTL:   if (mem_wmask[0]) hist_en <= w[0];
                `SSP_RIDX_BP_HOOK:    if (mem_wmask[0]) bp_hook <= w[3:0];
                `SSP_RIDX_HIST_IDX: begin
                    if (mem_wmask[0]) hist_idx[7:0]  <= w;
                    if (mem_wmask[1]) hist_idx[15:8] <= w1;
                end
                `SSP_RIDX_UART_TXDATA: if (mem_wmask[0]) begin
                                          uart_tx_wdata_r <= w;
                                          uart_tx_wr_r    <= 1'b1;
                                      end
                `SSP_RIDX_UART_CTRL:  if (mem_wmask[0]) begin
                                          uart_en_r     <= w[0];
                                          uart_rx_clr_r <= w[1];
                                          uart_tx_clr_r <= w[2];
                                      end
                default: ;                     // RO/WO/counted below
                endcase
            end

            if ((rd_fire || wr_fire) && !offset_known(widx)
                && dec_err != 8'hFF)
                dec_err <= dec_err + 8'd1;     // saturating (CSV 0xFF0)

            // R50 front panel: shared registers (the panel wins a same-cycle
            // firmware write), the log, events, the encoder commit, and RUN,
            // which drops the firmware's hold and console bits (the panel's
            // intent to resume wins over a FW park, G-8, unless PANEL_LOCK --
            // the engine checks the lock).
            if (pnl_ar_we) ar_r    <= pnl_ar_v;
            if (pnl_dr_we) dr_r    <= pnl_dr_v;
            if (pnl_pr_we) pr_r    <= pnl_pr_v;
            if (pnl_md_we) md_phys <= pnl_md_v;
            if (pnl_log) begin
                eng_log_addr <= pnl_log_addr;
                eng_log_data <= pnl_log_data;
            end
            if (pnl_evt) begin
                fp_evt_code <= pnl_evt_code;
                fp_evt_done <= pnl_evt_done;
                fp_evt_rej  <= pnl_evt_rej;
                fp_evt_err  <= pnl_evt_err;
            end
            if (fp_enc_commit) begin
                fp_enc_committed  <= fp_enc_cnt;
                fp_enc_commit_evt <= 1'b1;
                ssp_ctrl_r[3:1]   <= fp_enc_cnt[2:0];   // SSP_CTRL.PAGE
                fp_evt_code <= 5'd20;  fp_evt_done <= 1'b1;
                fp_evt_rej  <= 1'b0;   fp_evt_err  <= 1'b0;
            end
            if (fp_enc_dbl) fp_enc_dbl_evt <= 1'b1;
            if (pnl_run && ssp_active) begin
                ctr[`SSP_BIT_CTRL_Z_BUSRQ_N]   <= 1'b0;
                ctr[`SSP_BIT_CTRL_CONSOLE_OWN] <= 1'b0;
            end

            // R50 breakpoint hit: latches, then the hand-over (below)
            if (bp_take) begin
                bp_hit_r      <= bp_hit_r | {bp_hit_type[2], bp_hit_type[1],
                                             bp_hit_type[0], bp_hit_slots};
                bp_hit_addr_r <= bp_hit_addr;
                bp_hit_pc_r   <= bp_hit_pc;
                if (!park_act) begin
                    bp_pending <= 1'b1;
                    bp_pend_x  <= bp_pend_x | bp_hit_type[0];
                end
            end
            if (busrq_act & ~z_busack_n & ~park_act)   // consumed at park entry
                bp_pend_x <= 1'b0;

            // Escape hand-over LAST: a same-cycle CTRL write loses to the
            // escape (operator sovereignty; D-14 hardware hand-over, R25).
            // R50: a breakpoint hit hands over the same way (R49 B6) but
            // keeps the console routing the firmware chose.
            // A hit of only HOOK slots (BP_HOOK) parks the Z80 but leaves its
            // console alone: firmware runs the slot's Forth word and releases.
            if (bp_take) begin
                ctr[`SSP_BIT_CTRL_Z_BUSRQ_N]    <= 1'b1;
                if ((bp_hit_slots & ~bp_hook) != 4'd0)
                    ctr[`SSP_BIT_CTRL_CONSOLE_OWN] <= 1'b1;
            end
            if (esc_take || osd_take) begin
                if (!park_act) esc_pending       <= 1'b1;
                ctr[`SSP_BIT_CTRL_Z_BUSRQ_N]    <= 1'b1;
                ctr[`SSP_BIT_CTRL_CONSOLE_OWN]  <= 1'b1;
                conn_route <= (osd_take && osd_vid) ? 4'b1010    // video
                                                    : 4'b0101;   // serial
            end
        end
    end

    // ------------------------------------------------ breakpoints (R50) ---
    assign bp_cfg  = {bp3, bp2, bp1, bp0};

    // ---- instruction history (ssp_hist; T command) --------------------------
    // HIST_CTL.CLR is a one-clock pulse from a write of 1 to bit 1; HIST_IDX
    // selects the entry HIST_ENT0/1 show (registered in the buffer, so the data
    // follows the index by one clock -- firmware reads many clocks later).
    localparam [4:0] HIST_AW5 = HIST_AW;
    localparam [4:0] HIST_RW5 = HIST_RW;
    reg         hist_en;
    reg  [15:0] hist_idx;
    wire        hist_clr = wr_fire && (widx == `SSP_RIDX_HIST_CTL)
                           && mem_wmask[0] && w[1];
    wire [HIST_AW:0] hist_count;
    wire [27:0] hist_phys_q;
    wire [1:0]  hist_frame;
    wire [9:0]  hist_rep;
    wire [111:0] hist_regs_q;
    wire        hist_regs_ok;
    ssp_hist #(.AW(HIST_AW), .RW(HIST_RW)) u_hist (
        .clk (clk), .rst_n (rst_n),
        .en (hist_en), .clr (hist_clr),
        .ev (hist_ev), .ev_addr (hist_addr), .ev_phys (hist_phys),
        .ev_regs (hist_regs),
        .rd_idx (hist_idx), .count (hist_count),
        .rd_phys (hist_phys_q), .rd_frame (hist_frame), .rd_rep (hist_rep),
        .rd_regs (hist_regs_q), .rd_regs_ok (hist_regs_ok)
    );
    assign bp_arm  = ssp_active & rv_ctrl_ok;     // = the FW park gating (B1)
    assign bp_xsup = step_busy;                   // step / continue (B5)
    assign reg_dir     = wr_reg;                  // D-48 register write
    assign reg_dirset  = rs_dirset;
    assign reg_unhalt  = rs_unhalt;
    assign reg_nop_inj = (rs_st == rs_stp);

    // ------------------------------------------------ virtual board (R51) --
    // The firmware's stand-in for the panel board: FP_VFRAMEn are the switch
    // positions, fp_capture scans them exactly as it scans the real chain.
    // FP_VFRAME1.ESC is a dead-man -- it disables the monitor (SSP_ACTIVE)
    // and with it the console of the firmware that set it, so the hardware
    // clears it VESC_T after it was set; a write that keeps it set does not
    // extend that.
    reg         vp_en;
    reg  [31:0] vp_f0, vp_f1;
    reg  [7:0]  vp_f2;
    reg  [26:0] vp_esc_t;
    reg  [15:0] scan_frames;
    reg         scan_valid;
    wire        vp_wr1 = wr_fire && (widx == `SSP_RIDX_FP_VFRAME1);
    always @(posedge clk) begin
        if (!rst_n) begin
            vp_en <= `SSP_FP_VCTRL_RESET_1;  vp_f0 <= `SSP_FP_VFRAME0_RESET;
            vp_f1 <= `SSP_FP_VFRAME1_RESET;
            vp_f2 <= `SSP_FP_VFRAME2_RESET_8;
            vp_esc_t <= 27'd0;  scan_frames <= 16'd0;  scan_valid <= 1'b0;
        end else begin
            if (wr_fire && (widx == `SSP_RIDX_FP_VCTRL) && mem_wmask[0])
                vp_en <= w[0];
            if (wr_fire && (widx == `SSP_RIDX_FP_VFRAME0)) begin
                if (mem_wmask[0]) vp_f0[7:0]   <= w;
                if (mem_wmask[1]) vp_f0[15:8]  <= w1;
                if (mem_wmask[2]) vp_f0[23:16] <= w2;
                if (mem_wmask[3]) vp_f0[31:24] <= w3;
            end
            if (wr_fire && (widx == `SSP_RIDX_FP_VFRAME2) && mem_wmask[0])
                vp_f2 <= w;
            if (vp_wr1) begin
                if (mem_wmask[0]) vp_f1[7:0]   <= w;
                if (mem_wmask[1]) vp_f1[15:8]  <= w1;
                if (mem_wmask[2]) vp_f1[23:16] <= w2;
                if (mem_wmask[3]) vp_f1[31:24] <= w3;
            end
            // dead-man: runs while ESC is set, from the write that set it
            if (!vp_f1[`SSP_BIT_FP_VFRAME1_ESC]) vp_esc_t <= 27'd0;
            else if (vp_esc_t == VESC_T - 27'd1) begin
                vp_esc_t <= 27'd0;
                if (!(vp_wr1 && mem_wmask[0]))
                    vp_f1[`SSP_BIT_FP_VFRAME1_ESC] <= 1'b0;
            end else vp_esc_t <= vp_esc_t + 27'd1;
            if (fp_frame_tick) begin
                scan_frames <= scan_frames + 16'd1;
                scan_valid  <= fp_frame_valid;
            end
        end
    end
    assign fp_ven    = vp_en;
    assign fp_vframe = {vp_f2, vp_f1, vp_f0};

    // ------------------------------------------------ front panel (R50) ---
    fp_engine u_fp (
        .clk (clk), .rst_n (rst_n),
        .fp_present (fp_present), .fp_sw (fp_sw), .fp_fn (fp_fn),
        .ssp_active (ssp_active),
        .panel_lock (ctr_eff[`SSP_BIT_CTRL_PANEL_LOCK]),
        .parked (park_act), .seq_busy (seq_busy),
        .step_busy (step_busy | step_go),
        .step_err (pnl_step_rej | step_to_err),
        .tramp_done (tramp_done),
        .ar (ar_r), .pr (pr_r), .md (md_phys),
        .pnl_stop (pnl_stop), .pnl_hold (pnl_hold),
        .pnl_kick (pnl_kick), .pnl_rnw (pnl_rnw), .pnl_isio (pnl_isio),
        .pnl_phys (pnl_phys), .pnl_addr (pnl_addr), .pnl_wdata (pnl_wdata),
        .pnl_done (pnl_done), .pnl_err (pnl_err), .pnl_rdata (rd_cap),
        .pnl_step (pnl_step), .pnl_vent (pnl_vent), .pnl_tramp (pnl_tramp),
        .pnl_target (pnl_target), .pnl_sysrst (pnl_sysrst), .pnl_run (pnl_run),
        .pnl_busy (pnl_busy),
        .ar_we (pnl_ar_we), .ar_v (pnl_ar_v), .dr_we (pnl_dr_we), .dr_v (pnl_dr_v),
        .pr_we (pnl_pr_we), .pr_v (pnl_pr_v), .md_we (pnl_md_we), .md_v (pnl_md_v),
        .log_we (pnl_log), .log_addr (pnl_log_addr), .log_data (pnl_log_data),
        .evt (pnl_evt), .evt_code (pnl_evt_code), .evt_done (pnl_evt_done),
        .evt_rej (pnl_evt_rej), .evt_err (pnl_evt_err)
    );

    // ------------------------------------------------ STATUS --------------
    wire [22:0] status_bits;
    assign status_bits[`SSP_BIT_STATUS_BUSACK]        = ~z_busack_n;
    assign status_bits[`SSP_BIT_STATUS_HALT_N]        = z_halt_n;
    assign status_bits[`SSP_BIT_STATUS_M1_N]          = z_m1_n;
    assign status_bits[`SSP_HI_STATUS_MC-:3]          = z_mc;
    assign status_bits[`SSP_HI_STATUS_TS-:3]          = z_ts;
    assign status_bits[`SSP_BIT_STATUS_ALT]           = z_alt;
    assign status_bits[`SSP_BIT_STATUS_CPU_RUNNING]   = z_reset_n & ~park_act;
    assign status_bits[`SSP_BIT_STATUS_SSP_ACTIVE]    = ssp_active;
    assign status_bits[`SSP_BIT_STATUS_S32]           = s32_disable;
    assign status_bits[`SSP_BIT_STATUS_FW_CONSOLE_OK] = console_own;
    assign status_bits[`SSP_BIT_STATUS_ENG_STOP_LATCH]= pnl_stop;   // R50 panel STOP latch
    assign status_bits[`SSP_BIT_STATUS_SEQ_BUSY]      = seq_busy;
    assign status_bits[`SSP_BIT_STATUS_WDG_DEAD]      = ~park_dead_l;
    assign status_bits[`SSP_BIT_STATUS_AT_BOUNDARY]   = at_boundary_q;
    assign status_bits[`SSP_BIT_STATUS_OSD_ESC_EN]    = osd_esc_en;
    assign status_bits[`SSP_BIT_STATUS_RV_TRAP]       = 1'b0; // gracilis, D-37
    assign status_bits[`SSP_BIT_STATUS_RV_ALIVE]      = rv_alive;
    // step_go covers the arm cycle so a FW poll right after the kick store
    // can never see "idle" before the sequencer has started (review B5).
    assign status_bits[`SSP_BIT_STATUS_STEP_BUSY]     = step_busy | step_go;
    // R47: the raw request (what FW asked), ungated, for observability
    assign status_bits[`SSP_BIT_STATUS_SYS_RST]       = ctr[`SSP_BIT_CTRL_SYS_RST_REQ];

    // ------------------------------------------------ read mux ------------
    reg  [31:0] q_reg;                 // combinational read at launch
    always @* begin
        case (widx)
        `SSP_RIDX_ID:            q_reg = `SSP_ID_RESET;
        `SSP_RIDX_CTRL:          q_reg = {21'd0, ctr};
        `SSP_RIDX_TRAMP_ADDR:    q_reg = {16'd0, tramp_addr};
        `SSP_RIDX_STATUS:        q_reg = {9'd0, status_bits};
        `SSP_RIDX_HALT_REASON:   q_reg = {28'd0, halt_reason};
        `SSP_RIDX_PC_LATCH:      q_reg = {16'd0, pc_latch};
        `SSP_RIDX_SNAP_REG0:     q_reg = snap_q[31:0];
        `SSP_RIDX_SNAP_REG1:     q_reg = snap_q[63:32];
        `SSP_RIDX_SNAP_REG2:     q_reg = snap_q[95:64];
        `SSP_RIDX_SNAP_REG3:     q_reg = snap_q[127:96];
        `SSP_RIDX_SNAP_REG4:     q_reg = snap_q[159:128];
        `SSP_RIDX_SNAP_REG5:     q_reg = snap_q[191:160];
        `SSP_RIDX_SNAP_REG6:     q_reg = {12'd0, snap_q[211:192]};
        `SSP_RIDX_LIVE_REG0:     q_reg = t80_reg[31:0];
        `SSP_RIDX_LIVE_REG1:     q_reg = t80_reg[63:32];
        `SSP_RIDX_LIVE_REG2:     q_reg = t80_reg[95:64];
        `SSP_RIDX_LIVE_REG3:     q_reg = t80_reg[127:96];
        `SSP_RIDX_LIVE_REG4:     q_reg = t80_reg[159:128];
        `SSP_RIDX_LIVE_REG5:     q_reg = t80_reg[191:160];
        `SSP_RIDX_LIVE_REG6:     q_reg = {12'd0, t80_reg[211:192]};
        `SSP_RIDX_STEP_CTL:      q_reg = {19'd0, step_err, 1'b0, step_ctl};
        `SSP_RIDX_BP0:           q_reg = bp0;
        `SSP_RIDX_BP1:           q_reg = bp1;
        `SSP_RIDX_BP2:           q_reg = bp2;
        `SSP_RIDX_BP3:           q_reg = bp3;
        `SSP_RIDX_BP_HIT:        q_reg = {25'd0, bp_hit_r};
        `SSP_RIDX_BP_HIT_ADDR:   q_reg = {4'd0, bp_hit_addr_r};
        `SSP_RIDX_BP_HIT_PC:     q_reg = {16'd0, bp_hit_pc_r};
        `SSP_RIDX_TRAP_CTL:      q_reg = {29'd0, trap_ctl};
        `SSP_RIDX_TRAP_ADDR:     q_reg = {24'd0, trap_addr_r};
        `SSP_RIDX_TRAP_DATA:     q_reg = {16'd0, trap_data};
        `SSP_RIDX_MEM_CTL:       q_reg = {31'd0, seq_busy};
        `SSP_RIDX_MEM_ADDR:      q_reg = {4'd0, mem_addr_r};
        `SSP_RIDX_MEM_DATA:      q_reg = {24'd0, mem_data_out};
        `SSP_RIDX_MD:            q_reg = {31'd0, md_phys};
        `SSP_RIDX_AR:            q_reg = {4'd0, ar_r};
        `SSP_RIDX_DR:            q_reg = {24'd0, dr_r};
        `SSP_RIDX_PR:            q_reg = {24'd0, pr_r};
        `SSP_RIDX_ENG_STAT:      q_reg = {26'd0, eng_err, 1'b0, eng_stat_last_op};
        `SSP_RIDX_ENG_LOG_ADDR:  q_reg = {4'd0, eng_log_addr};
        `SSP_RIDX_ENG_LOG_DATA:  q_reg = {24'd0, eng_log_data};
        `SSP_RIDX_SD_CTL:        q_reg = {30'd0, sd_ctl[1:0]};
        `SSP_RIDX_WDG_STAT:      q_reg = {29'd0, wdg_park_arm,
                                          park_dead_l, run_expired_l};
        // R50: IRQ_EN / IRQ_PENDING were missing from this mux (they read 0
        // since P1a; nothing read them until the monitor's breakpoint wait)
        `SSP_RIDX_IRQ_EN:        q_reg = {20'd0, irq_en};
        `SSP_RIDX_IRQ_PENDING:   q_reg = {20'd0, irq_pending};
        `SSP_RIDX_CONN_ROUTE:    q_reg = {28'd0, conn_route};
        `SSP_RIDX_MBX0:          q_reg = {24'd0, mbx0};
        `SSP_RIDX_MBX1:          q_reg = {24'd0, mbx1};
        `SSP_RIDX_MBX2:          q_reg = {24'd0, mbx2};
        `SSP_RIDX_MBX3:          q_reg = {24'd0, mbx3};
        `SSP_RIDX_SSP_CTRL:      q_reg = {28'd0, ssp_ctrl_r};
        `SSP_RIDX_LED_ADDR:      q_reg = {24'd0, led_addr};
        `SSP_RIDX_LED_DATA0:     q_reg = {22'd0, led_data0};
        `SSP_RIDX_LED_DATA1:     q_reg = {8'd0, led_data1};
        `SSP_RIDX_FP_SW:         q_reg = fp_sw;
        `SSP_RIDX_FP_FN:         q_reg = {14'd0, fp_fn};
        `SSP_RIDX_FP_ENC_CNT:    q_reg = {24'd0, fp_enc_cnt};
        `SSP_RIDX_FP_ENC_STAT:   q_reg = {19'd0, fp_enc_commit_evt, fp_enc_dbl_evt,
                                          fp_enc_committed[2:0], fp_enc_committed};
        `SSP_RIDX_FP_EVT:        q_reg = {22'd0, s32_disable, fp_present,
                                          fp_evt_err, fp_evt_rej, fp_evt_done,
                                          fp_evt_code};
        `SSP_RIDX_FP_VCTRL:      q_reg = {31'd0, vp_en};
        `SSP_RIDX_FP_VFRAME0:    q_reg = vp_f0;
        `SSP_RIDX_FP_VFRAME1:    q_reg = vp_f1;
        `SSP_RIDX_FP_VFRAME2:    q_reg = {24'd0, vp_f2};
        `SSP_RIDX_FP_SCAN:       q_reg = {13'd0, vp_en, fp_present, scan_valid,
                                          scan_frames};
        `SSP_RIDX_FP_RAW0:       q_reg = fp_frame[31:0];
        `SSP_RIDX_FP_RAW1:       q_reg = fp_frame[63:32];
        `SSP_RIDX_FP_RAW2:       q_reg = {24'd0, fp_frame[71:64]};
        `SSP_RIDX_HIST_CTL:      q_reg = {31'd0, hist_en};
        `SSP_RIDX_HIST_STAT:     q_reg = {6'd0, HIST_RW5, HIST_AW5,
                                          {(16-(HIST_AW+1)){1'b0}}, hist_count};
        `SSP_RIDX_HIST_IDX:      q_reg = {16'd0, hist_idx};
        `SSP_RIDX_HIST_ENT0:     q_reg = {2'd0, hist_frame, hist_phys_q};
        `SSP_RIDX_HIST_ENT1:     q_reg = {21'd0, hist_regs_ok, hist_rep};
        `SSP_RIDX_HIST_ENT2:     q_reg = {hist_regs_q[111:104], hist_regs_q[103:96],
                                          hist_regs_q[95:88],   hist_regs_q[87:80]};
        `SSP_RIDX_HIST_ENT3:     q_reg = {hist_regs_q[79:72],   hist_regs_q[71:64],
                                          hist_regs_q[63:56],   hist_regs_q[55:48]};
        `SSP_RIDX_HIST_ENT4:     q_reg = hist_regs_q[47:16];
        `SSP_RIDX_HIST_ENT5:     q_reg = {16'd0, hist_regs_q[15:0]};
        `SSP_RIDX_BP_HOOK:       q_reg = {28'd0, bp_hook};
        `SSP_RIDX_WR_REG0:       q_reg = wr_reg[31:0];
        `SSP_RIDX_WR_REG1:       q_reg = wr_reg[63:32];
        `SSP_RIDX_WR_REG2:       q_reg = wr_reg[95:64];
        `SSP_RIDX_WR_REG3:       q_reg = wr_reg[127:96];
        `SSP_RIDX_WR_REG4:       q_reg = wr_reg[159:128];
        `SSP_RIDX_WR_REG5:       q_reg = wr_reg[191:160];
        `SSP_RIDX_WR_REG6:       q_reg = {12'd0, wr_reg[211:192]};
        `SSP_RIDX_REG_CTL:       q_reg = {23'd0, rs_err, 2'd0, rs_settled,
                                          rs_st != rs_idl, 4'd0};
        `SSP_RIDX_FILE_BASE:     q_reg = {4'd0, file_base};
        `SSP_RIDX_FILE_LEN:      q_reg = {8'd0, file_len};
        `SSP_RIDX_FILE_STAT:     q_reg = file_stat;
        `SSP_RIDX_ESC_CHAR:      q_reg = {24'd0, esc_char};
        `SSP_RIDX_TICK_US:       q_reg = tick_us;
        `SSP_RIDX_UART_RXDATA:   q_reg = {24'd0, uart_rx_avail ? uart_rx_rnext
                                                             : 8'h00};
        `SSP_RIDX_UART_STAT:     q_reg = {29'd0, uart_rx_overrun,
                                         uart_rx_avail, uart_tx_ready};
        `SSP_RIDX_UART_CTRL:     q_reg = {31'd0, uart_en_r};
        `SSP_RIDX_DEC_ERR_COUNT: q_reg = {24'd0, dec_err};
        default:                 q_reg = 32'h0;    // phased regions read 0
        endcase
    end

    reg  [31:0] q_hold;               // launch+1 presentation (D-36)
    reg         rr_bridge;
    always @(posedge clk) begin
        rr_bridge <= mem_rstrb && is_bridge;
        q_hold    <= q_reg;
    end
    assign mem_rdata = rr_bridge ? q_hold : 32'h0;

endmodule
