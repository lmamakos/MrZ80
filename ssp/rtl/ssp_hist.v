// ssp_hist.v -- instruction history: a circular buffer of the addresses of the
// most recently executed instructions, and for the newest few the Z80 register
// state, for the monitor's T command.
//
// One event per instruction start (ssp_bp's `istart`: the opcode fetch of an
// instruction's first byte, by the Z80 itself, never a prefixed byte, an
// interrupt acknowledge, a HALT re-fetch, an SSP engine cycle or the reset
// trampoline).  Each event carries the LOGICAL address the CPU put out, the
// PHYSICAL address the MMU produced, and the registers as they were when the
// instruction started (= the state after the previous instruction).  The MMU only
// remaps A15:A14 into a 14-bit page, so the two addresses share their low 14 bits
// and an address entry stores
//     {rep[9:0], page[13:0], frame[1:0], offset[13:0]}    (40 bits)
//     logical = {frame, offset}      physical = {page, offset}
// The register state is 112 bits, {A, F, B, C, D, E, H, L, SP, IX, IY}, in a second
// ring of the newest 2**RW entries only (RW = 0: no registers).  Both rings advance
// together, so entry i has registers while i < 2**RW.
//
// Consecutive executions of the same instruction (same logical AND physical
// address: JR $, JP $, DJNZ $, LDIR/CPIR... which re-fetch per iteration) are
// not new entries: the newest entry's `rep` counts them (1 = executed once,
// saturating at 1023) and its registers are those of the latest iteration.  A loop
// of several instructions is not collapsed.
//
// Reading: rd_idx 0 is the newest entry, 1 the one before it, ...; valid for
// rd_idx < count.  The read is registered: the data for an index is on the
// outputs one clock after the index is presented.  The firmware writes the index
// and reads the registers several clocks later, and stops recording (en = 0)
// while it reads so the buffer cannot move under it.
//
// The buffer survives a Z80 reset (RESET CPU is when you want the evidence);
// only clr and the bridge reset empty it.  Entries need no reset: count gates
// every read.

`timescale 1 ns / 1 ps

module ssp_hist #(
    parameter AW = 12,                      // 2**AW address entries (4096 = 16 M10K)
    parameter RW = 10                       // register state for the newest 2**RW (0..AW)
) (
    input  wire          clk,
    input  wire          rst_n,

    input  wire          en,                // record (0 = frozen)
    input  wire          clr,               // 1 clk: empty the buffer

    input  wire          ev,                // 1 clk: an instruction starts
    input  wire [15:0]   ev_addr,           // logical address
    input  wire [27:0]   ev_phys,           // physical address
    input  wire [111:0]  ev_regs,           // {A F B C D E H L SP IX IY}

    input  wire [15:0]   rd_idx,            // 0 = newest
    output wire [AW:0]   count,             // valid entries, saturates at 2**AW
    output wire [27:0]   rd_phys,
    output wire [1:0]    rd_frame,
    output wire [9:0]    rd_rep,
    output wire [111:0]  rd_regs,
    output wire          rd_regs_ok         // the entry at rd_idx has registers
);

    localparam [AW:0] FULL = {1'b1, {AW{1'b0}}};

    reg [39:0]   mem [0:(1 << AW) - 1];
    reg [AW-1:0] head;                      // slot of the newest entry
    reg [AW:0]   cnt;
    reg [9:0]    p_rep;                     // the newest entry, held in full
    reg [15:0]   p_addr;
    reg [27:0]   p_phys;

    wire         same = (cnt != 0) && (ev_addr == p_addr) && (ev_phys == p_phys);
    wire         rep_max = (p_rep == 10'h3FF);
    wire [9:0]   rep_nx  = rep_max ? p_rep : p_rep + 10'd1;
    wire [AW-1:0] head_nx = head + 1'b1;

    always @(posedge clk) begin
        if (!rst_n || clr) begin
            cnt  <= {(AW+1){1'b0}};
            head <= {AW{1'b0}};
            p_rep <= 10'd0;
        end else if (ev && en) begin
            if (same) begin
                // the same instruction again: bump the newest entry in place
                p_rep <= rep_nx;
                mem[head] <= {rep_nx, p_phys[27:14], p_addr[15:0]};
            end else begin
                head   <= head_nx;
                p_rep  <= 10'd1;
                p_addr <= ev_addr;
                p_phys <= ev_phys;
                mem[head_nx] <= {10'd1, ev_phys[27:14], ev_addr[15:0]};
                if (cnt != FULL) cnt <= cnt + 1'b1;
            end
        end
    end

    wire [AW-1:0] rslot = head - rd_idx[AW-1:0];
    reg  [39:0]   rd_q;
    always @(posedge clk) rd_q <= mem[rslot];

    wire [15:0] cnt16 = {{(15-AW){1'b0}}, cnt};
    wire        rd_ok = (cnt16 > rd_idx);

    assign count    = cnt;
    assign rd_phys  = rd_ok ? {rd_q[29:16], rd_q[13:0]} : 28'd0;
    assign rd_frame = rd_ok ? rd_q[15:14] : 2'd0;
    assign rd_rep   = rd_ok ? rd_q[39:30] : 10'd0;

    // ---- register ring: the newest 2**RW entries --------------------------------
    generate
        if (RW > 0) begin : g_regs
            reg [111:0] rmem [0:(1 << RW) - 1];
            reg [111:0] rr_q;
            always @(posedge clk) begin
                if (rst_n && !clr && ev && en) begin
                    if (same) rmem[head[RW-1:0]]    <= ev_regs;   // latest iteration
                    else      rmem[head_nx[RW-1:0]] <= ev_regs;
                end
                rr_q <= rmem[rslot[RW-1:0]];
            end
            wire in_ring = (rd_idx < (16'd1 << RW));
            assign rd_regs_ok = rd_ok && in_ring;
            assign rd_regs    = rd_regs_ok ? rr_q : 112'd0;
        end else begin : g_noregs
            assign rd_regs_ok = 1'b0;
            assign rd_regs    = 112'd0;
        end
    endgenerate

endmodule
