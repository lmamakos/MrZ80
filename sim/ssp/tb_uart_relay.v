// tb_uart_relay.v -- ssp_uart relay bench (serial pin -> Z80 ACIA line, used
// while "Serial Escape" is On).  iverilog.
//
// Sends 8N1 bytes to the serial pin and decodes the relay line with an
// independent receiver, which requires a valid stop bit.  Every byte must come
// out once and in order.  Cases: no pause between bytes at the nominal rate and
// at 1.5% fast and slow, two stop bits, single bytes with pauses, an escape
// byte inside a burst (consumed, and reported once), and 9600 baud.
//
// Run: sim/ssp/run_uart_fifo.sh   (+trace=FILE writes the relay line's edges)

`timescale 1ns / 1ps

module tb_uart_relay;
    reg clk = 0, rst_n = 0;
    always #10 clk = ~clk;                 // 50 MHz

    reg         rxd = 1'b1;
    reg  [15:0] incr = 16'd2416;
    wire        relay, esc_evt;

    ssp_uart dut (
        .clk(clk), .rst_n(rst_n), .baud_increment(incr),
        .en(1'b1), .rx_clr(1'b0), .tx_clr(1'b0),
        .tx_ready(), .rx_avail(), .rx_overrun(),
        .rx_pop(1'b0), .rx_rdata(), .tx_wdata(8'd0), .tx_wr(1'b0),
        .esc_char(8'h1d), .esc_eff(1'b1), .relay_en(1'b1),
        .parked(1'b0), .console_own(1'b0),
        .ser_out(1'b1), .vdu_out(1'b0), .in_ser(1'b1), .in_kbd(1'b0),
        .vdu_tx_valid(), .vdu_tx_data(), .vdu_tx_ready(1'b0),
        .kbd_valid(1'b0), .kbd_byte(8'd0), .kbd_take(),
        .snac_rxd(rxd), .relay_txd(relay), .mon_txd(),
        .esc_evt(esc_evt), .rx_push(), .rx_rnext());

    integer errors = 0;
    integer sent, got, good, escapes, framing;
    reg [7:0] want [0:4095];

    always @(posedge clk) if (esc_evt) escapes = escapes + 1;

    // receiver on the relay line, at the nominal rate
    real rbit = 8680.555;
    integer j;
    reg [7:0] b;
    always begin
        @(negedge relay);
        #(rbit / 2);
        if (!relay) begin
            for (j = 0; j < 8; j = j + 1) begin #(rbit); b[j] = relay; end
            #(rbit);
            if (!relay) framing = framing + 1;
            if (got < sent && b === want[got]) good = good + 1;
            got = got + 1;
        end
    end

    task send(input [7:0] v, input real bt, input real stops);
        integer k;
        begin
            rxd = 1'b0; #(bt);
            for (k = 0; k < 8; k = k + 1) begin rxd = v[k]; #(bt); end
            rxd = 1'b1; #(bt * stops);
        end
    endtask

    // n bytes; esc_at >= 0 puts one escape byte before byte number esc_at
    task run(input [255:0] name, input integer n, input real bt,
             input real stops, input integer esc_at);
        integer i;
        reg [7:0] v;
        begin
            sent = 0; got = 0; good = 0; escapes = 0; framing = 0;
            for (i = 0; i < n; i = i + 1) begin
                if (i == esc_at) send(8'h1d, bt, stops);
                v = (i * 131 + (i >> 7) * 29 + 7) & 255;
                if (v == 8'h1d) v = 8'h00;
                want[sent] = v; sent = sent + 1;
                send(v, bt, stops);
            end
            #(bt * 40);
            if (got != n || good != n || framing != 0
                || escapes != (esc_at >= 0 ? 1 : 0)) begin
                errors = errors + 1;
                $display("FAIL: %0s: sent %0d, relayed %0d, in order %0d, bad stop bits %0d, escapes %0d",
                         name, n, got, good, framing, escapes);
            end
        end
    endtask

    integer f;
    reg [8*200-1:0] fname;
    initial if ($value$plusargs("trace=%s", fname)) begin
        f = $fopen(fname, "w");
        forever @(relay) $fdisplay(f, "%0d %b", $rtoi($realtime), relay);
    end

    initial begin
        sent = 0; got = 0; good = 0; escapes = 0; framing = 0;
        #1000 rst_n = 1'b1;
        #20000;
        run("one stop bit",            1000, 8680.555,         1.0, -1);
        run("one stop bit, 1.5% fast", 1000, 8680.555 * 0.985, 1.0, -1);
        run("one stop bit, 1.5% slow", 1000, 8680.555 * 1.015, 1.0, -1);
        run("two stop bits",            300, 8680.555,         2.0, -1);
        run("pauses between bytes",     100, 8680.555,         9.0, -1);
        run("escape inside a burst",    100, 8680.555,         1.0, 50);
        incr = 16'd201; rbit = 104166.7;
        #(rbit * 20);
        run("9600 baud",                100, 104166.7,         1.0, -1);
        if (errors == 0) $display("tb_uart_relay: PASS (7 cases)");
        else             $display("tb_uart_relay: FAIL (%0d of 7 cases)", errors);
        $finish;
    end
endmodule
