// tb_panel.v -- front panel, end to end without a board (R50): a behavioural
// panel board (74HC165 chain + clock-inactivity one-shot) -> fp_capture (the
// real switch interface: framing, frame checks, debounce, encoder) -> ssp_top
// (the real bridge and fp_engine macro sequencer) -> the Z80 BFM.  The RISC-V
// core is held in RESET for the lever tests: the panel must work without the
// firmware (P2 exit criterion; R49 OQ-28a).  One phase lets a 4-instruction
// RV program set CTRL.PANEL_LOCK to show RUN and START refused, then resets
// the RV and shows the lock gone with it.
//
// fp_capture runs scaled down (HALF 2, GAP 24, DEB 3) so a debounced change
// takes ~2k clocks; the production parameters are checked by tb_fp_capture.v.
//
// Run: sim/ssp/run_panel.sh   (iverilog)

`timescale 1 ns / 1 ps

module tb_panel;

    reg clk = 1'b0;
    always #10 clk = ~clk;                    // 50 MHz
    reg rst_n = 1'b0;

    integer errors = 0;
    task check(input cond, input [8*96-1:0] msg);
        begin
            if (cond) $display("  ok: %0s", msg);
            else begin $display("  FAIL: %0s", msg); errors = errors + 1; end
        end
    endtask

    // ================================================ board model =========
    // (sim/ssp/fp_board_model.v: 74HC165 chain + clock-inactivity one-shot)
    reg  [71:0] board_in;
    reg         board_present = 1'b0;
    reg         board_stuck0  = 1'b0;
    wire        sclk, sdata;
    fp_board_model #(.T_OS(12), .T_LD(4)) u_board (
        .clk (clk), .sclk (sclk), .switches (board_in), .present (board_present),
        .stuck0 (board_stuck0), .sdata (sdata), .loads ());

    localparam [3:0] SIG = 4'b0101;
    reg  [31:0] s_sw;   reg s_esc;   reg s_a, s_b, s_p;   reg [17:0] s_fn;
    reg  [3:0]  s_sig;
    always @* board_in = {s_sig, 14'd0, s_fn, s_p, s_a, s_b, s_esc, s_sw};
    initial begin
        s_sw = 32'd0; s_esc = 1'b0; s_a = 1'b1; s_b = 1'b1; s_p = 1'b0;
        s_fn = 18'd0; s_sig = SIG;
    end

    // ================================================ switch interface ====
    wire        fp_present, fp_esc, fp_commit, fp_dbl;
    wire [31:0] fp_sw;
    wire [17:0] fp_fn;
    wire [7:0]  fp_cnt;
    wire        frame_tick, frame_valid;
    fp_capture #(.LIVE(1'b1), .HALF(8'd2), .GAP(16'd24), .DEB(6'd3),
                 .DEB_ENC(6'd2), .PRESENT_N(6'd2), .ABSENT_N(6'd2),
                 .DBL_T(25'd20000)) u_cap (
        .clk (clk), .rst_n (rst_n), .sclk (sclk), .sdata (sdata),
        .ven (1'b0), .vframe (72'd0),
        .present (fp_present), .sw (fp_sw), .fn (fp_fn), .esc (fp_esc),
        .enc_cnt (fp_cnt), .enc_commit (fp_commit), .enc_dbl (fp_dbl),
        .last_frame (), .frame_tick (frame_tick), .frame_valid (frame_valid));

    // ================================================ SSP + Z80 ===========
    reg         rv_rst_n = 1'b0;              // RV core held in reset
    wire        cpu_cen, z_busrq_n, z_reset_n, z_wait_n, z_cen_gate, freeze_any;
    wire        z_busack_n, would_boundary, z_m1_n, z_halt_n;
    wire        tramp_arm, tramp_done, sys_rst_req;
    wire [15:0] tramp_target, cpu_addr;
    wire [7:0]  cpu_din;
    wire        cpu_wait_n;
    wire [211:0] t80_reg;
    wire        eng_own, eng_mreq_n, eng_iorq_n, eng_rd_n, eng_wr_n, eng_m1_n, eng_mrd_t1;
    wire [15:0] eng_addr;
    wire [7:0]  eng_dout;
    wire        ph_req, ph_we;
    wire [27:0] ph_addr;
    wire [7:0]  ph_wdata;
    reg         ph_done = 1'b0, ph_err = 1'b0;
    reg  [7:0]  ph_rdata = 8'd0;
    wire [127:0] bp_cfg;
    wire        bp_arm, bp_xsup, bp_hit;
    wire [211:0] reg_dir;                 // D-48 register write
    wire        reg_dirset, reg_unhalt, reg_nop_inj;
    wire [3:0]  bp_slots;  wire [2:0] bp_type;  wire [27:0] bp_addr;  wire [15:0] bp_pc;
    wire        hist_ev;  wire [15:0] hist_addr;  wire [27:0] hist_phys;  wire [111:0] hist_regs;
    wire [31:0] fetch_count, guest_rx_count, io_wr_count, freeze_acc;
    wire [7:0]  guest_rx_last, io_wr_port, io_wr_data;
    wire        parked_dbg;

    ssp_top #(.STEP_TIMEOUT_T(25'd200_000)) u_dut (
        .clk (clk), .rst_n (rst_n),
        .osd_ok (1'b1), .osd_esc_en (1'b0), .osd_enter (1'b0), .osd_vid (1'b0),
        .z_hold (1'b0), .file_base (28'd0), .file_len (24'd0), .file_stat (32'd0),
        .fp_present (fp_present), .fp_esc (fp_esc), .fp_sw (fp_sw), .fp_fn (fp_fn),
        .fp_enc_cnt (fp_cnt), .fp_enc_commit (fp_commit), .fp_enc_dbl (fp_dbl),
        .fp_ven (), .fp_vframe (), .fp_frame (72'd0), .fp_frame_tick (1'b0),
        .fp_frame_valid (1'b0),
        .baud_increment (16'd2416),
        .cpu_clk_en_raw (cpu_cen), .cpu_din (cpu_din), .cpu_wait_n (cpu_wait_n),
        .z_busack_n (z_busack_n), .z_halt_n (z_halt_n), .z_m1_n (z_m1_n),
        .z_mc (3'd1), .z_ts (3'd1), .z_alt (1'b0),
        .z_would_boundary (would_boundary), .t80_reg (t80_reg),
        .z_busrq_n (z_busrq_n), .z_reset_n (z_reset_n), .z_wait_n (z_wait_n),
        .z_cen_gate (z_cen_gate),
        .tramp_arm (tramp_arm), .tramp_target (tramp_target), .tramp_done (tramp_done),
        .freeze_any (freeze_any), .sys_rst_req (sys_rst_req), .int_hold (),
        .bp_cfg (bp_cfg), .bp_arm (bp_arm), .bp_xsup (bp_xsup),
        .reg_dir (reg_dir), .reg_dirset (reg_dirset), .reg_unhalt (reg_unhalt),
        .reg_nop_inj (reg_nop_inj), .bp_hit (bp_hit),
        .bp_hit_slots (bp_slots), .bp_hit_type (bp_type), .bp_hit_addr (bp_addr),
        .bp_hit_pc (bp_pc),
        .hist_ev (hist_ev), .hist_addr (hist_addr), .hist_phys (hist_phys),
        .hist_regs (hist_regs),
        .eng_own (eng_own), .eng_addr (eng_addr), .eng_dout (eng_dout),
        .eng_mreq_n (eng_mreq_n), .eng_iorq_n (eng_iorq_n), .eng_rd_n (eng_rd_n),
        .eng_wr_n (eng_wr_n), .eng_m1_n (eng_m1_n), .eng_mrd_t1 (eng_mrd_t1),
        .ph_req (ph_req), .ph_we (ph_we), .ph_addr (ph_addr), .ph_wdata (ph_wdata),
        .ph_done (ph_done), .ph_err (ph_err), .ph_rdata (ph_rdata),
        .rv_rst_n (rv_rst_n),
        .snac_rxd (1'b1), .snac_txd (), .ser_own (), .z80_rxd (), .z80_txd (1'b1),
        .ssp_irq (), .rv_alive (),
        .mnt_active (1'b0), .mnt_wr (1'b0), .mnt_addr (17'd0), .mnt_data (8'd0),
        .mnt_busy (),
        .vdu_show (), .vdu_tx_valid (), .vdu_tx_data (), .vdu_tx_ready (1'b1),
        .vdu_rx_valid (1'b0), .vdu_rx_data (8'd0), .vdu_rx_take (),
        .dbg_rom_illegal_writes (), .dbg_bus_errs ());

    z80_bfm u_guest (
        .clk (clk), .rst_n (rst_n), .cen_gate_n (z_cen_gate), .cpu_cen (cpu_cen),
        .freeze_req_n (z_busrq_n), .z_reset_n (z_reset_n),
        .tramp_arm (tramp_arm), .tramp_target (tramp_target), .tramp_done (tramp_done),
        .busack_n (z_busack_n), .would_boundary (would_boundary), .t80_reg (t80_reg),
        .m1_n (z_m1_n), .halt_n (z_halt_n), .hang_n (32'd0), .hang_clks (32'd0),
        .cpu_addr (cpu_addr), .cpu_din (cpu_din), .cpu_wait_n (cpu_wait_n),
        .eng_own (eng_own), .eng_addr (eng_addr), .eng_dout (eng_dout),
        .eng_mreq_n (eng_mreq_n), .eng_iorq_n (eng_iorq_n), .eng_rd_n (eng_rd_n),
        .eng_wr_n (eng_wr_n), .eng_m1_n (eng_m1_n),
        .bp_cfg (bp_cfg), .bp_arm (bp_arm), .bp_xsup (bp_xsup),
        .reg_dir (reg_dir), .reg_dirset (reg_dirset), .reg_unhalt (reg_unhalt),
        .reg_nop_inj (reg_nop_inj), .bp_hit (bp_hit),
        .bp_hit_slots (bp_slots), .bp_hit_type (bp_type), .bp_hit_addr (bp_addr),
        .bp_hit_pc (bp_pc),
        .hist_ev (hist_ev), .hist_addr (hist_addr), .hist_phys (hist_phys),
        .hist_regs (hist_regs),
        .guest_rxd (1'b1), .baud_increment (16'd2416), .inject_wait (1'b0),
        .fetch_count (fetch_count), .guest_rx_count (guest_rx_count),
        .guest_rx_last (guest_rx_last), .io_wr_port (io_wr_port),
        .io_wr_data (io_wr_data), .io_wr_count (io_wr_count),
        .parked_dbg (parked_dbg), .freeze_accept_count (freeze_acc));

    // physical client mock (as p1a_sim_top's): done after 4 clk, err if not parked
    reg [2:0] ph_cnt = 3'd0;
    always @(posedge clk) begin
        ph_done <= 1'b0;  ph_err <= 1'b0;
        if (!ph_req) ph_cnt <= 3'd0;
        else if (ph_cnt != 3'd7) begin
            ph_cnt <= ph_cnt + 3'd1;
            if (ph_cnt == 3'd4) begin
                ph_done  <= 1'b1;
                ph_err   <= z_busack_n;
                ph_rdata <= ph_addr[7:0] ^ ph_addr[15:8] ^ ph_addr[23:16] ^ 8'hA5;
            end
        end
    end

    // MMU DEPOSIT order: the low byte (B1 = 5C) must be written before B5
    reg mmu_lo_seen = 1'b0;
    always @(posedge clk)
        if (eng_own && !eng_iorq_n && !eng_wr_n) begin
            if (eng_addr[7:0] == 8'hB1 && eng_dout == 8'h5C) mmu_lo_seen <= 1'b1;
            if (eng_addr[7:0] == 8'hB5 && !mmu_lo_seen && eng_dout == 8'h2A)
                $display("  FAIL: B5 written before B1");
        end

    // system-reset requests (the MrZ80.sv latch is not modelled)
    integer sysrst_n_req = 0;
    reg sysrst_q = 1'b0;
    always @(posedge clk) begin
        sysrst_q <= sys_rst_req;
        if (sys_rst_req && !sysrst_q) sysrst_n_req = sysrst_n_req + 1;
    end

    // panel events (FP_EVT source)
    integer nevt = 0;
    reg [4:0] e_code;  reg e_done, e_rej, e_err;
    always @(posedge clk)
        if (u_dut.u_bridge.pnl_evt) begin
            nevt   = nevt + 1;
            e_code = u_dut.u_bridge.pnl_evt_code;
            e_done = u_dut.u_bridge.pnl_evt_done;
            e_rej  = u_dut.u_bridge.pnl_evt_rej;
            e_err  = u_dut.u_bridge.pnl_evt_err;
            $display("  [evt] code=%0d done=%b rej=%b err=%b", e_code, e_done, e_rej, e_err);
        end

    // ================================================ helpers =============
    task frames(input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) @(posedge frame_tick);
            @(posedge clk);
        end
    endtask
    task settle;  frames(6);  endtask          // DEB 3 + margin
    // throw a lever (frame fn bit k) and let it go; wait for the macro's event
    task lever(input integer k);
        integer n0, t;
        begin
            n0 = nevt;
            s_fn[k] = 1'b1;  settle;
            s_fn[k] = 1'b0;  settle;
            t = 0;
            while (nevt == n0 && t < 100000) begin @(posedge clk); t = t + 1; end
        end
    endtask
    task set_sw(input [31:0] v);  begin s_sw = v;  settle;  end  endtask
    function [7:0] mem(input [15:0] a);  mem = u_guest.pmem[a];  endfunction
    localparam F_EXAM = 0, F_EXAMN = 1, F_DEP = 2, F_DEPN = 3, F_PRD = 4,
               F_PRDN = 5, F_PWR = 6, F_PWRN = 7, F_LDA = 8, F_LDP = 9,
               F_RSTC = 10, F_RSTS = 11, F_RUN = 12, F_STOP = 13, F_STEP = 14,
               F_STEPC = 15, F_MMUX = 16, F_MMUD = 17;

    integer n0, f0, w0;
    initial begin
        repeat (20) @(posedge clk);
        // a lever already held when the board appears (here: RESET SYSTEM)
        s_fn[F_RSTS] = 1'b1;
        rst_n = 1'b1;

        $display("P1 absent board");
        frames(8);
        check(!fp_present, "no board: not present");
        check(fp_sw == 0 && fp_fn == 0 && !fp_esc, "no board: every input inactive");
        board_stuck0 = 1'b1;  frames(8);
        check(!fp_present, "link stuck low (signature 0000): not present");
        board_stuck0 = 1'b0;

        $display("P2 board appears with RESET SYSTEM held: baseline, no edge");
        board_present = 1'b1;
        frames(10);
        check(fp_present, "present");
        check(fp_fn[F_RSTS], "the held lever is visible (debounced)");
        s_fn[F_RSTS] = 1'b0;  settle;
        check(sysrst_n_req == 0 && nevt == 0, "...and never fired");

        $display("P3 frame checks and debounce");
        s_fn[F_STOP] = 1'b1;  s_fn[F_RUN] = 1'b1;  settle;      // both sides
        check(fp_fn == 0 && !frame_valid, "lever with both lines active: frames rejected");
        check(!fp_present, "...and persistent bad frames mean no board");
        s_fn[F_STOP] = 1'b0;  s_fn[F_RUN] = 1'b0;  frames(10);
        check(fp_present && nevt == 0, "...good frames again: present, nothing fired");
        s_sw[5] = 1'b1;  frames(2);  s_sw[5] = 1'b0;  settle;   // 2 frames < DEB 3
        check(fp_sw[5] == 1'b0, "a 2-frame glitch is debounced away");
        set_sw(32'h0000_00A5);
        check(fp_sw == 32'h0000_00A5, "a held switch change is taken");
        check(nevt == 0, "toggles alone run nothing");

        $display("P4 STOP / LOAD / EXAMINE / DEPOSIT (RV in reset)");
        check(!u_dut.u_bridge.rv_ctrl_ok, "the RV is held in reset");
        lever(F_STOP);
        check(!z_busack_n, "STOP parks the Z80");
        check(e_code == 14 && e_done, "STOP event: code 14 done");
        set_sw(32'h0000_2000);  lever(F_LDA);
        check(u_dut.u_bridge.ar_r == 28'h0002000 && !u_dut.u_bridge.md_phys,
              "LOAD ADDRESS: AR = 2000, MD logical");
        set_sw(32'h0000_0011);  lever(F_DEP);
        check(mem(16'h2000) == 8'h11, "DEPOSIT: mem[2000] = 11");
        check(u_dut.u_bridge.dr_r == 8'h11, "...DR = 11");
        set_sw(32'h0000_0022);  lever(F_DEPN);
        check(mem(16'h2001) == 8'h22 && u_dut.u_bridge.ar_r == 28'h0002001,
              "DEPOSIT NEXT: AR = 2001, mem = 22");
        set_sw(32'h0000_2000);  lever(F_LDA);
        lever(F_EXAM);
        check(u_dut.u_bridge.dr_r == 8'h11, "EXAMINE: DR = 11");
        lever(F_EXAMN);
        check(u_dut.u_bridge.dr_r == 8'h22 && u_dut.u_bridge.ar_r == 28'h0002001,
              "EXAMINE NEXT: AR = 2001, DR = 22");
        check(u_dut.u_bridge.eng_log_addr == 28'h0002001
              && u_dut.u_bridge.eng_log_data == 8'h22, "ENG_LOG = 2001 / 22");
        check(!z_busack_n, "still stopped after the memory macros");

        $display("P5 ports");
        set_sw(32'h0000_0055);  lever(F_LDP);
        check(u_dut.u_bridge.pr_r == 8'h55, "LOAD PORT: PR = 55");
        lever(F_PRD);
        check(u_dut.u_bridge.dr_r == 8'h5A, "PORT READ: DR = in(55) = 5A (model: p ^ 0F)");
        w0 = io_wr_count;
        set_sw(32'h0000_0077);  lever(F_PWR);
        // (the model counts every clock of the write strobe, so "> w0")
        check(io_wr_count > w0 && io_wr_port == 8'h55 && io_wr_data == 8'h77,
              "PORT WRITE: out(55) = 77");
        lever(F_PWRN);
        check(io_wr_port == 8'h56 && u_dut.u_bridge.pr_r == 8'h56,
              "PORT WRITE NEXT: out(56), PR = 56");
        lever(F_PRDN);
        check(u_dut.u_bridge.pr_r == 8'h57 && u_dut.u_bridge.dr_r == 8'h58,
              "PORT READ NEXT: PR = 57, DR = 58");

        $display("P6 MMU map switch");
        set_sw(32'h0000_0002);  lever(F_MMUX);
        check(u_dut.u_bridge.eng_log_addr == {6'h39, 8'hBD, 14'd0}
              && u_dut.u_bridge.eng_log_data == 8'd2,
              "MMU EXAMINE frame 2: page 39BD (model) -> ENG_LOG");
        w0 = io_wr_count;
        set_sw({4'd0, 14'h2A5C, 12'd0, 2'd1});  lever(F_MMUD);
        check(io_wr_count > w0 && io_wr_port == 8'hB5 && io_wr_data == 8'h2A,
              "MMU DEPOSIT frame 1: ... last out(B5) = 2A");
        check(mmu_lo_seen, "...after out(B1) = 5C (low byte first)");
        check(e_code == 18 && e_done, "...event code 18 done");

        $display("P7 STEP / STEP CYCLE / RUN");
        f0 = freeze_acc;
        lever(F_STEP);
        check(freeze_acc == f0 + 1 && !z_busack_n, "STEP: one instruction, parked again");
        check(u_dut.u_bridge.halt_reason == 4'd3, "...a step re-park (HALT_REASON 3), RV in reset");
        check(e_code == 15 && e_done, "...event code 15 done");
        lever(F_STEPC);
        check(e_code == 16 && e_rej, "STEP CYCLE refused (shelved)");
        lever(F_RUN);
        repeat (50) @(posedge clk);
        check(z_busack_n && !u_dut.u_bridge.pnl_stop, "RUN: running, STOP latch clear");
        check(e_code == 13 && e_done, "...event code 13 done");
        lever(F_STEP);
        check(e_code == 15 && e_rej, "STEP while running refused");
        n0 = fetch_count;
        set_sw(32'h0000_2000);  lever(F_LDA);  lever(F_EXAM);
        repeat (50) @(posedge clk);
        check(z_busack_n && u_dut.u_bridge.dr_r == 8'h11,
              "EXAMINE on a running Z80: parks, reads 11, lets it go");

        $display("P8 START-AT-A and RESET CPU");
        set_sw(32'h0000_0600);  lever(F_LDA);
        s_sw[30] = 1'b1;  settle;                          // START-AT-A armed
        lever(F_RUN);
        s_sw[30] = 1'b0;  settle;
        repeat (400) @(posedge clk);
        check(e_code == 19 && e_done, "START-AT-A event code 19 done");
        check(u_guest.pc >= 16'h0600 && u_guest.pc <= 16'h0608,
              "the Z80 runs the 0600 loop");
        lever(F_STOP);
        lever(F_RSTC);
        repeat (200) @(posedge clk);
        check(!z_busack_n && u_guest.pc == 16'h0000,
              "RESET CPU while stopped: parked AT 0000, nothing executed");
        check(e_code == 11 && e_done, "...event code 11 done");
        lever(F_RUN);
        repeat (400) @(posedge clk);
        check(z_busack_n && u_guest.pc >= 16'h0100 && u_guest.pc <= 16'h0102,
              "RUN: boots 0000 -> JP 0100 loop");
        lever(F_RSTC);
        repeat (400) @(posedge clk);
        check(z_busack_n && u_guest.pc >= 16'h0100 && u_guest.pc <= 16'h0102,
              "RESET CPU while running: runs again (0100 loop)");

        $display("P9 RESET SYSTEM");
        lever(F_RSTS);
        check(sysrst_n_req == 1, "RESET SYSTEM raised sys_rst_req once");

        $display("P10 physical mode");
        lever(F_STOP);
        set_sw(32'h8012_3456);  lever(F_LDA);
        check(u_dut.u_bridge.md_phys && u_dut.u_bridge.ar_r == 28'h0123456,
              "LOAD ADDRESS with S31: MD physical, AR = 0123456");
        lever(F_EXAM);
        check(u_dut.u_bridge.dr_r == (8'h56 ^ 8'h34 ^ 8'h12 ^ 8'hA5),
              "EXAMINE physical goes to the physical client");
        set_sw(32'h0000_0100);  lever(F_LDA);          // back to logical

        $display("P11 encoder");
        n0 = fp_cnt;
        repeat (3) begin                               // clockwise: A falls with B high
            s_a = 1'b0; frames(4); s_b = 1'b0; frames(4); s_a = 1'b1; frames(4); s_b = 1'b1; frames(4);
        end
        check(fp_cnt == n0 + 3, "three detents clockwise: cursor +3");
        s_b = 1'b0; frames(4); s_a = 1'b0; frames(4); s_b = 1'b1; frames(4); s_a = 1'b1; frames(4);
        check(fp_cnt == n0 + 2, "one detent back: cursor +2");
        s_p = 1'b1; settle; s_p = 1'b0; settle;
        check(u_dut.u_bridge.fp_enc_committed == n0 + 2
              && u_dut.u_bridge.ssp_ctrl_r[3:1] == (n0 + 2) % 8,
              "press commits the cursor; SSP_CTRL.PAGE follows");
        s_p = 1'b1; settle; s_p = 1'b0; settle;
        check(fp_cnt == 0 && u_dut.u_bridge.fp_enc_dbl_evt, "a quick second press zeroes it");
        check(u_dut.u_bridge.fp_enc_committed == n0 + 2, "...without committing");

        $display("P12 firmware hold and PANEL_LOCK (the RV runs a CTRL-writer program)");
        rv_rst_n = 1'b1;                    // program: CTRL <- RV RAM word 0 on change
        repeat (2000) @(posedge clk);
        lever(F_RUN);                       // (from P11: still stopped)
        repeat (100) @(posedge clk);
        check(z_busack_n, "running");
        u_dut.u_rram.mem[0] = 32'h0000_0002;           // FW: CTRL.Z_BUSRQ_N (hold)
        repeat (2000) @(posedge clk);
        check(!z_busack_n && u_dut.u_bridge.ctr_eff[1], "the firmware parked the Z80 (hold)");
        lever(F_RUN);
        repeat (100) @(posedge clk);
        check(e_code == 13 && e_done && z_busack_n && !u_dut.u_bridge.ctr[1],
              "panel RUN overrides the firmware hold (G-8): CTRL.Z_BUSRQ_N cleared");
        u_dut.u_rram.mem[0] = 32'h0000_0202;           // FW: hold + PANEL_LOCK
        repeat (2000) @(posedge clk);
        check(!z_busack_n && u_dut.u_bridge.ctr_eff[9], "the firmware set PANEL_LOCK and parked");
        lever(F_RUN);
        check(e_code == 13 && e_rej && !z_busack_n, "RUN refused while locked; still parked");
        s_sw[30] = 1'b1; settle;  lever(F_RUN);  s_sw[30] = 1'b0; settle;
        check(e_code == 19 && e_rej, "START-AT-A refused while locked");
        lever(F_EXAM);
        check(e_code == 1 && e_done, "EXAMINE is never locked");
        lever(F_STOP);                                 // the panel's own STOP latch
        rv_rst_n = 1'b0;                               // the firmware dies ...
        repeat (100) @(posedge clk);
        check(!z_busack_n, "...the panel STOP still holds the Z80 with the RV in reset");
        lever(F_RUN);
        repeat (50) @(posedge clk);
        check(e_code == 13 && e_done && z_busack_n, "...and the lock went with the RV: RUN works");

        $display("P13 escape toggle and unplugging");
        lever(F_STOP);
        check(!z_busack_n, "stopped");
        s_esc = 1'b1;  settle;
        repeat (50) @(posedge clk);
        check(z_busack_n && !u_dut.ssp_active, "ESCAPE: monitor disabled, the Z80 runs");
        n0 = nevt;
        lever(F_STOP);
        repeat (100) @(posedge clk);
        check(nevt == n0 && z_busack_n, "...and the panel is ignored");
        s_esc = 1'b0;  settle;
        repeat (100) @(posedge clk);
        check(z_busack_n, "escape off: the Z80 keeps running (STOP latch was dropped)");
        lever(F_STOP);
        check(!z_busack_n, "escape off: STOP works again");
        n0 = nevt;
        board_present = 1'b0;  frames(8);
        check(!fp_present && fp_fn == 0 && fp_sw == 0, "unplugged: absent, inputs inactive");
        s_fn[F_RUN] = 1'b1;                            // RUN thrown while unplugged ...
        board_present = 1'b1;  frames(10);             // ... and still held when plugged in
        check(fp_present && fp_fn[F_RUN], "re-plugged with RUN held: present");
        repeat (100) @(posedge clk);
        check(nevt == n0 && !z_busack_n, "...baseline again: RUN did not fire");
        s_fn[F_RUN] = 1'b0;  settle;

        $display("tb_panel: %0s (%0d errors)", errors == 0 ? "PASS" : "FAIL", errors);
        $finish;
    end

    // RV program for P12: copy RV RAM word 0 to CTRL whenever it changes
    //   0 lui  x1,0x20000      bridge base
    //   1 lui  x3,0x10000      RV RAM
    //   2 addi x4,x0,-1        last value written
    //   3 lw   x2,0(x3)        <- loop
    //   4 beq  x2,x4,-4
    //   5 addi x4,x2,0
    //   6 sw   x2,4(x1)        CTRL
    //   7 jal  x0,-16
    initial begin
        u_dut.u_mrom.mem[0] = 32'h200000B7;
        u_dut.u_mrom.mem[1] = 32'h100001B7;
        u_dut.u_mrom.mem[2] = 32'hFFF00213;
        u_dut.u_mrom.mem[3] = 32'h0001A103;
        u_dut.u_mrom.mem[4] = 32'hFE410EE3;
        u_dut.u_mrom.mem[5] = 32'h00010213;
        u_dut.u_mrom.mem[6] = 32'h0020A223;
        u_dut.u_mrom.mem[7] = 32'hFF1FF06F;
        u_dut.u_rram.mem[0] = 32'h0000_0000;
    end

    initial begin
        #200_000_000;
        $display("tb_panel: FAIL (timeout)");
        $finish;
    end

endmodule
