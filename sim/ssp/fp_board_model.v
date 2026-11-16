// fp_board_model.v -- behavioural front-panel board for the R50 benches: a
// 74HC165 chain (72 bits) loaded by a clock-inactivity one-shot, as
// Hardware/README.md describes the latch circuit.  ASSUMPTION to verify against
// the real board (OQ-27): the one-shot is retriggered by every clock edge, fires
// T_OS clk_sys after the last one, and holds SH/LD low for T_LD; while it is low
// the chain follows the switches (parallel load).
//   frame bit k = the k-th bit presented: bit 0 is on QH right after the load,
//   each rising clock edge shifts the next one out (SER = 1).
//   Absent board: the data line floats high (the FPGA pull-up); stuck0: a link
//   that reads 0.
`timescale 1 ns / 1 ps
module fp_board_model #(
    parameter integer T_OS = 12,
    parameter integer T_LD = 4
) (
    input  wire        clk,
    input  wire        sclk,          // from fp_capture (1 = released)
    input  wire [71:0] switches,
    input  wire        present,
    input  wire        stuck0,
    output wire        sdata,         // synchronised, as MrZ80.sv does
    output reg  [31:0] loads          // parallel loads seen (diagnostics)
);
    reg  [71:0] sreg = 72'd0;
    integer     os_cnt = 0;
    integer     ld_cnt = 0;
    reg         sclk_q = 1'b1;
    initial loads = 32'd0;
    always @(posedge clk) begin
        sclk_q <= sclk;
        if (sclk != sclk_q) begin
            os_cnt <= 0;
            if (sclk && !sclk_q && ld_cnt == 0)
                sreg <= {1'b1, sreg[71:1]};
        end else if (os_cnt == T_OS) begin
            os_cnt <= os_cnt + 1;
            ld_cnt <= T_LD;
            loads  <= loads + 32'd1;
        end else if (os_cnt < T_OS) os_cnt <= os_cnt + 1;
        if (ld_cnt != 0) begin
            ld_cnt <= ld_cnt - 1;
            sreg   <= switches;
        end
    end
    wire raw = stuck0 ? 1'b0 : present ? sreg[0] : 1'b1;
    reg [1:0] sync = 2'b11;
    always @(posedge clk) sync <= {sync[0], raw};
    assign sdata = sync[1];
endmodule
