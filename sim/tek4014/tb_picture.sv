// tb_picture.sv -- the DDR3 test page (tek_test) on the real raster, behind the
// framework's own f2sdram_safe_terminator.
module tb_picture (
	input         clk,
	input         reset_out,
	input   [2:0] mode,
	input         title,
	output [10:0] hpos,
	output  [9:0] vpos,
	output        show,
	output  [7:0] r, g, b,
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

vt_timing raster (.clk(clk), .hpos(hpos), .vpos(vpos), .hsync(), .vsync(), .hblank(),
	.vblank(), .frame());

tek_test dut (
	.clk(clk), .reset(reset_core[1]), .mode(mode), .title(title), .hpos(hpos), .vpos(vpos),
	.show(show), .r(r), .g(g), .b(b),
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
