// tb_filedl -- ssp_filedl: grant, Z80 in reset, timeout, window clamp, length
// and status latches.
`timescale 1ns/1ps

module tb_filedl;
    reg clk = 0;  always #10 clk = ~clk;
    reg clr = 0, autoload = 0, active = 0, wr = 0, cpu_reset = 0, core_grant = 0, mem_ready = 0;
    reg [26:0] addr = 0;  reg [7:0] data = 0;
    wire busrq, ioctl_wait, sel, we;
    wire [26:0] mem_addr;  wire [7:0] mem_din;
    wire [27:0] file_base;  wire [23:0] file_len;  wire [31:0] file_stat;

    ssp_filedl #(.BASE(27'h7000000), .WIN_BITS(8), .TIMEOUT(200)) dut (.*);

    // memory twin: ready a few clocks after we rises
    reg [7:0] mem [0:255];
    integer lat = 0, writes = 0, ungranted = 0, stray = 0;
    always @(posedge clk) begin
        mem_ready <= 0;
        if (we) begin
            lat <= lat + 1;
            if (lat == 3) begin
                mem_ready <= 1;
                mem[mem_addr[7:0]] <= mem_din;
                writes <= writes + 1;
                if (mem_addr[26:8] != 19'h70000) stray <= stray + 1;
            end
        end else lat <= 0;
        if (we && !sel) stray <= stray + 1;
    end
    reg we_d = 0;
    always @(posedge clk) begin
        we_d <= we;
        if (we && !we_d && !(cpu_reset || core_grant)) ungranted <= ungranted + 1;
    end

    integer fails = 0;
    task check(input cond, input [511:0] what);
        begin
            if (cond) $display("  ok: %0s", what);
            else begin $display("  FAIL: %0s", what); fails = fails + 1; end
        end
    endtask

    task start;  begin @(negedge clk); active = 1; repeat (3) @(negedge clk); end endtask
    task stop;   begin @(negedge clk); active = 0; repeat (40) @(negedge clk); end endtask
    task send(input [26:0] a, input [7:0] d);
        integer n;
        begin
            @(negedge clk); addr = a; data = d; wr = 1;
            @(negedge clk); wr = 0;
            n = 0;
            while (ioctl_wait && n < 1000) begin @(negedge clk); n = n + 1; end
        end
    endtask

    integer i, w0;
    initial begin
        repeat (4) @(negedge clk);
        check(!busrq && !ioctl_wait && file_stat == 0, "idle: no request, no file");

        // Z80 running: the grant arrives some time after the request
        start;
        check(busrq, "download requests the bus");
        check(file_stat[1:0] == 2'b01, "busy, not valid");
        fork
            send(0, 8'h41);
            begin repeat (30) @(negedge clk);
                  check(ioctl_wait && writes == 0, "held until granted");
                  core_grant = 1; end
        join
        for (i = 1; i < 10; i = i + 1) send(i, 8'h41 + i);
        stop;
        core_grant = 0;
        check(writes == 10 && mem[0] == 8'h41 && mem[9] == 8'h4A, "ten bytes written");
        check(file_len == 10 && file_stat[3:0] == 4'b0010 && file_stat[15:8] == 1,
              "length 10, valid, generation 1");
        check(!busrq, "bus released");

        // Z80 in reset: no grant needed
        cpu_reset = 1;
        start;  send(0, 8'h55);  send(1, 8'h56);  stop;
        check(file_len == 2 && mem[1] == 8'h56 && file_stat[15:8] == 2, "load with Z80 in reset");

        // past the window
        w0 = writes;
        start;  send(255, 8'h01);  send(256, 8'h02);  send(300, 8'h03);  stop;
        check(writes == w0 + 1 && file_len == 256, "bytes past the window dropped");
        check(file_stat[3:0] == 4'b0110, "truncated and valid");
        cpu_reset = 0;

        // never granted
        w0 = writes;
        start;  send(0, 8'h99);  send(1, 8'h98);
        check(!busrq && !ioctl_wait, "timeout: request dropped, HPS released");
        stop;
        check(writes == w0 && file_stat[3:0] == 4'b1000 && file_len == 0, "error, not valid");

        // empty file
        start;  stop;
        check(file_len == 0 && file_stat[3:0] == 4'b0010, "empty file is valid");

        @(negedge clk); clr = 1; @(negedge clk); clr = 0;
        check(file_stat[3:0] == 0 && file_len == 0, "hard reset forgets the file");

        check(ungranted == 0, "no write started without the port");
        check(stray == 0, "every write inside the window, with sel");
        check(file_base == 28'h7000000, "base");
        autoload = 1;  #1;
        check(file_stat[4], "autoload switch shows in the status");
        $display("tb_filedl: %0s", fails == 0 ? "PASS" : "FAIL");
        $finish;
    end
endmodule
