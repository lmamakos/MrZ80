// boot_hold.v - keep the Z-80 in reset until the HPS has finished loading files.
//
// A menu launcher (.mgl) loads its files one at a time, with pauses between
// them.  Restarting the Z-80 after each one would run whatever is in memory so
// far, several times.  This holds the Z-80 in reset from the end of a download
// that restarts it (`arm`) until nothing has been loaded or mounted for HOLD_MS.
//
//   arm   level: a download that restarts the Z-80 is in progress
//   busy  level or pulse: any other HPS activity that should extend a hold in
//         progress; it never starts one
//   hold  high from `arm` until HOLD_MS after the last `arm` or `busy`
//
// The hold cannot stick: only continued activity extends it.
module boot_hold #(
	parameter CLK_KHZ = 50000,
	parameter HOLD_MS = 3000
) (
	input  wire clk,
	input  wire arm,
	input  wire busy,
	output reg  hold
);

localparam [31:0] LAST = CLK_KHZ * HOLD_MS - 1;

reg [31:0] count;

initial begin
	hold  = 1'b0;
	count = 32'd0;
end

always @(posedge clk) begin
	if (arm) begin
		hold  <= 1'b1;
		count <= 32'd0;
	end else if (hold) begin
		if (busy)
			count <= 32'd0;
		else if (count == LAST)
			hold <= 1'b0;
		else
			count <= count + 1'd1;
	end
end

endmodule
