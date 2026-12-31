// fp32_bcd_conv - conversion between FPB-A decimal values and IEEE 754 single.
//
// Both directions are exact until the final rounding: the value is held as a
// ratio num/den of integers and a power of two, with 10^n split into 5^n * 2^n
// so that 124 bits are enough for every case.
//
//   BCD -> fp32: round to nearest, ties to even.  Too large gives infinity
//                (OF, NX); too small gives signed zero (UF, NX).
//   fp32 -> BCD: round half up, like every other FPB-A result.  Infinity gives
//                zero with OF, NaN gives zero with NV.
//
// Pulse start for one clock; hold the inputs until done, a one-clock pulse.

`default_nettype none

module fp32_bcd_conv (
    input  wire logic        clk,
    input  wire logic        rst_n,    // synchronous, active low; also aborts
    input  wire logic        start,
    input  wire logic        to_bcd,
    input  wire logic [2:0]  half,     // digit pairs, 1..7
    input  wire logic [31:0] fp,       // for to_bcd
    input  wire logic [7:0]  bcd_se,   // sign and exponent byte
    input  wire logic [55:0] bcd_frac, // left-justified digits
    output logic             done,
    output logic      [63:0] result,   // fp32 in [31:0], or BCD in transfer order, byte 0 low
    output logic      [4:0]  flags     // {NV, OF, UF, DZ, NX}
);
    localparam int W   = 124;
    localparam int TOP = 120;          // normalized operands have this bit set

    typedef enum logic [3:0] {
        S_IDLE, S_SETUP,
        S_MUL10, S_ADDDIG,             // BCD digits -> integer
        S_POW5,                        // num or den times 5^n
        S_NORMN, S_NORMD, S_DIV, S_FPROUND,
        S_SCALE, S_DIGIT, S_NEXT, S_BCDROUND,
        S_DONE
    } state_t;

    state_t             state;
    logic               sign;
    logic [W-1:0]       num, den;
    logic signed [9:0]  expo;          // binary exponent, or a shift still to do
    logic signed [7:0]  dexp;          // decimal exponent
    logic [5:0]         fives;
    logic               pow_den;       // POW5 scales den, not num
    logic [4:0]         cnt;
    logic [1:0]         bitn;
    logic [3:0]         digit;
    logic [55:0]        din;
    logic [63:0]        dig;
    logic [25:0]        quo;
    logic               sticky;

    // ---- one shared adder ------------------------------------------------
    logic [W-1:0] alu_a, alu_b;
    logic [W:0]   alu;
    logic         alu_sub;
    always_comb begin
        alu_a   = (state == S_POW5 && pow_den) ? den : num;
        alu_b   = alu_a << 2;                                // times 5
        alu_sub = 1'b0;
        unique case (state)
            S_ADDDIG: alu_b = W'(din[55:52]);
            S_DIV:    begin alu_b = den;         alu_sub = 1'b1; end
            S_DIGIT:  begin alu_b = den << bitn; alu_sub = 1'b1; end
            default: ;
        endcase
        alu = {1'b0, alu_a} + {1'b0, alu_sub ? ~alu_b : alu_b} + {{W{1'b0}}, alu_sub};
    end
    wire logic fits = alu[W];                                // no borrow

    // ---- coarse-to-fine shifting, 16, 4 or 1 places per clock --------------
    logic [W-1:0] shin, shout;
    logic [4:0]   step;
    logic [9:0]   expo_mag;
    always_comb begin
        shin     = (state == S_NORMD || (state == S_SCALE && expo[9])) ? den : num;
        expo_mag = expo[9] ? 10'(-expo) : 10'(expo);
        if (state == S_SCALE)
            step = (expo_mag >= 10'd16) ? 5'd16 : (expo_mag >= 10'd4) ? 5'd4 : 5'd1;
        else
            step = (shin[TOP -: 16] == 16'd0) ? 5'd16 : (shin[TOP -: 4] == 4'd0) ? 5'd4 : 5'd1;
        shout = step[4] ? shin << 16 : step[2] ? shin << 4 : shin << 1;
    end

    // ---- setup values ------------------------------------------------------
    // BCD: value = D * 10^(EXP-64-P), D an integer of P digits.
    // fp32: 10^dexp is an upper estimate, so fp / 10^dexp is in [0.1, 10).
    logic signed [7:0]  in_dexp, in_tens;
    logic signed [9:0]  fp_e;
    logic signed [21:0] log10x;
    logic signed [7:0]  fp_dexp;
    always_comb begin
        in_dexp = $signed({1'b0, bcd_se[6:0]}) - 8'sd64;
        in_tens = in_dexp - $signed({4'd0, half, 1'b0});
        fp_e    = $signed({2'b00, fp[30:23]}) - 10'sd127;
        log10x  = 22'(fp_e) * 22'sd1233;                     // log10(2) * 4096
        fp_dexp = 8'(log10x >>> 12) + 8'sd1;
    end

    // ---- rounding ------------------------------------------------------------
    logic [25:0]       qn;
    logic signed [9:0] qe;
    logic              q_up;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [24:0]       q_rounded;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [59:0]       dn;             // P digits and a guard digit
    logic              dn_more;
    logic [55:0]       d_rounded;
    logic              d_carry;
    logic [13:0]       in_use;
    always_comb begin
        qn        = quo[25] ? quo : {quo[24:0], 1'b0};
        qe        = quo[25] ? expo : expo - 10'sd1;
        q_up      = qn[1] && (qn[2] || qn[0] || sticky);
        q_rounded = {1'b0, qn[25:2]} + {24'd0, q_up};
        if (q_rounded[24]) qe = qe + 10'sd1;

        // dig holds P+2 digits, right-justified; the first one may be zero.
        in_use  = 14'((15'd1 << {half, 1'b0}) - 15'd1);
        dn      = (dig[{half, 3'b100} +: 4] != 4'd0) ? dig[63:4] : dig[59:0];
        dn_more = (dig[{half, 3'b100} +: 4] != 4'd0) && (dig[3:0] != 4'd0);
        d_carry = (dn[3:0] >= 4'd5);
        for (int i = 0; i < 14; i++) begin
            d_rounded[4*i +: 4] = 4'd0;
            if (in_use[i]) begin
                d_rounded[4*i +: 4] = !d_carry ? dn[4*i + 4 +: 4]
                                    : (dn[4*i + 4 +: 4] == 4'd9) ? 4'd0 : dn[4*i + 4 +: 4] + 4'd1;
                d_carry = d_carry && (dn[4*i + 4 +: 4] == 4'd9);
            end
        end
        for (int i = 0; i < 14; i++)             // 9.99 -> 10.0: leading digit becomes 1
            if (d_carry && in_use[i] && !(|(in_use >> (i + 1)))) d_rounded[4*i +: 4] = 4'd1;
    end
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [7:0] out_dexp;
    /* verilator lint_on UNUSEDSIGNAL */
    assign out_dexp = dexp + ((dig[{half, 3'b100} +: 4] != 4'd0) ? 8'sd65 : 8'sd64)
                           + (d_carry ? 8'sd1 : 8'sd0);

    assign done = (state == S_DONE);

    always_ff @(posedge clk) begin
        unique case (state)
            S_IDLE: if (start) state <= S_SETUP;

            S_SETUP: begin
                flags  <= 5'd0;
                result <= 64'd0;
                den    <= W'(1);
                dig    <= 64'd0;
                quo    <= 26'd0;
                digit  <= 4'd0;
                bitn   <= 2'd3;
                sticky <= 1'b0;
                din    <= bcd_frac;
                state  <= S_DONE;
                if (to_bcd) begin
                    sign    <= fp[31];
                    num     <= W'({1'b1, fp[22:0]});
                    dexp    <= fp_dexp;
                    expo    <= fp_e - 10'sd23 - 10'(fp_dexp);
                    fives   <= fp_dexp[7] ? 6'(-fp_dexp) : 6'(fp_dexp);
                    pow_den <= !fp_dexp[7];
                    cnt     <= {1'b0, half, 1'b0} + 5'd1;     // P+2 digits
                    if (fp[30:23] == 8'hFF)
                        flags <= (fp[22:0] != 23'd0) ? 5'b10000 : 5'b01000;
                    else if (fp[30:23] != 8'd0)
                        state <= S_POW5;
                end else begin
                    sign    <= bcd_se[7];
                    num     <= '0;
                    expo    <= 10'(in_tens);                  // the 2^n of 10^n
                    fives   <= in_tens[7] ? 6'(-in_tens) : 6'(in_tens);
                    pow_den <= in_tens[7];
                    cnt     <= {1'b0, half, 1'b0} - 5'd1;
                    if (bcd_se[6:0] == 7'd0) ;                // zero
                    else if (in_dexp >= 8'sd40) begin         // at least 10^39
                        result[31:0] <= {bcd_se[7], 8'hFF, 23'd0};
                        flags        <= 5'b01001;
                    end else if (in_dexp <= -8'sd38) begin    // below 10^-38
                        result[31:0] <= {bcd_se[7], 31'd0};
                        flags        <= 5'b00101;
                    end else
                        state <= S_MUL10;
                end
            end

            S_MUL10: begin
                num   <= {alu[W-2:0], 1'b0};
                state <= S_ADDDIG;
            end

            S_ADDDIG: begin
                num   <= alu[W-1:0];
                din   <= din << 4;
                cnt   <= cnt - 5'd1;
                state <= (cnt == 5'd0) ? S_POW5 : S_MUL10;
            end

            S_POW5: begin
                if (fives != 6'd0) begin
                    if (pow_den) den <= alu[W-1:0];
                    else         num <= alu[W-1:0];
                    fives <= fives - 6'd1;
                end
                else if (to_bcd)    state <= S_SCALE;
                else if (num == '0) state <= S_DONE;          // all-zero digits
                else                state <= S_NORMN;
            end

            // ---- BCD -> fp32 ----
            // Without a divisor the value is num * 2^expo, otherwise num/den * 2^expo.
            S_NORMN: if (num[TOP]) begin
                if (pow_den) state <= S_NORMD;
                else begin
                    quo    <= num[TOP -: 26];
                    sticky <= (num[TOP-26:0] != '0);
                    expo   <= expo + 10'(TOP + 127);
                    state  <= S_FPROUND;
                end
            end else begin
                num  <= shout;
                expo <= expo - $signed({5'd0, step});
            end

            S_NORMD: if (den[TOP]) begin
                expo  <= expo + 10'sd127;
                cnt   <= 5'd25;
                state <= S_DIV;
            end else begin
                den  <= shout;
                expo <= expo + $signed({5'd0, step});
            end

            S_DIV: begin
                num <= fits ? {alu[W-2:0], 1'b0} : {num[W-2:0], 1'b0};
                quo <= {quo[24:0], fits};
                cnt <= cnt - 5'd1;
                if (cnt == 5'd0) begin
                    sticky <= fits ? (alu[W-1:0] != '0) : (num != '0);
                    state  <= S_FPROUND;
                end
            end

            S_FPROUND: begin
                if (qe >= 10'sd255) begin
                    result[31:0] <= {sign, 8'hFF, 23'd0};
                    flags        <= 5'b01001;
                end else if (qe <= 10'sd0) begin
                    result[31:0] <= {sign, 31'd0};
                    flags        <= 5'b00101;
                end else begin
                    result[31:0] <= {sign, qe[7:0], q_rounded[24] ? 23'd0 : q_rounded[22:0]};
                    flags        <= {4'd0, (qn[1:0] != 2'd0) || sticky};
                end
                state <= S_DONE;
            end

            // ---- fp32 -> BCD ----
            S_SCALE: if (expo == 10'sd0) state <= S_DIGIT;
            else if (expo[9]) begin
                den  <= shout;
                expo <= expo + $signed({5'd0, step});
            end else begin
                num  <= shout;
                expo <= expo - $signed({5'd0, step});
            end

            // One decimal digit, as four binary quotient bits
            S_DIGIT: begin
                if (fits) num <= alu[W-1:0];
                digit[bitn] <= fits;
                bitn        <= bitn - 2'd1;
                if (bitn == 2'd0) state <= S_NEXT;
            end

            S_NEXT: begin
                dig    <= {dig[59:0], digit};
                num    <= {alu[W-2:0], 1'b0};
                sticky <= (num != '0);
                cnt    <= cnt - 5'd1;
                state  <= (cnt == 5'd0) ? S_BCDROUND : S_DIGIT;
            end

            S_BCDROUND: begin
                result <= {d_rounded, sign, out_dexp[6:0]};
                flags  <= {4'd0, (dn[3:0] != 4'd0) || dn_more || sticky};
                state  <= S_DONE;
            end

            S_DONE:  state <= S_IDLE;
            default: state <= S_IDLE;
        endcase

        if (!rst_n) state <= S_IDLE;
    end
endmodule

`default_nettype wire
