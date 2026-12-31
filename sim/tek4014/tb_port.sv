// tb_port.sv -- ddr3_port with two readers and two writers, behind the framework's own
// f2sdram_safe_terminator, connected and reset as in sys/sysmem.sv and MrZ80.sv.
module tb_port (
	input         clk,
	input         reset_out,       // sysmem_lite's, not synchronized
	input         long_ok,
	output        ready, stuck, extra,
	input   [1:0] r_req,
	input  [49:0] r_addr,
	input  [15:0] r_len,
	output  [1:0] r_take, r_valid,
	output        r_last,
	output  [7:0] r_word,
	output [63:0] r_data,
	input   [1:0] w_req,
	input  [49:0] w_addr,
	input [127:0] w_data,
	input  [15:0] w_be,
	output  [1:0] w_take,
	// the memory controller
	input         m_wait,
	output  [7:0] m_burst,
	output [28:0] m_addr,
	input  [63:0] m_rdata,
	input         m_rvalid,
	output        m_read,
	output [63:0] m_wdata,
	output  [7:0] m_be,
	output        m_write
);
wire        busy, rd, we, rvalid;
wire  [7:0] burst, be;
wire [28:0] addr;
wire [63:0] din, dout;

reg [1:0] reset_core = 2'b11, reset_port = 2'b11;
always @(posedge clk) begin
	reset_core <= {reset_core[0], reset_out};
	reset_port <= {reset_port[0], reset_out};
end

`ifdef NO_HOLD                      // what happens if RESET is ignored
wire hold = 0;
`else
wire hold = reset_core[1];
`endif

ddr3_port dut (
	.clk(clk), .reset(hold), .long_ok(long_ok), .ready(ready), .stuck(stuck),
	.r_req(r_req), .r_addr(r_addr), .r_len(r_len), .r_take(r_take), .r_valid(r_valid),
	.r_last(r_last), .r_word(r_word), .r_data(r_data),
	.w_req(w_req), .w_addr(w_addr), .w_data(w_data), .w_be(w_be), .w_take(w_take),
	.waiting(), .extra(extra),
	.ddr_busy(busy), .ddr_burstcnt(burst), .ddr_addr(addr), .ddr_dout(dout),
	.ddr_dout_ready(rvalid), .ddr_rd(rd), .ddr_din(din), .ddr_be(be), .ddr_we(we));

f2sdram_safe_terminator #(64, 8) terminator (
	.clk(clk), .rst_req_sync(reset_port[1]),
	.waitrequest_slave(busy), .burstcount_slave(burst), .address_slave(addr),
	.readdata_slave(dout), .readdatavalid_slave(rvalid), .read_slave(rd),
	.writedata_slave(din), .byteenable_slave(be), .write_slave(we),
	.waitrequest_master(m_wait), .burstcount_master(m_burst), .address_master(m_addr),
	.readdata_master(m_rdata), .readdatavalid_master(m_rvalid), .read_master(m_read),
	.writedata_master(m_wdata), .byteenable_master(m_be), .write_master(m_write));
endmodule
