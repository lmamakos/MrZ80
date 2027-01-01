// tb_text.sv -- the Z-80's terminal with its cells in DDR3: vt_core, the titles of vt_title,
// ddr3_port and the framework's own f2sdram_safe_terminator.  Driven by tb_text.cpp.
module tb_text (
	input         clk,
	input         reset_out,       // the framework's RESET, not synchronized
	input         n_reset,         // the machine's
	input         cfg_wide, cfg_vt220, cfg_bsdel, cfg_title,
	input   [1:0] cfg_rows,
	input         tx_valid,
	input   [7:0] tx_data,
	output        tx_ready,
	output        rx_valid,
	output  [7:0] rx_data,
	input         rx_take,
	input  [16:0] key,             // see MicrocomputerZ80CPM.vhd
	output        bell, late, dead, ready,
	// in place of the renderer
	input         r_req,
	input  [12:0] r_addr,
	output [39:0] r_cell,
	input   [4:0] r_row,
	output [12:0] r_base,
	output  [1:0] r_size,
	output        d_wide, d_cursor, d_blink, d_reverse,
	output  [4:0] d_rows, d_cy,
	output  [7:0] d_cx,
	output  [1:0] d_shape,
	output  [8:0] d_view,
	input   [1:0] t_page,
	input   [6:0] t_col,
	output  [8:0] t_glyph,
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
reg [1:0] reset_core = 2'b11, reset_port = 2'b11;
always @(posedge clk) begin
	reset_core <= {reset_core[0], reset_out};
	reset_port <= {reset_port[0], reset_out};
end

wire        stuck, rreq, rtake, rvalid, rlast, wreq, wtake;
wire [24:0] raddr, waddr;
wire  [7:0] rlen, rword;
wire [63:0] rdata;
wire [39:0] wdata;
wire [17:0] title;
vt_core text (.clk(clk), .n_reset(n_reset), .cfg_wide(cfg_wide), .cfg_rows(cfg_rows), .cfg_vt220(cfg_vt220),
	.cfg_bsdel(cfg_bsdel), .cfg_title(cfg_title),
	.tx_valid(tx_valid), .tx_data(tx_data), .tx_ready(tx_ready),
	.rx_valid(rx_valid), .rx_data(rx_data), .rx_take(rx_take), .rx_flush(1'b0),
	.k_valid(key[16]), .k_kind(key[15:13]), .k_code(key[12:5]), .k_shift(key[4]), .k_alt(key[3]),
	.k_ctrl(key[2]), .k_num(key[1]), .k_repeat(key[0]), .bell(bell),
	.r_req(r_req), .r_addr(r_addr), .r_cell(r_cell), .r_row(r_row), .r_base(r_base), .r_size(r_size),
	.d_wide(d_wide), .d_rows(d_rows), .d_cx(d_cx), .d_cy(d_cy), .d_cursor(d_cursor), .d_blink(d_blink),
	.d_shape(d_shape), .d_reverse(d_reverse), .d_view(d_view), .d_dead(dead), .late(late), .title(title),
	.tek_ok(1'b0), .tek_enter(), .tek_used(1'b0), .tek_shown(1'b0), .tek_home(), .tek_page(), .tek_req(1'b0),
	.tek_reply(48'd0), .tek_take(), .tek_short(1'b0), .tek_gin(1'b0), .tek_key(), .tek_move(), .tek_click(3'd0),
	.m_ready(ready), .m_stuck(stuck), .m_rreq(rreq), .m_raddr(raddr), .m_rlen(rlen), .m_rtake(rtake),
	.m_valid(rvalid), .m_last(rlast), .m_word(rword), .m_rdata(rdata[39:0]),
	.m_wreq(wreq), .m_waddr(waddr), .m_wdata(wdata), .m_wtake(wtake));

vt_title titles (.clk(clk), .z80(title), .ssp(18'd0), .page(t_page), .tms(1'b0), .tek(1'b0), .back(d_view[5:0]),
	.dead(dead & t_page == 0), .col(t_col), .glyph(t_glyph));

wire        busy, p_rd, p_we, p_valid;
wire  [7:0] burst, be;
wire [28:0] addr;
wire [63:0] p_wdata, p_rdata;
ddr3_port port (.clk(clk), .reset(reset_core[1]), .long_ok(1'b1), .ready(ready), .stuck(stuck),
	.r_req(rreq), .r_addr(raddr), .r_len(rlen), .r_take(rtake), .r_valid(rvalid), .r_last(rlast), .r_word(rword),
	.r_data(rdata), .w_req(wreq), .w_addr(waddr), .w_data({24'd0, wdata}), .w_be(8'hFF), .w_take(wtake),
	.waiting(), .extra(),
	.ddr_busy(busy), .ddr_burstcnt(burst), .ddr_addr(addr), .ddr_dout(p_rdata), .ddr_dout_ready(p_valid),
	.ddr_rd(p_rd), .ddr_din(p_wdata), .ddr_be(be), .ddr_we(p_we));
f2sdram_safe_terminator #(64, 8) terminator (
	.clk(clk), .rst_req_sync(reset_port[1]),
	.waitrequest_slave(busy), .burstcount_slave(burst), .address_slave(addr),
	.readdata_slave(p_rdata), .readdatavalid_slave(p_valid), .read_slave(p_rd),
	.writedata_slave(p_wdata), .byteenable_slave(be), .write_slave(p_we),
	.waitrequest_master(m_wait), .burstcount_master(m_burst), .address_master(m_addr),
	.readdata_master(m_rdata), .readdatavalid_master(m_rvalid), .read_master(m_read),
	.writedata_master(m_wdata), .byteenable_master(m_be), .write_master(m_write));
endmodule
