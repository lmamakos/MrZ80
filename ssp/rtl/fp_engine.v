// fp_engine.v -- front-panel macro sequencer (D-18/D-30, SSP_DESIGN 11.3;
// built R50).  Hardware, so every lever works with the RV core in reset or
// dead (P-B): it depends on SSP_ACTIVE only, never on the firmware.
//
// Input: the debounced panel frame from fp_capture (toggles S31..S0 and the 18
// SPDT function lines, F1+ at fn[0] ... F9- at fn[17]), already forced to all
// zero while no board is present.  A function runs on the RISING edge of its
// line; the first frame after the board appears (or after reset) is the
// baseline and runs nothing, so a lever held thrown at power-up -- or a held
// RESET SYSTEM lever coming out of the reset it caused -- never fires (R49 P1).
// Edges that arrive while a macro runs are queued (one per line), so nothing
// is lost; the lowest-numbered line runs first.
//
// Each lever is a macro over the bridge's primitives (a "panel port"):
//   park     pnl_stop (the STOP latch) / pnl_hold (transient: an EXAMINE on a
//            running Z80 parks it, does the cycle and lets it go)
//   cycle    pnl_kick {rnw, isio, phys, addr, wdata} -> pnl_done/pnl_err/rdata
//            on the bridge's engine (logical) or the parked physical client
//   step     pnl_step -> the R39 INSN step sequencer (step_busy, step_to_err)
//   reset    pnl_vent + pnl_tramp/pnl_target (the G aaaa machinery), pnl_sysrst
//   resume   pnl_run: the bridge drops CTRL's hold and console bits
//   regs     AR/DR/PR/MD writes (shared with the firmware, G-3), ENG_LOG, FP_EVT
// Function codes (FP_EVT.CODE):
//   1 F1+ EXAMINE        DR <- mem[AR]
//   2 F1- EXAMINE NEXT   AR <- AR+1, then EXAMINE
//   3 F2+ DEPOSIT        DR <- S7..S0, mem[AR] <- DR
//   4 F2- DEPOSIT NEXT   AR <- AR+1, then DEPOSIT
//   5 F3+ PORT READ      DR <- in(PR)
//   6 F3- PORT READ NEXT PR <- PR+1, then PORT READ
//   7 F4+ PORT WRITE     DR <- S7..S0, out(PR) <- DR
//   8 F4- PORT WRITE NXT PR <- PR+1, then PORT WRITE
//   9 F5+ LOAD ADDRESS   MD <- S31; AR <- S27..S0 (physical) or S15..S0
//  10 F5- LOAD PORT      PR <- S7..S0
//  11 F6+ RESET CPU      vent + JP $0000 (trampoline); a stopped Z80 stays
//                        parked AT $0000 with nothing executed, a running one
//                        runs from $0000 (SSP_DESIGN 7.3/7.4)
//  12 F6- RESET SYSTEM   sys_rst_req (the OSD Reset depth, OQ-10)
//  13 F7+ RUN            refused while PANEL_LOCK; a parked Z80 first steps
//                        one instruction (execute breakpoints suppressed, so
//                        RUN leaves a breakpoint it is stopped on), then the
//                        STOP latch and the firmware's hold are released
//  19 F7+ with S30       START-AT-A: JP AR[15:0] through the trampoline;
//                        refused while PANEL_LOCK
//  14 F7- STOP           STOP latch set (park at the next boundary)
//  15 F8+ STEP INSN      one instruction; refused unless parked
//  16 F8- STEP CYCLE     refused (machine-cycle stepping is shelved)
//  17 F9+ MMU EXAMINE    frame n = S1:S0: in($B0+n), in($B4+n) -> ENG_LOG
//                        (ADDR = page << 14, DATA = n)
//  18 F9- MMU DEPOSIT    out($B0+n) <- S21..S14, out($B4+n) <- S27..S22
// Not built here (owner UX rulings pending, R49): S28 BP-ARM (D-42 slots are
// 28-bit physical with a type), S29 FREEZE (lamp export not built).
//
// Losing SSP_ACTIVE (OSD OK off, or the panel's own escape toggle) drops the
// STOP latch and abandons a macro: the bridge then releases every Z80 control.

`timescale 1 ns / 1 ps

module fp_engine #(
    parameter [23:0] PARK_TIMEOUT = 24'd4_000_000   // 80 ms for a park / step
) (
    input  wire        clk,
    input  wire        rst_n,

    // panel frame (fp_capture, debounced, zero while no board)
    input  wire        fp_present,
    input  wire [31:0] fp_sw,
    input  wire [17:0] fp_fn,

    // bridge state
    input  wire        ssp_active,
    input  wire        panel_lock,      // CTRL.PANEL_LOCK (effective)
    input  wire        parked,          // BusAck confirmed
    input  wire        seq_busy,        // engine / physical client busy
    input  wire        step_busy,
    input  wire        step_err,        // 1-clk: step rejected or timed out
    input  wire        tramp_done,
    input  wire [27:0] ar,
    input  wire [7:0]  pr,
    input  wire        md,

    // panel port: park, cycle, step, reset, resume
    output reg         pnl_stop,
    output reg         pnl_hold,
    output reg         pnl_kick,
    output reg         pnl_rnw,
    output reg         pnl_isio,
    output reg         pnl_phys,
    output reg  [27:0] pnl_addr,
    output reg  [7:0]  pnl_wdata,
    input  wire        pnl_done,
    input  wire        pnl_err,
    input  wire [7:0]  pnl_rdata,
    output reg         pnl_step,
    output reg         pnl_vent,
    output reg         pnl_tramp,
    output reg  [15:0] pnl_target,
    output reg         pnl_sysrst,
    output reg         pnl_run,
    output wire        pnl_busy,

    // shared registers and logs
    output reg         ar_we,
    output reg  [27:0] ar_v,
    output reg         dr_we,
    output reg  [7:0]  dr_v,
    output reg         pr_we,
    output reg  [7:0]  pr_v,
    output reg         md_we,
    output reg         md_v,
    output reg         log_we,
    output reg  [27:0] log_addr,
    output reg  [7:0]  log_data,
    output reg         evt,
    output reg  [4:0]  evt_code,
    output reg         evt_done,
    output reg         evt_rej,
    output reg         evt_err
);

    // ------------------------------------------------ edges + queue -------
    reg  [17:0] fn_q;
    reg         base_ok;              // baseline taken since the board appeared
    reg  [17:0] pend;
    wire [17:0] rise = fp_fn & ~fn_q & {18{base_ok}};

    // lowest pending line (31 = none)
    reg  [4:0]  pick;
    reg  [4:0]  kk;
    always @* begin
        pick = 5'd31;
        for (kk = 5'd17; kk != 5'd31; kk = kk - 5'd1)
            if (pend[kk]) pick = kk;
    end

    // ------------------------------------------------ macro FSM -----------
    localparam [3:0] E_IDLE  = 4'd0,
                     E_PARK  = 4'd1,   // waiting for the Z80 to park
                     E_KICK  = 4'd2,   // waiting for the engine, then kick
                     E_WAIT  = 4'd3,   // waiting for the cycle to finish
                     E_STEP  = 4'd4,   // step kicked, waiting for it to end
                     E_VENT  = 4'd5,   // reset vent held
                     E_TRMP  = 4'd6,   // waiting for the injected JP
                     E_SYS   = 4'd7,   // system reset request held
                     E_STOP  = 4'd8,   // STOP: waiting for the park
                     E_DONE  = 4'd9;
    reg  [3:0]  st;
    reg  [4:0]  code;                  // FP_EVT code of the running macro
    reg  [1:0]  nops;                  // cycles left in this macro (1 or 2)
    reg         op2_rnw, op2_isio;     // the second cycle (MMU macros)
    reg  [27:0] op2_addr;
    reg  [7:0]  op2_wdata;
    reg  [7:0]  lo_byte;               // MMU EXAMINE: first read
    reg  [23:0] tmo;
    reg  [4:0]  vcnt;
    reg         after_step_run;        // RUN: release after the step
    reg         dr_from_rd;            // the cycle's read byte goes to DR

    assign pnl_busy = (st != E_IDLE);

    wire [27:0] ar_inc = md ? (ar + 28'd1) : {12'd0, ar[15:0] + 16'd1};
    wire [7:0]  pr_inc = pr + 8'd1;
    wire [1:0]  mmu_n  = fp_sw[1:0];

    task automatic finish(input [4:0] c, input done, input rej, input err);
        begin
            evt      <= 1'b1;
            evt_code <= c;
            evt_done <= done;
            evt_rej  <= rej;
            evt_err  <= err;
            pnl_hold <= 1'b0;
            st       <= E_IDLE;
        end
    endtask

    always @(posedge clk) begin
        // 1-clk strobes
        pnl_kick <= 1'b0;  pnl_step <= 1'b0;  pnl_run <= 1'b0;
        ar_we <= 1'b0;  dr_we <= 1'b0;  pr_we <= 1'b0;  md_we <= 1'b0;
        log_we <= 1'b0;  evt <= 1'b0;

        if (!rst_n) begin
            fn_q <= 18'd0;  base_ok <= 1'b0;  pend <= 18'd0;
            st <= E_IDLE;  code <= 5'd0;  nops <= 2'd0;
            pnl_stop <= 1'b0;  pnl_hold <= 1'b0;  pnl_vent <= 1'b0;
            pnl_tramp <= 1'b0;  pnl_target <= 16'd0;  pnl_sysrst <= 1'b0;
            pnl_rnw <= 1'b1;  pnl_isio <= 1'b0;  pnl_phys <= 1'b0;
            pnl_addr <= 28'd0;  pnl_wdata <= 8'd0;
            evt_code <= 5'd0;  evt_done <= 1'b0;  evt_rej <= 1'b0;  evt_err <= 1'b0;
            tmo <= 24'd0;  vcnt <= 5'd0;  after_step_run <= 1'b0;
            dr_from_rd <= 1'b0;  lo_byte <= 8'd0;
            log_addr <= 28'd0;  log_data <= 8'd0;
        end else begin
            // ---- baseline + edge queue
            if (!fp_present) begin
                base_ok <= 1'b0;
                fn_q    <= 18'd0;
                pend    <= 18'd0;
            end else begin
                fn_q    <= fp_fn;
                base_ok <= 1'b1;
                pend    <= pend | rise;
            end

            // ---- sovereignty: no monitor, no panel (ladder rung 1)
            if (!ssp_active) begin
                pnl_stop  <= 1'b0;
                pnl_hold  <= 1'b0;
                pnl_vent  <= 1'b0;
                pnl_tramp <= 1'b0;
                pnl_sysrst <= 1'b0;
                pend      <= 18'd0;
                st        <= E_IDLE;
            end else case (st)

            E_IDLE: if (pick != 5'd31) begin
                pend[pick] <= 1'b0;
                tmo  <= 24'd0;
                nops <= 2'd1;
                dr_from_rd <= 1'b0;
                after_step_run <= 1'b0;
                pnl_phys <= md;
                code <= pick + 5'd1;
                case (pick)
                // ---------------- memory
                5'd0, 5'd1: begin                          // EXAMINE [NEXT]
                    pnl_rnw <= 1'b1;  pnl_isio <= 1'b0;
                    pnl_addr <= (pick == 5'd1) ? ar_inc : ar;
                    if (pick == 5'd1) begin ar_we <= 1'b1; ar_v <= ar_inc; end
                    dr_from_rd <= 1'b1;
                    st <= E_PARK;
                end
                5'd2, 5'd3: begin                          // DEPOSIT [NEXT]
                    pnl_rnw <= 1'b0;  pnl_isio <= 1'b0;
                    pnl_addr <= (pick == 5'd3) ? ar_inc : ar;
                    pnl_wdata <= fp_sw[7:0];
                    if (pick == 5'd3) begin ar_we <= 1'b1; ar_v <= ar_inc; end
                    dr_we <= 1'b1;  dr_v <= fp_sw[7:0];
                    st <= E_PARK;
                end
                // ---------------- ports (never MMU-translated)
                5'd4, 5'd5: begin                          // PORT READ [NEXT]
                    pnl_rnw <= 1'b1;  pnl_isio <= 1'b1;  pnl_phys <= 1'b0;
                    pnl_addr <= {20'd0, (pick == 5'd5) ? pr_inc : pr};
                    if (pick == 5'd5) begin pr_we <= 1'b1; pr_v <= pr_inc; end
                    dr_from_rd <= 1'b1;
                    st <= E_PARK;
                end
                5'd6, 5'd7: begin                          // PORT WRITE [NEXT]
                    pnl_rnw <= 1'b0;  pnl_isio <= 1'b1;  pnl_phys <= 1'b0;
                    pnl_addr <= {20'd0, (pick == 5'd7) ? pr_inc : pr};
                    pnl_wdata <= fp_sw[7:0];
                    if (pick == 5'd7) begin pr_we <= 1'b1; pr_v <= pr_inc; end
                    dr_we <= 1'b1;  dr_v <= fp_sw[7:0];
                    st <= E_PARK;
                end
                // ---------------- registers only
                5'd8: begin                                // LOAD ADDRESS
                    md_we <= 1'b1;  md_v <= fp_sw[31];
                    ar_we <= 1'b1;
                    ar_v  <= fp_sw[31] ? fp_sw[27:0] : {12'd0, fp_sw[15:0]};
                    log_we <= 1'b1;
                    log_addr <= fp_sw[31] ? fp_sw[27:0] : {12'd0, fp_sw[15:0]};
                    log_data <= 8'd0;
                    st <= E_DONE;
                end
                5'd9: begin                                // LOAD PORT
                    pr_we <= 1'b1;  pr_v <= fp_sw[7:0];
                    log_we <= 1'b1;  log_addr <= {20'd0, fp_sw[7:0]};
                    log_data <= 8'd0;
                    st <= E_DONE;
                end
                // ---------------- resets
                5'd10: begin                               // RESET CPU
                    pnl_target <= 16'h0000;
                    pnl_tramp  <= 1'b1;
                    pnl_vent   <= 1'b1;
                    vcnt       <= 5'd20;
                    st         <= E_VENT;
                end
                5'd11: begin                               // RESET SYSTEM
                    pnl_sysrst <= 1'b1;
                    vcnt       <= 5'd16;
                    st         <= E_SYS;
                end
                // ---------------- run / stop
                5'd12: begin
                    if (panel_lock) begin
                        finish(fp_sw[30] ? 5'd19 : 5'd13,
                               1'b0, 1'b1, 1'b0);          // PANEL_LOCK (G-8)
                    end else if (fp_sw[30]) begin          // START-AT-A
                        code       <= 5'd19;
                        pnl_stop   <= 1'b0;
                        pnl_run    <= 1'b1;                // drop FW hold + console
                        pnl_target <= ar[15:0];
                        pnl_tramp  <= 1'b1;
                        pnl_vent   <= 1'b1;
                        vcnt       <= 5'd20;
                        st         <= E_VENT;
                    end else if (parked) begin             // RUN off a park
                        after_step_run <= 1'b1;
                        st <= E_KICK;                      //   (step first)
                    end else begin                         // RUN while running
                        pnl_stop <= 1'b0;
                        pnl_run  <= 1'b1;
                        st <= E_DONE;
                    end
                end
                5'd13: begin                               // STOP
                    pnl_stop <= 1'b1;
                    st <= E_STOP;
                end
                // ---------------- step
                5'd14: begin                               // STEP INSTRUCTION
                    if (!parked) finish(5'd15, 1'b0, 1'b1, 1'b0); // must be stopped
                    else st <= E_KICK;
                end
                5'd15: finish(5'd16, 1'b0, 1'b1, 1'b0);    // STEP CYCLE: shelved
                // ---------------- MMU map switch (D-24)
                5'd16: begin                               // MMU EXAMINE
                    pnl_rnw <= 1'b1;  pnl_isio <= 1'b1;  pnl_phys <= 1'b0;
                    pnl_addr <= {20'd0, 6'b101100, mmu_n};
                    op2_rnw <= 1'b1;  op2_isio <= 1'b1;
                    op2_addr <= {20'd0, 6'b101101, mmu_n};
                    nops <= 2'd2;
                    st <= E_PARK;
                end
                5'd17: begin                               // MMU DEPOSIT
                    pnl_rnw <= 1'b0;  pnl_isio <= 1'b1;  pnl_phys <= 1'b0;
                    pnl_addr <= {20'd0, 6'b101100, mmu_n};
                    pnl_wdata <= fp_sw[21:14];
                    op2_rnw <= 1'b0;  op2_isio <= 1'b1;
                    op2_addr <= {20'd0, 6'b101101, mmu_n};
                    op2_wdata <= {2'b00, fp_sw[27:22]};
                    nops <= 2'd2;
                    st <= E_PARK;
                end
                default: st <= E_IDLE;
                endcase
            end

            // ---- park first (a running Z80 is parked for the cycle only)
            E_PARK: begin
                pnl_hold <= 1'b1;
                if (parked) begin
                    tmo <= 24'd0;
                    st  <= E_KICK;
                end else if (tmo == PARK_TIMEOUT) begin
                    finish(code, 1'b0, 1'b0, 1'b1);
                end else tmo <= tmo + 24'd1;
            end

            // ---- issue the cycle (or the step) once the engine is free
            E_KICK: if (!parked) begin
                finish(code, 1'b0, 1'b0, 1'b1);                  // lost the park
            end else if (!seq_busy && !step_busy) begin
                if (code == 5'd13 || code == 5'd15) begin  // RUN / STEP
                    pnl_step <= 1'b1;
                    tmo <= 24'd0;
                    st  <= E_STEP;
                end else begin
                    pnl_kick <= 1'b1;
                    st <= E_WAIT;
                end
            end

            E_WAIT: if (pnl_done) begin
                if (pnl_err) finish(code, 1'b0, 1'b0, 1'b1);
                else if (nops == 2'd2) begin               // MMU: second cycle
                    lo_byte   <= pnl_rdata;
                    nops      <= 2'd1;
                    pnl_rnw   <= op2_rnw;  pnl_isio <= op2_isio;
                    pnl_addr  <= op2_addr; pnl_wdata <= op2_wdata;
                    st        <= E_KICK;
                end else begin
                    log_we <= 1'b1;
                    if (code == 5'd17) begin               // MMU EXAMINE
                        log_addr <= {pnl_rdata[5:0], lo_byte, 14'd0};
                        log_data <= {6'd0, mmu_n};
                    end else if (code == 5'd18) begin      // MMU DEPOSIT
                        log_addr <= {fp_sw[27:14], 14'd0};
                        log_data <= {6'd0, mmu_n};
                    end else begin
                        log_addr <= pnl_addr;
                        log_data <= pnl_rnw ? pnl_rdata : pnl_wdata;
                    end
                    if (dr_from_rd) begin dr_we <= 1'b1; dr_v <= pnl_rdata; end
                    finish(code, 1'b1, 1'b0, 1'b0);
                end
            end

            E_STEP: begin
                tmo <= tmo + 24'd1;
                if (step_err) begin
                    if (after_step_run) begin              // RUN anyway
                        pnl_stop <= 1'b0;  pnl_run <= 1'b1;
                    end
                    finish(code, 1'b0, 1'b0, 1'b1);
                end else if (tmo > 24'd2 && !step_busy && parked) begin
                    if (after_step_run) begin
                        pnl_stop <= 1'b0;
                        pnl_run  <= 1'b1;
                    end
                    finish(code, 1'b1, 1'b0, 1'b0);
                end else if (tmo == PARK_TIMEOUT) begin
                    finish(code, 1'b0, 1'b0, 1'b1);
                end
            end

            // ---- reset vent (RESET CPU, START-AT-A), then the injected JP
            E_VENT: if (vcnt != 5'd0) vcnt <= vcnt - 5'd1;
                    else begin
                        pnl_vent <= 1'b0;
                        tmo <= 24'd0;
                        st  <= E_TRMP;
                    end
            E_TRMP: if (tramp_done) begin
                        pnl_tramp <= 1'b0;
                        finish(code, 1'b1, 1'b0, 1'b0);
                    end else if (tmo == PARK_TIMEOUT) begin
                        pnl_tramp <= 1'b0;
                        finish(code, 1'b0, 1'b0, 1'b1);
                    end else tmo <= tmo + 24'd1;

            E_SYS:  if (vcnt != 5'd0) vcnt <= vcnt - 5'd1;
                    else begin                             // (normally the reset
                        pnl_sysrst <= 1'b0;                //  it raised has ended
                        finish(code, 1'b0, 1'b0, 1'b1);          //  us long before)
                    end

            E_STOP: if (parked) finish(code, 1'b1, 1'b0, 1'b0);
                    else if (tmo == PARK_TIMEOUT) finish(code, 1'b0, 1'b0, 1'b1);
                    else tmo <= tmo + 24'd1;

            E_DONE: finish(code, 1'b1, 1'b0, 1'b0);

            default: st <= E_IDLE;
            endcase
        end
    end

endmodule
