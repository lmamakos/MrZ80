// tb_boot_hold.v - boot_hold with a 100-clock hold: one release per burst of
// loads, extension by busy, no hold from busy alone.
`timescale 1ns/1ps
module tb_boot_hold;
reg clk = 0, arm = 0, busy = 0;
wire hold;
integer errors = 0, releases = 0, starts = 0, n;
reg hold_d = 0;

boot_hold #(.CLK_KHZ(10), .HOLD_MS(10)) dut (.clk(clk), .arm(arm), .busy(busy), .hold(hold));

always #5 clk = ~clk;
always @(posedge clk) begin
	hold_d <= hold;
	if (hold_d & ~hold) releases = releases + 1;
	if (~hold_d & hold) starts = starts + 1;
end

task ticks(input integer k); repeat (k) @(negedge clk); endtask
task load(input integer k); begin arm = 1; ticks(k); arm = 0; end endtask
task other(input integer k); begin busy = 1; ticks(k); busy = 0; end endtask
task check(input cond, input [60*8-1:0] what);
	if (cond) $display("  ok   %0s", what);
	else begin $display("  FAIL %0s", what); errors = errors + 1; end
endtask
task length;                                    // clocks until release
	begin n = 0; while (hold && n < 1000) begin ticks(1); n = n + 1; end end
endtask

initial begin
	ticks(5);
	check(!hold, "no hold at power-up");
	other(1); ticks(3); other(50); ticks(3);
	check(!hold && starts == 0, "busy alone starts nothing");

	load(20);
	check(hold, "held during a load");
	length;
	check(n == 100, "a single load: held 100 clocks after it");

	// a launcher: loads with gaps just inside the hold, a mount, an SSP file
	ticks(5); releases = 0; starts = 0;
	load(30); ticks(99); load(5); ticks(60); other(1); ticks(99); other(200);
	ticks(99); load(1);
	check(hold && releases == 0, "gaps shorter than the hold: still held");
	length; ticks(5);
	check(n == 100 && releases == 1 && starts == 1, "the burst gives one release");

	releases = 0;
	load(5); ticks(101); load(5); length; ticks(5);
	check(releases == 2, "a gap longer than the hold: two releases");

	other(20); ticks(3);
	check(!hold, "busy after the release does not hold again");
	if (errors == 0) $display("tb_boot_hold: PASS");
	else $display("tb_boot_hold: %0d FAILED", errors);
	$finish;
end
endmodule
