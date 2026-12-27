// p1a_sim_top.v -- P1a "first light" sim harness top (D-28 lane 1):
// real ssp_top (gracilis + bridge + uart) against the behavioural Z80 BFM,
// pin-level SNAC serial in/out via DPI (tb_putc / tb_rx_poll).
//
// Plusargs:  +ROM=file  MROM init (hex words, 32K = 128 KiB)   [default
//            ssp/fw/build/mecrisp-ssp-p1a.hex]
//            +DUMP=file   dump MROM on dump_req (dict build)
//            +MNT=file    R43 OSD ROM mount: one hex BYTE per line, streamed
//                         into the mnt_* port like hps_io does (ioctl_wait
//                         honoured = the harness waits out mnt_busy)
//            +MNT_LEN=n   bytes to stream (default 131072)
//            +MNT_AT=n    cycle the download starts (default 2_000_000)
//            +MNT_GAP=n   clocks between bytes (default 8)
//            +OSDENTER_AT=n  R44: pulse OSD "Enter SSP Monitor" at cycle n
//            +OSDVID=0/1  R44: OSD "SSP Console" (0 = Serial, 1 = Video)
//            +VDU=file    R44: SSP video terminal model -- bytes written to it
//                         go to this file (raw); its keyboard is fed from
//            +KEYS=file   one hex byte per line, first key at +KEYS_AT=n
//                         (default 4_000_000), then one per +KEYS_GAP=n
//                         clocks (default 400_000) once the previous one
//                         was taken; +KEYS_N=n bytes (default: the file)
//            +OSD_OK=0/1  OSD OK policy (default 1)
//            +OM=0/1      OSD Serial-Escape switch (default 0)
//            +WAIT        enable engine mem-read wait injection
//            +RVRST       OSD RV-reset hatch exercise: pulse rv_rst_n low
//                         for ~1 ms at +RVRST_AT cycles (default 3_000_000)
//            +NOGUEST     hold the guest in reset (SSP-alone debug)
//            +NOSYSRST    R47: ignore sys_rst_req (the RESET SYSTEM failure path)
//            +PHDELAY=n   M3: stretch every physical-client op by n clocks
//            +FILE=file   OSD "SSP Source File": one hex BYTE per line, sent
//                         through the real ssp_filedl into the SDRAM twin
//            +FILE_LEN=n  bytes to send;  +FILE_AT=n cycle it starts
//            +AUTOLOAD    OSD "SSP Autoload" on
//
// Console pins are electrical: snac_rxd is serialized at the real O9B
// 115200 rate (increment 2416 @ 50 MHz); snac_txd is deserialized at bit
// centres into tb_putc.  The guest ACIA RX model lives in the BFM.

`timescale 1 ns / 1 ps

module ssp_p1a_top #(
    parameter [27:0] RAM_BYTES = 28'h0018000   // the RV RAM (ssp_top)
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dump_req,         // 1-cycle: dump MROM -> +DUMP
    // diagnostics read by the C++ harness (left unconnected by the tb)
    output wire [31:0] dbg_rom_illegal_writes,
    output wire [31:0] dbg_bus_errs,
    output wire [31:0] dbg_guest_rx,         // bytes the guest ACIA model received
    output wire [31:0] dbg_freeze_acc,       // park grants the guest CPU accepted
    output wire [31:0] dbg_io_wr_count,     // engine I/O writes seen by the BFM
    output wire [31:0] dbg_io_wr_port,
    output wire [31:0] dbg_io_wr_data,
    output wire [31:0] dbg_ph_count,        // M3: physical ops completed ok
    output wire [31:0] dbg_ph_errs,         // M3: physical ops answered with ph_err
    output wire [31:0] dbg_ph_addr,         // last ok physical op
    output wire [31:0] dbg_ph_data,
    output wire [31:0] dbg_sysrst_count     // R47: whole-core resets requested by the SSP
);

    import "DPI-C" function void tb_putc(int c);
    import "DPI-C" function int  tb_rx_poll();

    localparam [15:0] BAUD = 16'd2416;      // 115200 x16 @ 50 MHz (O9B)

    // ---- OSD policy --------------------------------------------------------
    logic osd_ok, om;
    initial begin
        int v;
        osd_ok = 1'b1;
        if ($value$plusargs("OSD_OK=%d", v)) osd_ok = v[0];
        om = 1'b0;
        if ($value$plusargs("OM=%d", v))    om = v[0];
    end
    wire inject_wait = $test$plusargs("WAIT");
    // R39 step-timeout test (z80_bfm.v): after +STEPHANG=<n> grants, refuse
    // to re-park for +STEPHANG_CLKS=<c> clocks
    reg [31:0] stephang_n, stephang_clks;
    initial begin
        int v;
        stephang_n = 32'd0;  stephang_clks = 32'd0;
        if ($value$plusargs("STEPHANG=%d", v))      stephang_n = v;
        if ($value$plusargs("STEPHANG_CLKS=%d", v)) stephang_clks = v;
    end
    wire no_guest    = $test$plusargs("NOGUEST");

    // ---- rv_rst_n hatch exercise (+RVRST) ----------------------------------
    logic rv_rst_n;
    int   rvrst_at;
    int   rvrst_cnt;
    initial begin
        rv_rst_n = 1'b1;
        rvrst_at = 3_000_000;
        if ($value$plusargs("RVRST_AT=%d", rvrst_at)) ;
    end
    always @(posedge clk) begin
        if (rvrst_cnt > 0) begin
            rvrst_cnt <= rvrst_cnt - 1;
            if (rvrst_cnt == 1) rv_rst_n <= 1'b1;
        end
    end
    always @(posedge clk) begin
        if (rst_n && $test$plusargs("RVRST") && tb_cycle == rvrst_at
            && rvrst_cnt == 0 && rv_rst_n == 1'b1) begin
            rv_rst_n  <= 1'b0;               // ~1 ms OSD-style pulse
            rvrst_cnt <= 50_000;
        end
    end
    int unsigned tb_cycle;
    always @(posedge clk) tb_cycle <= tb_cycle + 1;

    // ---- DUT + guest -------------------------------------------------------
    wire        snac_rxd, snac_txd, guest_rxd, guest_txd;
    wire        ser_own;
    wire        cpu_cen;
    wire        z_busrq_n, z_reset_n, z_wait_n, z_cen_gate, freeze_any;
    wire        z_busack_n, would_boundary, z_m1_n, z_halt_n;
    wire        tramp_arm, tramp_done;
    wire [15:0] tramp_target;
    wire [15:0] cpu_addr_bfm;
    wire [7:0]  cpu_din_bfm;
    wire        cpu_wait_n_bfm;
    wire [211:0] t80_reg;
    wire        eng_own;
    wire [15:0] eng_addr;
    wire [7:0]  eng_dout;
    wire        eng_mreq_n, eng_iorq_n, eng_rd_n, eng_wr_n, eng_m1_n;
    wire        eng_mrd_t1;
    wire        ssp_irq, rv_alive;
    // R50 breakpoints: bridge <-> the BFM's twin of ssp_bp
    wire [127:0] bp_cfg;
    wire        bp_arm, bp_xsup, bp_hit;
    wire [211:0] reg_dir;                 // D-48 register write
    wire        reg_dirset, reg_unhalt, reg_nop_inj;
    wire [3:0]  bp_hit_slots;
    wire [2:0]  bp_hit_type;
    wire [27:0] bp_hit_addr;
    wire [15:0] bp_hit_pc;
    wire        hist_ev;                 // instruction history: BFM -> bridge
    wire [15:0] hist_addr;
    wire [27:0] hist_phys;
    wire [111:0] hist_regs;


    // debug taps from the BFM
    wire [31:0] fetch_count, guest_rx_count, io_wr_count, freeze_accept_count;
    wire [7:0]  guest_rx_last, io_wr_port, io_wr_data;
    wire        parked_dbg;

    // ---- R47: behavioural twin of the MrZ80.sv ssp_sys_reset latch --------
    // ssp_top.sys_rst_req (monitor RESET SYSTEM) sets the same self-clearing
    // 65535-clock stretch; it holds the SSP (ssp_top
    // rst_n = ~reset_sys) and the Z80 BFM in reset.  The latch itself is NOT
    // cleared by the stretch -- only by the board-level rst_n -- exactly as in
    // MrZ80.sv (sim/check_seam.py guards the real wiring).  The harness's own
    // book-keeping and the mock SDRAM keep using the raw rst_n: reset_sys does
    // not re-initialise the SDRAM.
    wire        sys_rst_req;
    wire        nosysrst = $test$plusargs("NOSYSRST");   // request ignored (failure path)
    reg         sysrst_stretch = 1'b0;
    reg  [15:0] sysrst_cnt = 16'd0;
    reg  [31:0] sysrst_events = 32'd0;
    always @(posedge clk) begin
        if (!rst_n) begin
            sysrst_stretch <= 1'b0;  sysrst_cnt <= 16'd0;
        end else if (sys_rst_req && !nosysrst) begin
            if (!sysrst_stretch) begin
                sysrst_events <= sysrst_events + 32'd1;
                if ($test$plusargs("DBG")) $display("[p1a-sysrst @%0d] RESET SYSTEM requested", tb_cycle);
            end
            sysrst_stretch <= 1'b1;  sysrst_cnt <= 16'd0;
        end else if (sysrst_stretch) begin
            if (sysrst_cnt < 16'hffff) sysrst_cnt <= sysrst_cnt + 16'd1;
            else sysrst_stretch <= 1'b0;
        end
    end
    wire core_rst_n = rst_n & ~sysrst_stretch;
    assign dbg_sysrst_count = sysrst_events;

    // guest sees its own reset stretched like the CPM stretcher
    wire guest_rst_n = core_rst_n & ~no_guest;

    // Guest ACIA TX wire: idle-high (no ACIA TX model in P1a; the BFM only
    // models the guest RX byte sink).  Without this the mux would expose an
    // undriven (0) line whenever the monitor does not own the console.
    assign guest_txd = 1'b1;

    // ---- M3: behavioural twin of ssp_mem_client + the SDRAM behind it --------
    // (the real client is verified in sim/tb_mem_client.vhd and, with the real
    // fabric and CDC model, sim/tb_integ_core.vhd; this lane proves the bridge
    // routing and the monitor).  A request level held until a 1-clk ph_done;
    // not parked or addr[27] (page >= 8192) -> done+err and no memory access.
    // Memory is sparse; unwritten bytes read as a pattern chosen to differ
    // from the BFM's logical image (addr[7:0]^addr[15:8]), so a read that
    // wrongly took the logical path is visible.
    wire        ph_req, ph_we;
    wire [27:0] ph_addr;
    wire [7:0]  ph_wdata;
    reg         ph_done, ph_err;
    reg  [7:0]  ph_rdata;
    logic [7:0] phmem [int];
    function automatic [7:0] ph_pat(input [27:0] a);
        ph_pat = a[7:0] ^ a[15:8] ^ a[23:16] ^ 8'hA5;
    endfunction
    int         phdelay;
    initial begin
        phdelay = 0;
        if ($value$plusargs("PHDELAY=%d", phdelay)) ;
    end
    reg         ph_busy, ph_armed;
    int         ph_wait;
    reg [31:0]  ph_ok_cnt, ph_err_cnt, ph_last_addr, ph_last_data;
    always @(posedge clk) begin
        ph_done <= 1'b0;  ph_err <= 1'b0;
        if (!rst_n) begin
            ph_busy <= 1'b0;  ph_armed <= 1'b0;
            ph_ok_cnt <= 32'd0;  ph_err_cnt <= 32'd0;
            ph_last_addr <= 32'd0;  ph_last_data <= 32'd0;
        end else if (!ph_req) begin
            ph_busy <= 1'b0;  ph_armed <= 1'b1;
        end else if (ph_armed && !ph_busy) begin
            ph_busy <= 1'b1;  ph_armed <= 1'b0;  ph_wait <= phdelay;
        end else if (ph_busy) begin
            if (ph_wait != 0) ph_wait <= ph_wait - 1;
            else begin
                ph_busy <= 1'b0;
                ph_done <= 1'b1;
                if (z_busack_n || ph_addr[27]) begin
                    ph_err <= 1'b1;  ph_err_cnt <= ph_err_cnt + 32'd1;
                end else begin
                    if (ph_we) phmem[int'(ph_addr)] = ph_wdata;
                    else       ph_rdata <= phmem.exists(int'(ph_addr)) ?
                                           phmem[int'(ph_addr)] : ph_pat(ph_addr);
                    ph_ok_cnt <= ph_ok_cnt + 32'd1;
                    ph_last_addr <= {4'd0, ph_addr};
                    ph_last_data <= ph_we ? {24'd0, ph_wdata}
                                          : {24'd0, phmem.exists(int'(ph_addr)) ?
                                                    phmem[int'(ph_addr)] : ph_pat(ph_addr)};
                end
            end
        end
    end
    assign dbg_ph_count = ph_ok_cnt;
    assign dbg_ph_errs  = ph_err_cnt;
    assign dbg_ph_addr  = ph_last_addr;
    assign dbg_ph_data  = ph_last_data;

    // ---- OSD "SSP Source File": hps_io byte stream into the real ssp_filedl ----
    // The core's grant is the BFM's BusAck with the engine off the bus.
    reg  [7:0]  file_img [0:65535];
    string      filefile;
    int         file_n, file_at, file_i, file_st;
    reg         file_active, file_wr, file_ready;
    reg  [26:0] file_off;
    reg  [7:0]  file_byte;
    wire        file_busrq, file_wait, file_sel, file_we;
    wire [26:0] file_addr;
    wire [7:0]  file_din;
    wire [27:0] file_base;
    wire [23:0] file_len;
    wire [31:0] file_stat;
    initial begin
        file_active = 1'b0;  file_wr = 1'b0;  file_off = 27'd0;  file_byte = 8'd0;
        file_ready = 1'b0;  file_i = 0;  file_st = 0;
        if (!$value$plusargs("FILE=%s", filefile))   filefile = "";
        if (!$value$plusargs("FILE_LEN=%d", file_n)) file_n = 0;
        if (!$value$plusargs("FILE_AT=%d", file_at)) file_at = 1_000_000;
        if (filefile != "") $readmemh(filefile, file_img);
    end
    always @(posedge clk) begin
        file_wr <= 1'b0;
        case (file_st)
        0: if (rst_n && filefile != "" && tb_cycle == file_at) begin
               file_active <= 1'b1;  file_st <= 1;
               $display("[p1a-file @%0d] start", tb_cycle);
           end
        1: if (!file_wait && !file_wr) begin
               if (file_i < file_n) begin
                   file_off <= 27'(file_i);  file_byte <= file_img[file_i];
                   file_wr <= 1'b1;  file_i <= file_i + 1;  file_st <= 2;
               end else begin
                   file_active <= 1'b0;  file_st <= 3;
                   $display("[p1a-file @%0d] end len=%0d", tb_cycle, file_len);
               end
           end
        2: file_st <= 1;                       // let ioctl_wait rise
        default: ;
        endcase
        // SDRAM twin, write side: ready one clock after the request level
        file_ready <= file_we && !file_ready;
        if (file_we && !file_ready) phmem[int'(file_addr)] = file_din;
    end

    ssp_filedl u_filedl (
        .clk (clk), .clr (1'b0), .autoload ($test$plusargs("AUTOLOAD") != 0),
        .active (file_active), .wr (file_wr), .addr (file_off), .data (file_byte),
        .cpu_reset (~guest_rst_n),
        .core_grant (file_busrq && !z_busack_n && !eng_own),
        .mem_ready (file_ready),
        .busrq (file_busrq), .ioctl_wait (file_wait), .sel (file_sel),
        .we (file_we), .mem_addr (file_addr), .mem_din (file_din),
        .file_base (file_base), .file_len (file_len), .file_stat (file_stat)
    );

    // ---- R43: OSD ROM mount model (hps_io ioctl byte stream) -----------------
    // Download start raises mnt_active; after a short lead the bytes go out one
    // per +MNT_GAP clocks, never while mnt_busy (the MROM clear sweep -- in
    // MrZ80.sv that is ioctl_wait, which stalls every HPS transfer); then
    // mnt_active drops.  Events: "[p1a-mnt @n] start|end|restart ...".
    reg  [7:0]  mnt_img [0:131071];
    string      mntfile;
    int         mnt_len, mnt_at, mnt_gap, mnt_i, mnt_wait, mnt_st;
    reg         mnt_active, mnt_wr;
    reg  [16:0] mnt_addr;
    reg  [7:0]  mnt_data;
    wire        mnt_busy;
    reg  [31:0] mnt_fetch0;
    initial begin
        mnt_active = 1'b0;  mnt_wr = 1'b0;  mnt_addr = 17'd0;  mnt_data = 8'd0;
        mnt_st = 0;  mnt_i = 0;  mnt_wait = 0;
        if (!$value$plusargs("MNT=%s", mntfile)) mntfile = "";
        if (!$value$plusargs("MNT_LEN=%d", mnt_len)) mnt_len = 131072;
        if (!$value$plusargs("MNT_AT=%d", mnt_at))   mnt_at  = 2_000_000;
        if (!$value$plusargs("MNT_GAP=%d", mnt_gap)) mnt_gap = 8;
        if (mntfile != "") begin
            $readmemh(mntfile, mnt_img, 0, mnt_len - 1);
            $display("[p1a] mount image <- %s (%0d bytes @ cycle %0d)", mntfile,
                     mnt_len, mnt_at);
        end
    end
    always @(posedge clk) begin
        mnt_wr <= 1'b0;
        case (mnt_st)
        0: if (mntfile != "" && rst_n && tb_cycle == mnt_at) begin
               mnt_active <= 1'b1;  mnt_wait <= 4;  mnt_st <= 1;
               mnt_fetch0 <= fetch_count;
               $display("[p1a-mnt @%0d] start fetches=%0d parked=%b busrq_n=%b",
                        tb_cycle, fetch_count, parked_dbg, z_busrq_n);
           end
        1: if (mnt_wait != 0) mnt_wait <= mnt_wait - 1;
           else if (!mnt_busy) begin
               if (mnt_i < mnt_len) begin
                   mnt_wr   <= 1'b1;
                   mnt_addr <= mnt_i[16:0];
                   mnt_data <= mnt_img[mnt_i];
                   mnt_i    <= mnt_i + 1;
                   mnt_wait <= mnt_gap;
               end else begin
                   mnt_active <= 1'b0;  mnt_st <= 2;
                   $display("[p1a-mnt @%0d] end bytes=%0d fetches_during=%0d busrq_n=%b z_reset_n=%b",
                            tb_cycle, mnt_i, fetch_count - mnt_fetch0, z_busrq_n,
                            z_reset_n);
               end
           end
        2: if (!u_dut.mnt_hold) begin
               mnt_st <= 3;
               $display("[p1a-mnt @%0d] restart (RV released) console_own=%b busrq_n=%b",
                        tb_cycle, u_dut.console_own, z_busrq_n);
           end
        default: ;
        endcase
        // D-16: a mount never resets or holds the guest once the RV is down
        if (rst_n && u_dut.mnt_hold && !z_reset_n)
            $display("[p1a-ERR @%0d] guest reset asserted during a mount", tb_cycle);
    end

    // ---- R44: OSD entry + SSP video terminal model ---------------------------
    // The model takes every byte at once (ready high except one clock after
    // each byte, so the valid/ready handshake is exercised), and offers keys
    // like ssp_vdu does: rx_valid until rx_take.  Events: "[p1a-vdu @n] ...".
    reg         osd_enter, osd_vid;
    int         osd_at;
    initial begin
        int v;
        osd_enter = 1'b0;  osd_vid = 1'b0;
        if (!$value$plusargs("OSDENTER_AT=%d", osd_at)) osd_at = -1;
        if ($value$plusargs("OSDVID=%d", v)) osd_vid = v[0];
    end
    always @(posedge clk) osd_enter <= rst_n && (tb_cycle == osd_at);

    wire        vdu_show, vdu_tx_valid, vdu_rx_take;
    wire [7:0]  vdu_tx_data;
    reg         vdu_tx_ready;
    reg         vdu_rx_valid;
    reg  [7:0]  vdu_rx_data;
    reg  [7:0]  keys [0:4095];
    string      vdufile, keyfile;
    int         vdu_fd, keys_n, keys_at, keys_gap, key_i, key_wait;
    reg         show_q;
    initial begin
        vdu_tx_ready = 1'b1;  vdu_rx_valid = 1'b0;  vdu_rx_data = 8'd0;
        key_i = 0;  show_q = 1'b0;
        if (!$value$plusargs("VDU=%s", vdufile)) vdufile = "";
        vdu_fd = (vdufile != "") ? $fopen(vdufile, "wb") : 0;
        if (!$value$plusargs("KEYS=%s", keyfile)) keyfile = "";
        if (!$value$plusargs("KEYS_N=%d", keys_n)) keys_n = -1;
        if (!$value$plusargs("KEYS_AT=%d", keys_at)) keys_at = 4_000_000;
        if (!$value$plusargs("KEYS_GAP=%d", keys_gap)) keys_gap = 400_000;
        for (int i = 0; i < 4096; i++) keys[i] = 8'hxx;
        if (keyfile != "") begin
            $readmemh(keyfile, keys);
            if (keys_n < 0) begin
                keys_n = 0;
                while (keys_n < 4096 && !$isunknown(keys[keys_n])) keys_n++;
            end
        end else keys_n = 0;
        key_wait = 0;
    end
    always @(posedge clk) begin
        vdu_tx_ready <= 1'b1;
        if (vdu_tx_valid && vdu_tx_ready) begin
            if (vdu_fd != 0) begin $fwrite(vdu_fd, "%c", vdu_tx_data); $fflush(vdu_fd); end
            vdu_tx_ready <= 1'b0;
        end
        if (key_wait > 0) key_wait <= key_wait - 1;
        if (vdu_rx_valid && vdu_rx_take) begin
            vdu_rx_valid <= 1'b0;
            key_wait     <= keys_gap;
        end else if (!vdu_rx_valid && key_wait == 0 && key_i < keys_n
                     && tb_cycle >= keys_at) begin
            vdu_rx_valid <= 1'b1;
            vdu_rx_data  <= keys[key_i];
            key_i        <= key_i + 1;
        end
        show_q <= vdu_show;
        if (rst_n && vdu_show != show_q)
            $display("[p1a-vdu @%0d] show -> %b (parked=%b busrq_n=%b)", tb_cycle,
                     vdu_show, parked_dbg, z_busrq_n);
        if (rst_n && osd_enter)
            $display("[p1a-vdu @%0d] OSD enter (video=%b)", tb_cycle, osd_vid);
    end

    // R39: a 1M-clock (20 ms) step watchdog instead of 20M, so the timeout path
    // runs in a short simulation (a real step is ~30 clocks)
    // R51: the switch interface with no board on its pin (LIVE = 0, as built
    // today); the monitor's PANEL command plugs in the virtual board.  Short
    // bursts (HALF 2, GAP 24: ~315 clocks a frame) keep the debounce -- still
    // 30 frames, the firmware paces on FP_SCAN.FRAMES -- quick to simulate.
    wire        fp_present, fp_esc, fp_commit, fp_dbl, fp_ven, fp_tick, fp_valid;
    wire [31:0] fp_sw;
    wire [17:0] fp_fn;
    wire [7:0]  fp_cnt;
    wire [71:0] fp_vframe, fp_frame;
    fp_capture #(.LIVE(1'b0), .HALF(8'd2), .GAP(16'd24), .DBL_T(25'd20000)) u_cap (
        .clk (clk), .rst_n (core_rst_n), .sclk (), .sdata (1'b1),
        .ven (fp_ven), .vframe (fp_vframe),
        .present (fp_present), .sw (fp_sw), .fn (fp_fn), .esc (fp_esc),
        .enc_cnt (fp_cnt), .enc_commit (fp_commit), .enc_dbl (fp_dbl),
        .last_frame (fp_frame), .frame_tick (fp_tick), .frame_valid (fp_valid));
    reg         fp_present_q = 1'b0;
    reg  [17:0] fp_fn_q = 18'd0;
    reg  [31:0] fp_sw_q = 32'd0;
    reg  [7:0]  fp_cnt_q = 8'd0;
    reg         fp_esc_q = 1'b0;
    always @(posedge clk) begin
        fp_present_q <= fp_present;  fp_fn_q <= fp_fn;  fp_sw_q <= fp_sw;
        fp_cnt_q <= fp_cnt;  fp_esc_q <= fp_esc;
        if (fp_present != fp_present_q)
            $display("[p1a-fp @%0d] present -> %b", tb_cycle, fp_present);
        if (fp_fn != fp_fn_q)
            $display("[p1a-fp @%0d] fn -> %05h", tb_cycle, fp_fn);
        if (fp_sw != fp_sw_q)
            $display("[p1a-fp @%0d] sw -> %08h", tb_cycle, fp_sw);
        if (fp_cnt != fp_cnt_q)
            $display("[p1a-fp @%0d] enc -> %02h", tb_cycle, fp_cnt);
        if (fp_esc != fp_esc_q)
            $display("[p1a-fp @%0d] esc -> %b", tb_cycle, fp_esc);
        if (fp_commit)
            $display("[p1a-fp @%0d] enc commit %02h", tb_cycle, fp_cnt);
    end

    ssp_top #(.STEP_TIMEOUT_T(25'd1_000_000), .VESC_T(27'd400_000),
              .RAM_BYTES(RAM_BYTES)) u_dut (
        .clk (clk), .rst_n (core_rst_n),
        .z_hold (file_busrq), .file_base (file_base), .file_len (file_len),
        .file_stat (file_stat),
        .osd_ok (osd_ok), .osd_esc_en (om),
        .osd_enter (osd_enter), .osd_vid (osd_vid),
        .fp_present (fp_present), .fp_esc (fp_esc), .fp_sw (fp_sw), .fp_fn (fp_fn),
        .fp_enc_cnt (fp_cnt), .fp_enc_commit (fp_commit), .fp_enc_dbl (fp_dbl),
        .fp_ven (fp_ven), .fp_vframe (fp_vframe), .fp_frame (fp_frame),
        .fp_frame_tick (fp_tick), .fp_frame_valid (fp_valid),
        .baud_increment (BAUD),
        .cpu_clk_en_raw (cpu_cen),
        .cpu_din (cpu_din_bfm), .cpu_wait_n (cpu_wait_n_bfm),
        .z_busack_n (z_busack_n), .z_halt_n (z_halt_n), .z_m1_n (z_m1_n),
        .z_mc (3'd1), .z_ts (3'd1), .z_alt (1'b0),
        .z_would_boundary (would_boundary), .t80_reg (t80_reg),
        .z_busrq_n (z_busrq_n), .z_reset_n (z_reset_n),
        .z_wait_n (z_wait_n), .z_cen_gate (z_cen_gate),
        .freeze_any (freeze_any), .int_hold (/*R39: no CPM INT gate in P1a*/),
        .sys_rst_req (sys_rst_req),
        .bp_cfg (bp_cfg), .bp_arm (bp_arm), .bp_xsup (bp_xsup),
        .reg_dir (reg_dir), .reg_dirset (reg_dirset), .reg_unhalt (reg_unhalt),
        .reg_nop_inj (reg_nop_inj),
        .bp_hit (bp_hit), .bp_hit_slots (bp_hit_slots), .bp_hit_type (bp_hit_type),
        .bp_hit_addr (bp_hit_addr), .bp_hit_pc (bp_hit_pc),
        .hist_ev (hist_ev), .hist_addr (hist_addr), .hist_phys (hist_phys),
        .hist_regs (hist_regs),
        .tramp_arm (tramp_arm), .tramp_target (tramp_target),
        .tramp_done (tramp_done),
        .eng_own (eng_own), .eng_addr (eng_addr), .eng_dout (eng_dout),
        .eng_mreq_n (eng_mreq_n), .eng_iorq_n (eng_iorq_n),
        .eng_rd_n (eng_rd_n), .eng_wr_n (eng_wr_n),
        .eng_m1_n (eng_m1_n), .eng_mrd_t1 (eng_mrd_t1),
        .ph_req (ph_req), .ph_we (ph_we), .ph_addr (ph_addr), .ph_wdata (ph_wdata),
        .ph_done (ph_done), .ph_err (ph_err), .ph_rdata (ph_rdata),
        .rv_rst_n (rv_rst_n),
        .snac_rxd (snac_rxd), .snac_txd (snac_txd), .ser_own (ser_own),
        .z80_rxd (guest_rxd), .z80_txd (guest_txd),
        .ssp_irq (ssp_irq), .rv_alive (rv_alive),
        .mnt_active (mnt_active), .mnt_wr (mnt_wr), .mnt_addr (mnt_addr),
        .mnt_data (mnt_data), .mnt_busy (mnt_busy),
        .vdu_show (vdu_show), .vdu_tx_valid (vdu_tx_valid),
        .vdu_tx_data (vdu_tx_data), .vdu_tx_ready (vdu_tx_ready),
        .vdu_rx_valid (vdu_rx_valid), .vdu_rx_data (vdu_rx_data),
        .vdu_rx_take (vdu_rx_take),
        .dbg_rom_illegal_writes (dbg_rom_illegal_writes),
        .dbg_bus_errs (dbg_bus_errs)
    );

    z80_bfm u_guest (
        .clk (clk), .rst_n (guest_rst_n),
        .cen_gate_n (z_cen_gate),
        .cpu_cen (cpu_cen),
        .freeze_req_n (z_busrq_n & ~file_busrq),
        .z_reset_n (z_reset_n),
        .tramp_arm (tramp_arm), .tramp_target (tramp_target),
        .tramp_done (tramp_done),
        .busack_n (z_busack_n),
        .would_boundary (would_boundary),
        .t80_reg (t80_reg),
        .m1_n (z_m1_n), .halt_n (z_halt_n),
        .hang_n (stephang_n), .hang_clks (stephang_clks),
        .cpu_addr (cpu_addr_bfm), .cpu_din (cpu_din_bfm),
        .cpu_wait_n (cpu_wait_n_bfm),
        .eng_own (eng_own), .eng_addr (eng_addr), .eng_dout (eng_dout),
        .eng_mreq_n (eng_mreq_n), .eng_iorq_n (eng_iorq_n),
        .eng_rd_n (eng_rd_n), .eng_wr_n (eng_wr_n), .eng_m1_n (eng_m1_n),
        .bp_cfg (bp_cfg), .bp_arm (bp_arm), .bp_xsup (bp_xsup),
        .reg_dir (reg_dir), .reg_dirset (reg_dirset), .reg_unhalt (reg_unhalt),
        .reg_nop_inj (reg_nop_inj),
        .bp_hit (bp_hit), .bp_hit_slots (bp_hit_slots), .bp_hit_type (bp_hit_type),
        .bp_hit_addr (bp_hit_addr), .bp_hit_pc (bp_hit_pc),
        .hist_ev (hist_ev), .hist_addr (hist_addr), .hist_phys (hist_phys),
        .hist_regs (hist_regs),
        .guest_rxd (guest_rxd), .baud_increment (BAUD),
        .inject_wait (inject_wait),
        .fetch_count (fetch_count),
        .guest_rx_count (guest_rx_count), .guest_rx_last (guest_rx_last),
        .io_wr_port (io_wr_port), .io_wr_data (io_wr_data),
        .io_wr_count (io_wr_count),
        .parked_dbg (parked_dbg),
        .freeze_accept_count (freeze_accept_count)
    );

    // ------------------------------------------------------------- serial --
    // RX: tb chars -> real 8N1 waveforms on snac_rxd using the SAME O9B
    // fractional divider as the DUT (tick = overflow of a 16-bit accumulator
    // adding `baud_increment`; 16 ticks per bit => identical bit rate;
    // structural pacing: next byte loads only when the line is idle).
    reg [15:0] sb_acc;
    reg [3:0]  sb_edge;                   // tick within bit (0..15)
    reg [3:0]  sb_bit;                   // bit index 0(start)..9(stop)
    reg [9:0]  sb_frame;                // {stop,d7..d0,start}
    reg        sb_busy;
    int        rxchar;
    int        rx_gap;                    // +RXGAP=<cycles>: idle gap between
    int        sb_wait;                   // bytes.  A TX-busy Mecrisp kernel
    initial begin                       // (poll period ~4.3k cycles while it
        rx_gap = 0;                     // emits at 115200) can overrun the RX
        sb_wait = 0;                    // FIFO (128 bytes since R29) against a line-rate sender;
        if ($value$plusargs("RXGAP=%d", rx_gap)) ;  // pace the terminal
    end
    wire [16:0] sb_sum  = {1'b0, sb_acc} + {1'b0, BAUD};
    wire        sb_tick = sb_sum[16];

    assign snac_rxd = sb_busy ? sb_frame[0] : 1'b1;

    always @(posedge clk) begin
        sb_acc <= sb_sum[15:0];
        if (!rst_n) begin
            sb_busy <= 1'b0; sb_edge <= 4'd0; sb_bit <= 4'd0;
            sb_frame <= 10'h3FF;
        end else if (!sb_busy) begin
            if (sb_wait > 0) sb_wait <= sb_wait - 1;
            rxchar = (sb_wait == 0) ? tb_rx_poll() : -1;
            if (rxchar >= 0) begin
                sb_frame <= {1'b1, rxchar[7:0], 1'b0};
                sb_busy  <= 1'b1;        // start bit drives low NOW
                sb_edge  <= 4'd0;
                sb_bit   <= 4'd0;
                sb_acc   <= 16'd0;
                sb_wait  <= rx_gap;
            end
        end else if (sb_tick) begin
            if (sb_edge == 4'd15) begin
                sb_edge  <= 4'd0;
                sb_frame <= {1'b1, sb_frame[9:1]};
                if (sb_bit == 4'd9) sb_busy <= 1'b0;      // stop field done
                else                sb_bit  <= sb_bit + 4'd1;
            end else begin
                sb_edge <= sb_edge + 4'd1;
            end
        end
    end

    // TX: deserialize snac_txd at bit centres (start edge re-biases the
    // divider by half a bit, centres at ticks 7/23/../135, stop at 150 --
    // mirrors ssp_uart RX exactly).
    reg [1:0] tx_sync;
    always @(posedge clk) tx_sync <= {tx_sync[0], snac_txd};
    wire txd = tx_sync[1];
    reg txd_q;                            // edge detection (resync discipline:
    always @(posedge clk) txd_q <= txd;   // lock ONLY on a true h->l edge)

    reg [15:0] td_acc;
    reg [7:0]  td_tcnt;
    reg [7:0]  td_bits;
    reg        td_act;
    wire [16:0] td_sum  = {1'b0, td_acc} + {1'b0, BAUD};
    wire        td_tick = td_sum[16];

    always @(posedge clk) begin
        td_acc <= td_sum[15:0];
        if (!rst_n) begin
            td_act <= 1'b0; td_tcnt <= 8'd0; td_bits <= 8'hFF;
        end else if (td_act && td_tick) begin
            td_tcnt <= td_tcnt + 8'd1;
            if      (td_tcnt == 8'd7)   begin if (txd) begin td_act <= 1'b0;
                                                  if (sim_dbg) $display("[tb-tx @%0d] false start abort", tb_cycle);
                                              end
                  end else if (td_tcnt == 8'd23)  td_bits[0] <= txd;
            else if (td_tcnt == 8'd39)  td_bits[1] <= txd;
            else if (td_tcnt == 8'd55)  td_bits[2] <= txd;
            else if (td_tcnt == 8'd71)  td_bits[3] <= txd;
            else if (td_tcnt == 8'd87)  td_bits[4] <= txd;
            else if (td_tcnt == 8'd103) td_bits[5] <= txd;
            else if (td_tcnt == 8'd119) td_bits[6] <= txd;
            else if (td_tcnt == 8'd135) td_bits[7] <= txd;
            else if (td_tcnt == 8'd150) begin
                td_act <= 1'b0;
                if (sim_dbg) $display("[tb-tx @%0d] byte %02x stop=%b", tb_cycle,
                                      td_bits, txd);
                if (txd) tb_putc(int'({1'b0, td_bits}));   // valid stop
            end
        end else if (!td_act && txd == 1'b0 && txd_q) begin
            if (sim_dbg) $display("[tb-tx @%0d] lock start", tb_cycle);
            td_act  <= 1'b1;
            td_acc  <= 16'd32768;       // half-bit pre-bias to centre sampling
            td_tcnt <= 8'd0;
        end
    end

    // ------------------------------------------------ ROM init + dump -----
    string romfile, dumpfile;
    initial begin
        if (!$value$plusargs("ROM=%s",  romfile))  romfile  = "ssp/fw/build/mecrisp-ssp-p1a.hex";
        if (!$value$plusargs("DUMP=%s", dumpfile)) dumpfile = "";
        $display("[p1a] MROM <- %s", romfile);
        $readmemh(romfile, u_dut.u_mrom.mem);
    end

    always @(posedge clk) begin
        if (dump_req && (dumpfile != "")) begin
            $writememh(dumpfile, u_dut.u_mrom.mem);
            $display("[p1a] MROM dumped -> %s", dumpfile);
        end
    end

    // ------------------------------------------------ sim debug dump -----
  wire sim_dbg = $test$plusargs("DBG");
    // event traces: escape hand-over, console ownership, monitor TX bytes
    always @(posedge clk) begin
        if (sim_dbg && rst_n && u_dut.u_uart.byte_done)
            $display("[p1a-rx  @%0d] byte %02x (stop=%b eff=%b parked=%b own=%b)",
                     tb_cycle, u_dut.u_uart.rx_byte, u_dut.u_uart.rx_stop,
                     u_dut.u_uart.esc_eff, u_dut.parked, u_dut.console_own);
        if (sim_dbg && rst_n && u_dut.u_uart.esc_evt)
            $display("[p1a-evt @%0d] ESC matched -> park+console", tb_cycle);
        if (sim_dbg && rst_n && u_dut.u_uart.tx_wr)
            $display("[p1a-tx  @%0d] mon tx_wr %02x (own=%b)", tb_cycle,
                     u_dut.u_uart.tx_wdata, u_dut.console_own);
    end
    reg own_q;
    always @(posedge clk) begin
        own_q <= rst_n & u_dut.console_own;
        if (sim_dbg && rst_n && u_dut.console_own != own_q)
            $display("[p1a-evt @%0d] console_own -> %b (parked=%b)",
                     tb_cycle, u_dut.console_own, u_dut.parked);
    end
    // Protocol: the park request must be held until the engine's cycle is done
    // (R25: no truncated engine access under a released park).  Always on.
    always @(posedge clk)
        if (rst_n && z_busrq_n && eng_own)
            $display("[p1a-ERR @%0d] BUSRQ released during an engine cycle", tb_cycle);

    // R-42: engine data-cycle waveform, one vector per T-state sampled at the END
    // of the T-state (each cpu_cen edge, pre-edge values), the format of
    // sim/ssp/golden_cycles.txt:  MREQ IORQ RD WR M1 MRD_T1 (1 = asserted).
    // Printed as "[p1a-eng] v v v ..." when the engine releases the bus.
    // (+ENGLOG; the sampling edge is the BFM's cpu_cen, the one the bridge
    // engine FSM also advances on.)
    wire sim_englog = $test$plusargs("ENGLOG");
    string eng_line;
    reg    eng_in;
    initial begin eng_line = ""; eng_in = 1'b0; end
    always @(posedge clk) begin
        if (sim_englog && rst_n && cpu_cen) begin
            if (eng_own) begin
                eng_line = {eng_line, $sformatf(" %b%b%b%b%b%b",
                    ~eng_mreq_n, ~eng_iorq_n, ~eng_rd_n, ~eng_wr_n, ~eng_m1_n,
                    eng_mrd_t1)};
                eng_in = 1'b1;
            end else if (eng_in) begin
                $display("[p1a-eng]%s", eng_line);
                eng_line = "";  eng_in = 1'b0;
            end
        end
    end
    // R39 single-step trace (events log; the p1a smoke Part F oracles).
    //   kick    : the bridge armed a step (N, MODE as written)
    //   regrant : BusAck came back; fetches = guest fetch cycles since the
    //             release (0 would be a zero-instruction step), pc = parked PC
    //   int_hold: the CPM INT-gate request (must frame the whole sequence)
    //   timeout : a phase watchdog expired (STEP_ERR)
    reg        ibusack_q, ihold_q;
    reg [31:0] fetch_at_rel;
    always @(posedge clk) begin
        ibusack_q <= z_busack_n;
        ihold_q   <= u_dut.int_hold;
        if (rst_n) begin
            if (u_dut.u_bridge.step_go)
                $display("[p1a-step @%0d] kick N=%0d MODE=%0d", tb_cycle,
                         u_dut.u_bridge.step_ctl[8:0], u_dut.u_bridge.step_ctl[10:9]);
            if (z_busack_n && !ibusack_q) fetch_at_rel <= fetch_count;
            if (u_dut.u_bridge.step_busy && !z_busack_n && ibusack_q)
                $display("[p1a-step @%0d] regrant fetches=%0d pc=%04x", tb_cycle,
                         fetch_count - fetch_at_rel, t80_reg[79:64]);
            if (u_dut.int_hold != ihold_q)
                $display("[p1a-step @%0d] int_hold -> %b (step_busy=%b parked=%b)", tb_cycle,
                         u_dut.int_hold, u_dut.u_bridge.step_busy, parked_dbg);
            if (u_dut.u_bridge.step_to_err)
                $display("[p1a-step @%0d] timeout (step_st=%0d)", tb_cycle,
                         u_dut.u_bridge.step_st);
        end
    end
    // R50: breakpoint hits (smoke Part K oracles)
    always @(posedge clk)
        if (rst_n && bp_hit)
            $display("[p1a-bp @%0d] hit slots=%b type=%b addr=%07x pc=%04x arm=%b xsup=%b",
                     tb_cycle, bp_hit_slots, bp_hit_type, bp_hit_addr, bp_hit_pc,
                     bp_arm, bp_xsup);
    // R30: WDG_PARK expiry (park held ~0.4 s with no WDG_PARK_KICK from the FW)
    reg pdead_q;
    always @(posedge clk) begin
        pdead_q <= u_dut.u_bridge.park_dead_l;
        if (sim_dbg && rst_n && pdead_q && !u_dut.u_bridge.park_dead_l)
            $display("[p1a-evt @%0d] WDG_PARK expired (dead FW console)", tb_cycle);
    end
    // R27 trampoline / reset-vent trace: FW writes and the guest-side
    // handshake (CTRL, TRAMP_ADDR) -- widx 0x01 / 0x02 (SSP_RIDX_CTRL/TRAMP_ADDR)
    reg zrst_q, tarm_q, tdone_q;
    always @(posedge clk) begin
        zrst_q <= z_reset_n;  tarm_q <= tramp_arm;  tdone_q <= tramp_done;
        if (sim_dbg && rst_n) begin
            if (u_dut.u_bridge.wr_fire && u_dut.u_bridge.widx == 10'h001)
                $display("[p1a-ctrl @%0d] CTRL <= %03x (mask %b)", tb_cycle,
                         u_dut.u_bridge.mem_wdata[10:0], u_dut.u_bridge.mem_wmask);
            if (u_dut.u_bridge.wr_fire && u_dut.u_bridge.widx == 10'h002)
                $display("[p1a-ctrl @%0d] TRAMP_ADDR <= %04x", tb_cycle,
                         u_dut.u_bridge.mem_wdata[15:0]);
            if (z_reset_n !== zrst_q)
                $display("[p1a-go   @%0d] z_reset_n -> %b (guest pc=%04x)",
                         tb_cycle, z_reset_n, u_guest.pc);
            if (tramp_arm !== tarm_q)
                $display("[p1a-go   @%0d] tramp_arm -> %b target=%04x", tb_cycle,
                         tramp_arm, tramp_target);
            if (tramp_done)
                $display("[p1a-go   @%0d] tramp_done (guest pc=%04x)", tb_cycle,
                         u_guest.pc);
        end
    end
    // RX FIFO + kernel read probes
    reg popd1;
    always @(posedge clk) popd1 <= rst_n && u_dut.u_bridge.uart_rx_pop;
    always @(posedge clk) begin
        if (sim_dbg && rst_n && (tb_cycle == 830000 || tb_cycle == 900000))
            $display("[p1a-mt2 @%0d] pc=%08x st=%b act=%b holdv=%b txrdy=%b avail=%b ovf=%b wp=%0d rp=%0d rvctrl=%b runexp=%b rstb=%b t80rst=%b",
                     tb_cycle, u_dut.core.PC_new, u_dut.core.state,
                     u_dut.u_uart.mon_act, u_dut.u_uart.mon_hold_v,
                     u_dut.u_uart.tx_ready, u_dut.u_uart.rx_avail,
                     u_dut.u_uart.rx_overrun, u_dut.u_uart.wp, u_dut.u_uart.rp,
                     u_dut.u_bridge.rv_ctrl_ok, u_dut.u_bridge.run_expired_l,
                     u_dut.core.mem_rstrb, u_dut.core.reset);
        if (sim_dbg && rst_n && u_dut.u_uart.mon_act && u_dut.u_uart.mon_tcnt == 8'd159)
            $display("[p1a-mt3 @%0d] byte done, next=%02x q=%04b", tb_cycle,
                     u_dut.u_uart.mon_hold, u_dut.u_uart.mon_shift);
        if (sim_dbg && rst_n && u_dut.u_uart.rx_push)
        if (sim_dbg && rst_n && u_dut.u_uart.rx_push)
            $display("[p1a-q  @%0d] PUSH %02x wp=%0d rp=%0d ovf=%b", tb_cycle,
                     u_dut.u_uart.rx_byte, u_dut.u_uart.wp, u_dut.u_uart.rp,
                     u_dut.u_uart.rx_overrun);
        if (sim_dbg && rst_n && u_dut.u_bridge.uart_rx_pop)
            $display("[p1a-q  @%0d] POPK wp=%0d rp=%0d", tb_cycle,
                     u_dut.u_uart.wp, u_dut.u_uart.rp);
        // CPU-visible read data at launch+1 (what lbu actually receives)
        if (sim_dbg && rst_n && popd1)
            $display("[p1a-q  @%0d] POPD -> %02x", tb_cycle,
                     u_dut.mem_rdata[7:0]);
        if (sim_dbg && rst_n && u_dut.u_bridge.wr_fire
            && u_dut.u_bridge.widx == 10'h048)   // SSP_RIDX_UART_TXDATA
            $display("[p1a-txw @%0d] UART_TXDATA wr %02x", tb_cycle,
                     u_dut.u_bridge.mem_wdata[7:0]);
        if (sim_dbg && rst_n && u_dut.u_bridge.rd_fire && tb_cycle >= 818000
            && tb_cycle <= 818300)
            $display("[p1a-rd @%0d] widx=%03x q=%08x", tb_cycle,
                     u_dut.u_bridge.widx, u_dut.u_bridge.q_reg);
        if (sim_dbg && rst_n && u_dut.u_bridge.rd_fire &&
            (u_dut.u_bridge.widx == 10'h04A || u_dut.u_bridge.widx == 10'h049))
            $display("[p1a-q  @%0d] kern rd off=%03x q=%08x fifo_head=%02x avail=%b",
                     tb_cycle, u_dut.u_bridge.widx*4,
                     u_dut.u_bridge.q_reg, u_dut.u_uart.rx_rnext,
                     u_dut.u_uart.rx_avail);
    end
    always @(posedge clk) begin
        if (sim_dbg && rst_n && tb_cycle >= 253000 && tb_cycle <= 258000
            && (tb_cycle % 434) == 2)
            $display("[p1a-mt @%0d] act=%b holdv=%b tcnt=%0d shift=%b txrdy=%b",
                     tb_cycle, u_dut.u_uart.mon_act, u_dut.u_uart.mon_hold_v,
                     u_dut.u_uart.mon_tcnt, u_dut.u_uart.mon_shift,
                     u_dut.u_uart.tx_ready);
    end
    always @(posedge clk) begin
        if (sim_dbg && rst_n && (tb_cycle % 1000000) == 0) begin
            $display("[p1adbg] pc=0x%x st=%b maddr=0x%x rstrb=%b rdata=0x%x rrrom=%b qrom=0x%x txd=%b monact=%b holdv=%b",
                     u_dut.core.PC_new, u_dut.core.state,
                     u_dut.mem_addr, u_dut.mem_rstrb, u_dut.mem_rdata,
                     u_dut.rr_rom, u_dut.q_rom, snac_txd,
                     u_dut.u_uart.mon_act, u_dut.u_uart.mon_hold_v);
        end
    end

    wire [31:0] mem_rdata_mux_probe = 32'h0;

    // ------------------------------------------------ final info line -----
    assign dbg_guest_rx   = guest_rx_count;
    assign dbg_freeze_acc = freeze_accept_count;
    assign dbg_io_wr_count = io_wr_count;
    assign dbg_io_wr_port  = {24'd0, io_wr_port};
    assign dbg_io_wr_data  = {24'd0, io_wr_data};
    export "DPI-C" task tb_info;
    task tb_info;
        $display("[p1a-info] cycles=%0d fetches=%0d freeze_acc=%0d guest_rx=%0d last_rx=%02x io_wr=%0d(%02x,%02x) rom_illegal=%0d bus_errs=%0d parked=%0b alive=%0b",
                 tb_cycle, fetch_count, freeze_accept_count, guest_rx_count,
                 guest_rx_last, io_wr_count, io_wr_port, io_wr_data,
                 dbg_rom_illegal_writes, dbg_bus_errs, parked_dbg, rv_alive);
    endtask

endmodule
