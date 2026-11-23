// tb_muxlink_phy.v - bench for Components/MUXLINK/mux_phy.v through the
// phase 1 echo module (mux_linktest).  A behavioural peer UART sends bursts
// of pseudo-random bytes and checks the echo.  Run by sim/run_muxlink_phy.sh.
//
// Parameters (override with -P): CLK_DIV, and PEER_BIT_PS, the peer's bit
// period in picoseconds, so the peer can run fast or slow.
`timescale 1ps/1ps

module tb_muxlink_phy;

parameter CLK_DIV     = 50;
parameter PEER_BIT_PS = 1000000;
parameter BURST       = 256;
parameter BURSTS      = 3;

reg clk = 0;
always #10000 clk = ~clk;          // 50 MHz

reg  reset = 1;
reg  to_fpga = 1;
wire from_fpga;
wire err;

mux_linktest #(.CLK_DIV(CLK_DIV)) dut (
	.clk(clk), .reset(reset), .rxd(to_fpga), .txd(from_fpga), .err(err)
);

integer errors = 0, checks = 0, err_pulses = 0;
always @(posedge clk) if (err) err_pulses = err_pulses + 1;

reg [7:0] sent [0:BURST*BURSTS-1];
integer   n_sent = 0, n_rcvd = 0;
reg [14:0] lfsr = 15'h5A5A;

task send_byte(input [7:0] b);
	integer i;
	begin
		to_fpga = 0; #(PEER_BIT_PS);
		for (i = 0; i < 8; i = i + 1) begin to_fpga = b[i]; #(PEER_BIT_PS); end
		to_fpga = 1; #(PEER_BIT_PS);
	end
endtask

// peer receiver: sample each bit at its middle, by the peer's own clock
reg [7:0] rb;
integer   k;
always begin
	@(negedge from_fpga);
	#(PEER_BIT_PS + PEER_BIT_PS/2);
	for (k = 0; k < 8; k = k + 1) begin rb[k] = from_fpga; #(PEER_BIT_PS); end
	checks = checks + 1;
	if (from_fpga !== 1'b1) begin
		errors = errors + 1;
		$display("FAIL: stop bit low on echoed byte %0d", n_rcvd);
	end
	if (rb !== sent[n_rcvd]) begin
		errors = errors + 1;
		$display("FAIL: byte %0d echoed %02x, sent %02x", n_rcvd, rb, sent[n_rcvd]);
	end
	n_rcvd = n_rcvd + 1;
end

integer b, i;
initial begin
	repeat (20) @(posedge clk);
	reset = 0;
	repeat (20) @(posedge clk);

	// a 40 ns low glitch must not produce a byte
	to_fpga = 0; #40000; to_fpga = 1;
	#(20 * PEER_BIT_PS);
	if (n_rcvd != 0) begin errors = errors + 1; $display("FAIL: glitch produced a byte"); end

	for (b = 0; b < BURSTS; b = b + 1) begin
		for (i = 0; i < BURST; i = i + 1) begin
			lfsr = {lfsr[13:0], lfsr[14] ^ lfsr[13]};
			sent[n_sent] = lfsr[7:0] ^ lfsr[14:7];
			n_sent = n_sent + 1;
			send_byte(sent[n_sent-1]);     // back to back, one stop bit
		end
		#(40 * PEER_BIT_PS);               // pause between bursts
	end
	#(400 * PEER_BIT_PS);

	if (n_rcvd != n_sent) begin
		errors = errors + 1;
		$display("FAIL: sent %0d bytes, %0d echoed", n_sent, n_rcvd);
	end
	if (err_pulses != 0) begin
		errors = errors + 1;
		$display("FAIL: %0d err pulses from the DUT", err_pulses);
	end
	$display("%0d checks, %0d errors (CLK_DIV=%0d, peer bit %0d ps)",
	         checks, errors, CLK_DIV, PEER_BIT_PS);
	if (errors == 0) $display("PASS: tb_muxlink_phy");
	$finish;
end

endmodule
