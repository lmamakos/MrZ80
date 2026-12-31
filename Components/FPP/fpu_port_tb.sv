// Self-checking testbench for fpu_port.  Reads fpu_vectors.txt (fpu_model.py).
`timescale 1ns/1ps
module fpu_port_tb;
    logic       clk = 0, rst_n = 0, restart = 0, wr_en = 0, rd_en = 0;
    logic [7:0] wr_data = 0, rd_data;
    logic       in_ready, done;

    fpu_port dut (.*);
    always #10 clk = ~clk;                       // 50 MHz

    int errors = 0, ops = 0;
    int worst [0:10];                            // see slot()
    int count [0:10];

    // 0 FPB-A, 1-8 fp32 commands, 9 BCD->fp32, 10 fp32->BCD
    function automatic int slot(input logic [7:0] c);
        if (c[7:5] != 0 && c[3:0] == 5)      slot = 9;
        else if (c[7:5] != 0 && c[3:0] == 6) slot = 10;
        else if (c[7:4] == 0 && c[3:0] >= 1 && c[3:0] <= 8) slot = int'(c[3:0]);
        else                                 slot = 0;
    endfunction

    task automatic check(input logic ok, input string what);
        if (!ok) begin
            errors++;
            if (errors < 20) $display("FAIL %0t: %s", $time, what);
        end
    endtask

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
            check(rd_data === held, "rd_data holds between reads");
        end
    endtask

    // stress adds gaps, stray strobes and reads at the wrong time
    task automatic run(input logic [7:0] cmd, input int nin, input logic [127:0] in,
                       input logic compare, input logic [7:0] est, input int nout,
                       input logic [63:0] eres, input logic stress, input logic poll);
        logic [7:0]  st;
        logic [63:0] v;
        int          clocks;
        step(1, stress, 8'h01, stress);
        check(rd_data === 0 && in_ready && !done, "restart accepts a command");
        for (int i = 0; i <= nin; i++) begin
            if (stress && $urandom_range(3) == 0) begin
                step(0, 0, 0, 1);
                check(rd_data === 0, "read during input gives 00");
                idle($urandom_range(2));
            end
            check(in_ready && !done, "in_ready during input");
            step(0, 1, i == 0 ? cmd : in[8*(i-1) +: 8], 0);
        end
        check(!in_ready, "input closes after the last byte");
        clocks = 0;
        while (!done && clocks < 400) begin
            step(0, stress, 8'h33, poll);
            if (poll) check(rd_data === 0, "read while busy gives 00");
            clocks++;
        end
        check(done, "the operation finishes");
        if (clocks > worst[slot(cmd)]) worst[slot(cmd)] = clocks;
        count[slot(cmd)]++;
        if (stress) idle($urandom_range(3));
        step(0, stress, 8'h44, 1);
        st = rd_data;
        check(!done && st[7], "status read once");
        v = 0;
        for (int i = 0; i < nout; i++) begin
            if (stress) idle($urandom_range(2));
            step(0, stress, 8'h84, 1);
            v[8*i +: 8] = rd_data;
        end
        step(0, 1, 8'h84, 1);                    // must be ignored
        check(rd_data === 0 && !in_ready && !done, "idle after the last result byte");
        ops++;
        if (compare && (st !== est || v !== eres)) begin
            errors++;
            if (errors < 20) $display("FAIL cmd %02x in %032x: got %02x %016x, want %02x %016x",
                                      cmd, in, st, v, est, eres);
        end
    endtask

    // One known answer from each unit
    task automatic known_good(input int which);
        case (which % 4)
            0: run(8'h84, 10, 128'h2000000041_3000000041, 1, 8'h80, 5, 64'h6666666740, 0, 1);
            1: run(8'h04, 8, 128'h3F800000_40400000, 1, 8'h81, 4, 64'h3EAAAAAB, 0, 1);
            2: run(8'h85, 5, 128'h1000000040, 1, 8'h81, 4, 64'h3DCCCCCD, 0, 1);
            default: run(8'h86, 4, 128'h3DCCCCCD, 1, 8'h81, 5, 64'h1000000040, 0, 1);
        endcase
    endtask

    int           f, got, nin, nout, k, n;
    logic [7:0]   cmd, est;
    logic [127:0] in;
    logic [63:0]  eres;

    initial begin
        for (int i = 0; i <= 10; i++) begin worst[i] = 0; count[i] = 0; end
        repeat (3) step(0, 0, 0, 0);
        rst_n = 1;
        step(0, 1, 8'h01, 1);
        check(rd_data === 0 && !in_ready && !done, "reset state");
        for (int i = 0; i < 4; i++) known_good(i);

        f = $fopen("fpu_vectors.txt", "r");
        if (f == 0) $fatal(1, "no fpu_vectors.txt");
        got = $fscanf(f, "%h %h %h %h %h %h", cmd, nin, in, est, nout, eres);
        while (got == 6) begin
            run(cmd, nin, in, 1, est, nout, eres, ops % 3 == 0, 1'(ops));
            got = $fscanf(f, "%h %h %h %h %h %h", cmd, nin, in, est, nout, eres);
        end
        $fclose(f);
        $display("vectors: %0d operations, %0d errors", ops, errors);

        // Restart or reset part-way through each kind of operation
        for (int c = 0; c < 13; c++)
            for (int at = 0; at < 200; at += (at < 40 ? 1 : 7)) begin
                case (c)
                    0: cmd = 8'hE4;  9: cmd = 8'hE5;  10: cmd = 8'hE6;
                    11: cmd = 8'h25; 12: cmd = 8'h26;
                    default: cmd = 8'(c);
                endcase
                step(1, 0, 0, 0);
                for (int i = 0; i < at; i++)
                    step(0, in_ready, i == 0 ? cmd : 8'h41 + 8'(i), done || i > 180);
                if (at % 2 == 1) begin
                    rst_n = 0; step(1, 1, 8'h01, 1); rst_n = 1;
                    check(rd_data === 0 && !in_ready && !done, "reset wins");
                end
                known_good(at / 2);
            end

        // BCD input with invalid or unnormalized digits must still finish
        for (int i = 0; i < 20000; i++) begin
            n = $urandom_range(7, 1);
            in = {$urandom, $urandom, $urandom, $urandom};
            if (i % 5 == 0) in[127:8] = 0;
            if (i % 2 == 0) in[7:0] = 8'($urandom_range(105, 25));
            run({3'(n), 1'b0, 4'd5}, n + 1, in, 0, 0, 4, 0, 1'(i), 1);
            if (i % 16 == 0) known_good(i / 16);
        end

        $display("worst clocks from last operand byte to status:");
        $display("  FPB-A %0d | add %0d sub %0d mul %0d div %0d cmp %0d | i2f %0d f2i %0d f2iz %0d | bcd2f %0d f2bcd %0d",
                 worst[0], worst[1], worst[2], worst[3], worst[4], worst[5], worst[6], worst[7],
                 worst[8], worst[9], worst[10]);
        if (errors == 0) $display("PASS"); else $display("FAILED: %0d errors", errors);
        $finish;
    end
endmodule
