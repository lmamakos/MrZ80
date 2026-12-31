// fpu_port - byte-port front end for the FPB-A decimal core and the IEEE 754
// single precision core.  Same pins and protocol as fpb_core.
//
// Commands that are defined on the FPB-A go to fpb_core unchanged.  The new
// commands use codes that the FPB-A leaves undefined:
//
//   cmd  operation              operands in          result
//   01   fp32 left + right      right, left (4+4)    fp32
//   02   fp32 left - right      right, left          fp32
//   03   fp32 left * right      right, left          fp32
//   04   fp32 left / right      right, left          fp32
//   05   fp32 compare           right, left          1 byte: 00 equal, 01 left > right,
//                                                    FF left < right, 02 unordered
//   06   int32 -> fp32          int32 (4)            fp32
//   07   fp32 -> int32, nearest fp32 (4)             int32
//   08   fp32 -> int32, toward zero                  int32
//   P5   BCD, P digits -> fp32  BCD (1 + P/2)        fp32
//   P6   fp32 -> BCD, P digits  fp32 (4)             BCD (1 + P/2)
//
// fp32 and int32 values travel least significant byte first.
// Status for the new commands: {RD, 0, 0, NV, OF, UF, DZ, NX}.

`default_nettype none

module fpu_port (
    input  wire logic       clk,
    input  wire logic       rst_n,
    input  wire logic       restart,
    input  wire logic       wr_en,
    input  wire logic [7:0] wr_data,
    input  wire logic       rd_en,
    output logic      [7:0] rd_data,
    output logic            in_ready,
    output logic            done
);
    typedef enum logic [2:0] { S_IDLE, S_CMD, S_IN, S_START, S_WAIT, S_STATUS, S_RESULT } state_t;

    // The attribute avoids a crash in Yosys 0.72's FSM extraction; others ignore it.
    (* fsm_encoding = "none" *)
    state_t      state;
    logic        ext;                  // the current command is one of the new ones
    /* verilator lint_off UNUSEDSIGNAL */
    logic [7:0]  cmd;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [2:0]  last;                 // index of the last byte in this phase
    logic [2:0]  bcnt;
    logic [63:0] ibuf, obuf;
    logic [7:0]  ext_rd;

    // ---- command decode ------------------------------------------------
    logic is_conv, is_fp, is_ext;
    always_comb begin
        is_conv = (wr_data[7:5] != 3'd0) && (wr_data[3:0] == 4'd5 || wr_data[3:0] == 4'd6);
        is_fp   = (wr_data[7:4] == 4'd0) && (wr_data[3:0] >= 4'd1) && (wr_data[3:0] <= 4'd8);
        is_ext  = is_conv || is_fp;
    end
    wire logic conv   = (cmd[7:5] != 3'd0);
    wire logic to_bcd = (cmd[3:0] == 4'd6);

    // ---- the original core ---------------------------------------------
    // It never sees a new command, so it waits in its COMMAND state meanwhile.
    logic [7:0] fpb_rd;
    logic       fpb_ready, fpb_done;
    fpb_core u_fpb (
        .clk, .rst_n, .restart,
        .wr_en    (wr_en && !ext && !(state == S_CMD && is_ext)),
        .wr_data,
        .rd_en,
        .rd_data  (fpb_rd),
        .in_ready (fpb_ready),
        .done     (fpb_done)
    );

    // ---- the new units ---------------------------------------------------
    // Input bytes shift in from the top, so the last value received ends at the
    // top of ibuf, and BCD digits arrive left-justified.
    wire logic   unit_rst_n = rst_n && !restart;
    logic        fp_done, cv_done;
    logic [31:0] fp_result;
    logic [63:0] cv_result;
    logic [4:0]  fp_flags, cv_flags, st_flags;

    fp32_core u_fp32 (
        .clk, .rst_n (unit_rst_n),
        .start  (state == S_START && !conv),
        .op     (cmd[3:0]),
        .a      (ibuf[63:32]),
        .b      (ibuf[31:0]),
        .done   (fp_done),
        .result (fp_result),
        .flags  (fp_flags)
    );

    logic [7:0] bcd_se;                // just below the digits, half pairs down
    always_comb begin
        bcd_se = 8'h00;
        for (int k = 1; k <= 7; k++)
            if (cmd[7:5] == 3'(k)) bcd_se = ibuf[63 - 8*k -: 8];
    end

    fp32_bcd_conv u_conv (
        .clk, .rst_n (unit_rst_n),
        .start    (state == S_START && conv),
        .to_bcd,
        .half     (cmd[7:5]),
        .fp       (ibuf[63:32]),
        .bcd_se,
        .bcd_frac (ibuf[63:8]),
        .done     (cv_done),
        .result   (cv_result),
        .flags    (cv_flags)
    );

    // Both sources are registered and are 00 when the selection changes, so
    // rd_data still holds between reads.
    assign rd_data  = ext ? ext_rd : fpb_rd;
    assign in_ready = ext ? (state == S_IN) : fpb_ready;
    assign done     = ext ? (state == S_STATUS) : fpb_done;

    always_ff @(posedge clk) begin
        if (rd_en) ext_rd <= 8'h00;

        unique case (state)
            S_IDLE: ;

            S_CMD: if (wr_en) begin
                cmd   <= wr_data;
                bcnt  <= 3'd0;
                ext   <= is_ext;
                last  <= (is_conv && wr_data[3:0] == 4'd5) ? wr_data[7:5]
                       : (is_fp   && wr_data[3:0] <= 4'd5) ? 3'd7 : 3'd3;
                state <= is_ext ? S_IN : S_IDLE;
            end

            S_IN: if (wr_en) begin
                ibuf <= {wr_data, ibuf[63:8]};
                bcnt <= bcnt + 3'd1;
                if (bcnt == last) state <= S_START;
            end

            S_START: state <= S_WAIT;

            S_WAIT: if (fp_done || cv_done) begin
                obuf     <= conv ? cv_result : {32'd0, fp_result};
                st_flags <= conv ? cv_flags : fp_flags;
                last     <= (conv && to_bcd) ? cmd[7:5]
                          : (!conv && cmd[3:0] == 4'd5) ? 3'd0 : 3'd3;
                state    <= S_STATUS;
            end

            S_STATUS: if (rd_en) begin
                ext_rd <= {3'b100, st_flags};
                bcnt   <= 3'd0;
                state  <= S_RESULT;
            end

            S_RESULT: if (rd_en) begin
                ext_rd <= obuf[7:0];
                obuf   <= obuf >> 8;
                bcnt   <= bcnt + 3'd1;
                if (bcnt == last) state <= S_IDLE;
            end

            default: state <= S_IDLE;
        endcase

        if (restart || !rst_n) begin
            state  <= rst_n ? S_CMD : S_IDLE;
            ext    <= 1'b0;
            ext_rd <= 8'h00;
        end
    end
endmodule

`default_nettype wire
