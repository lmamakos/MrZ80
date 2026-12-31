// tb_picture.cpp -- the DDR3 test page: whole frames against a filter written from
// doc/TEK4014_DESIGN.md 4.3, and the figures on the screen, which are read back as text.
// Usage: Vtb_picture font.txt test [name=value ...]
//   ok        no late raster line and no wrong word with waits of wait_min to wait_max clocks,
//             a hiccup, and a memory rate given by gap (percent); every frame is right
//   late      as ok, then waits that are too long: late lines are counted, and once the waits
//             are short again the next frame is right
//   dead      the memory stops answering: "No answer" is 1, and 0 when it answers again
//   off       mode 0: no access
#include "Vtb_picture.h"
#include "verilated.h"
#include "ddr3.h"
#include <cstring>
#include <fstream>
#include <map>
#include <string>

static const int W = 960, H = 540, ROWS = 780, DOTS = 1040;
static std::vector<int> font;                       // 128 glyphs of 20 rows of 12 bits
static const int BX = 282, BY = 130, COLS = 33, ROWS_T = 15;

struct Bench {
    Vtb_picture t;
    Ddr3 ram;
    std::vector<uint32_t> px, frame;                // the frame being drawn, the last whole one
    int hd[9] = {}, vd[9] = {};
    long clocks = 0, frames = 0;
    bool shown = false;
    std::vector<std::string> text;

    explicit Bench(uint64_t seed) : ram(size_t(ROWS) * 256, seed), px(W * H), frame(W * H) {
        for (int i = 0; i < 9; i++) vd[i] = 600;
        t.title = 1;
        t.reset_out = 1;
        for (int i = 0; i < 50; i++) clock();
        t.reset_out = 0;
    }
    void clock() {
        ram.drive();
        t.m_wait = ram.wait; t.m_rvalid = ram.rvalid; t.m_rdata = ram.rdata;
        t.clk = 0;
        t.eval();
        ram.sample(t.m_read, t.m_write, t.m_addr, t.m_burst, t.m_wdata, t.m_be);
        // the colors belong to the position 9 clocks ago
        int h = hd[8], v = vd[8];
        if (h < W && v < H) px[v * W + h] = t.r << 16 | t.g << 8 | t.b;
        if (h == W && v == H - 1) { frame = px; frames++; shown = t.show; }
        memmove(hd + 1, hd, sizeof hd - sizeof *hd); hd[0] = t.hpos;
        memmove(vd + 1, vd, sizeof vd - sizeof *vd); vd[0] = t.vpos;
        t.clk = 1;
        t.eval();
        clocks++;
    }
    void next_frame() { long f = frames; while (frames == f) clock(); }

    // ---- the picture, from the memory --------------------------------------------------------
    int bright(int row, int x) {
        if (x >= DOTS) return 0;
        int d = ram.mem[row * 256 + x / 8] >> (x % 8 * 8) & 0xFF;
        return d & 0xC0 ? 63 : d == 1 ? 35 : 0;
    }
    static uint32_t color(int s) {
        if (s > 378) s = 378;
        int r, g, b;
        if (s <= 210) { r = 30 * s / 210; g = 18 + 172 * s / 210; b = 8 + 62 * s / 210; }
        else { s -= 210; r = 30 + 195 * s / 168; g = 190 + 65 * s / 168; b = 70 + 155 * s / 168; }
        r = (r & 0xFC) | r >> 6;
        b = (b & 0xFC) | b >> 6;
        return r << 16 | g << 8 | b;
    }
    uint32_t pixel(int x, int y) {                  // 3 dots become 2 pixels, both ways
        x -= 133; y -= t.title ? 20 : 10;
        if (x < 0 || x >= 694 || y < 0 || y >= 520) return 0;
        int s = 0;
        static const int weight[2][3] = {{2, 1, 0}, {0, 1, 2}};
        for (int j = 0; j < 3; j++)
            for (int i = 0; i < 3; i++) {
                int w = weight[y % 2][j] * weight[x % 2][i];
                if (w) s += w * bright(y / 2 * 3 + j, x / 2 * 3 + i);
            }
        return color(s);
    }
    int differences() {
        int n = 0;
        for (int y = 0; y < H; y++)
            for (int x = 0; x < W; x++) {
                if (x >= BX && x < BX + 12 * COLS && y >= BY && y < BY + 20 * ROWS_T) continue;
                if (frame[y * W + x] != pixel(x, y)) {
                    if (!n++) printf("  first at (%d, %d): %06X, expected %06X\n", x, y,
                                     frame[y * W + x], pixel(x, y));
                }
            }
        return n;
    }
    // ---- the figures ------------------------------------------------------------------------------
    void read_text() {
        text.assign(ROWS_T, "");
        for (int l = 0; l < ROWS_T; l++)
            for (int c = 0; c < COLS; c++) {
                char found = '?';
                for (int g = 32; g < 127 && found == '?'; g++) {
                    bool same = true;
                    for (int y = 0; y < 20 && same; y++)
                        for (int x = 0; x < 12 && same; x++)
                            same = frame[(BY + l * 20 + y) * W + BX + c * 12 + x]
                                   == (font[g * 20 + y] >> (11 - x) & 1 ? 0xFFFFFFu : 0u);
                    if (same) found = g;
                }
                text[l] += found;
            }
    }
    double value(const char *label) {
        for (auto &l : text)
            if (l.compare(0, strlen(label), label) == 0) return atof(l.c_str() + 21);
        printf("FAIL: no line \"%s\"\n", label);
        exit(1);
    }
    void print() { for (auto &l : text) printf("    |%s|\n", l.c_str()); }
    void save(const std::string &name) {
        std::ofstream f(name, std::ios::binary);
        f << "P6 " << W << " " << H << " 255\n";
        for (uint32_t p : frame) f.put(p >> 16).put(p >> 8).put(p);
    }
};

int main(int argc, char **argv) {
    std::ifstream f(argv[1]);
    for (std::string s; f >> s;) font.push_back(std::stoi(s, nullptr, 2));
    check(font.size() == 128 * 20, "font");
    std::string test = argv[2];
    std::map<std::string, long> p = {{"mode", 1}, {"title", 1}, {"wait_min", 5}, {"wait_max", 25},
        {"busy", 10}, {"gap", 5}, {"hiccup", 0}, {"every", 0}, {"frames", 6}, {"seed", 1},
        {"late_min", 1500}, {"late_max", 1500}};
    std::string save;
    for (int i = 3; i < argc; i++) {
        std::string a = argv[i];
        size_t e = a.find('=');
        if (a.compare(0, e, "save") == 0) save = a.substr(e + 1);
        else { check(p.count(a.substr(0, e)), "unknown setting"); p[a.substr(0, e)] = atol(a.c_str() + e + 1); }
    }
    Bench b(p["seed"]);
    auto traffic = [&](long lo, long hi) {
        b.ram.wait_min = lo; b.ram.wait_max = hi;
        b.ram.busy_percent = p["busy"]; b.ram.gap_percent = p["gap"];
        b.ram.hiccup = p["hiccup"]; b.ram.hiccup_every = p["every"];
    };
    traffic(p["wait_min"], p["wait_max"]);
    b.t.title = p["title"];
    b.t.mode = p["mode"];

    if (test == "off") {
        b.t.mode = 0;
        for (int i = 0; i < 3; i++) b.next_frame();
        check(!b.shown && !b.ram.reads && !b.ram.writes, "access in mode 0");
        b.t.mode = 2;
        for (int i = 0; i < 4; i++) b.next_frame();
        check(b.shown && b.ram.reads && b.ram.writes, "no access in mode 2");
        b.t.mode = 0;
        b.next_frame(); b.next_frame();
        uint64_t n = b.ram.reads + b.ram.writes;
        b.next_frame(); b.next_frame();
        check(!b.shown && n == b.ram.reads + b.ram.writes, "access after mode 0");
        printf("PASS: off\n");
        return 0;
    }

    // until the figures have begun, and one more frame
    int n = 0;
    do { b.next_frame(); b.read_text(); check(++n < 40, "the test does not begin"); }
    while (!b.shown || b.value("Reads  ") == 0);
    b.next_frame();

    int bad = 0;
    for (int i = 0; i < p["frames"]; i++) {
        b.next_frame();
        int d = b.differences();
        if (d) { printf("  frame %d: %d wrong pixels\n", i, d); bad++; }
    }
    b.read_text();
    if (!save.empty()) b.save(save);
    if (test == "ok") {
        b.print();
        check(!bad, "wrong pixels");
        check(b.value("Reads per") == (p["mode"] <= 2 ? 1 : 2), "reads per row");
        check(b.value("Late") == 0, "late raster lines");
        check(b.value("Wrong") == 0 && b.value("Words not") == 0, "wrong words");
        check(b.value("No answer") == 0, "no answer");
        double shortest = p["wait_min"] / 50.0;
        check(b.value("Longest wait") >= shortest, "longest wait");
        check(b.value("Longest row") >= b.value("Longest wait") + 2.4, "longest row");
        check((b.value("Writes") > 1e5) == (p["mode"] % 2 == 0), "writes in a second");
        printf("PASS: ok mode %ld, wait %ld-%ld clocks, gaps %ld %%, hiccup %ld\n", p["mode"],
               p["wait_min"], p["wait_max"], p["gap"], p["hiccup"]);
    } else if (test == "late") {
        check(!bad && b.value("Late") == 0, "late too early");
        traffic(p["late_min"], p["late_max"]);
        for (int i = 0; i < 3; i++) b.next_frame();
        b.read_text();
        double late = b.value("Late"), wrong = b.value("Wrong");
        b.print();
        check(late > 0, "late raster lines were not counted");
        check(wrong == 0, "wrong words");
        traffic(p["wait_min"], p["wait_max"]);
        b.next_frame(); b.next_frame();
        b.read_text();
        late = b.value("Late");
        b.next_frame();
        b.read_text();
        check(b.differences() == 0 && b.value("Late") == late, "the picture does not recover");
        printf("PASS: late mode %ld, wait %ld-%ld clocks: %.0f late raster lines\n", p["mode"],
               p["late_min"], p["late_max"], late);
    } else if (test == "dead") {
        b.ram.dead = true;
        for (int i = 0; i < 3; i++) b.next_frame();
        b.read_text();
        b.print();
        check(b.value("No answer") == 1, "no answer is not reported");
        check(b.value("Late") > 0, "late raster lines were not counted");
        b.ram.dead = false;
        for (int i = 0; i < 3; i++) b.next_frame();
        b.read_text();
        check(b.value("No answer") == 0 && b.value("Wrong") == 0 && b.differences() == 0,
              "the picture does not come back");
        printf("PASS: dead\n");
    } else check(false, "unknown test");
    return 0;
}
