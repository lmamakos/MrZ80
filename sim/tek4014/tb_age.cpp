// tb_age.cpp -- the aging of the 4014's picture (doc/TEK4014_DESIGN.md 4.2), on tek4014 alone (tek_alone.vhd).
// Dots are struck in every phase of the frame counter, in all rows, by the bench itself and,
// at the same time, by vectors, half of which are written through.  Each one is followed: its byte must tell its true age for as long
// as it matters, and settle after that.  Every write to the memory is looked at, too, so that a
// dot cannot be lost between the read and the write of the aging.
// To save time a frame is only the raster lines 585 to 666, and a line 500 clocks.
// Usage: Vtek_alone SEED
#include "Vtek_alone.h"
#include "verilated.h"
#include "ddr3.h"
#include <cstring>

static const int ROWS = 780, STRIDE = 256, WORDS = 130;

struct Bench {
    Vtek_alone t;
    Ddr3 ram;
    Random rnd;
    long frame = 0;                                 // modulo 128: the 4014's number
    long latest = 0;                                // the frame of the last stroke
    bool erasing = true;
    int h = 0, v = 585;
    uint64_t aged_reads = 0, settled = 0, gone = 0, drawn = 0, passed = 0, again = 0, since_tick = 0;
    std::vector<bool> thru_x = std::vector<bool>(1040);     // vectors at this x are written through
    std::vector<int> struck;                        // the frame, or -1; one for each byte
    std::vector<bool> through;                      // it was written through
    std::vector<uint8_t> out;                       // bytes for the 4014

    explicit Bench(int seed) : ram(size_t(ROWS) * STRIDE, seed), rnd(seed + 99), struck(size_t(ROWS) * STRIDE * 8, -1), through(struck.size()) {
        ram.wait_min = 5; ram.wait_max = 60;
        t.title = 1; t.fast = 1; t.flash = 2;
        t.reset = 1; t.n_reset = 0;
        run(50);
        t.reset = 0;
        run(3000);
        t.n_reset = 1;
    }
    uint8_t now() const { return frame & 127; }
    uint8_t byte(size_t i) const { return ram.mem[i / 8] >> (i % 8 * 8); }

    void look_at_write() {
        size_t w = t.ddr_addr - Ddr3::BASE;
        for (int i = 0; i < 8; i++) {
            if (!(t.ddr_be >> i & 1)) continue;
            size_t at = w * 8 + i;
            uint8_t old = byte(at), b = t.ddr_din >> (8 * i);
            int age = struck[at] < 0 ? -1 : int(frame - struck[at]);
            if (b & 0xC0) {                         // a vector.  The word may have waited for a frame
                bool thru = thru_x[at % (STRIDE * 8)], stored = (old & 0x80) || old == 1;
                uint8_t mark = !thru || stored ? 0x80 : 0x40, mask = mark - 1;
                check((b & 0xC0) == mark || (b & mark & 0x80), "stored or written through, but not as it should be");
                bool fresh = b == (mark | (now() & mask));
                check(fresh || (since_tick < 100 && b == (mark | ((now() - 1) & mask))), "a dot with a wrong number");
                struck[at] = fresh ? frame : frame - 1;
                latest = frame;
                through[at] = mark == 0x40;
                (thru ? stored ? again : passed : drawn)++;
            } else if (b == 1) {
                check(old & 0x80, "settled, but it was not stored");
                check(age >= 64 && age <= 93, "settled at the wrong time");
                settled++;
            } else {
                check(b == 0, "an unknown byte");
                check(erasing || (old & 0xC0) == 0x40, "erased, but it was not written through");
                check(erasing || (age >= 32 && age <= 61), "gone at the wrong time");
                if (erasing) struck[at] = -1;
                gone += !erasing;
            }
        }
    }
    void clock() {
        ram.drive();
        t.ddr_busy = ram.wait; t.ddr_dout_ready = ram.rvalid; t.ddr_dout = ram.rdata;
        t.hpos = h; t.vpos = v;
        t.b_valid = !out.empty();
        if (!out.empty()) t.b_data = out.back();
        t.clk = 0;
        t.eval();
        if (t.ddr_we && !ram.wait) look_at_write();
        if (t.ddr_rd && !ram.wait && t.ddr_burstcnt > 1 && t.ddr_burstcnt <= 32) aged_reads++;   // 1: for a dot that is written through
        ram.sample(t.ddr_rd, t.ddr_we, t.ddr_addr, t.ddr_burstcnt, t.ddr_din, t.ddr_be);
        bool taken = t.b_valid && t.b_ready;
        t.clk = 1;
        t.eval();
        if (taken) out.pop_back();
        since_tick++;
        if (h == 0 && v == 590) { frame++; since_tick = 0; }
        if (++h == 500) { h = 0; if (++v == 667) v = 585; }
    }
    void run(long n) { while (n--) clock(); }
    void next_frame() { do clock(); while (v != 585 || h != 0); }

    void send(std::vector<uint8_t> b) {             // in front of what is still to be sent
        check(out.empty(), "still sending");
        out.assign(b.rbegin(), b.rend());
    }
    // the bench strikes dots, in raster line 585, when nothing else happens
    void strike(int row) {
        size_t w = size_t(row) * STRIDE + rnd.below(WORDS);
        for (int i = 0; i < 8; i++) {
            uint8_t b;
            switch (rnd.below(4)) {
                case 0:  b = 0x80 | now(); break;
                case 1:  b = 0x40 | (now() & 63); break;
                default: continue;
            }
            ram.mem[w] = (ram.mem[w] & ~(0xFFull << (8 * i))) | uint64_t(b) << (8 * i);
            struck[w * 8 + i] = frame;
            through[w * 8 + i] = b < 0x80;
        }
    }
    // each dot's byte, now that this frame's rows have been aged
    void look_at_all() {
        for (size_t i = 0; i < struck.size(); i++) {
            uint8_t b = byte(i);
            if (struck[i] < 0) { check(b == 0 || i % (STRIDE * 8) >= WORDS * 8, "a dot out of nothing"); continue; }
            int age = frame - struck[i];
            if (b & 0x80) check(age <= 93 && (b & 127) == (struck[i] & 127), "a stored dot with a wrong age");
            else if (b & 0x40) check(age <= 61 && (b & 63) == (struck[i] & 63) && through[i], "a written-through dot with a wrong age");
            else if (b == 1) check(age >= 64, "settled too early");
            else check(b == 0 && age >= 32 && through[i], "a stored dot is lost");
        }
    }
};

int main(int argc, char **argv) {
    Bench b(atoi(argv[1]));
    uint64_t n = b.aged_reads;
    b.next_frame(); b.next_frame();
    check(b.aged_reads == n && b.ram.reads == 0, "a read before the first use");
    b.t.enter = 1; b.clock(); b.t.enter = 0;
    b.run(300000);                                  // the first erase
    b.next_frame();
    b.erasing = false;
    int f = 0;
    for (; f < 400 || b.frame - b.latest < 95; f++) {   // until the last ones have settled
        check(f < 500, "the drawing does not end");
        if (f < 270) for (int g = 0; g < 30; g++)   // each of the 30 parts of the picture, in every phase
            for (int i = 0; i < 2; i++) b.strike(g * 26 + b.rnd.below(26));
        if (f < 300 && b.out.empty()) {             // upright lines, while rows are aged: every 70
            std::vector<uint8_t> s(b.rnd.below(2500), 0);           // frames over the same dots, some of
            for (int k = 0; k < 14; k++) {                          // which are just being settled
                bool thru = (k + f / 70) & 1;                       // and were stored the last time
                b.thru_x[f % 70 * 14 + k] = thru;
                s.push_back(0x1B); s.push_back(thru ? 'p' : '`');
                int x = f % 70 * 14 + k, y = b.rnd.chance(80) ? 779 : b.rnd.below(780);
                for (int c : {0x1D, 0x20, 0x60, 0x20 | x >> 5, 0x40 | (x & 31), 0x20 | y >> 5, 0x60 | (y & 31), 0x20 | x >> 5, 0x40 | (x & 31)})
                    s.push_back(c);
            }
            b.send(s);
        }
        n = b.aged_reads;
        b.next_frame();
        check(b.aged_reads - n == 26 * 5, "not 26 rows in a frame");
        if (f % 4 == 0 || f > 390) b.look_at_all();
    }
    for (int r = 0; r < ROWS; r++)
        for (int w = 0; w < WORDS; w++)
            check(!(b.ram.mem[r * STRIDE + w] & 0xFEFEFEFEFEFEFEFEull), "not settled at the end");
    b.t.n_reset = 0; b.run(10); b.t.n_reset = 1;
    b.next_frame();
    n = b.ram.reads;
    uint64_t w = b.ram.writes;
    b.next_frame(); b.next_frame();
    check(b.ram.reads == n && b.ram.writes == w, "traffic after a reset");
    check(b.passed > 10000 && b.again > 10000, "hardly anything was written through");
    printf("PASS: age, seed %s: %d frames, %lu dots of vectors, %lu written through and %lu of them over stored ones, %lu settled, %lu gone\n",
           argv[1], f, (unsigned long)b.drawn, (unsigned long)(b.passed + b.again), (unsigned long)b.again,
           (unsigned long)b.settled, (unsigned long)b.gone);
    return 0;
}
