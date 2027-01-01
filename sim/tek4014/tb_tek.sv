// tb_tek.sv -- the Z-80's video terminal with its 4014: the registers at $80/$81, vt_core,
// tek4014 and vt_display, connected as in MicrocomputerZ80CPM.vhd and MrZ80.sv, with the
// framework's own f2sdram_safe_terminator in front of the memory.
module tb_tek (
	input         clk,
	input         reset_out,       // the framework's RESET, not synchronized
	input         n_reset,         // the machine's
	// the Z-80's bus
	input         n_wr, n_rd, reg_sel,
	input   [7:0] din,
	output  [7:0] dout,
	input  [16:0] key,             // see MicrocomputerZ80CPM.vhd
	input  [24:0] mouse,           // see tek_gin.vhd
	input         title,
	input         dz_show,
	input         fast,            // the OSD's items, see tek4014.vhd
	input   [1:0] flash,
	// what happens
	output        ok, active, used, wanted, show, bell, late, text_late, text_busy, replies,
	output [10:0] hpos,
	output  [9:0] vpos,
	output  [7:0] r, g, b,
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

wire        tv, tr, rv, rt, rf, text_ready, tek_ready;
wire  [7:0] td, rd;
wire        enter, home, page, q_req, q_take, vt_bell, tek_bell;
wire [47:0] q_data;
wire        q_short, gin, gin_key;
wire  [4:0] move;
wire  [2:0] click;
assign bell = vt_bell | tek_bell;
assign tr = active ? tek_ready : text_ready;
assign text_busy = tv | ~text_ready;
assign replies = q_take;

vt_acia acia (.clk(clk), .n_reset(n_reset), .n_wr(n_wr), .n_rd(n_rd), .reg_sel(reg_sel),
	.data_in(din), .data_out(dout), .n_int(), .tx_valid(tv), .tx_data(td), .tx_ready(tr),
	.rx_valid(rv), .rx_data(rd), .rx_take(rt), .rx_flush(rf));

wire        t_req;
wire [12:0] t_addr, t_base;
wire [39:0] t_cell;
wire  [4:0] t_row, d_rows, d_cy;
wire  [1:0] t_size, d_shape;
wire  [7:0] d_cx;
wire  [8:0] d_view;
wire        d_wide, d_cursor, d_blink, d_reverse;
wire [17:0] names;
wire        d_dead;
// The port: 0 the text, 1 and 2 (readers) or 1 (writer) the 4014, as in MrZ80.sv
wire        ready, stuck, last;
wire  [2:0] rreq, rtake, rvld;
wire [74:0] raddr;
wire [23:0] rlen;
wire  [7:0] word, tek_be;
wire [63:0] data, tek_wdata;
wire  [1:0] wreq, wtake;
wire [49:0] waddr;
wire [39:0] cell_w;
// To save time, vt_core's clock stops while the 4014 is shown and has the bytes, once there has been
// nothing for vt_core to do for 100 clocks: no byte, key or reply, no other row of the display, and
// nothing from or for the memory.  The change is made while clk is low.
reg [6:0] awake = 7'd100;
reg       text_on = 1;
reg [4:0] row_was = 0;
wire      text_use = ~n_reset | ~active | ~show | tv & ~active | ~text_ready | key[16] | q_req | q_take
                     | enter | home | page | rt | rf | |click | gin_key | t_row != row_was
                     | ~ready | stuck | rreq[0] | rtake[0] | rvld[0] | wreq[0];
always @(posedge clk) begin
	row_was <= t_row;
	awake <= text_use ? 7'd100 : awake ? awake - 7'd1 : awake;
end
always @(negedge clk) text_on <= awake != 0 | text_use;
wire      text_clk = clk & text_on;
vt_core text (.clk(text_clk), .n_reset(n_reset), .cfg_wide(1'b0), .cfg_rows(2'b00), .cfg_vt220(1'b0),
	.cfg_bsdel(1'b0), .cfg_title(title),
	.tx_valid(tv & ~active), .tx_data(td), .tx_ready(text_ready),
	.rx_valid(rv), .rx_data(rd), .rx_take(rt), .rx_flush(rf),
	.k_valid(key[16]), .k_kind(key[15:13]), .k_code(key[12:5]), .k_shift(key[4]), .k_alt(key[3]),
	.k_ctrl(key[2]), .k_num(key[1]), .k_repeat(key[0]), .bell(vt_bell),
	.r_req(t_req), .r_addr(t_addr), .r_cell(t_cell), .r_row(t_row), .r_base(t_base), .r_size(t_size),
	.d_wide(d_wide), .d_rows(d_rows), .d_cx(d_cx), .d_cy(d_cy), .d_cursor(d_cursor), .d_blink(d_blink),
	.d_shape(d_shape), .d_reverse(d_reverse), .d_view(d_view), .title(names),
	.tek_ok(ok), .tek_enter(enter), .tek_used(used), .tek_shown(wanted), .tek_home(home),
	.tek_page(page), .tek_req(q_req), .tek_reply(q_data), .tek_take(q_take), .tek_short(q_short),
	.tek_gin(gin), .tek_key(gin_key), .tek_move(move), .tek_click(click),
	.d_dead(d_dead), .late(text_late), .m_ready(ready), .m_stuck(stuck), .m_rreq(rreq[0]), .m_raddr(raddr[24:0]),
	.m_rlen(rlen[7:0]), .m_rtake(rtake[0]), .m_valid(rvld[0]), .m_last(last), .m_word(word), .m_rdata(data[39:0]),
	.m_wreq(wreq[0]), .m_waddr(waddr[24:0]), .m_wdata(cell_w), .m_wtake(wtake[0]));

wire  [7:0] kr, kg, kb;
wire        busy, m_rd, m_we, rvalid;
wire  [7:0] burst, be;
wire [28:0] addr;
wire [63:0] wdata, rdata;
tek4014 tek (.clk(clk), .n_reset(n_reset), .fast(fast), .flash(flash), .ok(ok), .enter(enter),
	.active(active), .used(used), .wanted(wanted), .home(home), .page(page),
	.b_valid(tv & active), .b_data(td), .b_ready(tek_ready),
	.q_req(q_req), .q_data(q_data), .q_take(q_take), .q_short(q_short), .gin(gin), .key(gin_key),
	.move(move), .click(click), .mouse(mouse), .bell(tek_bell), .covered(dz_show),
	.title(title), .hpos(hpos), .vpos(vpos), .show(show), .r(kr), .g(kg), .b(kb), .late(late),
	.p_ready(ready), .p_stuck(stuck), .r_req(rreq[2:1]), .r_addr(raddr[74:25]), .r_len(rlen[23:8]),
	.r_take(rtake[2:1]), .r_valid(rvld[2:1]), .r_last(last), .r_word(word), .r_data(data),
	.w_req(wreq[1]), .w_addr(waddr[49:25]), .w_data(tek_wdata), .w_be(tek_be), .w_take(wtake[1]));

ddr3_port port (.clk(clk), .reset(reset_core[1]), .long_ok(1'b1), .ready(ready), .stuck(stuck),
	.r_req(rreq), .r_addr(raddr), .r_len(rlen), .r_take(rtake), .r_valid(rvld), .r_last(last), .r_word(word),
	.r_data(data), .w_req(wreq), .w_addr(waddr), .w_data({tek_wdata, 24'd0, cell_w}), .w_be({tek_be, 8'hFF}),
	.w_take(wtake), .waiting(), .extra(),
	.ddr_busy(busy), .ddr_burstcnt(burst), .ddr_addr(addr), .ddr_dout(rdata),
	.ddr_dout_ready(rvalid), .ddr_rd(m_rd), .ddr_din(wdata), .ddr_be(be), .ddr_we(m_we));

vt_display display (.clk(clk), .hpos(hpos), .vpos(vpos), .z80_req(t_req), .z80_cell(t_cell),
	.z80_base({t_size, t_base}),
	.z80_disp({d_dead, d_view, d_reverse, d_shape, d_blink, d_cursor, d_cy, d_cx, d_rows, d_wide}),
	.ssp_show(1'b0), .ssp_req(), .ssp_cell(40'd0), .ssp_base(15'd0), .ssp_disp(34'd0),
	.title(title), .z80_title(names), .ssp_title(18'd0), .ind_sel(), .ind_level(8'd0), .ind_used(1'b0),
	.addr(t_addr), .row(t_row), .dz_show(dz_show), .dz_r(8'h12), .dz_g(8'h34), .dz_b(8'h56),
	.bm_show(1'b0), .bm_full(1'b0), .bm_tms(1'b0), .bm_r(8'd0), .bm_g(8'd0), .bm_b(8'd0),
	.tk_show(show), .tk_r(kr), .tk_g(kg), .tk_b(kb), .r(r), .g(g), .b(b),
	.hsync(), .vsync(), .hblank(), .vblank());

f2sdram_safe_terminator #(64, 8) terminator (
	.clk(clk), .rst_req_sync(reset_port[1]),
	.waitrequest_slave(busy), .burstcount_slave(burst), .address_slave(addr),
	.readdata_slave(rdata), .readdatavalid_slave(rvalid), .read_slave(m_rd),
	.writedata_slave(wdata), .byteenable_slave(be), .write_slave(m_we),
	.waitrequest_master(m_wait), .burstcount_master(m_burst), .address_master(m_addr),
	.readdata_master(m_rdata), .readdatavalid_master(m_rvalid), .read_master(m_read),
	.writedata_master(m_wdata), .byteenable_master(m_be), .write_master(m_write));
endmodule
