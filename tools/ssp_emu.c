/* ssp_emu.c -- run the SSP firmware at the board's addresses, fast.
 *
 * Types a source file into the Mecrisp REPL and writes the ROM out, with the
 * dictionary that `compiletoflash` left in it.  tools/ssp_image.py uses it to
 * build the monitor image: the dictionary holds absolute addresses, so it has
 * to be compiled at the addresses it runs at, which qemu's machines do not
 * offer.  The Verilator model gives the same image (sim/ssp/dictbuild.sh) but
 * takes many minutes, nearly all of it serial line time.
 *
 * What there is: an RV32IMC core with M-mode CSRs, the ROM (128 KB at 0,
 * writable from DICT up), the RAM (64 KB at 0x10000000) and the console UART
 * of the bridge (0x20000120..12C), always ready.  Compiling needs no more.
 * Anything else (another bridge register, a misaligned access, a write to the
 * kernel, an unknown instruction) stops the run with an error, so that a source
 * that depends on the hardware while it is compiled is noticed.
 *
 * usage: ssp_emu KERNEL.bin SOURCE OUT.bin    console output goes to stdout
 * Exit status: 0 the source was read to its end, 1 stopped, 2 bad arguments.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define ROM_LEN 0x20000u
#define RAM_LEN 0x10000u
#define RAM 0x10000000u
#define DICT 0x5000u
#define UART 0x20000120u
#define WDG_PARK_KICK 0x200000B4u
#define IDLE_POLLS 20000          /* reads of an empty RX before we call it done */
#define MAX_STEPS 20000000000ull

static uint8_t rom[ROM_LEN], ram[RAM_LEN];
static uint32_t x[32], pc;
static uint32_t mstatus, mtvec, mepc, mcause, mscratch, mie;
static uint64_t steps;
static unsigned char *src;
static size_t src_len, src_pos;
static unsigned idle;

static void stop(const char *why, uint32_t v)
{
    fflush(stdout);
    fprintf(stderr, "ssp_emu: %s 0x%08x at pc 0x%08x, input byte %zu of %zu\n",
            why, v, pc, src_pos, src_len);
    exit(1);
}

static uint8_t *mem(uint32_t a, unsigned n, int write)
{
    if (a & (n - 1)) stop("misaligned access", a);
    if (a < ROM_LEN) {
        if (write && a < DICT) stop("write to the kernel", a);
        return rom + a;
    }
    if (a - RAM < RAM_LEN) return ram + (a - RAM);
    return NULL;
}

static uint32_t load(uint32_t a, unsigned n)
{
    uint8_t *p = mem(a, n, 0);
    uint32_t v = 0;
    if (p) { memcpy(&v, p, n); return v; }
    switch (a) {
    case UART + 4:                                  /* RXDATA */
        if (src_pos >= src_len) stop("read of an empty receiver", a);
        return src[src_pos++];
    case UART + 8:                                  /* STAT: tx_ready, rx_avail */
        if (src_pos < src_len) { idle = 0; return 3; }
        idle++;
        return 1;
    }
    stop("read of a register that is not modelled", a);
    return 0;
}

static void store(uint32_t a, uint32_t v, unsigned n)
{
    uint8_t *p = mem(a, n, 1);
    if (p) { memcpy(p, &v, n); return; }
    if (a == UART) { putchar(v & 255); return; }    /* TXDATA */
    if (a == UART + 12 || a == WDG_PARK_KICK) return;
    stop("write to a register that is not modelled", a);
}

static uint32_t *csr(uint32_t n)
{
    static uint32_t t;
    switch (n) {
    case 0x300: return &mstatus;
    case 0x304: return &mie;
    case 0x305: return &mtvec;
    case 0x340: return &mscratch;
    case 0x341: return &mepc;
    case 0x342: return &mcause;
    case 0xC00: case 0xB00: t = (uint32_t)steps; return &t;
    case 0xC80: case 0xB80: t = (uint32_t)(steps >> 32); return &t;
    }
    stop("unknown CSR", n);
    return NULL;
}

static int32_t sx(uint32_t v, int bits) { return (int32_t)(v << (32 - bits)) >> (32 - bits); }
#define B(v, hi, lo) (((v) >> (lo)) & ((1u << ((hi) - (lo) + 1)) - 1))

/* 32-bit forms, for expanding the compressed instructions */
static uint32_t I(uint32_t op, uint32_t f3, uint32_t rd, uint32_t r1, uint32_t imm)
{ return (imm & 0xFFF) << 20 | r1 << 15 | f3 << 12 | rd << 7 | op; }
static uint32_t R(uint32_t f7, uint32_t f3, uint32_t rd, uint32_t r1, uint32_t r2)
{ return f7 << 25 | r2 << 20 | r1 << 15 | f3 << 12 | rd << 7 | 0x33; }
static uint32_t S(uint32_t f3, uint32_t r1, uint32_t r2, uint32_t imm)
{ return B(imm, 11, 5) << 25 | r2 << 20 | r1 << 15 | f3 << 12 | B(imm, 4, 0) << 7 | 0x23; }
static uint32_t J(uint32_t rd, uint32_t i)
{ return B(i, 20, 20) << 31 | B(i, 10, 1) << 21 | B(i, 11, 11) << 20 | B(i, 19, 12) << 12 | rd << 7 | 0x6F; }
static uint32_t Br(uint32_t f3, uint32_t r1, uint32_t i)
{ return B(i, 12, 12) << 31 | B(i, 10, 5) << 25 | r1 << 15 | f3 << 12 | B(i, 4, 1) << 8 | B(i, 11, 11) << 7 | 0x63; }

static uint32_t expand(uint32_t c)              /* 0 = illegal */
{
    uint32_t rd = B(c, 11, 7), r2 = B(c, 6, 2), p1 = 8 + B(c, 9, 7), p2 = 8 + B(c, 4, 2);
    int32_t i6 = sx(B(c, 12, 12) << 5 | r2, 6), i;
    switch ((c & 3) << 3 | c >> 13) {
    case 0:
        i = B(c, 10, 7) << 6 | B(c, 12, 11) << 4 | B(c, 5, 5) << 3 | B(c, 6, 6) << 2;
        return i ? I(0x13, 0, p2, 2, i) : 0;
    case 2: case 6:
        i = B(c, 5, 5) << 6 | B(c, 12, 10) << 3 | B(c, 6, 6) << 2;
        return c >> 13 == 2 ? I(0x03, 2, p2, p1, i) : S(2, p1, p2, i);
    case 8: return I(0x13, 0, rd, rd, i6);
    case 9: case 13:
        i = sx(B(c, 12, 12) << 11 | B(c, 8, 8) << 10 | B(c, 10, 9) << 8 | B(c, 6, 6) << 7 |
               B(c, 7, 7) << 6 | B(c, 2, 2) << 5 | B(c, 11, 11) << 4 | B(c, 5, 3) << 1, 12);
        return J(c >> 13 == 1, i);
    case 10: return I(0x13, 0, rd, 0, i6);
    case 11:
        if (!i6) return 0;
        if (rd == 2) {
            i = sx(B(c, 12, 12) << 9 | B(c, 4, 3) << 7 | B(c, 5, 5) << 6 | B(c, 2, 2) << 5 | B(c, 6, 6) << 4, 10);
            return I(0x13, 0, 2, 2, i);
        }
        return (uint32_t)i6 << 12 | rd << 7 | 0x37;
    case 12:
        switch (B(c, 11, 10)) {
        case 0: return B(c, 12, 12) ? 0 : I(0x13, 5, p1, p1, r2);
        case 1: return B(c, 12, 12) ? 0 : I(0x13, 5, p1, p1, 0x400 | r2);
        case 2: return I(0x13, 7, p1, p1, i6);
        }
        if (B(c, 12, 12)) return 0;
        switch (B(c, 6, 5)) {
        case 0: return R(0x20, 0, p1, p1, p2);
        case 1: return R(0, 4, p1, p1, p2);
        case 2: return R(0, 6, p1, p1, p2);
        default: return R(0, 7, p1, p1, p2);
        }
    case 14: case 15:
        i = sx(B(c, 12, 12) << 8 | B(c, 6, 5) << 6 | B(c, 2, 2) << 5 | B(c, 11, 10) << 3 | B(c, 4, 3) << 1, 9);
        return Br(c >> 13 == 7, p1, i);
    case 16: return B(c, 12, 12) ? 0 : I(0x13, 1, rd, rd, r2);
    case 18:
        return rd ? I(0x03, 2, rd, 2, B(c, 3, 2) << 6 | B(c, 12, 12) << 5 | B(c, 6, 4) << 2) : 0;
    case 20:
        if (r2) return R(0, 0, rd, B(c, 12, 12) ? rd : 0, r2);
        return rd ? I(0x67, 0, B(c, 12, 12), rd, 0) : 0;
    case 22: return S(2, 2, r2, B(c, 8, 7) << 6 | B(c, 12, 9) << 2);
    }
    return 0;
}

static uint32_t alu(uint32_t f3, uint32_t a, uint32_t b, int alt)
{
    switch (f3) {
    case 0: return alt ? a - b : a + b;
    case 1: return a << (b & 31);
    case 2: return (int32_t)a < (int32_t)b;
    case 3: return a < b;
    case 4: return a ^ b;
    case 5: return alt ? (uint32_t)((int32_t)a >> (b & 31)) : a >> (b & 31);
    case 6: return a | b;
    default: return a & b;
    }
}

static uint32_t muldiv(uint32_t f3, uint32_t a, uint32_t b)
{
    int32_t sa = (int32_t)a, sb = (int32_t)b;
    int over = a == 0x80000000u && b == 0xFFFFFFFFu;
    switch (f3) {
    case 0: return a * b;
    case 1: return (uint32_t)(((int64_t)sa * sb) >> 32);
    case 2: return (uint32_t)(((int64_t)sa * (int64_t)(uint64_t)b) >> 32);
    case 3: return (uint32_t)(((uint64_t)a * b) >> 32);
    case 4: return !b ? 0xFFFFFFFFu : over ? a : (uint32_t)(sa / sb);
    case 5: return !b ? 0xFFFFFFFFu : a / b;
    case 6: return !b ? a : over ? 0 : (uint32_t)(sa % sb);
    default: return !b ? a : a % b;
    }
}

static void step(void)
{
    uint8_t *p = mem(pc, 2, 0);
    uint32_t in = 0, len = 2, next, v = 0, a, b, f3, rd;
    int wr = 1, take;
    if (!p) stop("jump outside memory", pc);
    memcpy(&in, p, 2);
    if ((in & 3) == 3) {
        uint32_t h = 0;
        p = mem(pc + 2, 2, 0);
        if (!p) stop("jump outside memory", pc);
        memcpy(&h, p, 2);
        in |= h << 16;
        len = 4;
    } else {
        uint32_t c = in;
        if (!(in = expand(c))) stop("illegal compressed instruction", c);
    }
    next = pc + len;
    rd = B(in, 11, 7); f3 = B(in, 14, 12);
    a = x[B(in, 19, 15)]; b = x[B(in, 24, 20)];
    switch (in & 0x7F) {
    case 0x37: v = in & 0xFFFFF000u; break;
    case 0x17: v = pc + (in & 0xFFFFF000u); break;
    case 0x6F:
        v = next;
        next = pc + sx(B(in, 31, 31) << 20 | B(in, 19, 12) << 12 | B(in, 20, 20) << 11 | B(in, 30, 21) << 1, 21);
        break;
    case 0x67: v = next; next = (a + sx(in >> 20, 12)) & ~1u; break;
    case 0x63:
        wr = 0;
        switch (f3) {
        case 0: case 1: take = a == b; break;
        case 4: case 5: take = (int32_t)a < (int32_t)b; break;
        case 6: case 7: take = a < b; break;
        default: stop("illegal instruction", in); return;
        }
        if (take ^ (f3 & 1))
            next = pc + sx(B(in, 31, 31) << 12 | B(in, 7, 7) << 11 | B(in, 30, 25) << 5 | B(in, 11, 8) << 1, 13);
        break;
    case 0x03:
        a += sx(in >> 20, 12);
        switch (f3) {
        case 0: v = sx(load(a, 1), 8); break;
        case 1: v = sx(load(a, 2), 16); break;
        case 2: v = load(a, 4); break;
        case 4: v = load(a, 1); break;
        case 5: v = load(a, 2); break;
        default: stop("illegal instruction", in);
        }
        break;
    case 0x23:
        wr = 0;
        if (f3 > 2) stop("illegal instruction", in);
        store(a + sx(B(in, 31, 25) << 5 | rd, 12), b, 1u << f3);
        break;
    case 0x13: v = alu(f3, a, sx(in >> 20, 12), f3 == 5 && B(in, 30, 30)); break;
    case 0x33:
        if (B(in, 31, 25) == 1) v = muldiv(f3, a, b);
        else if (B(in, 31, 25) & ~0x20u) stop("illegal instruction", in);
        else v = alu(f3, a, b, B(in, 30, 30));
        break;
    case 0x0F: wr = 0; break;                       /* FENCE, FENCE.I */
    case 0x73:
        if (!f3) {
            wr = 0;
            if (in != 0x10500073u) stop("unexpected system instruction", in);   /* WFI */
        } else {
            uint32_t *c = csr(in >> 20), s = f3 & 4 ? B(in, 19, 15) : a;
            v = *c;
            if ((f3 & 3) == 1) *c = s;
            else if ((f3 & 3) == 2) *c = v | s;
            else *c = v & ~s;
        }
        break;
    default: stop("illegal instruction", in);
    }
    if (wr && rd) x[rd] = v;
    pc = next;
}

static unsigned char *slurp(const char *name, size_t *len)
{
    FILE *f = fopen(name, "rb");
    unsigned char *b;
    long n;
    if (!f || fseek(f, 0, SEEK_END) || (n = ftell(f)) < 0) { perror(name); exit(2); }
    rewind(f);
    b = malloc((size_t)n + 1);
    if (!b || fread(b, 1, (size_t)n, f) != (size_t)n) { perror(name); exit(2); }
    fclose(f);
    *len = (size_t)n;
    return b;
}

int main(int argc, char **argv)
{
    unsigned char *k;
    size_t n;
    FILE *f;
    if (argc != 4) { fprintf(stderr, "usage: ssp_emu KERNEL.bin SOURCE OUT.bin\n"); return 2; }
    k = slurp(argv[1], &n);
    if (n > ROM_LEN) { fprintf(stderr, "ssp_emu: %s is larger than the ROM\n", argv[1]); return 2; }
    memcpy(rom, k, n);
    src = slurp(argv[2], &src_len);
    while (idle < IDLE_POLLS) {
        step();
        if (++steps > MAX_STEPS) stop("too many instructions", 0);
    }
    fflush(stdout);
    f = fopen(argv[3], "wb");
    if (!f || fwrite(rom, 1, ROM_LEN, f) != ROM_LEN || fclose(f)) { perror(argv[3]); return 1; }
    fprintf(stderr, "ssp_emu: %llu instructions\n", (unsigned long long)steps);
    return 0;
}
