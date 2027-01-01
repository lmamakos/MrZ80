// tb_tek.cpp -- carries out a script from test_tek.py on tb_tek, one command a line:
//   b HEX...      the Z-80 writes these bytes to $81, each as soon as status bit 1 allows
//   p N           clocks from one write to the next, at least (default 4: no pause)
//   i [N]         until nothing has moved for N clocks (1500)
//   o F K         the OSD: 1 = Full speed; erase flash 0 = Tube, 1 = Explosion, 2 = Off (at first: 1 2)
//   k KEY         a key event, 17 bits in hexadecimal
//   c BYTE D KEY  the Z-80 writes BYTE after 20 clocks, and the key event comes after D;
//                 KEY -1: the left mouse button is pressed then
//   u DX DY B     the mouse: movement to the right and upwards, and the buttons (hps_io's ps2_mouse)
//   q N           1: the Z-80 does not read what it receives
//   r / R         reset of the machine / of the framework, which is one of the machine too
//   t N / z N     title line / Dazzler shown or not
//   w A B C D     memory: waits of A to B clocks, C percent busy, D percent gaps
//   h N M         the memory is busy for N clocks, on average every M
//   d N           1: the memory answers nothing
//   n N           N clocks
//   v N           until raster line N begins
//   m FILE        the picture's memory, and a byte with the frame's number, as the 4014 counts them
//   M FILE        the memory is read from there
//   f FILE [N]    the next whole frame, 3 bytes a pixel, or N of them, each with its number
//   g X Y         watch the pixel at (X, Y)
//   s             one line with the state, and what has been received and counted since the last
//                 one; "green" is that of the pixel in each frame
// Bytes for the Z-80 are read all the time, but for "q".  Ends with an error if a rule of the port is broken.
#include "Vtb_tek.h"
#include "verilated.h"
#include "ddr3.h"
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

static const int W = 960, H = 540, ROWS = 780;

struct Bench {
    Vtb_tek t;
    Ddr3 ram;
    std::vector<uint8_t> px, frame;
    int hd[9] = {}, vd[9] = {};
    long clocks = 0, frames = 0, quiet = 0, late = 0, text_late = 0, bells = 0, pause = 4, replied = 0;
    uint8_t now = 0;
    std::string got, green;
    int watch = 0;
    bool deaf = false;

    Bench() : ram(0x60000, 1), px(W * H * 3), frame(W * H * 3) {
        for (int i = 0; i < 9; i++) vd[i] = 600;
        t.n_wr = t.n_rd = 1;
        t.title = 1;
        t.fast = 1; t.flash = 2;
        ram.counted = 0x40000;                      // the 4014's, not those of the text
        reset(true);
    }
    void clock() {
        ram.drive();
        t.m_wait = ram.wait; t.m_rvalid = ram.rvalid; t.m_rdata = ram.rdata;
        t.clk = 0;
        t.eval();
        uint64_t w = ram.writes;
        ram.sample(t.m_read, t.m_write, t.m_addr, t.m_burst, t.m_wdata, t.m_be);
        quiet = (t.text_busy || ram.writes != w || (t.m_write && !ram.dead)) ? 0 : quiet + 1;
        late += t.late;
        text_late += t.text_late;
        bells += t.bell;
        if (t.replies) replied = clocks;
        if (t.hpos == 0 && t.vpos == 590) now = (now + 1) & 127;
        int h = hd[8], v = vd[8];                   // the colors belong to the position 9 clocks ago
        if (h < W && v < H) {
            uint8_t *p = &px[(v * W + h) * 3];
            p[0] = t.r; p[1] = t.g; p[2] = t.b;
        }
        if (h == W && v == H - 1) {
            frame = px; frames++;
            char b[3];
            snprintf(b, sizeof b, "%02x", frame[watch * 3 + 1]);
            green += b;
        }
        memmove(hd + 1, hd, sizeof hd - sizeof *hd); hd[0] = t.hpos;
        memmove(vd + 1, vd, sizeof vd - sizeof *vd); vd[0] = t.vpos;
        t.clk = 1;
        t.eval();
        clocks++;
    }
    void run(long n) { while (n-- > 0) clock(); }
    void reset(bool framework) {
        if (framework) t.reset_out = 1;
        t.n_reset = 0;
        ram.reset = framework;
        run(50);
        t.reset_out = 0;
        ram.reset = false;
        run(20);
        t.n_reset = 1;
        run(framework ? 12000 : 8000);              // the text screen is cleared
    }
    int status() { t.reg_sel = 0; run(2); return t.dout; }
    void receive() {
        while (!deaf && (status() & 1)) {
            t.reg_sel = 1; t.n_rd = 0; run(4);
            char b[3];
            snprintf(b, sizeof b, "%02x", t.dout);
            got += b;
            t.n_rd = 1; run(6);
        }
    }
    void send(int b) {
        long start = clocks;
        for (long n = 0; !(status() & 2); n++) {
            if (n % 64 == 0) receive();
            check(n < 5000000, "the display buffer stays full");
        }
        t.reg_sel = 1; t.din = b; t.n_wr = 0; run(2);
        t.n_wr = 1; run(2);
        while (clocks < start + pause) clock();
    }
    void idle(long clocks) {
        for (long n = 0; quiet < clocks; n++) {
            clock();
            check(n < 80000000, "never idle");
        }
        receive();
    }
};

int main(int argc, char **argv) {
    std::ifstream script(argv[1]);
    check(bool(script), "no script");
    Bench b;
    for (std::string line; std::getline(script, line);) {
        std::istringstream in(line);
        std::string c, name;
        long n[4] = {};
        in >> c;
        if (c == "b") { for (std::string x; in >> x;) { b.send(std::stoi(x, nullptr, 16)); b.receive(); } continue; }
        if (c == "m" || c == "f" || c == "M") in >> name;
        if (c == "k") { in >> name; n[0] = std::stol(name, nullptr, 16); }
        else for (long &v : n) in >> v;
        if (c == "p") b.pause = n[0];
        else if (c == "i") b.idle(n[0] ? n[0] : 1500);
        else if (c == "o") { b.t.fast = n[0]; b.t.flash = n[1]; }
        else if (c == "g") b.watch = n[1] * W + n[0];
        else if (c == "v") { do b.clock(); while (b.t.vpos != n[0] || b.t.hpos); }
        else if (c == "k") { b.t.key = n[0] | 0x10000; b.clock(); b.t.key = 0; b.run(200); }
        else if (c == "c") {
            for (int i = 0; i < 200; i++) {
                b.t.reg_sel = 1; b.t.din = n[0];
                b.t.n_wr = !(i == 20 || i == 21);
                b.t.key = i == n[1] && n[2] >= 0 ? n[2] | 0x10000 : 0;
                if (i == n[1] && n[2] < 0) b.t.mouse = (~b.t.mouse & 0x1000000) | 9;
                b.clock();
            }
        }
        else if (c == "u") {
            b.t.mouse = ((~b.t.mouse >> 24 & 1) << 24) | (n[1] & 255) << 16 | (n[0] & 255) << 8
                        | (n[1] < 0) << 5 | (n[0] < 0) << 4 | 8 | n[2];
            b.run(200);
        }
        else if (c == "q") b.deaf = n[0];
        else if (c == "r") b.reset(false);
        else if (c == "R") b.reset(true);
        else if (c == "t") b.t.title = n[0];
        else if (c == "z") b.t.dz_show = n[0];
        else if (c == "w") {
            b.ram.wait_min = n[0]; b.ram.wait_max = n[1];
            b.ram.busy_percent = n[2]; b.ram.gap_percent = n[3];
        } else if (c == "h") { b.ram.hiccup = n[0]; b.ram.hiccup_every = n[1]; }
        else if (c == "d") b.ram.dead = n[0];
        else if (c == "n") b.run(n[0]);
        else if (c == "m") {
            std::ofstream f(name, std::ios::binary);
            for (int r = 0; r < ROWS; r++) f.write((const char *)&b.ram.mem[r * 256], 1040);
            f.put(b.now);
        } else if (c == "M") {
            std::ifstream f(name, std::ios::binary);
            for (int r = 0; r < ROWS; r++) f.read((char *)&b.ram.mem[r * 256], 1040);
            check(bool(f), "no picture");
        } else if (c == "f") {
            std::ofstream f(name, std::ios::binary);
            long k = b.frames + 1;                  // the first one may have begun already
            while (b.frames < k) b.clock();
            for (long i = n[0] ? n[0] : 1; i--;) {
                k++;
                while (b.frames < k) b.clock();
                f.write((const char *)b.frame.data(), b.frame.size());
                f.put(b.now);
            }
        } else if (c == "s") {
            b.receive();
            printf("ok=%d active=%d used=%d wanted=%d show=%d bells=%ld late=%ld text_late=%ld reads=%lu writes=%lu "
                   "clocks=%ld replied=%ld now=%d green=%s got=%s\n",
                   b.t.ok, b.t.active, b.t.used, b.t.wanted, b.t.show, b.bells, b.late, b.text_late,
                   (unsigned long)b.ram.reads, (unsigned long)b.ram.writes, b.clocks, b.replied, b.now,
                   b.green.c_str(), b.got.c_str());
            b.bells = b.late = b.text_late = 0; b.got.clear(); b.green.clear(); b.ram.reads = b.ram.writes = 0;
        } else check(false, "unknown command");
    }
    printf("end %ld clocks\n", b.clocks);
    return 0;
}
