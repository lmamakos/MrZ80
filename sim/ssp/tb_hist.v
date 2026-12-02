// tb_hist.v -- ssp_hist, the instruction-history buffer behind the monitor's T
// command: entry layout, newest-first indexing, run-length counting of the same
// instruction, wrap-around, hold (en), clear, back-to-back events, and the register
// ring (only the newest 2**RW entries; a repeat keeps the latest iteration's registers).  The event
// stream that feeds it (one per instruction, from the real T80) is checked in
// sim/tb_bp.vhd; the whole path through the bridge in smoke Part M.
// Run: sim/ssp/run_hist.sh
`timescale 1 ns / 1 ps
module tb_hist;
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

    reg         en = 1'b1, clr = 1'b0, ev = 1'b0;
    reg  [15:0] ev_addr = 16'd0;
    reg  [27:0] ev_phys = 28'd0;
    reg  [111:0] ev_regs = 112'd0;
    reg  [111:0] rx = 112'd0;                 // xor mask on the registers (a "later iteration")
    reg  [15:0] idx_b = 16'd0;
    reg  [15:0] idx_s = 16'd0;
    reg  [15:0] idx_n = 16'd0;
    wire [12:0] cnt_b;  wire [4:0] cnt_s;  wire [4:0] cnt_n;
    wire [27:0] ph_b, ph_s, ph_n;  wire [1:0] fr_b, fr_s, fr_n;  wire [9:0] rp_b, rp_s, rp_n;
    wire [111:0] rg_b, rg_s, rg_n;  wire ro_b, ro_s, ro_n;

    // 4096 entries, registers on the newest 1024 (the production setting)
    ssp_hist #(.AW(12), .RW(10)) u_big (.clk (clk), .rst_n (rst_n), .en (en), .clr (clr),
        .ev (ev), .ev_addr (ev_addr), .ev_phys (ev_phys), .ev_regs (ev_regs),
        .rd_idx (idx_b), .count (cnt_b), .rd_phys (ph_b), .rd_frame (fr_b),
        .rd_rep (rp_b), .rd_regs (rg_b), .rd_regs_ok (ro_b));
    // 16 entries, registers on the newest 4
    ssp_hist #(.AW(4), .RW(2)) u_small (.clk (clk), .rst_n (rst_n), .en (en), .clr (clr),
        .ev (ev), .ev_addr (ev_addr), .ev_phys (ev_phys), .ev_regs (ev_regs),
        .rd_idx (idx_s), .count (cnt_s), .rd_phys (ph_s), .rd_frame (fr_s),
        .rd_rep (rp_s), .rd_regs (rg_s), .rd_regs_ok (ro_s));
    // 16 entries, no register ring at all
    ssp_hist #(.AW(4), .RW(0)) u_none (.clk (clk), .rst_n (rst_n), .en (en), .clr (clr),
        .ev (ev), .ev_addr (ev_addr), .ev_phys (ev_phys), .ev_regs (ev_regs),
        .rd_idx (idx_n), .count (cnt_n), .rd_phys (ph_n), .rd_frame (fr_n),
        .rd_rep (rp_n), .rd_regs (rg_n), .rd_regs_ok (ro_n));

    // registers for an address: seven copies of it, so any field mix-up shows
    function [111:0] regs_of(input [15:0] a);
        regs_of = {7{a}};
    endfunction

    // physical address for a logical one through a made-up map: page = 5 + frame
    function [27:0] phys_of(input [15:0] a);
        phys_of = {{12'd0, a[15:14]} + 14'd5, a[13:0]};
    endfunction

    task event_(input [15:0] a, input [27:0] p);
        begin
            @(negedge clk); ev = 1'b1; ev_addr = a; ev_phys = p; ev_regs = regs_of(a) ^ rx;
            @(negedge clk); ev = 1'b0;
        end
    endtask
    task evl(input [15:0] a); event_(a, phys_of(a)); endtask
    // back-to-back: the event line stays high, a new address every clock
    task burst(input [15:0] a, input integer n);
        integer i;
        begin
            @(negedge clk);
            for (i = 0; i < n; i = i + 1) begin
                ev = 1'b1; ev_addr = a + i[15:0]; ev_phys = phys_of(a + i[15:0]);
                ev_regs = regs_of(a + i[15:0]);
                @(negedge clk);
            end
            ev = 1'b0;
        end
    endtask
    // read entry i of the big buffer (the data follows the index one clock later)
    task rd(input [15:0] i);
        begin idx_b = i; repeat (3) @(negedge clk); end
    endtask
    task rds(input [15:0] i);
        begin idx_s = i; idx_n = i; repeat (3) @(negedge clk); end
    endtask
    function [15:0] logical_b; input dummy; logical_b = {fr_b, ph_b[13:0]}; endfunction
    function [15:0] logical_s; input dummy; logical_s = {fr_s, ph_s[13:0]}; endfunction

    integer i;
    reg ok;
    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        // ---- empty
        check(cnt_b == 0 && cnt_s == 0, "empty after reset");
        rd(0);
        check(ph_b == 0 && fr_b == 0 && rp_b == 0, "an index past COUNT reads zero");

        // ---- entry layout and newest-first order
        evl(16'h0100);  evl(16'h4123);  evl(16'hC7FE);
        check(cnt_b == 3, "three events, three entries");
        rd(0);
        check(logical_b(0) == 16'hC7FE && ph_b == phys_of(16'hC7FE) && rp_b == 1,
              "idx 0 = newest: logical C7FE, physical page 8 (frame 3)");
        check(fr_b == 2'd3 && ph_b[27:14] == 14'd8, "frame and page split");
        rd(1);
        check(logical_b(0) == 16'h4123 && ph_b == phys_of(16'h4123), "idx 1 = 4123");
        rd(2);
        check(logical_b(0) == 16'h0100 && ph_b == phys_of(16'h0100), "idx 2 = oldest, 0100");
        rd(3);
        check(ph_b == 0 && rp_b == 0, "idx 3 (= COUNT) reads zero");

        // ---- the same instruction again: counted, not a new entry
        evl(16'hC7FE);  evl(16'hC7FE);  evl(16'hC7FE);  evl(16'hC7FE);
        check(cnt_b == 3, "four repeats: still three entries");
        rd(0);
        check(logical_b(0) == 16'hC7FE && rp_b == 5, "newest entry's REP = 5");
        rd(1);
        check(rp_b == 1, "the entry before it is untouched");

        // ---- same logical, different physical: a new entry; and vice versa
        event_(16'hC7FE, 28'h0AB_C7FE);
        check(cnt_b == 4, "same logical, other physical (remapped): new entry");
        rd(0);
        check(ph_b == 28'h0AB_C7FE && fr_b == 2'd3 && rp_b == 1, "...with its own physical address");
        event_(16'h0123, 28'h0AB_C7FE & 28'hFFFC000 | 28'h0123);
        check(cnt_b == 5, "other logical, same page: new entry");

        // ---- an alternating pair never collapses (only consecutive repeats do)
        evl(16'h0200); evl(16'h0300); evl(16'h0200); evl(16'h0300);
        check(cnt_b == 9, "A B A B = four entries");

        // ---- REP saturates at 1023 and the entry stays one
        evl(16'h0400);
        for (i = 0; i < 1100; i = i + 1) evl(16'h0400);
        rd(0);
        check(rp_b == 1023 && cnt_b == 10, "1101 repeats: REP saturates at 1023, one entry");
        evl(16'h0401);
        rd(1);
        check(rp_b == 1023, "...and keeps the count when the next entry arrives");

        // ---- hold: no recording while en = 0
        @(negedge clk); en = 1'b0;
        evl(16'h0500);  evl(16'h0501);
        check(cnt_b == 11, "en = 0: events ignored");
        @(negedge clk); en = 1'b1;
        evl(16'h0502);
        check(cnt_b == 12, "en = 1: recording resumes");

        // ---- clear
        @(negedge clk); clr = 1'b1;  @(negedge clk); clr = 1'b0;
        repeat (2) @(negedge clk);
        check(cnt_b == 0 && cnt_s == 0, "clr empties the buffer");
        rd(0);
        check(ph_b == 0 && rp_b == 0, "...and old entries cannot be read back");
        evl(16'h0600);
        rd(0);
        check(cnt_b == 1 && logical_b(0) == 16'h0600 && rp_b == 1, "a fresh entry after clr");
        evl(16'h0600);
        rd(0);
        check(cnt_b == 1 && rp_b == 2, "a repeat of the instruction before clr is not remembered across it");

        // ---- back-to-back events, a new address every clock
        burst(16'h1000, 8);
        check(cnt_b == 9, "8 events on 8 consecutive clocks: 8 entries");
        rd(0);  check(logical_b(0) == 16'h1007, "...newest 1007");
        rd(7);  check(logical_b(0) == 16'h1000, "...oldest of them 1000");
        rd(8);  check(logical_b(0) == 16'h0600 && rp_b == 2, "...and the earlier entry intact");

        // ---- wrap-around (the 16-entry instance), newest 16 survive
        @(negedge clk); clr = 1'b1;  @(negedge clk); clr = 1'b0;
        repeat (2) @(negedge clk);
        for (i = 0; i < 40; i = i + 1) evl(16'h2000 + i[15:0]);
        check(cnt_s == 16, "16-entry buffer after 40 events: COUNT saturates at 16");
        rds(0);   check(logical_s(0) == 16'h2027, "wrap: idx 0 = the 40th event (2027)");
        rds(15);  check(logical_s(0) == 16'h2018, "wrap: idx 15 = the 25th event (2018)");
        ok = 1'b1;
        for (i = 0; i < 16; i = i + 1) begin
            rds(i[15:0]);
            if (logical_s(0) != 16'h2027 - i[15:0] || rp_s != 1) ok = 1'b0;
        end
        check(ok, "wrap: all 16 entries newest-first, none corrupted");
        evl(16'h2027);
        rds(0);   check(rp_s == 2 && cnt_s == 16, "wrap: a repeat updates the newest entry in place");
        rds(15);  check(logical_s(0) == 16'h2018, "wrap: ...without disturbing the oldest");
        check(cnt_b == 40, "the 4096-entry instance holds all 40");

        // ---- the register ring (the 16-entry instance keeps the newest 4)
        // history so far on u_small: 2018..2027, newest 2027 (REP 2 after the repeat)
        rds(0);   check(ro_s && rg_s == regs_of(16'h2027), "regs: idx 0 has its registers");
        rds(3);   check(ro_s && rg_s == regs_of(16'h2024), "regs: idx 3, the oldest in the register ring");
        rds(4);   check(!ro_s && rg_s == 0 && logical_s(0) == 16'h2023,
                        "regs: idx 4 is past the ring: no registers, address still there");
        rds(15);  check(!ro_s && rg_s == 0 && logical_s(0) == 16'h2018, "regs: idx 15 likewise");
        rds(16);  check(!ro_s && ph_s == 0, "idx 16 = COUNT: nothing at all");
        rds(15);
        check(ro_n == 1'b0 && rg_n == 0 && {fr_n, ph_n[13:0]} == 16'h2018 && fr_n == fr_s && ph_n == ph_s,
              "RW = 0: no registers, addresses identical");
        rds(0);   check(!ro_n && rg_n == 0 && rp_n == 2 && ph_n == ph_s, "RW = 0: ... and the repeat count");

        // a repeat takes the latest iteration's registers (rx flips them), not the first's
        rx = {112{1'b1}};
        evl(16'h2027);
        rds(0);
        check(rp_s == 3 && ro_s && rg_s == (regs_of(16'h2027) ^ {112{1'b1}}),
              "regs: a repeat updates the newest entry's registers to the latest iteration");
        rds(1);   check(ro_s && rg_s == regs_of(16'h2026), "regs: the entry before it is untouched");
        rx = 112'd0;
        evl(16'h2028);
        rds(1);   check(ro_s && rg_s == (regs_of(16'h2027) ^ {112{1'b1}}) && rp_s == 3,
                        "regs: the next entry leaves the repeated one's latest registers");
        rds(0);   check(ro_s && rg_s == regs_of(16'h2028), "regs: ... and has its own");

        // ---- 4096 entries, 1024 with registers: the boundary, after 1100 distinct events
        @(negedge clk); clr = 1'b1;  @(negedge clk); clr = 1'b0;
        repeat (2) @(negedge clk);
        for (i = 0; i < 1100; i = i + 1) evl(16'h1000 + i[15:0]);
        rd(0);     check(ro_b && rg_b == regs_of(16'h1000 + 16'd1099), "big: idx 0 has registers");
        rd(1023);  check(ro_b && rg_b == regs_of(16'h1000 + 16'd1099 - 16'd1023),
                         "big: idx 1023, the last with registers, is right");
        rd(1024);  check(!ro_b && rg_b == 0 && logical_b(0) == 16'h1000 + 16'd1099 - 16'd1024,
                         "big: idx 1024 has its address but no registers");
        rd(1099);  check(!ro_b && logical_b(0) == 16'h1000, "big: the oldest address is still there");

        // ---- reset empties (the bridge reset), nothing else does
        @(negedge clk); rst_n = 1'b0;  repeat (2) @(negedge clk);  rst_n = 1'b1;
        repeat (2) @(negedge clk);
        check(cnt_b == 0 && cnt_s == 0, "reset empties both");

        if (errors == 0) $display("tb_hist: PASS");
        else $display("tb_hist: FAIL (%0d errors)", errors);
        $finish;
    end
endmodule
