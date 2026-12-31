// tb_fpp_z80.cpp - loads a program and its vectors into tb_fpp_z80 and waits for the report.
//   Vtb_fpp_z80 IMAGE DIV
#include "Vtb_fpp_z80.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <vector>
static Vtb_fpp_z80 *t;
static unsigned char ram[65536];
static void clk() {
    t->clk = 0; t->eval();
    unsigned char q = ram[t->mem_addr];
    if (t->mem_we) ram[t->mem_addr] = t->rep;
    t->clk = 1; t->eval();
    t->mem_q = q; t->eval();
}
int main(int argc, char **argv) {
    t = new Vtb_fpp_z80;
    FILE *f = fopen(argv[1], "rb");
    if (!f || !fread(ram, 1, sizeof ram, f)) return 2;
    t->n_reset = 0; t->div = atoi(argv[2]);
    for (int i = 0; i < 20; i++) clk();
    t->n_reset = 1;
    std::vector<int> r;
    for (long n = 0; n < 200000000; n++) {
        clk();
        if (t->rep_wr) r.push_back(t->rep);
        if (r.size() == 1 && r[0] == 0xAA) {
            printf("PASS: tb_fpp_z80, %s clocks to a T-state: %ld clocks\n", argv[2], n);
            return 0;
        }
        if (r.size() == 4) break;
    }
    printf("FAIL: tb_fpp_z80, %s clocks to a T-state:", argv[2]);
    for (int v : r) printf(" %02X", v);
    printf(r.empty() ? " no report\n" : "\n");
    return 1;
}
