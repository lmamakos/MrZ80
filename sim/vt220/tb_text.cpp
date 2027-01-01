// tb_text.cpp -- carries out the scripts of test_core.py on tb_text, as tb_vt_core.vhd does (the
// commands and the dumps are described there), with the real DDR3 port in front of the strict
// memory of sim/tek4014/ddr3.h.  Commands of its own:
//   n N          N clocks
//   L            a frame at the raster's speed, while every read takes 600 us to begin.  Rows must
//                be late, and none of the next frame, which a dump shows
// Usage: Vtb_text SCRIPT DUMP MODE SEED
//   MODE 0  no waits
//        1  random waits
//        2  the worst that was measured on the board (doc/TEK4014_DESIGN.md 7.2): 95 clocks for
//           every read, 130 words in 265 clocks, and 2.17 clocks for a write
//        3  worse than that: waits up to 600 clocks, and pauses of 200
//        4  as 1.  In 3 and 4 the display reads a row every 200 to 1700 clocks while the script
//           runs, and not one every 25,000 as on the screen, or none as in the others
#include "Vtb_text.h"
#include "verilated.h"
#include "ddr3.h"
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

struct Bench {
    Vtb_text t;
    Ddr3 ram;
    Random rnd;
    int row_clocks;
    bool rows_run;                                  // see MODE
    long next_row = 0;
    bool blank = false;                             // after the framework's RESET, until all is cleared
    long clocks = 0, bells = 0, late = 0, tmax = 0;

    Bench(int mode, int seed) : ram(0x300000 / 8, seed), rnd(seed + 7), rows_run(mode > 2) {
        static const int SET[5][6] = {{1, 1, 0, 0, 0, 0}, {5, 25, 10, 5, 0, 0}, {95, 95, 54, 24, 0, 0}, {5, 600, 40, 10, 1000, 200}, {5, 25, 10, 5, 0, 0}};
        static const int ROW[5] = {200, 400, 900, 4000, 400};
        const int *s = SET[mode];
        ram.wait_min = s[0]; ram.wait_max = s[1]; ram.busy_percent = s[2]; ram.gap_percent = s[3];
        ram.hiccup_every = s[4]; ram.hiccup = s[5];
        row_clocks = ROW[mode];
        reset(true);
    }
    void clock() {
        if (rows_run && clocks >= next_row) {
            t.r_row = t.r_row + 1 >= t.d_rows ? 0 : t.r_row + 1;
            next_row = clocks + 200 + rnd.below(1500);
        }
        ram.drive();
        t.m_wait = ram.wait; t.m_rvalid = ram.rvalid; t.m_rdata = ram.rdata;
        t.clk = 0;
        t.eval();
        ram.sample(t.m_read, t.m_write, t.m_addr, t.m_burst, t.m_wdata, t.m_be);
        bells += t.bell;
        if (blank) { check(!t.r_cell, "something is shown before the memory is cleared"); t.r_addr = rnd.below(512); }
        late += t.late;
        t.clk = 1;
        t.eval();
        clocks++;
    }
    void run(long n) { while (n-- > 0) clock(); }
    void settle() {
        long n = 0;
        for (;; n++) {
            clock();
            if (t.tx_ready) break;
            check(n < 2000000, "vt_core hangs");
        }
        if (n > tmax) tmax = n;
    }
    void reset(bool framework) {
        t.n_reset = 0;
        t.reset_out = ram.reset = framework;
        run(framework ? 40 : 10);
        t.reset_out = ram.reset = false;
        if (framework) run(10);
        blank = framework;
        t.n_reset = 1;
        run(5);
        settle();
        blank = false;
        tmax = bells = 0;
    }
    void begin(int b) { t.tx_data = b; t.tx_valid = 1; clock(); t.tx_valid = 0; }
    void late_frame() {
        uint32_t lo = ram.wait_min, hi = ram.wait_max;
        run(row_clocks);
        ram.wait_min = ram.wait_max = 30000;
        t.r_row = 31; run(5);
        t.r_row = 0;  run(66 * 1250);
        late = 0;
        for (int y = 0; y < t.d_rows; y++) {
            t.r_row = y; run(150);
            t.r_req = 1; run(1); t.r_req = 0;
            run(19 * 1250);
        }
        check(late > t.d_rows / 2, "the rows are not late");
        ram.wait_min = lo; ram.wait_max = hi;
        run(127 * 1250);
    }
    void dump(std::ostream &f) {
        char b[80];
        bool running = rows_run;
        rows_run = false;
        run(41);
        int w = t.d_wide ? 132 : 80, rows = t.d_rows;
        snprintf(b, sizeof b, "S %d %d %d %d %d %d %d %d %ld %ld %d\n", w, rows, t.d_cx, t.d_cy, t.d_cursor, t.d_blink,
                 t.d_shape, t.d_reverse, tmax, bells, t.d_view);
        f << b;
        tmax = bells = 0;
        t.r_row = 31; run(row_clocks);              // as vt_render does before a frame
        t.r_row = 0;  run(2 * row_clocks);
        t.r_req = 1;
        for (int y = 0; y < rows; y++) {
            t.r_row = y;
            run(3);
            late = 0;
            f << int(t.r_size) << ' ';
            for (int x = 0; x < w; x++) {
                t.r_addr = t.r_base + x;
                clock();
                t.eval();
                snprintf(b, sizeof b, "%010llx ", (unsigned long long)t.r_cell);
                f << b;
            }
            f << '\n';
            check(!late, "a row is late");
            run(row_clocks - w);
        }
        t.r_req = 0;
        f << 'X';
        t.eval();
        while (t.rx_valid) {
            snprintf(b, sizeof b, " %02X", t.rx_data);
            f << b;
            t.rx_take = 1; clock(); t.eval();
        }
        t.rx_take = 0;
        f << '\n';
        for (int p = 0; p < 2; p++) {
            t.t_page = p;
            for (int x = 0; x < 80; x++) { t.t_col = x; clock(); t.eval(); f << int(t.t_glyph) << ' '; }
            f << '\n';
        }
        rows_run = running;
    }
};

int main(int argc, char **argv) {
    check(argc == 5, "usage: Vtb_text SCRIPT DUMP MODE SEED");
    std::ifstream script(argv[1]);
    std::ofstream out(argv[2]);
    check(bool(script) && bool(out), "no script");
    Bench b(atoi(argv[3]), atoi(argv[4]));
    for (std::string line; std::getline(script, line);) {
        std::istringstream in(line);
        char c;
        int a[7] = {};
        in >> c;
        for (int &v : a) in >> v;
        switch (c) {
        case 'b': b.begin(a[0]); b.settle(); break;
        case 'c':
            b.t.cfg_wide = a[0]; b.t.cfg_rows = a[1]; b.t.cfg_vt220 = a[2]; b.t.cfg_bsdel = a[3]; b.t.cfg_title = a[4];
            b.clock(); b.settle();
            break;
        case 'k':
            b.t.key = 1 << 16 | a[0] << 13 | a[1] << 5 | a[2] << 4 | a[3] << 3 | a[4] << 2 | a[5] << 1 | a[6];
            b.clock(); b.t.key = 0; b.run(31);
            break;
        case 'r': b.reset(false); break;
        case 'p': b.begin(a[0]); b.run(a[1]); b.reset(a[2]); break;
        case 'x': b.ram.dead = a[0]; break;
        case 't': b.tmax = 0; break;
        case 'n': b.run(a[0]); break;
        case 'L': b.late_frame(); break;
        case 'd': b.dump(out); break;
        default: check(false, "bad script line");
        }
    }
    printf("ok reads %lu writes %lu clocks %ld\n", (unsigned long)b.ram.reads, (unsigned long)b.ram.writes, b.clocks);
    return 0;
}
