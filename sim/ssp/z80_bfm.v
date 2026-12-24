// z80_bfm.v -- behavioral Z80 + guest fabric for the P1a Verilator lane
// (D-28 lane 1).  NOT cycle-exact T80: the D-25 freeze-grant gate itself is
// verified on the GHDL integration bench with the real core (P2 process rec,
// R25).  This model implements the contract the bridge sees:
//   * cpu_cen 1-of-5 at 50 MHz (mirrors the production CEN generator);
//     guest instruction progress additionally honours z_cen_gate.
//   * FREEZE (BUSRQ) is accepted ONLY at instruction boundaries; BusAck is
//     asserted at the boundary with no further instruction cycle (PC = next
//     instruction, as the real T80 freeze gate); release on request deassert.
//     (The real core may take up to a full instruction; that variance is
//     exactly what the bridge's request-level park controller tolerates.)
//   * R39 (single-step contract, as the real T80): the request is SAMPLED on
//     cpu_cen like T80.BusReq_s, so a deassert pulse shorter than a cen
//     period can be missed entirely; a release ends the boundary, so the
//     next grant needs a further instruction (a re-assert straight after the
//     release must not re-grant with zero instructions executed).  The
//     bridge's "observe the BusAck drop" wait is what makes a step reliable.
//   * +STEPHANG=<n> [+STEPHANG_CLKS=<c>]: after n grants refuse to grant for c
//     clocks (the step-timeout test: the Z80 keeps running, never re-parks;
//     the grant resumes afterwards -- the "late park" case).
//   * 3T byte cycles for the built-in program: opcode fetch + operand
//     reads from a 64K image.  Reset vector $0000 = JP $0100; JP is real
//     (R27: operands are fetched and loaded into PC); self-loops at
//     $0100, $0200, $0300, $4000 give observable PCs.  0x76 HALT
//     re-fetches PC (HALT+1) forever, matching T80 HALT semantics
//     ("HALT parks anywhere").
//   * R27 reset vent + trampoline: behavioural twin of ssp/rtl/ssp_tramp.vhd
//     (which is verified against the REAL T80 in sim/tb_tramp.vhd).  A low
//     z_reset_n resets the guest CPU model (PC=0, BusAck dropped, as the
//     T80 does), held >= 8 cen after release; tramp_arm sampled during
//     that reset primes the injector, which substitutes C3,lo,hi for the
//     first three fetches, then pulses tramp_done.
//   * Bus master mux local (sel = ~busack_n mirror of z80_bus_mux); the
//     engine sees its reads answered with launch-on-request data.  R30:
//     engine MEMORY reads/writes hit the same writable 64K image the guest
//     fetches from (initial pattern addr[7:0]^addr[15:8]), so deposit /
//     examine round trips -- and code the operator pokes in -- work; io reads
//     return port^0x0F; io writes are captured for inspection.
//   * Port $D9, the performance counters (Components/TIMER/PerfCounters.vhd): only
//     the protocol.  Counter i starts at 2^32 - 256 and grows by 1000 * (i + 1) from
//     one LATCH to the next, so what must be printed is known.
//   * WAIT injection (+WAIT): one wait state in T2 of every engine data cycle
//     (cpu_wait_n low for the first cpu_cen period of the strobe) -- the
//     engine must ride it (R25/H3) and its waveform must match the T80's
//     (R-42, sim/ssp/p1a_engine_golden.sh).
//   * Guest ACIA RX model: deserializes the ssp_top guest_rxd wire at the
//     same O9B baud_increment, counts bytes (transparency proof R-43).
//   * t80_reg vector per doc/t80_reg_debug_vector.md 1.1, combinational like
//     the T80's REG: PC and A are live (A = 00 until an LD A,(nn) loads it),
//     R = fetch counter (+ the offset a register load sets); every other
//     field is a stored value (reset: SP FFFE, A' FF, F 5A, the rest 0)
//     that only a register load changes.
//   * D-48 register write: behavioural twin of the T80's DIRSet port (which
//     is verified on the REAL T80 in sim/tb_regwrite.vhd): reg_dirset loads
//     PC, A, R and the stored fields from reg_dir, reg_unhalt with it leaves
//     HALT; reg_nop_inj (the bridge's settle step) makes an opcode fetch read
//     00, executed as a one-byte NOP with no history entry or breakpoint.
//   * R50 breakpoints: behavioural twin of ssp/rtl/ssp_bp.vhd (which is
//     verified against the REAL T80 and MMU in sim/tb_bp.vhd).  Two more
//     instructions give data cycles: LD A,(nn) (3A) and LD (nn),A (32), at
//     $0600: LD A,(1234) ; LD (1235),A ; JP 0600.  The "physical" address is
//     what the monitor computes from its MAP read-back: this model answers
//     engine reads of port p with p^0F, so frame f is page
//     {(($B4+f)^0F) & 3F, ($B0+f)^0F} and phys = page << 14 | addr[13:0].
//     An execute match (opcode fetch, not halted, not in the trampoline
//     window, bp_arm and not bp_xsup) runs a JR $ in its place (three bus
//     cycles, PC unchanged) and reports the hit; data matches report the hit
//     on the data cycle; the hit pulse carries the slots, type, physical
//     address and the instruction's address, as ssp_bp does.

`timescale 1 ns / 1 ps

module z80_bfm (
    input  wire        clk,             // 50 MHz
    input  wire        rst_n,         // guest reset (active low)

    input  wire        cen_gate_n,    // z_cen_gate: 1 => CEN blocked
    output wire        cpu_cen,       // ungated 1-of-5 (to ssp_top)

    // freeze/park interface (to ssp_top)
    input  wire        freeze_req_n,  // z_busrq_n (assert-low park request)
    input  wire        z_reset_n,     // CTRL.Z_RST_N vent (low = reset guest CPU)
    input  wire        tramp_arm,     // CTRL.TRAMP_EN (effective)
    input  wire [15:0] tramp_target,  // TRAMP_ADDR
    output reg         tramp_done,    // 1 clk: 3 bytes injected
    output reg         busack_n,
    output wire        would_boundary,
    output reg  [211:0] t80_reg,
    output reg         m1_n,
    output wire        halt_n,

    // R39 step-timeout test hook (0 = off)
    input  wire [31:0] hang_n,
    input  wire [31:0] hang_clks,

    // guest strobes (self-driven; engine muxed at this boundary)
    output wire [15:0] cpu_addr,
    output wire [7:0]  cpu_din,
    output wire        cpu_wait_n,

    // engine master (from ssp_top)
    input  wire        eng_own,
    input  wire [15:0] eng_addr,
    input  wire [7:0]  eng_dout,
    input  wire        eng_mreq_n,
    input  wire        eng_iorq_n,
    input  wire        eng_rd_n,
    input  wire        eng_wr_n,
    input  wire        eng_m1_n,

    // R50 breakpoints (twin of ssp_bp.vhd)
    input  wire [127:0] bp_cfg,
    input  wire        bp_arm,
    input  wire        bp_xsup,
    // D-48 register write (twin of the T80 DIRSet port and ssp_bp nop_inj)
    input  wire [211:0] reg_dir,
    input  wire        reg_dirset,
    input  wire        reg_unhalt,
    input  wire        reg_nop_inj,
    output reg         bp_hit,
    output reg  [3:0]  bp_hit_slots,
    output reg  [2:0]  bp_hit_type,
    output reg  [27:0] bp_hit_addr,
    output reg  [15:0] bp_hit_pc,
    // instruction history: one pulse per instruction start, as ssp_bp's istart
    output reg         hist_ev,
    output reg  [15:0] hist_addr,
    output reg  [27:0] hist_phys,
    output reg  [111:0] hist_regs,     // {A F B C D E H L SP IX IY}: only A and SP are modelled

    // console-side wire tap (guest ACIA RX model)
    input  wire        guest_rxd,
    input  wire [15:0] baud_increment,

    // wait injection
    input  wire        inject_wait,   // +WAIT: stall engine mem reads 1 cen

    // debug counters (to tb)
    output reg  [31:0] fetch_count,
    output reg  [31:0] guest_rx_count,
    output reg  [7:0]  guest_rx_last,
    output reg  [7:0]  io_wr_port,
    output reg  [7:0]  io_wr_data,
    output reg  [31:0] io_wr_count,
    output reg         parked_dbg,
    output reg  [31:0] freeze_accept_count
);

    // ------------------------------------------------ CEN (1-of-5) -------
    reg [2:0] cen_ph;
    always @(posedge clk) begin
        if (!rst_n) cen_ph <= 3'd0;
        else        cen_ph <= (cen_ph == 3'd4) ? 3'd0 : cen_ph + 3'd1;
    end
    assign cpu_cen = (cen_ph == 3'd0);
    wire cen_run = cpu_cen & ~cen_gate_n;

    // ------------------------------------------------ program memory -----
    reg [7:0] pmem [0:65535];
    integer i;
    initial begin
        for (i = 0; i < 65536; i = i + 1)
            pmem[i] = i[7:0] ^ i[15:8];          // pattern incl. page bits
        pmem[16'h0000] = 8'hC3;  pmem[16'h0001] = 8'h00; pmem[16'h0002] = 8'h01;
        pmem[16'h0100] = 8'hC3;  pmem[16'h0101] = 8'h00; pmem[16'h0102] = 8'h01;
        pmem[16'h0200] = 8'hC3;  pmem[16'h0201] = 8'h00; pmem[16'h0202] = 8'h02;
        pmem[16'h0300] = 8'hC3;  pmem[16'h0301] = 8'h00; pmem[16'h0302] = 8'h03;
        pmem[16'h4000] = 8'hC3;  pmem[16'h4001] = 8'h00; pmem[16'h4002] = 8'h40;
        // R50: data-cycle loop for the breakpoint tests
        pmem[16'h0600] = 8'h3A;  pmem[16'h0601] = 8'h34; pmem[16'h0602] = 8'h12;
        pmem[16'h0603] = 8'h32;  pmem[16'h0604] = 8'h35; pmem[16'h0605] = 8'h12;
        pmem[16'h0606] = 8'hC3;  pmem[16'h0607] = 8'h00; pmem[16'h0608] = 8'h06;
    end
    function [7:0] pget; input [15:0] a; pget = pmem[a]; endfunction

    // ------------------------------------------------ CPU model ----------
    // SSP reset vent (twin of ssp_tramp.vhd): z_reset_n low resets the CPU
    // model; the release is held for >= 8 cen (D-30 RESET_VENT).  Only the
    // CPU model is reset -- counters, the ACIA model and memory persist.
    reg [3:0] vent_cnt;
    reg       vent_q;
    initial begin vent_cnt = 4'd0; vent_q = 1'b1; end
    always @(posedge clk) begin
        if (!z_reset_n) begin
            vent_cnt <= 4'd8;  vent_q <= 1'b0;
        end else if (vent_cnt != 4'd0) begin
            vent_q <= 1'b0;
            if (cpu_cen) vent_cnt <= vent_cnt - 4'd1;
        end else begin
            vent_q <= 1'b1;
        end
    end
    wire cpu_rst_n = rst_n & vent_q;

    reg [15:0] pc;
    reg [1:0]  cyc;                         // 0 fetch, 1/2 operands, 3 data
    reg        halted;
    reg        boundary;                    // instr completes at next accept
    reg [7:0]  jp_lo;
    reg        inj_armed;                   // trampoline window open
    reg [7:0]  op;                          // opcode being executed (C3/3A/32)
    reg [15:0] nn;                          // LD A,(nn) / LD (nn),A operand
    reg [15:0] insn_pc;                     // address of the current opcode
    reg [7:0]  areg;                        // A (LD A,(nn) / LD (nn),A)
    reg [1:0]  jr_cnt;                      // injected JR $ bus cycles left
    reg [211:0] mreg;                       // D-48: the fields REG takes from store
    reg [7:0]  r_off;                       // R = fetch_count[7:0] + r_off
    reg        g_wr;                        // guest memory write (to pmem)
    reg [15:0] g_waddr;
    reg [7:0]  g_wdata;

    initial begin
        areg = 8'h00;  jr_cnt = 2'd0;  op = 8'h00;  g_wr = 1'b0;
        mreg = 212'd0;  mreg[63:48] = 16'hFFFE;  mreg[23:16] = 8'hFF;
        mreg[15:8] = 8'h5A;  r_off = 8'd0;
        bp_hit = 1'b0;  bp_hit_slots = 4'd0;  bp_hit_type = 3'd0;
        bp_hit_addr = 28'd0;  bp_hit_pc = 16'd0;
        hist_ev = 1'b0;  hist_addr = 16'd0;  hist_phys = 28'd0;  hist_regs = 112'd0;
    end

    // R50 breakpoint compare (twin of ssp_bp.vhd), on this model's "physical"
    // address -- see the header for the map
    function [27:0] phys_of(input [15:0] a);
        reg [7:0] lo, hi;
        begin
            lo = {6'b101100, a[15:14]} ^ 8'h0F;
            hi = {6'b101101, a[15:14]} ^ 8'h0F;
            phys_of = {hi[5:0], lo, a[13:0]};
        end
    endfunction
    function [3:0] bp_match(input [27:0] ph, input integer bit_ix);
        integer n;
        begin
            for (n = 0; n < 4; n = n + 1)
                bp_match[n] = bp_arm && bp_cfg[32*n + 28] && bp_cfg[32*n + bit_ix]
                              && (bp_cfg[32*n +: 28] == ph);
        end
    endfunction

    // Byte on the data bus for this step: the injected JP while the window
    // is open (opcode, lo, hi == cyc 0, 1, 2), else the program memory.
    wire [7:0] inj_byte = (cyc == 2'd0) ? 8'hC3 :
                          (cyc == 2'd1) ? tramp_target[7:0] : tramp_target[15:8];
    wire [7:0] fbyte    = (reg_nop_inj && cyc == 2'd0 && jr_cnt == 2'd0) ? 8'h00
                        : inj_armed ? inj_byte : pget(pc);
    wire       is_jp    = (cyc == 2'd0) & (fbyte == 8'hC3) & ~halted;
    wire       is_ldm   = (cyc == 2'd0) & ((fbyte == 8'h3A) | (fbyte == 8'h32))
                          & ~halted & ~inj_armed;
    wire       is_hlt   = (cyc == 2'd0) & (fbyte == 8'h76) & ~halted;
    wire [3:0] x_match  = bp_match(phys_of(pc), 31);
    wire       is_xbp   = (cyc == 2'd0) & (jr_cnt == 2'd0) & ~halted & ~inj_armed
                          & ~bp_xsup & ~reg_nop_inj & (x_match != 4'd0);
    wire [3:0] r_match  = bp_match(phys_of(nn), 29);
    wire [3:0] w_match  = bp_match(phys_of(nn), 30);

    wire sel_eng = ~busack_n;             // engine drives the bus (D-26)
    assign halt_n = ~halted;

    // BusReq_s: the request as the T80 sees it (sampled every cen)
    reg req_s;
    always @(posedge clk)
        if (!cpu_rst_n) req_s <= 1'b0;
        else if (cen_run) req_s <= ~freeze_req_n;

    // +STEPHANG: refuse grants for hang_clks clocks once hang_n have been given
    reg [1:0]  hang_st;                   // 0 armed, 1 hanging, 2 done
    reg [31:0] hang_cnt;
    initial begin hang_st = 2'd0; hang_cnt = 32'd0; end
    wire hang_now = (hang_n != 32'd0) && (freeze_accept_count >= hang_n)
                    && (hang_st != 2'd2);
    always @(posedge clk) begin
        if (hang_now && hang_st == 2'd0 && cen_run && boundary && req_s
            && busack_n) begin
            hang_st <= 2'd1;  hang_cnt <= 32'd0;
        end else if (hang_st == 2'd1) begin
            hang_cnt <= hang_cnt + 32'd1;
            if (hang_cnt >= hang_clks) hang_st <= 2'd2;
        end
    end
    wire refuse = hang_now;

    always @(posedge clk) begin
        tramp_done <= 1'b0;
        bp_hit     <= 1'b0;
        hist_ev    <= 1'b0;
        g_wr       <= 1'b0;
        if (!cpu_rst_n) begin
            pc <= 16'h0000;              // Z80 reset vector
            cyc <= 2'd0;
            jr_cnt <= 2'd0;
            op <= 8'h00;
            halted <= 1'b0;
            boundary <= 1'b0;
            busack_n <= 1'b1;            // T80 reset clears BusAck
            m1_n    <= 1'b1;
            parked_dbg <= 1'b0;
            inj_armed <= tramp_arm;      // armed only if set during reset
            if (!rst_n) begin
                fetch_count <= 32'd0;
                freeze_accept_count <= 32'd0;
            end
        end else begin
            parked_dbg <= ~busack_n;
            if (sel_eng) begin
                // engine holds the bus: T80 model frozen, strobes idle
                m1_n <= 1'b1;
            end else if (cen_run && boundary && req_s
                         && busack_n == 1'b1 && !refuse) begin
                // T80 freeze gate (D-25): grant at the instruction boundary;
                // NO further instruction cycle is started, so PC is the next
                // instruction (verified on the real T80, sim/tb_tramp.vhd).
                busack_n <= 1'b0;
                freeze_accept_count <= freeze_accept_count + 32'd1;
            end else if (cen_run) begin
                // one bus byte per cen_run
                m1_n <= (cyc == 2'd0) ? 1'b0 : 1'b1;
                fetch_count <= fetch_count + 32'd1;
                if (cyc == 2'd0 && jr_cnt == 2'd0) insn_pc <= pc;
                // instruction history: the first opcode fetch of an instruction
                // (not the HALT re-fetches, not the injected trampoline JP)
                if (cyc == 2'd0 && jr_cnt == 2'd0 && !halted && !inj_armed
                    && !reg_nop_inj) begin
                    hist_ev   <= 1'b1;
                    hist_addr <= pc;
                    hist_phys <= phys_of(pc);
                    hist_regs <= {areg, 8'h00, 48'd0, 16'hFFFE, 32'd0};   // A, F, BCDEHL, SP, IX, IY
                end
                if (jr_cnt != 2'd0) begin
                    // R50: the rest of the injected JR $ (PC stays put)
                    jr_cnt <= jr_cnt - 2'd1;
                    if (jr_cnt == 2'd1) boundary <= 1'b1;
                end else if (is_xbp) begin
                    // R50: execute breakpoint -- JR $ instead of the opcode
                    bp_hit       <= 1'b1;
                    bp_hit_slots <= x_match;
                    bp_hit_type  <= 3'b001;
                    bp_hit_addr  <= phys_of(pc);
                    bp_hit_pc    <= pc;
                    jr_cnt       <= 2'd2;
                    boundary     <= 1'b0;
                end else if (is_ldm) begin
                    op  <= fbyte;
                    cyc <= 2'd1;
                    boundary <= 1'b0;
                    pc <= pc + 16'd1;
                end else if (cyc == 2'd3) begin
                    // R50: the data cycle of LD A,(nn) / LD (nn),A
                    if (op == 8'h3A) begin
                        areg <= pget(nn);
                        if (r_match != 4'd0) begin
                            bp_hit <= 1'b1;  bp_hit_slots <= r_match;
                            bp_hit_type <= 3'b010;
                        end
                    end else begin
                        g_wr <= 1'b1;  g_waddr <= nn;  g_wdata <= areg;
                        if (w_match != 4'd0) begin
                            bp_hit <= 1'b1;  bp_hit_slots <= w_match;
                            bp_hit_type <= 3'b100;
                        end
                    end
                    bp_hit_addr <= phys_of(nn);
                    bp_hit_pc   <= insn_pc;
                    cyc <= 2'd0;
                    // the real T80 reaches the boundary a T-state after the
                    // data strobe (T3), so a park asked for by a data hit lands
                    // right after THIS instruction: one pad cycle, as a JR's
                    jr_cnt   <= 2'd1;
                    boundary <= 1'b0;
                end else if (is_hlt) begin
                    halted   <= 1'b1;
                    boundary <= 1'b1;              // HALT parks anywhere
                    pc <= pc + 16'd1;              // PC = HALT + 1, as the T80
                end else if (is_jp) begin
                    op  <= 8'hC3;
                    cyc <= 2'd1;
                    boundary <= 1'b0;
                    pc <= pc + 16'd1;
                end else if (cyc == 2'd1) begin
                    jp_lo <= fbyte;
                    cyc <= 2'd2;
                    pc <= pc + 16'd1;
                end else if (cyc == 2'd2 && op != 8'hC3) begin
                    nn  <= {fbyte, jp_lo};         // LD A,(nn) / LD (nn),A
                    cyc <= 2'd3;
                    pc  <= pc + 16'd1;
                end else if (cyc == 2'd2) begin
                    pc <= {fbyte, jp_lo};          // JP nn: PC <- nn
                    cyc <= 2'd0;
                    boundary <= 1'b1;
                    if (inj_armed) begin           // 3rd injected byte done
                        inj_armed  <= 1'b0;
                        tramp_done <= 1'b1;
                    end
                end else begin
                    // single-byte opcode: boundary after this cycle
                    boundary <= 1'b1;
                    if (!halted) pc <= pc + 16'd1;
                end
            end
            if (cen_run && !req_s && busack_n == 1'b0) begin
                busack_n <= 1'b1;                // release to the guest
                boundary <= 1'b0;                // next grant needs an insn (R39)
            end
            if (reg_dirset) begin                // D-48: direct register load
                pc    <= reg_dir[79:64];
                areg  <= reg_dir[7:0];
                mreg  <= reg_dir;
                r_off <= reg_dir[47:40] - fetch_count[7:0];
                cyc   <= 2'd0;
                jr_cnt <= 2'd0;
                if (reg_unhalt) halted <= 1'b0;
            end
        end
    end

    assign would_boundary = boundary;

    // ------------------------------------------------ t80_reg vector -----
    // PC [79:64] and A [7:0] live, R [47:40] = fetch counter + r_off, the
    // rest from the store (combinational, as the T80's REG).
    always @(*) begin
        t80_reg = {mreg[211:80],
                   pc,                              // PC  [79:64]
                   mreg[63:48],                     // SP
                   fetch_count[7:0] + r_off,        // R   [47:40]
                   mreg[39:8],                      // I F' A' F
                   areg};                           // A (R50: LD A,(nn))
    end

    // ------------------------------------------------ bus mux + answers --
    wire [15:0] addr_eff = sel_eng ? eng_addr : pc;
    wire        io_rd    = sel_eng ? (eng_iorq_n == 1'b0 && eng_rd_n == 1'b0)
                                  : 1'b0;
    wire        io_wr    = sel_eng ? (eng_iorq_n == 1'b0 && eng_wr_n == 1'b0)
                                  : 1'b0;
    wire [7:0]  d_mem    = pmem[addr_eff];
    // port $D9: latch (bit 0), reset (bit 1), 96 bytes, zeros
    reg  [31:0] pc_n = 32'd0;                      // latches since the reset
    reg         pc_clr = 1'b0;                     // ... which was a command
    reg  [6:0]  pc_ptr = 7'd0;
    reg         pc_wq = 1'b0, pc_rq = 1'b0;
    wire        pc_w = io_wr && eng_addr[7:0] == 8'hD9;
    wire        pc_r = io_rd && eng_addr[7:0] == 8'hD9;
    wire [63:0] pc_val = (pc_clr ? 64'd0 : 64'h0000_0000_FFFF_FF00)
                         + {32'd0, pc_n} * 64'd1000 * ({60'd0, pc_ptr[6:3]} + 64'd1);
    always @(posedge clk) begin
        pc_wq <= pc_w;
        pc_rq <= pc_r;
        if (pc_w && !pc_wq) begin
            if (eng_dout[0]) begin pc_n <= pc_n + 32'd1; pc_ptr <= 7'd0; end
            if (eng_dout[1]) begin pc_n <= 32'd0; pc_clr <= 1'b1; end
        end
        if (pc_rq && !pc_r && pc_ptr != 7'd96) pc_ptr <= pc_ptr + 7'd1;
    end
    wire [7:0]  d_io     = eng_addr[7:0] != 8'hD9 ? addr_eff[7:0] ^ 8'h0F
                         : pc_ptr == 7'd96 ? 8'h00 : pc_val[8*pc_ptr[2:0] +: 8];

    assign cpu_addr = addr_eff;
    assign cpu_din  = io_rd ? d_io : d_mem;

    // WAIT injection (+WAIT): hold cpu_wait_n low for the first cpu_cen period
    // (5 clk) of every engine data-cycle strobe, i.e. one wait state in T2 --
    // the same stimulus as sim/tb_cycle_golden.vhd (R-42), so the stretched
    // waveform can be compared with the real T80's.
    wire strobe_act = sel_eng & (~eng_mreq_n | ~eng_iorq_n) &
                      (~eng_rd_n | ~eng_wr_n);
    reg        strobe_q;
    reg  [2:0] wcnt;
    always @(posedge clk) begin
        strobe_q <= strobe_act;
        if (strobe_act && !strobe_q) wcnt <= 3'd5;
        else if (wcnt != 3'd0)       wcnt <= wcnt - 3'd1;
    end
    assign cpu_wait_n = ~(inject_wait & strobe_act & (wcnt != 3'd0));

    // engine memory write (T2..T3, WR_n low): store into the shared image
    // (gated by rst_n: before the first reset edge the engine strobes are
    //  uninitialised-zero, which would scribble pmem[0])
    wire eng_mem_wr = rst_n & sel_eng & ~eng_mreq_n & ~eng_wr_n;
    always @(posedge clk)
        if (eng_mem_wr)  pmem[eng_addr] <= eng_dout;
        else if (g_wr)   pmem[g_waddr]  <= g_wdata;    // R50: LD (nn),A

    // io write capture (engine IO_WR primitive proof)
    always @(posedge clk) begin
        if (io_wr) begin
            io_wr_port <= eng_addr[7:0];
            io_wr_data <= eng_dout;
            io_wr_count <= io_wr_count + 32'd1;
        end
    end

    // ---------------------------------------------- guest ACIA RX model ----
    // Fractional-16x deserializer on the guest_rxd wire (bit-centre
    // sampling mirrors ssp_uart: start 7, D0..D7 at 23..135, stop 151).
    reg [1:0] grx_sync;
    always @(posedge clk) grx_sync <= {grx_sync[0], guest_rxd};
    wire grxd = grx_sync[1];
    reg grxd_q;                            // h->l edge lock discipline (R25)
    always @(posedge clk) grxd_q <= grxd;

    reg         grx_act;
    reg  [15:0] grx_acc;
    reg  [7:0]  grx_tcnt;
    reg  [7:0]  grx_bits;
    wire [16:0] grx_nsum = {1'b0, grx_acc} + {1'b0, baud_increment};
    wire        grx_tick = grx_nsum[16];

    always @(posedge clk) begin
        grx_acc <= grx_nsum[15:0];
        if (!rst_n) begin
            grx_act <= 1'b0; grx_tcnt <= 8'd0; grx_bits <= 8'hFF;
            guest_rx_count <= 32'd0; guest_rx_last <= 8'h00;
        end else begin
            if (grx_tick && grx_act) begin
                grx_tcnt <= grx_tcnt + 8'd1;
                if      (grx_tcnt == 8'd7)   begin if (grxd) grx_act <= 1'b0;
                      end else if (grx_tcnt == 8'd23)  grx_bits[0] <= grxd;
                else if (grx_tcnt == 8'd39)  grx_bits[1] <= grxd;
                else if (grx_tcnt == 8'd55)  grx_bits[2] <= grxd;
                else if (grx_tcnt == 8'd71)  grx_bits[3] <= grxd;
                else if (grx_tcnt == 8'd87)  grx_bits[4] <= grxd;
                else if (grx_tcnt == 8'd103) grx_bits[5] <= grxd;
                else if (grx_tcnt == 8'd119) grx_bits[6] <= grxd;
                else if (grx_tcnt == 8'd135) grx_bits[7] <= grxd;
                else if (grx_tcnt == 8'd150) begin
                    grx_act <= 1'b0;
                    if (grxd) begin
                        guest_rx_count <= guest_rx_count + 32'd1;
                        guest_rx_last  <= grx_bits;     // valid stop
                    end
                end
            end else if (!grx_act && grxd == 1'b0 && grxd_q) begin
                grx_act  <= 1'b1;
                grx_acc  <= 16'd32768;          // half-bit pre-bias (centres)
                grx_tcnt <= 8'd0;
            end
        end
    end

endmodule
