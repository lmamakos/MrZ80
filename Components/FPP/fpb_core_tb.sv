// Self-checking testbench for fpb_core.  Reads vectors.txt (from fpb_model.py).
`timescale 1ns/1ps
module fpb_core_tb;
    logic       clk = 0, rst_n = 0, restart = 0, wr_en = 0, rd_en = 0;
    logic [7:0] wr_data = 0, rd_data;
    logic       in_ready, done;

    fpb_core dut (.*);
    always #10 clk = ~clk;                       // 50 MHz

    int errors = 0, ops = 0, worst = 0;
    int worst_op [1:4];
    int flags_seen [0:3];        // none, OF, UF, DZ

    task automatic check(input logic ok, input string what);
        if (!ok) begin
            errors++;
            if (errors < 20) $display("FAIL %0t: %s", $time, what);
        end
    endtask

    // One clock with the given strobes; outputs are sampled after the edge.
    task automatic step(input logic rs, input logic w, input logic [7:0] d, input logic r);
        restart = rs; wr_en = w; wr_data = d; rd_en = r;
        @(posedge clk); #1;
        restart = 0; wr_en = 0; rd_en = 0; wr_data = 8'($urandom);
    endtask

    task automatic idle(input int n);
        logic [7:0] held;
        held = rd_data;
        repeat (n) begin
            step(0, 0, 0, 0);
            check(rd_data === held, "rd_data holds between reads (IF-4)");
        end
    endtask

    // stress: 0 = fastest possible, 1 = random gaps and stray strobes
    task automatic send(input logic [7:0] cmd, input logic [63:0] r, input logic [63:0] l,
                        input int stress);
        int n;
        n = 1 + int'(cmd[7:5]);
        step(1, stress != 0, 8'hFF, stress != 0);   // simultaneous strobes must lose (IF-2)
        check(rd_data === 8'h00 && in_ready, "restart enters COMMAND");
        for (int i = 0; i <= 2*n; i++) begin
            if (stress != 0 && $urandom_range(3) == 0) begin
                step(0, 0, 0, 1);
                check(rd_data === 8'h00, "read during input gives 00 (IF-6)");
                idle($urandom_range(2));
            end
            check(in_ready && !done, "in_ready during input");
            step(0, 1, i == 0 ? cmd : i <= n ? r[8*(i-1) +: 8] : l[8*(i-1-n) +: 8], 0);
        end
        check(!in_ready, "input closes after the last byte");
    endtask

    // Poll on every clock, so one read always lands on the finishing clock.
    task automatic get_status(output logic [7:0] st, input int stress, input logic poll,
                              input logic [3:0] oper);
        int clocks;
        clocks = 0;
        while (!done && clocks < 300) begin
            step(0, stress != 0, 8'hAA, poll);
            if (poll) check(rd_data === 8'h00, "read while busy gives 00 (IF-6)");
            clocks++;
        end
        if (clocks > worst) worst = clocks;
        if (oper >= 1 && oper <= 4 && clocks > worst_op[oper]) worst_op[oper] = clocks;
        check(clocks <= 40, "latency limit (IF-7)");
        if (stress != 0) idle($urandom_range(3));
        check(done, "done stays high until the status read");
        step(0, stress != 0, 8'h55, 1);
        st = rd_data;
        check(!done, "done drops after the status read");
    endtask

    task automatic get_result(input int n, output logic [63:0] v, input int stress);
        v = 0;
        for (int i = 0; i < n; i++) begin
            if (stress != 0) idle($urandom_range(2));
            step(0, stress != 0, 8'h33, 1);
            v[8*i +: 8] = rd_data;
        end
        step(0, 0, 0, 1);
        check(rd_data === 8'h00 && !in_ready && !done, "IDLE after the last result byte");
    endtask

    task automatic run(input logic [7:0] cmd, input logic [63:0] r, input logic [63:0] l,
                       input logic [7:0] est, input logic [63:0] ev, input int stress);
        logic [7:0]  st;
        logic [63:0] v;
        send(cmd, r, l, stress);
        get_status(st, stress, 1'(ops), cmd[3:0]);
        get_result(1 + int'(cmd[7:5]), v, stress);
        ops++;
        if (st !== est || v !== ev) begin
            errors++;
            if (errors < 20)
                $display("FAIL cmd %02x R %016x L %016x: got %02x %016x, want %02x %016x",
                         cmd, r, l, st, v, est, ev);
        end
        case (est)
            8'h80: flags_seen[0]++;
            8'h88: flags_seen[1]++;
            8'h84: flags_seen[2]++;
            8'h82: flags_seen[3]++;
            default: ;
        endcase
    endtask

    // 2/3 in 8 digits: the manual's check-out answer.
    task automatic known_good();
        run(8'h84, 64'h30_00_00_00_41, 64'h20_00_00_00_41, 8'h80, 64'h66_66_66_67_40, 0);
    endtask

    int          f, got;
    logic [7:0]  cmd, est, st;
    logic [63:0] r, l, ev, v;

    initial begin
        for (int i = 1; i <= 4; i++) worst_op[i] = 0;
        for (int i = 0; i <= 3; i++) flags_seen[i] = 0;
        repeat (3) step(0, 0, 0, 0);
        rst_n = 1;
        step(0, 0, 0, 1);
        check(rd_data === 8'h00 && !in_ready && !done, "reset state (IF-1)");
        step(0, 1, 8'h84, 0);
        check(!in_ready, "a write in IDLE is ignored (IF-3)");
        known_good();

        // Vectors
        f = $fopen("vectors.txt", "r");
        if (f == 0) $fatal(1, "no vectors.txt");
        got = $fscanf(f, "%h %h %h %h %h", cmd, r, l, est, ev);
        while (got == 5) begin
            run(cmd, r, l, est, ev, ops % 3 == 0 ? 1 : 0);
            got = $fscanf(f, "%h %h %h %h %h", cmd, r, l, est, ev);
        end
        $fclose(f);
        $display("vectors: %0d operations (%0d plain, %0d OF, %0d UF, %0d DZ), %0d errors",
                 ops, flags_seen[0], flags_seen[1], flags_seen[2], flags_seen[3], errors);

        // Abandon an operation k clocks in, by restart and by reset, for every k that
        // covers all states through the last result byte.
        for (int oper = 1; oper <= 4; oper++)
            for (int k = 0; k < 60; k++)
                for (int how = 0; how < 2; how++) begin
                    step(1, 0, 0, 0);
                    for (int i = 0; i < k; i++)
                        step(0, i <= 16, i == 0 ? {4'hE, 4'(oper)} :
                             (i == 1 || i == 9) ? 8'h41 : 8'h37, done || i > 40);
                    if (how == 1) begin
                        rst_n = 0; step(1, 1, 8'h84, 1); rst_n = 1;
                        check(rd_data === 8'h00 && !in_ready && !done, "reset wins");
                    end
                    known_good();
                end

        // Undefined operands: anything may come back, but the byte sequence and the
        // latency limit hold, and the next operation is right (UN-5).
        for (int i = 0; i < 20000; i++) begin
            cmd = {4'($urandom), 4'($urandom_range(4, 1))};
            r = {$urandom, $urandom};
            l = {$urandom, $urandom};
            if (i % 4 == 0) r[63:8] = 0;         // zero divisor with non-zero exponent
            send(cmd, r, l, i % 2);
            get_status(st, i % 2, 1, cmd[3:0]);
            check(st[7] && st[6:4] == 0 && !st[0], "status shape on undefined input");
            get_result(1 + int'(cmd[7:5]), v, i % 2);
            if (i % 16 == 0) known_good();
        end

        $display("worst latency, last operand byte to status: add %0d, sub %0d, mul %0d, div %0d clocks",
                 worst_op[1], worst_op[2], worst_op[3], worst_op[4]);
        if (errors == 0) $display("PASS"); else $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
