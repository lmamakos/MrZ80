// tb_serial_route.v -- rtl/serial_route.v against a description of what it must
// do, for every combination of its inputs.  Run by sim/run_serial_ports.sh
`timescale 1ns/1ns
module tb_serial_route;
    reg  [14:0] in;
    wire user_at_82 = in[0], flow = in[1], cts_enable = in[2], esp_link = in[3];
    wire user_rxd = in[4], user_cts_n = in[5], hps_rxd = in[6], hps_cts_n = in[7], hps_dsr_n = in[8];
    wire user_acia_txd = in[9], user_acia_rts_n = in[10], hps_acia_txd = in[11], hps_acia_rts_n = in[12];
    wire mon_reading = in[13], ser_own = mon_reading;
    wire mon_talks = in[14];
    wire user_txd, user_rts_n, hps_txd, hps_rts_n, user_acia_rxd, user_acia_cts_n, hps_acia_rxd, hps_acia_cts_n;
    wire mon_rxd, z80_txd;
    // ssp_top: passes the line through, or keeps it: the ACIA then sees an idle
    // line, and the monitor sends zeros here
    wire z80_rxd = mon_reading ? 1'b1 : mon_rxd;
    wire mon_txd = mon_talks ? 1'b0 : z80_txd;
    integer i, bad = 0;

    serial_route dut (.*);

    task want(input got, input exp, input [8*24-1:0] what);
        if (got !== exp) begin
            bad = bad + 1;
            if (bad < 20) $display("FAIL: %0s is %b with inputs %b", what, got, in);
        end
    endtask

    initial begin
        for (i = 0; i < 32768; i = i + 1) begin
            in = i; #1;
            want(user_acia_rxd, (user_at_82 && mon_reading) ? 1'b1 : user_rxd, "user ACIA RXD");
            want(hps_acia_rxd, (!user_at_82 && mon_reading) ? 1'b1 : hps_rxd, "HPS ACIA RXD");
            want(mon_rxd, user_at_82 ? user_rxd : hps_rxd, "monitor RXD");
            want(user_txd, (user_at_82 && mon_talks) ? 1'b0 : user_acia_txd, "user TXD");
            want(hps_txd, (!user_at_82 && mon_talks) ? 1'b0 : hps_acia_txd, "HPS TXD");
            want(user_rts_n, (user_at_82 && mon_reading) ? 1'b0 : user_acia_rts_n, "user RTS");
            want(hps_rts_n, (!user_at_82 && mon_reading) ? 1'b0 : hps_acia_rts_n, "HPS RTS");
            want(user_acia_cts_n, (flow && cts_enable && !esp_link) ? user_cts_n : 1'b0, "user CTS");
            want(hps_acia_cts_n, (flow && cts_enable && !hps_dsr_n) ? hps_cts_n : 1'b0, "HPS CTS");
        end
        if (bad == 0) $display("tb_serial_route: PASS");
        else $display("tb_serial_route: FAIL, %0d differences", bad);
        $finish;
    end
endmodule
