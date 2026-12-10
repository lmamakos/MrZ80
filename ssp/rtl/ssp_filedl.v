// ssp_filedl -- OSD download of a file for the SSP (ioctl index 7) into its
// SDRAM window, without resetting anything.
//
// The Z80 is asked for the bus (busrq) for the length of the download; each
// byte is written once the core reports the Z80 parked and the SDRAM port
// idle (core_grant), or at once while the Z80 is in reset.  ioctl_wait holds
// the HPS off until the byte is committed.  If the port is not granted within
// TIMEOUT clocks the rest of the file is discarded and `err` is set, so a
// wedged Z80 cannot hang the OSD.
//
// file_len / file_stat describe the last file and are cleared only by `clr`
// (hard reset), like the SDRAM bytes they describe.
// file_stat: bit 0 busy, 1 valid, 2 truncated, 3 error, 4 autoload (the OSD
// switch, passed through for the firmware), 15:8 generation.

module ssp_filedl #(
    parameter [26:0]  BASE     = 27'h7000000,
    parameter integer WIN_BITS = 23,          // window size 2**WIN_BITS bytes
    parameter integer TIMEOUT  = 1000000,     // clocks (20 ms at 50 MHz)
    parameter integer SETTLE   = 4,           // port free this long before writing
    parameter integer COOL     = 8            // write recovery, see MrZ80.sv
) (
    input  wire        clk,
    input  wire        clr,

    input  wire        autoload,     // OSD "SSP Autoload"
    input  wire        active,       // download of the SSP file in progress
    input  wire        wr,           // 1 clk per byte
    input  wire [26:0] addr,         // offset in the file
    input  wire [7:0]  data,

    input  wire        cpu_reset,    // Z80 held in reset
    input  wire        core_grant,   // Z80 parked, SDRAM port idle
    input  wire        mem_ready,    // 1 clk, write committed

    output wire        busrq,
    output wire        ioctl_wait,
    output wire        sel,          // drive the SDRAM port from here
    output reg         we = 1'b0,
    output reg  [26:0] mem_addr = 27'd0,
    output reg  [7:0]  mem_din = 8'h00,

    output wire [27:0] file_base,
    output reg  [23:0] file_len = 24'd0,
    output wire [31:0] file_stat
);

    localparam [1:0] S_IDLE = 2'd0, S_PEND = 2'd1, S_WRITE = 2'd2, S_COOL = 2'd3;

    reg  [1:0]  st = S_IDLE;
    reg  [31:0] cnt = 32'd0;          // S_PEND: clocks waiting; S_COOL: recovery
    reg  [7:0]  settle = 8'd0;        // clocks the port has been free
    reg         valid = 1'b0, trunc = 1'b0, err = 1'b0;
    reg  [7:0]  gen = 8'd0;
    reg         busy_d = 1'b0;

    wire busy      = active | (st != S_IDLE);
    wire start     = busy & ~busy_d;
    wire port_free = cpu_reset | core_grant;
    wire in_window = (addr >> WIN_BITS) == 27'd0;
    wire [26:0] end_off = mem_addr - BASE + 27'd1;      // length after this byte

    assign busrq      = busy & ~err;
    assign ioctl_wait = (st != S_IDLE);
    assign sel        = (st == S_WRITE) || (st == S_COOL);
    assign file_base  = {1'b0, BASE};
    assign file_stat  = {16'd0, gen, 3'd0, autoload, err, trunc, valid, busy};

    always @(posedge clk) begin
        busy_d <= busy;

        if (start) begin
            file_len <= 24'd0;
            valid    <= 1'b0;
            trunc    <= 1'b0;
            err      <= 1'b0;
        end else if (busy_d & ~busy) begin
            valid <= ~err;
            gen   <= gen + 8'd1;
        end

        case (st)
        S_IDLE: if (active && wr) begin
                    if (!in_window)
                        trunc <= 1'b1;
                    else if (start || !err) begin
                        mem_addr <= BASE + addr;
                        mem_din  <= data;
                        cnt      <= 32'd0;
                        settle   <= 8'd0;
                        st       <= S_PEND;
                    end
                end
        S_PEND: begin
                    cnt    <= cnt + 32'd1;
                    settle <= port_free ? settle + 8'd1 : 8'd0;
                    if (port_free && {24'd0, settle} >= SETTLE - 1) begin
                        we <= 1'b1;
                        st <= S_WRITE;
                    end else if (cnt >= TIMEOUT - 1) begin
                        err <= 1'b1;
                        st  <= S_IDLE;
                    end
                end
        S_WRITE: if (mem_ready) begin
                    we       <= 1'b0;
                    file_len <= end_off[23:0];
                    cnt      <= 32'd0;
                    st       <= S_COOL;
                end
        S_COOL: if (cnt >= COOL - 1)
                    st <= S_IDLE;
                else
                    cnt <= cnt + 32'd1;
        endcase

        if (clr) begin
            st <= S_IDLE;  we <= 1'b0;
            file_len <= 24'd0;  valid <= 1'b0;  trunc <= 1'b0;  err <= 1'b0;
        end
    end

endmodule
