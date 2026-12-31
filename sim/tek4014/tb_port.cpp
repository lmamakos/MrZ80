// tb_port.cpp -- random readers and writers on ddr3_port, against a memory of its own that
// is changed in the order in which the port took the commands.  The framework's RESET comes
// at random moments.  Usage: Vtb_port seed clocks [no-reset]
#include "Vtb_port.h"
#include "verilated.h"
#include "ddr3.h"
#include <cstring>

static const uint32_t WORDS = 3000;

int main(int argc, char **argv) {
    uint64_t seed = argc > 1 ? atoll(argv[1]) : 1;
    long clocks = argc > 2 ? atol(argv[2]) : 1000000;
    bool resets = argc <= 3;
    Verilated::randReset(0);
    Vtb_port t;
    Ddr3 ram(WORDS, seed);
    Random rnd(seed + 1000);
    std::vector<uint64_t> copy(ram.mem);

    struct { bool on; uint32_t addr, len; } rq[2] = {}, cur = {};
    struct { bool on; uint32_t addr; uint64_t data; uint8_t be; } wq[2] = {};
    int owner = -1;
    uint32_t got = 0;
    long since = 0, takes[4] = {}, n_resets = 0, reset_left = 3000, words = 0, stucks = 0, both = 0;
    long dead_at = clocks / 2;
    std::vector<uint64_t> expect;
    long last_take = 0;
    t.long_ok = 1;

    for (long c = 0; c < clocks; c++) {
        // the framework's RESET
        if (reset_left) reset_left--;
        else if (resets && rnd.below(20000) == 0 && (c < dead_at - 6000 || c > dead_at + 9000)) { reset_left = 30 + rnd.below(3000); n_resets++; }
        t.reset_out = reset_left != 0;
        ram.reset = reset_left != 0;
        ram.dead = c > dead_at && c < dead_at + 6000;
        if (rnd.below(5000) == 0) {                         // another kind of traffic
            ram.wait_max = 5 + rnd.below(400);
            ram.busy_percent = rnd.below(90);
            ram.gap_percent = rnd.below(50);
            if (owner < 0) t.long_ok = rnd.below(2);
        }

        for (int i = 0; i < 2; i++) {
            if (!rq[i].on && rnd.below(1000) < 3) {
                rq[i].len = rnd.chance(30) ? 129 + rnd.below(127) : 1 + rnd.below(255);
                rq[i].addr = rnd.below(WORDS - rq[i].len + 1);
                rq[i].on = true;
            }
            if (!wq[i].on && rnd.chance(40)) {
                wq[i].addr = rnd.below(WORDS);
                wq[i].data = uint64_t(rnd.next()) << 32 | rnd.next();
                wq[i].be = 1 + rnd.below(255);
                wq[i].on = true;
            }
        }
        t.r_req = rq[0].on | rq[1].on << 1;
        t.r_addr = uint64_t(rq[1].addr) << 25 | rq[0].addr;
        t.r_len = rq[1].len << 8 | rq[0].len;
        t.w_req = wq[0].on | wq[1].on << 1;
        t.w_addr = uint64_t(wq[1].addr) << 25 | wq[0].addr;
        t.w_be = wq[1].be << 8 | wq[0].be;
        t.w_data[0] = uint32_t(wq[0].data); t.w_data[1] = uint32_t(wq[0].data >> 32);
        t.w_data[2] = uint32_t(wq[1].data); t.w_data[3] = uint32_t(wq[1].data >> 32);

        ram.drive();
        t.m_wait = ram.wait; t.m_rvalid = ram.rvalid; t.m_rdata = ram.rdata;
        t.clk = 0;
        t.eval();
        ram.sample(t.m_read, t.m_write, t.m_addr, t.m_burst, t.m_wdata, t.m_be);

        // what the clients see
        bool ready = t.ready;
        since++;
        if (t.r_valid) {
            check(t.r_valid == 1 || t.r_valid == 2, "a word for both readers");
            check(owner >= 0 && t.r_valid == 1 << owner, "a word for the wrong reader");
            check(t.r_word == got, "wrong word number");
            check(t.r_data == expect[got], "wrong data");
            got++; words++;
            check(bool(t.r_last) == (got == cur.len), "r_last");
            if (t.r_last) owner = -1;
            since = 0;
        }
        check(!(ready && t.extra), "a word that was not asked for");
        int take = t.r_take | t.w_take << 2;
        if (take) {
            check(ready, "a command during RESET");
            check(owner < 0 || (t.r_valid && t.r_last) , "a command during a read");
            check((take & (take - 1)) == 0, "two commands taken");
            int first = __builtin_ctz(unsigned(t.r_req | t.w_req << 2));
            check(take == 1 << first, "priority");
            takes[first]++;
            if (__builtin_popcount(unsigned(t.r_req | t.w_req << 2)) > 1) both++;
            if (first < 2) {
                cur = rq[first];
                owner = first; got = 0;
                expect.assign(copy.begin() + cur.addr, copy.begin() + cur.addr + cur.len);
                rq[first].on = false;
            } else {
                auto &w = wq[first - 2];
                for (int i = 0; i < 8; i++)
                    if (w.be >> i & 1) {
                        uint64_t m = 0xFFull << (8 * i);
                        copy[w.addr] = (copy[w.addr] & ~m) | (w.data & m);
                    }
                w.on = false;
            }
            last_take = c;
            since = 0;
        }
        if (t.stuck) { check(ram.dead || c < dead_at + 7500, "stuck without a reason"); stucks++; }
        if (!ready) {                       // forgotten; the write in progress may be lost
            owner = -1;
            since = 0;
            int lost = 0;
            if (c - last_take > 1500) {
                for (uint32_t i = 0; i < WORDS; i++) lost += copy[i] != ram.mem[i];
                check(lost <= 1, "more than one write was lost in RESET");
                copy = ram.mem;
                last_take = c;
            }
        }
        check(since < 3000 || ram.dead || c < dead_at + 9000 || (owner < 0 && !t.r_req && !t.w_req),
              "the port does not go on");
        t.clk = 1;
        t.eval();
    }
    check(stucks > 0, "a dead port was not reported");
    for (int i = 0; i < 4; i++) check(takes[i] > 50, "a client was not served");
    printf("PASS: tb_port seed %llu: %ld words read, commands %ld %ld %ld %ld (%ld contested), "
           "%ld times RESET\n", (unsigned long long)seed, words, takes[0], takes[1], takes[2],
           takes[3], both, n_resets);
    return 0;
}
