// tb_fp_capture.v -- fp_capture at its PRODUCTION parameters (R50): 500 kHz
// bursts of 72 bits, 40 us released gap, 30-frame debounce, presence after 8
// valid frames, absence after 4 invalid ones.  Against the behavioural board
// (sim/ssp/fp_board_model.v, one-shot 20 us / load 2 us -- an assumption to
// check against the real latch circuit, OQ-27).
// Run: sim/ssp/run_panel.sh (builds both benches).
`timescale 1 ns / 1 ps
module tb_fp_capture;
    reg clk = 1'b0;
    always #10 clk = ~clk;
    reg rst_n = 1'b0;
    integer errors = 0;
    task check(input cond, input [8*96-1:0] msg);
        begin
            if (cond) $display("  ok: %0s", msg);
            else begin $display("  FAIL: %0s", msg); errors = errors + 1; end
        end
    endtask

    reg  [31:0] s_sw = 32'd0;
    reg  [17:0] s_fn = 18'd0;
    reg         s_esc = 1'b0;
    wire [71:0] board_in = {4'b0101, 14'd0, s_fn, 1'b0, 1'b1, 1'b1, s_esc, s_sw};
    reg         present_in = 1'b0;
    wire        sclk, sdata;
    wire [31:0] loads;
    fp_board_model #(.T_OS(1000), .T_LD(100)) u_board (
        .clk (clk), .sclk (sclk), .switches (board_in), .present (present_in),
        .stuck0 (1'b0), .sdata (sdata), .loads (loads));

    wire        present, esc, commit, dbl, tick, valid;
    wire [31:0] sw;
    wire [17:0] fn;
    wire [7:0]  cnt;
    wire [71:0] last;
    fp_capture #(.LIVE(1'b1)) u_cap (
        .clk (clk), .rst_n (rst_n), .sclk (sclk), .sdata (sdata),
        .present (present), .sw (sw), .fn (fn), .esc (esc), .enc_cnt (cnt),
        .enc_commit (commit), .enc_dbl (dbl), .last_frame (last),
        .frame_tick (tick), .frame_valid (valid));

    // burst timing: falling-to-falling period and the number of clocks per burst
    integer t = 0, t_fall = 0, period = 0, nclk = 0, burst_clks = 0, t_tick = 0, frame_t = 0;
    reg sclk_q = 1'b1;
    always @(posedge clk) begin
        t = t + 1;
        sclk_q <= sclk;
        if (!sclk && sclk_q) begin
            if (t - t_fall < 1000) period = t - t_fall;
            t_fall = t;
            nclk = nclk + 1;
        end
        if (tick) begin
            burst_clks = nclk;  nclk = 0;
            if (t_tick != 0) frame_t = t - t_tick;
            t_tick = t;
        end
    end

    task frames(input integer n);
        integer i;
        begin for (i = 0; i < n; i = i + 1) @(posedge tick); @(posedge clk); end
    endtask

    integer t0, k;
    initial begin
        repeat (10) @(posedge clk);
        rst_n = 1'b1;
        frames(6);
        check(!present && sw == 0 && fn == 0, "no board: absent, inputs inactive");
        check(period == 100, "500 kHz shift clock (100 clk per bit)");
        check(burst_clks == 72, "72 clock pulses per burst");
        check(frame_t > 7200 + 2000 && frame_t < 7200 + 2400,
              "frame = 72 bits + 40 us gap (~9.2k clk, ~185 us)");

        present_in = 1'b1;
        s_sw = 32'hC0DE_1234;  s_esc = 1'b0;
        frames(12);
        check(present, "board present after 8 valid frames");
        check(sw == 32'hC0DE_1234, "first valid frame seeds the debouncers (no wait)");
        check(last[71:68] == 4'b0101 && last[31:0] == 32'hC0DE_1234,
              "bit order: frame bit k = k-th bit out of the chain");

        s_fn[3] = 1'b1;
        t0 = t;
        while (fn[3] == 1'b0 && t - t0 < 2_000_000) @(posedge clk);
        check(fn[3], "a lever line is taken");
        check(t - t0 > 29 * 9000 && t - t0 < 33 * 9500,
              "...after ~30 frames (5 ms debounce)");
        s_fn[3] = 1'b0;
        for (k = 0; k < 20; k = k + 1) begin            // chatter: 1 frame on, 1 off
            frames(1);  s_sw[0] = ~s_sw[0];
        end
        s_sw[0] = 1'b0;  frames(2);
        check(sw[0] == 1'b0, "contact chatter shorter than the debounce is ignored");

        present_in = 1'b0;
        frames(6);
        check(!present && sw == 0, "unplugged: absent after 4 invalid frames");
        check(loads > 30, "the board saw a load per frame");

        $display("tb_fp_capture: %0s (%0d errors)", errors == 0 ? "PASS" : "FAIL", errors);
        $finish;
    end
    initial begin #200_000_000; $display("tb_fp_capture: FAIL (timeout)"); $finish; end
endmodule
