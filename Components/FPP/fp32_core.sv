// fp32_core - IEEE 754 single precision arithmetic with a plain 32-bit interface.
//
//   * round to nearest, ties to even
//   * subnormal operands are read as signed zero; subnormal results become
//     signed zero with UF and NX (range is tested after rounding)
//   * every NaN result is the quiet NaN 7FC00000
//
// Pulse start for one clock with op, a and b valid; hold a and b until done.
// done is high for one clock, and result/flags stay valid until the next start.
// Latency, start to done: add/sub 6, mul 5, div 18, compare 2, int->fp 4,
// fp->int 4 clocks, fewer for zero, infinity and NaN operands.

`default_nettype none

module fp32_core (
    input  wire logic        clk,
    input  wire logic        rst_n,    // synchronous, active low; also aborts
    input  wire logic        start,
    input  wire logic [3:0]  op,
    input  wire logic [31:0] a,        // left operand, or the only operand
    input  wire logic [31:0] b,        // right operand
    output logic             done,
    output logic      [31:0] result,
    output logic      [4:0]  flags     // {NV, OF, UF, DZ, NX}
);
    localparam logic [3:0] OP_ADD = 4'd1, OP_SUB = 4'd2, OP_MUL = 4'd3, OP_DIV = 4'd4,
                           OP_CMP = 4'd5, OP_I2F = 4'd6, OP_F2I = 4'd7, OP_F2IZ = 4'd8;
    localparam logic [31:0] QNAN = 32'h7FC0_0000;

    typedef enum logic [3:0] {
        S_IDLE, S_SETUP, S_ALIGN, S_ADD, S_MUL, S_DIV, S_DIVEND, S_INT, S_NORM, S_ROUND, S_DONE
    } state_t;

    state_t             state;
    logic               sign;
    logic signed [9:0]  expo;          // biased; the value is x/2^47 * 2^(expo-127)
    logic [47:0]        x, y;
    logic               y_sub;
    logic               sticky;
    logic [5:0]         shamt;
    logic [3:0]         cnt;
    logic [24:0]        rem;
    logic [25:0]        quo;

    // ---- operand decode ----------------------------------------------
    logic        as, bs, bs_eff, a_zero, b_zero, a_inf, b_inf, a_nan, b_nan, any_snan;
    logic [7:0]  ae, be;
    logic [23:0] am, bm;

    always_comb begin
        as = a[31];  ae = a[30:23];  am = {1'b1, a[22:0]};
        bs = b[31];  be = b[30:23];  bm = {1'b1, b[22:0]};
        bs_eff = bs ^ (op == OP_SUB);
        a_zero = (ae == 8'd0);
        b_zero = (be == 8'd0);
        a_inf  = (ae == 8'hFF) && (a[22:0] == 23'd0);
        b_inf  = (be == 8'hFF) && (b[22:0] == 23'd0);
        a_nan  = (ae == 8'hFF) && (a[22:0] != 23'd0);
        b_nan  = (be == 8'hFF) && (b[22:0] != 23'd0);
        any_snan = (a_nan && !a[22]) || (b_nan && !b[22]);
    end

    // Magnitude order, used by add and compare
    logic a_big, mag_eq;
    assign a_big  = a[30:0] >= b[30:0];
    assign mag_eq = a[30:0] == b[30:0];

    // ---- shared right shifter with sticky ------------------------------
    logic [47:0] y_shifted;
    logic        y_lost;
    always_comb begin
        y_shifted = (shamt >= 6'd48) ? 48'd0 : y >> shamt;
        y_lost    = (shamt >= 6'd48) ? (y != 48'd0) : ((y_shifted << shamt) != y);
    end

    // ---- two restoring division steps ----------------------------------
    logic [24:0] rem1, rem2;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [25:0] d1, d2;
    /* verilator lint_on UNUSEDSIGNAL */
    always_comb begin
        d1   = {1'b0, rem}  - {2'b00, bm};
        rem1 = d1[25] ? {rem[23:0], 1'b0}  : {d1[23:0], 1'b0};
        d2   = {1'b0, rem1} - {2'b00, bm};
        rem2 = d2[25] ? {rem1[23:0], 1'b0} : {d2[23:0], 1'b0};
    end

    // ---- normalize and round -------------------------------------------
    logic [5:0]        lz;
    logic [47:0]       x_norm;
    logic              round_up;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [24:0]       rounded;
    /* verilator lint_on UNUSEDSIGNAL */
    logic signed [9:0] round_exp;
    always_comb begin
        // Count and shift together, coarse to fine: six short mux stages
        x_norm = x;
        lz[5] = (x_norm[47 -: 32] == 32'd0);  if (lz[5]) x_norm = x_norm << 32;
        lz[4] = (x_norm[47 -: 16] == 16'd0);  if (lz[4]) x_norm = x_norm << 16;
        lz[3] = (x_norm[47 -: 8]  == 8'd0);   if (lz[3]) x_norm = x_norm << 8;
        lz[2] = (x_norm[47 -: 4]  == 4'd0);   if (lz[2]) x_norm = x_norm << 4;
        lz[1] = (x_norm[47 -: 2]  == 2'd0);   if (lz[1]) x_norm = x_norm << 2;
        lz[0] = !x_norm[47];                  if (lz[0]) x_norm = x_norm << 1;
        round_up  = x[23] && (x[24] || (x[22:0] != 23'd0) || sticky);
        rounded   = {1'b0, x[47:24]} + {24'd0, round_up};
        round_exp = expo + (rounded[24] ? 10'sd1 : 10'sd0);
    end

    // ---- fp -> int rounding: y holds 32 integer and 16 fraction bits ----
    logic        int_up, int_nx;
    logic [32:0] int_mag;
    always_comb begin
        int_nx  = (y[15:0] != 16'd0) || sticky;
        int_up  = (op == OP_F2I) && y[15] && (y[16] || (y[14:0] != 15'd0) || sticky);
        int_mag = {1'b0, y[47:16]} + {32'd0, int_up};
    end

    assign done = (state == S_DONE);

    always_ff @(posedge clk) begin
        unique case (state)
            S_IDLE: if (start) state <= S_SETUP;

            S_SETUP: begin
                flags  <= 5'd0;
                sticky <= 1'b0;
                cnt    <= 4'd0;
                quo    <= 26'd0;
                state  <= S_DONE;              // special cases finish here
                unique case (op)
                    OP_ADD, OP_SUB: begin
                        sign  <= a_big ? as : bs_eff;
                        expo  <= $signed({2'b00, a_big ? ae : be}) + 10'sd1;
                        x     <= {1'b0, a_big ? am : bm, 23'd0};
                        y     <= {1'b0, a_big ? bm : am, 23'd0};
                        y_sub <= as ^ bs_eff;
                        shamt <= ((a_big ? ae - be : be - ae) > 8'd48) ? 6'd48
                                 : 6'(a_big ? ae - be : be - ae);
                        if (a_nan || b_nan || (a_inf && b_inf && (as != bs_eff))) begin
                            result <= QNAN;
                            flags  <= {any_snan || !(a_nan || b_nan), 4'd0};
                        end
                        else if (a_inf)            result <= a;
                        else if (b_inf)            result <= {bs_eff, b[30:0]};
                        else if (a_zero && b_zero) result <= {as & bs_eff, 31'd0};
                        else if (b_zero)           result <= a;
                        else if (a_zero)           result <= {bs_eff, b[30:0]};
                        else                       state  <= S_ALIGN;
                    end

                    OP_MUL: begin
                        sign <= as ^ bs;
                        expo <= $signed({2'b00, ae}) + $signed({2'b00, be}) - 10'sd126;
                        if (a_nan || b_nan || (a_inf && b_zero) || (a_zero && b_inf)) begin
                            result <= QNAN;
                            flags  <= {any_snan || !(a_nan || b_nan), 4'd0};
                        end
                        else if (a_inf || b_inf)   result <= {as ^ bs, 8'hFF, 23'd0};
                        else if (a_zero || b_zero) result <= {as ^ bs, 31'd0};
                        else                       state  <= S_MUL;
                    end

                    OP_DIV: begin
                        sign <= as ^ bs;
                        expo <= $signed({2'b00, ae}) - $signed({2'b00, be}) + 10'sd127;
                        rem  <= {1'b0, am};
                        if (a_nan || b_nan || (a_inf && b_inf) || (a_zero && b_zero)) begin
                            result <= QNAN;
                            flags  <= {any_snan || !(a_nan || b_nan), 4'd0};
                        end
                        else if (a_inf)            result <= {as ^ bs, 8'hFF, 23'd0};
                        else if (b_zero) begin
                            result <= {as ^ bs, 8'hFF, 23'd0};
                            flags  <= 5'b00010;
                        end
                        else if (a_zero || b_inf)  result <= {as ^ bs, 31'd0};
                        else                       state  <= S_DIV;
                    end

                    // 00 equal, 01 a > b, FF a < b, 02 unordered
                    OP_CMP: begin
                        flags <= {any_snan, 4'd0};
                        if (a_nan || b_nan)        result <= 32'h02;
                        else if (a_zero && b_zero) result <= 32'h00;
                        else if (a_zero)           result <= bs ? 32'h01 : 32'hFF;
                        else if (b_zero)           result <= as ? 32'hFF : 32'h01;
                        else if (as != bs)         result <= as ? 32'hFF : 32'h01;
                        else if (mag_eq)           result <= 32'h00;
                        else                       result <= (a_big ^ as) ? 32'h01 : 32'hFF;
                    end

                    OP_I2F: begin
                        sign <= as;
                        expo <= 10'sd158;
                        x    <= {as ? -a : a, 16'd0};
                        if (a == 32'd0) result <= 32'd0;
                        else            state  <= S_NORM;
                    end

                    OP_F2I, OP_F2IZ: begin
                        sign  <= as;
                        y     <= {am, 24'd0};
                        shamt <= (ae < 8'd110) ? 6'd48 : 6'(8'd158 - ae);
                        if (a_nan || ae > 8'd158) begin
                            result <= (as && !a_nan) ? 32'h8000_0000 : 32'h7FFF_FFFF;
                            flags  <= 5'b10000;
                        end
                        else if (a_zero) result <= 32'd0;
                        else             state  <= S_ALIGN;
                    end

                    default: result <= 32'd0;
                endcase
            end

            S_ALIGN: begin
                y      <= y_shifted;
                sticky <= y_lost;
                state  <= (op == OP_F2I || op == OP_F2IZ) ? S_INT : S_ADD;
            end

            // A lost bit is jammed into bit 0, far below the rounding point.
            S_ADD: begin
                x      <= y_sub ? x - {y[47:1], y[0] | sticky} : x + {y[47:1], y[0] | sticky};
                sticky <= 1'b0;
                state  <= S_NORM;
            end

            S_MUL: begin
                x     <= am * bm;
                state <= S_NORM;
            end

            // 26 quotient bits: one integer bit and 25 fraction bits
            S_DIV: begin
                rem <= rem2;
                quo <= {quo[23:0], ~d1[25], ~d2[25]};
                cnt <= cnt + 4'd1;
                if (cnt == 4'd12) state <= S_DIVEND;
            end

            S_DIVEND: begin
                x      <= {quo, 22'd0};
                sticky <= (rem != 25'd0);
                state  <= S_NORM;
            end

            S_INT: begin
                // Largest magnitude is 2^31 when negative, 2^31-1 when positive
                if (int_mag > (sign ? 33'h0_8000_0000 : 33'h0_7FFF_FFFF)) begin
                    result <= sign ? 32'h8000_0000 : 32'h7FFF_FFFF;
                    flags  <= 5'b10000;
                end else begin
                    result <= sign ? -int_mag[31:0] : int_mag[31:0];
                    flags  <= {4'd0, int_nx};
                end
                state <= S_DONE;
            end

            S_NORM: begin
                x     <= x_norm;
                expo  <= expo - $signed({4'd0, lz});
                state <= S_ROUND;
                if (x == 48'd0) begin          // exact cancellation gives +0
                    result <= 32'd0;
                    state  <= S_DONE;
                end
            end

            S_ROUND: begin
                if (round_exp >= 10'sd255) begin
                    result <= {sign, 8'hFF, 23'd0};
                    flags  <= 5'b01001;
                end else if (round_exp <= 10'sd0) begin
                    result <= {sign, 31'd0};
                    flags  <= 5'b00101;
                end else begin
                    result <= {sign, round_exp[7:0], rounded[24] ? 23'd0 : rounded[22:0]};
                    flags  <= {4'd0, (x[23:0] != 24'd0) || sticky};
                end
                state <= S_DONE;
            end

            S_DONE:  state <= S_IDLE;
            default: state <= S_IDLE;
        endcase

        if (!rst_n) state <= S_IDLE;
    end
endmodule

`default_nettype wire
