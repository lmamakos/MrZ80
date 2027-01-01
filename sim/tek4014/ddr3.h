// ddr3.h -- the memory controller's side of the DDR3 port, as strict as the rules in
// doc/TEK4014_DESIGN.md 5.3: it stops the program when one is broken.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

struct Random {
    uint64_t s;
    explicit Random(uint64_t seed) : s(seed * 0x9E3779B97F4A7C15ull + 1) {}
    uint32_t next() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return uint32_t(s >> 16); }
    uint32_t below(uint32_t n) { return n ? next() % n : 0; }
    bool chance(uint32_t percent) { return below(100) < percent; }
};

static inline void check(bool ok, const char *what) {
    if (!ok) { printf("FAIL: %s\n", what); exit(1); }
}

struct Ddr3 {
    static const uint32_t BASE = 0x30000000 >> 3;
    std::vector<uint64_t> mem;
    Random rnd;
    uint32_t wait_min = 5, wait_max = 25;       // clocks from accepting a read to its first word
    uint32_t busy_percent = 10, gap_percent = 5;
    uint32_t hiccup_every = 0, hiccup = 0;      // BUSY for "hiccup" clocks, now and then
    bool dead = false;                          // answers nothing
    bool reset = false;                         // the framework's RESET is on
    // to the port
    bool wait = false, rvalid = false;
    uint64_t rdata = 0;
    // inside
    uint32_t left = 0, at = 0, delay = 0, stop = 0;
    bool held = false, h_read = false;
    uint32_t h_addr = 0, h_burst = 0;
    uint64_t h_data = 0;
    uint8_t h_be = 0;
    uint64_t reads = 0, writes = 0, now = 0;    // commands, for the first "counted" words
    uint32_t counted = ~0u;

    Ddr3(size_t words, uint64_t seed) : mem(words), rnd(seed) {
        for (auto &w : mem) w = uint64_t(rnd.next()) << 32 | rnd.next();
    }
    // before the clock edge: what the port sees during this clock
    void drive() {
        now++;
        if (hiccup_every && rnd.below(hiccup_every) == 0) stop = hiccup;
        wait = dead || stop || rnd.chance(busy_percent);
        rvalid = false;
        rdata = uint64_t(rnd.next()) << 32 | rnd.next();
        if (left && !dead) {
            if (delay) delay--;
            else if (!stop && !rnd.chance(gap_percent)) {
                rvalid = true;
                rdata = mem[at++];
                left--;
            }
        }
        if (stop) stop--;
        was_reading = left || rvalid;
    }
    bool was_reading = false;
    // the commands of this clock
    void sample(bool rd, bool we, uint32_t addr, uint32_t burst, uint64_t data, uint8_t be) {
        check(!(rd && we), "read and write at once");
        // The terminator drops a single write that still waits when RESET comes.  The memory
        // controller has not taken anything of it, so that is harmless.
        if (held && reset && !h_read && h_burst == 1 && !we) held = false;
        if (held) {
            check(h_read ? rd : we, "a command was withdrawn");
            check(addr == h_addr && burst == h_burst, "a waiting command was changed");
            if (we && h_be == be) check(data == h_data || !be, "waiting data was changed");
        }
        held = (rd || we) && wait;
        h_read = rd; h_addr = addr; h_burst = burst; h_data = data; h_be = be;
        if (!(rd || we) || wait) return;
        check(!was_reading, "a command during a read");
        if (we && !be) { check(burst == 1, "an unfinished write burst"); return; }  // the terminator's
        check(addr >= BASE && addr - BASE + burst <= mem.size(), "address out of range");
        if (rd) {
            check(burst >= 1, "a read of no words");
            check(be == 0xFF || !be, "byte enables in a read");
            left = burst;
            at = addr - BASE;
            delay = wait_min + rnd.below(wait_max - wait_min + 1);
            reads += at < counted;
        } else {
            check(burst == 1, "a write burst");
            uint64_t m = 0;
            for (int i = 0; i < 8; i++) if (be >> i & 1) m |= 0xFFull << (8 * i);
            uint64_t &w = mem[addr - BASE];
            w = (w & ~m) | (data & m);
            writes += addr - BASE < counted;
        }
    }
};
