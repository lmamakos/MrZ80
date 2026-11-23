// mux_linktest.v - MuxLink phase 1 electrical test: echo every byte received
// on the link straight back out of it.
//
// The ESP32 test firmware (esp32/linktest) sends a pseudo-random stream and
// compares what comes back, so one test exercises the ESP32 driver, the
// FPGA's sampling and the open-drain return path with its pull-up.  This
// module is temporary: the framer/deframer replace it in phase 2.
//
// A 16-byte FIFO absorbs the clock-rate difference between the two ends
// during a burst.  err pulses for one cycle on a framing error (the incoming
// direction is bad) or a FIFO overflow (the sender is not pausing between
// bursts); the top level stretches it onto an LED.

module mux_linktest #(
	parameter CLK_DIV = 50
) (
	input  clk,
	input  reset,
	input  rxd,
	output txd,
	output err
);

wire [7:0] rx_data;
wire       rx_valid, rx_ferr;
wire       tx_ready;

reg  [7:0] fifo [0:15];
reg  [4:0] wr = 5'd0, rd = 5'd0;

wire empty = (wr == rd);
wire full  = (wr[3:0] == rd[3:0]) && (wr[4] != rd[4]);
wire pop   = !empty && tx_ready;

always @(posedge clk) begin
	if (reset) begin
		wr <= 5'd0;
		rd <= 5'd0;
	end
	else begin
		if (rx_valid && !full) begin
			fifo[wr[3:0]] <= rx_data;
			wr <= wr + 5'd1;
		end
		if (pop) rd <= rd + 5'd1;
	end
end

assign err = rx_ferr | (rx_valid & full);

mux_phy #(.CLK_DIV(CLK_DIV)) phy (
	.clk      (clk),
	.reset    (reset),
	.rxd      (rxd),
	.txd      (txd),
	.tx_data  (fifo[rd[3:0]]),
	.tx_valid (pop),
	.tx_ready (tx_ready),
	.rx_data  (rx_data),
	.rx_valid (rx_valid),
	.rx_ferr  (rx_ferr)
);

endmodule
