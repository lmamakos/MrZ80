// fpb_core - decimal floating point processor, byte-compatible with the
// North Star FPB-A at the level of its command/operand/status/result protocol.
//
// One operation:
//   1. pulse restart
//   2. write the command byte: {PREC[3:0], OPER[3:0]}
//   3. write N bytes of the right operand, then N bytes of the left operand
//      (N = 1 + digits/2; sign+exponent byte first, then BCD pairs, least
//      significant pair first)
//   4. read until bit 7 is 1: that byte is the status  {RD,0,0,0,OF,UF,DZ,0}
//   5. read N result bytes, in the same order as an operand
//
// The result is left OP right.  Requirement IDs (IF-n, AR-n, UN-n) refer to
// the requirements and specification document.
//
// Latency, last operand byte to status available, for P digits:
//   add/subtract 6 clocks, multiply P+4, divide 2P+8 (36 at most).
//
// All fractions are held LEFT-justified, so the most significant digit is in
// the same place at every precision.  The 64-bit working value is
//   U . d1 d2 ... d14 g      (one units digit, 14 fraction digits, one guard)

`default_nettype none

module fpb_core (
    input  wire logic       clk,
    input  wire logic       rst_n,     // synchronous, active low
    input  wire logic       restart,   // start a new operation, from any state
    input  wire logic       wr_en,     // take wr_data as the next input byte
    input  wire logic [7:0] wr_data,
    input  wire logic       rd_en,     // fetch the next output byte
    output logic      [7:0] rd_data,   // registered; holds until the next rd_en
    output logic            in_ready,  // command or operand bytes are accepted
    output logic            done       // the status byte is waiting
);

    // ------------------------------------------------------------------
    // BCD helpers.  All are per-digit logic around at most one carry chain.
    // ------------------------------------------------------------------

    // 16-digit BCD a+b or a-b (a >= b).  Bit 64 is the decimal carry out.
    function automatic logic [64:0] bcd_addsub(
        input logic [63:0] a, input logic [63:0] b, input logic sub);
        logic [63:0] bx;
        logic [64:0] s, c;
        for (int i = 0; i < 16; i++)
            bx[4*i +: 4] = sub ? ~b[4*i +: 4] : b[4*i +: 4] + 4'd6;
        s = {1'b0, a} + {1'b0, bx} + {64'd0, sub};
        c = {1'b0, a} ^ {1'b0, bx} ^ s;             // carry INTO each bit
        for (int i = 0; i < 16; i++)
            if (!c[4*i + 4]) s[4*i +: 4] = s[4*i +: 4] - 4'd6;
        bcd_addsub = s;
    endfunction

    // 15-digit BCD x2.  No carry ripple: a digit's carry-in depends only on
    // the digit below it.
    function automatic logic [59:0] bcd_x2(input logic [59:0] a);
        logic [59:0] r;
        logic        cin;
        cin = 1'b0;
        for (int i = 0; i < 15; i++) begin
            unique case (a[4*i +: 4])
                4'd0:    r[4*i +: 4] = {3'd0, cin};
                4'd1:    r[4*i +: 4] = {3'd1, cin};
                4'd2:    r[4*i +: 4] = {3'd2, cin};
                4'd3:    r[4*i +: 4] = {3'd3, cin};
                4'd4:    r[4*i +: 4] = {3'd4, cin};
                4'd5:    r[4*i +: 4] = {3'd0, cin};
                4'd6:    r[4*i +: 4] = {3'd1, cin};
                4'd7:    r[4*i +: 4] = {3'd2, cin};
                4'd8:    r[4*i +: 4] = {3'd3, cin};
                default: r[4*i +: 4] = {3'd4, cin};
            endcase
            cin = (a[4*i +: 4] >= 4'd5);
        end
        bcd_x2 = r;
    endfunction

    // 15-digit BCD x5, as x10 then halve.
    function automatic logic [59:0] bcd_x5(input logic [59:0] a);
        logic [59:0] r;
        logic [63:0] t;
        t = {a, 4'd0};
        for (int i = 0; i < 15; i++)
            r[4*i +: 4] = {1'b0, t[4*i + 1 +: 3]} + (t[4*i + 4] ? 4'd5 : 4'd0);
        bcd_x5 = r;
    endfunction

    // 15-digit add, for the multiples of the right operand.
    function automatic logic [59:0] bcd_add15(
        input logic [59:0] a, input logic [59:0] b);
        bcd_add15 = 60'(bcd_addsub({4'd0, a}, {4'd0, b}, 1'b0));
    endfunction

    // ------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE, S_COMMAND, S_RIGHT, S_LEFT,
        // COMPUTE
        S_SETUP, S_ALIGN, S_ADD, S_MUL, S_QSEL, S_DIV, S_NORM, S_ROUND, S_PACK,
        // output
        S_STATUS, S_RESULT
    } state_t;

    localparam logic [3:0] OP_ADD = 4'd1, OP_SUB = 4'd2, OP_MUL = 4'd3, OP_DIV = 4'd4;

    state_t      state;
    logic [3:0]  oper;
    logic [2:0]  half;                 // digit pairs, P/2 (odd PREC rounds down, UN-2)
    logic [2:0]  bcnt;                 // byte index within a value
    logic [3:0]  icnt;                 // digit iteration

    logic        r_sign, l_sign;
    logic [6:0]  r_exp,  l_exp;
    logic [55:0] r_frac, l_frac;

    logic               sign;          // working result
    logic signed [9:0]  expo;
    logic [63:0]        x, y, q;
    logic               y_sub;
    logic [4:0]         align;         // digits to shift y right, saturated at 16
    logic [3:0]         mdigit;        // multiplier digit, or the quotient digit chosen
    logic [59:0]        mult [1:9];    // 1..9 times the right fraction
    logic               round_carry;
    logic               is_zero;

    logic        of, uf, dz;
    logic [7:0]  res_se;
    logic [55:0] res_frac;

    assign in_ready = (state == S_COMMAND) || (state == S_RIGHT) || (state == S_LEFT);
    assign done     = (state == S_STATUS);

    // ------------------------------------------------------------------
    // SETUP: order the operands for add, and zero tests
    // ------------------------------------------------------------------
    logic       r_zero, l_zero, r_sign_eff, l_big;
    logic [6:0] exp_diff;

    always_comb begin
        r_zero     = (r_exp == 7'd0);
        l_zero     = (l_exp == 7'd0);
        r_sign_eff = r_sign ^ (oper == OP_SUB);
        l_big      = {l_exp, l_frac} >= {r_exp, r_frac};
        exp_diff   = l_big ? l_exp - r_exp : r_exp - l_exp;
    end

    // ------------------------------------------------------------------
    // ALIGN: shift y right, then keep only digits 1..P+1 (AR-2)
    // ------------------------------------------------------------------
    logic [63:0] y_aligned;

    always_comb begin
        y_aligned = align[4] ? 64'd0 : y >> {align[3:0], 2'b00};
        for (int k = 1; k <= 15; k++)            // digit k is at bits 63-4k -: 4
            if (k > 2*int'(half) + 1) y_aligned[63 - 4*k -: 4] = 4'd0;
    end

    // ------------------------------------------------------------------
    // Shared add/subtract for add, multiply and divide
    // ------------------------------------------------------------------
    logic [9:1]  fits;                 // k * right <= remainder
    logic [3:0]  qdigit;
    logic [59:0] multiple;
    logic [63:0] alu_a, alu_b;
    logic        alu_sub;
    logic [63:0] alu;

    always_comb begin
        // Valid BCD values compare correctly as plain binary.  qdigit cannot
        // exceed 9 whatever the operands hold (UN-5).
        for (int k = 1; k <= 9; k++) fits[k] = (x[63:4] >= mult[k]);
        qdigit = 4'd0;
        for (int k = 1; k <= 9; k++) if (fits[k]) qdigit = 4'(k);

        multiple = 60'd0;
        for (int k = 1; k <= 9; k++) if (mdigit == 4'(k)) multiple = mult[k];

        alu_a   = x;
        alu_b   = {multiple, 4'd0};
        alu_sub = 1'b0;
        unique case (state)
            S_ADD:   begin alu_b = y; alu_sub = y_sub; end
            S_DIV:   alu_sub = 1'b1;
            default: alu_a = {4'd0, x[63:4]};    // multiply: shift, then add
        endcase
        alu = 64'(bcd_addsub(alu_a, alu_b, alu_sub));
    end

    // ------------------------------------------------------------------
    // NORM: bring the first non-zero digit to the top
    // ------------------------------------------------------------------
    logic [63:0] norm_in;
    logic [3:0]  lz;

    always_comb begin
        norm_in = (oper == OP_DIV) ? q : x;
        lz = 4'd0;
        for (int i = 0; i < 16; i++)             // the highest digit wins
            if (norm_in[4*i +: 4] != 4'd0) lz = 4'(15 - i);
    end

    // ------------------------------------------------------------------
    // ROUND: add 5 at digit P+1.  x now holds d1 in its top digit.
    // ------------------------------------------------------------------
    logic [64:0] rounded;
    logic [55:0] digit_mask;

    always_comb begin
        rounded = bcd_addsub(x, 64'h5000_0000_0000_0000 >> {half, 3'b000}, 1'b0);
        for (int k = 0; k < 7; k++)              // pair k, most significant first
            digit_mask[55 - 8*k -: 8] = (k < int'(half)) ? 8'hFF : 8'h00;
    end

    // PACK: range test after rounding (AR-10)
    logic signed [9:0] final_exp;
    assign final_exp = expo + (round_carry ? 10'sd1 : 10'sd0);

    // The byte at position bcnt of the result.  Pair 1 is the least
    // significant one, which sits half-1 pairs below the top.
    logic [7:0] res_byte;
    always_comb begin
        res_byte = res_se;
        for (int k = 0; k < 7; k++)
            if (bcnt != 3'd0 && 4'(k) == {1'b0, half} - {1'b0, bcnt})
                res_byte = res_frac[55 - 8*k -: 8];
    end

    // ------------------------------------------------------------------
    // Sequencer and data path
    // ------------------------------------------------------------------
    logic [59:0] m1, m2, m4, m5;
    always_comb begin
        m1 = {4'd0, r_frac};
        m2 = bcd_x2(m1);
        m4 = bcd_x2(m2);
        m5 = bcd_x5(m1);
    end

    always_ff @(posedge clk) begin
        // Any read that is not of a status or result byte gives 00 (IF-6).
        if (rd_en) rd_data <= 8'h00;

        unique case (state)
            S_IDLE: ;

            S_COMMAND: if (wr_en) begin
                oper  <= wr_data[3:0];
                half  <= wr_data[7:5];
                bcnt  <= 3'd0;
                state <= S_RIGHT;
            end

            // Pairs arrive least significant first and shift in from the top,
            // which leaves the fraction left-justified at every precision.
            S_RIGHT: if (wr_en) begin
                if (bcnt == 3'd0) begin
                    {r_sign, r_exp} <= wr_data;
                    r_frac          <= '0;
                end else
                    r_frac <= {wr_data, r_frac[55:8]};
                bcnt <= bcnt + 3'd1;
                if (bcnt == half) begin
                    bcnt  <= 3'd0;
                    state <= S_LEFT;
                end
            end

            S_LEFT: if (wr_en) begin
                if (bcnt == 3'd0) begin
                    {l_sign, l_exp} <= wr_data;
                    l_frac          <= '0;
                end else
                    l_frac <= {wr_data, l_frac[55:8]};
                bcnt <= bcnt + 3'd1;
                if (bcnt == half) begin
                    bcnt  <= 3'd0;
                    state <= S_SETUP;
                end
            end

            S_SETUP: begin
                {of, uf, dz} <= 3'b000;
                res_se       <= 8'h00;
                res_frac     <= '0;
                q            <= '0;
                y            <= {4'd0, l_big ? r_frac : l_frac, 4'd0};
                align        <= (exp_diff > 7'd15) ? 5'd16 : exp_diff[4:0];
                y_sub        <= l_sign ^ r_sign_eff;
                // Multiply: least significant digit first.  Digit P of a
                // left-justified fraction is at bit 56-4P.
                mdigit       <= l_frac[6'd56 - {half, 3'b000} +: 4];
                icnt         <= 4'd0;

                mult[1] <= m1;
                mult[2] <= m2;
                mult[3] <= bcd_add15(m1, m2);
                mult[4] <= m4;
                mult[5] <= m5;
                mult[6] <= bcd_add15(m4, m2);
                mult[7] <= bcd_add15(m5, m2);
                mult[8] <= bcd_x2(m4);
                mult[9] <= bcd_add15(m5, m4);

                // A zero result with no flags, unless a case below applies.
                state <= S_STATUS;
                if (half != 3'd0) unique case (oper)
                    OP_ADD, OP_SUB: if (!(l_zero && r_zero)) begin
                        x    <= {4'd0, l_big ? l_frac : r_frac, 4'd0};
                        sign <= l_big ? l_sign : r_sign_eff;
                        expo <= $signed({3'd0, l_big ? l_exp : r_exp});
                        if (l_zero || r_zero) y <= '0;
                        state <= S_ALIGN;
                    end
                    OP_MUL: if (!(l_zero || r_zero)) begin
                        x     <= '0;
                        sign  <= l_sign ^ r_sign;
                        expo  <= $signed({3'd0, l_exp}) + $signed({3'd0, r_exp}) - 10'sd65;
                        state <= S_MUL;
                    end
                    OP_DIV: if (r_zero) dz <= 1'b1;
                        else if (!l_zero) begin
                            x     <= {4'd0, l_frac, 4'd0};
                            sign  <= l_sign ^ r_sign;
                            expo  <= $signed({3'd0, l_exp}) - $signed({3'd0, r_exp}) + 10'sd64;
                            state <= S_QSEL;
                        end
                    default: ;                   // undefined OPER (UN-1)
                endcase
            end

            S_ALIGN: begin
                y     <= y_aligned;
                state <= S_ADD;
            end

            S_ADD: begin
                x     <= alu;
                state <= S_NORM;
            end

            // x = x/10 + digit * right, once per multiplier digit.
            S_MUL: begin
                x      <= alu;
                mdigit <= l_frac[6'd60 - {half, 3'b000} + {icnt, 2'b00} +: 4];
                icnt   <= icnt + 4'd1;
                if (icnt == {half, 1'b0} - 4'd1) state <= S_NORM;
            end

            // Two clocks per quotient digit (units digit, P digits, guard): choose
            // the digit, then subtract.  Doing both in one clock limits the core
            // to about 40 MHz on a mid-range FPGA.
            S_QSEL: begin
                mdigit <= qdigit;
                state  <= S_DIV;
            end

            S_DIV: begin
                x                         <= {alu[59:0], 4'd0};
                q[{~icnt, 2'b00} +: 4]    <= mdigit;
                icnt                      <= icnt + 4'd1;
                state                     <= (icnt == {half, 1'b0} + 4'd1) ? S_NORM : S_QSEL;
            end

            S_NORM: begin
                x       <= norm_in << {lz, 2'b00};
                expo    <= expo + 10'sd1 - $signed({6'd0, lz});
                is_zero <= (norm_in == 64'd0);
                state   <= S_ROUND;
            end

            S_ROUND: begin
                x           <= rounded[63:0];
                round_carry <= rounded[64];
                state       <= S_PACK;
            end

            S_PACK: begin
                if (!is_zero) begin
                    if (final_exp > 10'sd127)    of <= 1'b1;
                    else if (final_exp < 10'sd1) uf <= 1'b1;
                    else begin
                        res_se   <= {sign, final_exp[6:0]};
                        res_frac <= round_carry ? {4'd1, 52'd0} : x[63:8] & digit_mask;
                    end
                end
                state <= S_STATUS;
            end

            S_STATUS: if (rd_en) begin
                rd_data <= {4'b1000, of, uf, dz, 1'b0};
                bcnt    <= 3'd0;
                state   <= S_RESULT;
            end

            S_RESULT: if (rd_en) begin
                rd_data <= res_byte;
                bcnt    <= bcnt + 3'd1;
                if (bcnt == half) state <= S_IDLE;
            end

            default: state <= S_IDLE;
        endcase

        // Restart wins over everything but reset (IF-2).
        if (restart) begin
            state   <= S_COMMAND;
            rd_data <= 8'h00;
        end
        if (!rst_n) begin
            state   <= S_IDLE;
            rd_data <= 8'h00;
        end
    end

endmodule

`default_nettype wire
