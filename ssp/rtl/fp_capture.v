// fp_capture.v -- front-panel switch interface (SSP_DESIGN 11.1/11.2, D-03;
// R49 review P1-P3; built R50).  Reads the panel board's 74HC165 chain over
// two user-port lines, checks each frame, debounces every input and decodes
// the encoder.  It is the single source of truth for the panel engine, the
// bridge mirrors (FP_SW/FP_FN/FP_ENC_*) and the Z80 sense ports ($FB..$FF).
//
// Link (as built in MrZ80.sv, 2026-11-13): USER_IO[5] = shift clock OUT (the
// framework drives the user port open-drain: 0 pulls low, 1 releases to the
// pull-up), USER_IO[4] = serial data IN (synchronised by the integrator).
//
// Framing (proposal, OQ-27 -- to be checked against the board's latch circuit):
//   * idle: the clock is released (high) for GAP clk_sys.  The board's
//     retriggerable one-shot sees no clock edges, times out and pulses the
//     74HC165s' SH/LD low, loading every switch in parallel.  GAP must exceed
//     the one-shot period plus its load pulse.
//   * burst: NBITS clock periods of 2*HALF clk_sys (HALF = 50: 500 kHz, the
//     rate measured on the board link).  Each period is low then high; data
//     bit k is sampled at the END of low phase k, i.e. just before rising edge
//     k: bit 0 is the bit the chain presents right after the load, and each
//     rising edge shifts the next one out.  Sampling late in the low phase
//     keeps the slow pulled-up rising edge (R49 P2) away from the sample.
//   * frame bit k = the k-th bit sampled.  Map (SSP_DESIGN 11.2):
//       [31:0]  S31..S0      [32] ESCAPE toggle   [35:33] encoder B, A, PRESS
//       [53:36] F1+, F1-, ... F9- (lever up / down per SPDT, 18 lines)
//       [67:54] spare        [71:68] SIGNATURE (inputs tied on the board)
//     Polarity: 1 = switch on / lever thrown / button pressed.
//
// Validity (R49 P1): a frame counts only if its signature equals SIG and no
// lever has both of its lines active.  An absent board, or a board link
// hijacked by DIP SW[1] (USER_IN[4] stuck 1), reads all ones and fails both
// checks.  PRESENT_N consecutive valid frames make the board present;
// ABSENT_N consecutive invalid frames make it absent.  While absent every
// output is forced inactive (all zero: monitor enabled, no lever, no switch),
// and the first valid frame after that loads the debouncers directly, so no
// input ever produces an edge from the absent state (the panel engine takes
// its own baseline too).
//
// Debounce: per input, the output follows the raw level only after the level
// has been seen in DEB consecutive valid frames (DEB_ENC for the encoder's
// quadrature lines).  At ~164 us a frame, DEB = 30 is ~5 ms.
//
// Encoder (D-23): the cursor counts +1 per detent clockwise (a falling edge of
// A with B high; -1 with B low -- swap the two lines on the board to reverse).
// A press commits (enc_commit, 1 clk); a second press within DBL_T zeroes the
// cursor and does not commit (enc_dbl).
//
// Virtual board (R51): with ven set the scanner reads vframe (the bridge's
// FP_VFRAMEn registers) instead of the data pin.  vframe is copied into a
// virtual chain at the start of every burst -- the 74HC165s' parallel load --
// and shifted out bit by bit on the same schedule, so everything downstream
// (checks, presence, debounce, encoder, the panel engine, the sense ports)
// sees exactly what a real board with those switch positions would give, and
// a frame never mixes two firmware writes.  The source (ven) is latched at
// the same instant, so no frame mixes the pin and the virtual chain either,
// and changing it is an unplug and re-plug: presence is re-acquired and the
// first valid frame of the new source is the baseline (no phantom edges).
//
// LIVE = 0 (the build until the board exists): the data pin is ignored (read
// as all ones: no board) and the integrator keeps the free-running 500 kHz
// clock on the pin instead of sclk.  The scanner still runs, so the virtual
// board works in every build.

`timescale 1 ns / 1 ps

module fp_capture #(
    parameter        LIVE      = 1'b1,
    parameter [7:0]  HALF      = 8'd50,          // clk per half bit (500 kHz)
    parameter [6:0]  NBITS     = 7'd72,          // 9 x 74HC165
    parameter [15:0] GAP       = 16'd2000,       // 40 us released between bursts
    parameter [3:0]  SIG       = 4'b0101,        // frame[71:68] on the board
    parameter [5:0]  DEB       = 6'd30,          // ~5 ms
    parameter [5:0]  DEB_ENC   = 6'd2,
    parameter [5:0]  PRESENT_N = 6'd8,
    parameter [5:0]  ABSENT_N  = 6'd4,
    parameter [24:0] DBL_T     = 25'd25_000_000  // 500 ms double press
) (
    input  wire        clk,
    input  wire        rst_n,

    output wire        sclk,             // to the user-port clock pin (1 = released)
    input  wire        sdata,            // synchronised serial data in

    input  wire        ven,              // R51: read vframe, not the pin
    input  wire [71:0] vframe,           // R51: virtual board switch positions

    output wire        present,
    output wire [31:0] sw,               // S31..S0
    output wire [17:0] fn,               // F1+ .. F9-
    output wire        esc,              // escape / monitor-disable toggle
    output wire [7:0]  enc_cnt,
    output wire        enc_commit,       // 1 clk
    output wire        enc_dbl,          // 1 clk

    // diagnostics (simulation, future status)
    output wire [71:0] last_frame,
    output wire        frame_tick,       // 1 clk per completed burst
    output wire        frame_valid       // with frame_tick
);

    // ------------------------------------------------ shifter ------------
    reg  [7:0]  hcnt;
    reg  [6:0]  bit_ix;
    reg  [15:0] gcnt;
    reg         in_gap, phase_lo, sclk_r;
    reg  [71:0] shreg, frame_r;
    reg         tick_r;
    reg  [71:0] vchain;                       // R51: the virtual board's chain
    reg         vsel;                         // R51: source of this burst
    reg         src_chg;                      // 1 clk: the source changed
    wire        pin_d  = LIVE ? sdata : 1'b1; // no board link: reads absent
    wire        data_d = vsel ? vchain[bit_ix] : pin_d;

    always @(posedge clk) begin
        tick_r  <= 1'b0;
        src_chg <= 1'b0;
        if (!rst_n) begin
            hcnt <= 8'd0;  bit_ix <= 7'd0;  gcnt <= 16'd0;
            in_gap <= 1'b1;  phase_lo <= 1'b0;  sclk_r <= 1'b1;
            shreg <= 72'd0;  frame_r <= {72{1'b1}};
            vchain <= 72'd0;  vsel <= 1'b0;
        end else if (in_gap) begin
            sclk_r <= 1'b1;
            if (gcnt == GAP) begin
                vchain   <= vframe;               // parallel load (R51)
                vsel     <= ven;
                src_chg  <= ven != vsel;
                gcnt     <= 16'd0;
                in_gap   <= 1'b0;
                phase_lo <= 1'b1;
                sclk_r   <= 1'b0;                 // first falling edge
                hcnt     <= 8'd0;
                bit_ix   <= 7'd0;
            end else gcnt <= gcnt + 16'd1;
        end else if (hcnt != HALF - 8'd1) begin
            hcnt <= hcnt + 8'd1;
        end else begin
            hcnt <= 8'd0;
            if (phase_lo) begin                   // end of low phase: sample
                shreg[bit_ix] <= data_d;
                phase_lo <= 1'b0;
                sclk_r   <= 1'b1;                 // rising edge: board shifts
            end else if (bit_ix == NBITS - 7'd1) begin
                in_gap  <= 1'b1;                  // burst complete
                frame_r <= shreg;
                tick_r  <= 1'b1;
            end else begin
                bit_ix   <= bit_ix + 7'd1;
                phase_lo <= 1'b1;
                sclk_r   <= 1'b0;
            end
        end
    end
    assign sclk       = sclk_r;
    assign last_frame = frame_r;
    assign frame_tick = tick_r;

    // ------------------------------------------------ frame checks -------
    wire [17:0] f_fn  = frame_r[53:36];
    wire [8:0]  conflict;
    genvar g;
    generate                                  // (Quartus 17 needs the keywords)
    for (g = 0; g < 9; g = g + 1) begin : g_lever
        assign conflict[g] = f_fn[2*g] & f_fn[2*g+1];
    end
    endgenerate
    wire f_valid = (frame_r[71:68] == SIG) && (conflict == 9'd0);
    assign frame_valid = f_valid;

    reg  [5:0]  vrun, irun;
    reg         present_r;
    reg         seeded;                       // debouncers loaded since absent
    always @(posedge clk) begin
        if (!rst_n) begin
            vrun <= 6'd0;  irun <= 6'd0;  present_r <= 1'b0;  seeded <= 1'b0;
        end else if (src_chg) begin               // R51: another board
            vrun <= 6'd0;  irun <= 6'd0;  present_r <= 1'b0;  seeded <= 1'b0;
        end else if (tick_r) begin
            if (f_valid) begin
                irun <= 6'd0;
                seeded <= 1'b1;
                if (vrun != PRESENT_N) vrun <= vrun + 6'd1;
                else present_r <= 1'b1;
            end else begin
                vrun <= 6'd0;
                if (irun != ABSENT_N) irun <= irun + 6'd1;
                else begin
                    present_r <= 1'b0;
                    seeded    <= 1'b0;
                end
            end
        end
    end
    assign present = present_r;

    // ------------------------------------------------ debounce -----------
    // inputs: 32 toggles, escape, encoder B/A/PRESS, 18 levers = 54 bits
    // (frame[53:0]); the encoder lines (33, 34) use DEB_ENC.
    reg  [53:0] deb;
    // one flat vector, counter i at [6i+5:6i]: an unpacked array makes the
    // simulation lanes copy every element on every clock (R51)
    reg  [6*54-1:0] dcnt;
    integer i;
    always @(posedge clk) begin
        if (!rst_n) begin
            deb <= 54'd0;
            dcnt <= {6*54{1'b0}};
        end else if (tick_r && f_valid) begin
            if (!seeded) begin                    // first valid frame: baseline
                deb <= frame_r[53:0];
                dcnt <= {6*54{1'b0}};
            end else begin
                for (i = 0; i < 54; i = i + 1) begin
                    if (frame_r[i] == deb[i]) dcnt[6*i +: 6] <= 6'd0;
                    else if (dcnt[6*i +: 6] == (((i == 33) || (i == 34)) ? DEB_ENC : DEB) - 6'd1) begin
                        deb[i]  <= frame_r[i];
                        dcnt[6*i +: 6] <= 6'd0;
                    end else dcnt[6*i +: 6] <= dcnt[6*i +: 6] + 6'd1;
                end
            end
        end
    end

    assign sw  = present_r ? deb[31:0]  : 32'd0;
    assign esc = present_r ? deb[32]    : 1'b0;
    assign fn  = present_r ? deb[53:36] : 18'd0;

    // ------------------------------------------------ encoder ------------
    reg         a_q, p_q;
    reg  [7:0]  cnt;
    reg  [24:0] dbl;                          // 0 = no first press pending
    reg         commit_r, dbl_r;
    wire        enc_b = deb[33], enc_a = deb[34], enc_p = deb[35];
    always @(posedge clk) begin
        commit_r <= 1'b0;  dbl_r <= 1'b0;
        if (!rst_n) begin
            a_q <= 1'b0;  p_q <= 1'b0;  cnt <= 8'd0;  dbl <= 25'd0;
        end else if (!present_r) begin
            a_q <= enc_a;  p_q <= enc_p;  dbl <= 25'd0;   // baseline; cursor kept
        end else begin
            a_q <= enc_a;
            p_q <= enc_p;
            if (a_q && !enc_a) cnt <= enc_b ? cnt + 8'd1 : cnt - 8'd1;
            if (dbl != 25'd0) dbl <= (dbl == DBL_T) ? 25'd0 : dbl + 25'd1;
            if (enc_p && !p_q) begin
                if (dbl != 25'd0) begin
                    cnt   <= 8'd0;                    // double press: zero
                    dbl   <= 25'd0;
                    dbl_r <= 1'b1;
                end else begin
                    commit_r <= 1'b1;                 // first press: commit
                    dbl      <= 25'd1;
                end
            end
        end
    end
    assign enc_cnt    = cnt;
    assign enc_commit = commit_r;
    assign enc_dbl    = dbl_r;

endmodule
