// mux_phy.v - MuxLink physical layer: an 8N1 UART transmitter and receiver
// on a single clock (doc/MUXLINK_DESIGN.md section 2).
//
// CLK_DIV is clock cycles per bit: 50 = 1 Mbaud, 25 = 2 Mbaud at 50 MHz.
//
// Receiver: 2-FF synchroniser, start on a falling edge, each bit decided by
// a majority of three samples spread around mid-bit.  The bit counter
// restarts on every start edge and the receiver re-arms at mid stop bit, so
// a sender a few percent fast or slow is tolerated byte after byte.  A start
// bit that is not still low at mid-bit is rejected as a glitch.
//
// Transmitter: tx_ready is high while idle; a byte is taken on a cycle with
// tx_valid and tx_ready both high.  Bytes may follow back to back.
//
// txd idles high.  The user-port pins are open-drain in sys/sys_top.v, so
// the far end must supply the pull-up that forms the rising edges.

module mux_phy #(
	parameter CLK_DIV = 50
) (
	input            clk,
	input            reset,

	input            rxd,
	output reg       txd = 1'b1,

	input      [7:0] tx_data,
	input            tx_valid,
	output           tx_ready,

	output reg [7:0] rx_data = 8'd0,
	output reg       rx_valid = 1'b0,   // one-cycle strobe
	output reg       rx_ferr = 1'b0     // one-cycle strobe: stop bit was low
);

localparam MID = CLK_DIV / 2;
localparam Q   = (CLK_DIV >= 8) ? CLK_DIV / 8 : 1;
localparam S0  = MID - Q;
localparam S1  = MID;
localparam S2  = MID + Q;

// ---- transmitter ----
reg  [9:0] tx_sh   = 10'h3FF;
reg  [3:0] tx_bits = 4'd0;
reg [15:0] tx_cnt  = 16'd0;

assign tx_ready = (tx_bits == 4'd0);

always @(posedge clk) begin
	if (reset) begin
		txd     <= 1'b1;
		tx_bits <= 4'd0;
	end
	else if (tx_bits == 4'd0) begin
		txd <= 1'b1;
		if (tx_valid) begin
			tx_sh   <= {1'b1, tx_data, 1'b0};   // stop, data LSB first, start
			tx_bits <= 4'd10;
			tx_cnt  <= 16'd0;
		end
	end
	else begin
		txd <= tx_sh[0];
		if (tx_cnt == CLK_DIV - 1) begin
			tx_cnt  <= 16'd0;
			tx_sh   <= {1'b1, tx_sh[9:1]};
			tx_bits <= tx_bits - 4'd1;
		end
		else tx_cnt <= tx_cnt + 16'd1;
	end
end

// ---- receiver ----
reg  [1:0] rx_sync = 2'b11;
reg        rx_prev = 1'b1;
reg        rx_busy = 1'b0;
reg [15:0] rx_cnt  = 16'd0;
reg  [3:0] rx_bit  = 4'd0;
reg  [1:0] votes   = 2'b11;
reg  [7:0] rx_sh   = 8'd0;

wire rx_s = rx_sync[1];
wire maj  = (votes[0] & votes[1]) | (votes[0] & rx_s) | (votes[1] & rx_s);

always @(posedge clk) begin
	rx_sync  <= {rx_sync[0], rxd};
	rx_prev  <= rx_s;
	rx_valid <= 1'b0;
	rx_ferr  <= 1'b0;

	if (reset) begin
		rx_busy <= 1'b0;
	end
	else if (!rx_busy) begin
		if (rx_prev && !rx_s) begin        // falling edge: start bit
			rx_busy <= 1'b1;
			rx_cnt  <= 16'd1;
			rx_bit  <= 4'd0;
		end
	end
	else begin
		rx_cnt <= (rx_cnt == CLK_DIV - 1) ? 16'd0 : rx_cnt + 16'd1;
		if (rx_cnt == S0) votes[0] <= rx_s;
		if (rx_cnt == S1) votes[1] <= rx_s;
		if (rx_cnt == S2) begin
			if (rx_bit == 4'd0) begin
				if (maj) rx_busy <= 1'b0;   // glitch, not a start bit
				else     rx_bit  <= 4'd1;
			end
			else if (rx_bit == 4'd9) begin
				rx_busy <= 1'b0;            // re-arm at mid stop bit
				if (maj) begin
					rx_data  <= rx_sh;
					rx_valid <= 1'b1;
				end
				else rx_ferr <= 1'b1;
			end
			else begin
				rx_sh  <= {maj, rx_sh[7:1]};
				rx_bit <= rx_bit + 4'd1;
			end
		end
	end
end

endmodule
