/* Host tests for muxlink_codec: framing vectors, then two links over a
 * channel that corrupts, drops and inserts bytes. */
#include "muxlink_codec.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #c); fails++; } } while (0)

/* ---- unit tests ------------------------------------------------------ */

static void test_crc(void)
{
    CHECK(mxl_crc16((const uint8_t *)"123456789", 9) == 0x906E);   /* CRC-16/X-25 check value */
}

static bool roundtrip(const mxl_frame_t *f, mxl_frame_t *g)
{
    uint8_t w[MXL_MAX_WIRE];
    size_t n = mxl_encode(f, w, sizeof w);
    if (!n) return false;
    mxl_deframer_t d; mxl_deframer_init(&d);
    bool ok = false;
    for (size_t i = 0; i < n; i++) ok |= mxl_deframer_feed(&d, w[i], g);
    return ok;
}

static void test_framing(void)
{
    mxl_frame_t f = { .type = MXL_DATA, .chan = 3, .ns = 5, .nr = 9, .len = 64 }, g;
    for (int i = 0; i < 64; i++) f.payload[i] = (uint8_t)(i * 4);   /* includes 7D, 7E? */
    f.payload[1] = 0x7E; f.payload[2] = 0x7D; f.payload[3] = 0x5E; f.payload[4] = 0x5D;
    CHECK(roundtrip(&f, &g));
    CHECK(g.type == f.type && g.chan == 3 && g.ns == 5 && g.nr == 9 && g.len == 64);
    CHECK(!memcmp(g.payload, f.payload, 64));

    /* every payload byte value, and every header value that stuffs */
    for (int v = 0; v < 256; v++) {
        mxl_frame_t h = { .type = MXL_MODEM, .chan = 14, .ns = 14, .nr = 13, .len = 1, .payload = { (uint8_t)v } };
        CHECK(roundtrip(&h, &g) && g.payload[0] == v);
    }
    mxl_frame_t a = { .type = MXL_ACK, .chan = 0xE, .ns = 0xD, .nr = 0xE }; /* 0xE0 0xDE */
    CHECK(roundtrip(&a, &g) && g.nr == 0xE && g.ns == 0xD);

    /* single bit errors are always caught */
    uint8_t w[MXL_MAX_WIRE];
    size_t n = mxl_encode(&f, w, sizeof w);
    int accepted = 0;
    for (size_t i = 1; i + 1 < n; i++)
        for (int b = 0; b < 8; b++) {
            uint8_t c[MXL_MAX_WIRE]; memcpy(c, w, n); c[i] ^= 1 << b;
            mxl_deframer_t d; mxl_deframer_init(&d);
            mxl_frame_t x;
            for (size_t k = 0; k < n; k++) accepted += mxl_deframer_feed(&d, c[k], &x);
        }
    CHECK(accepted == 0);

    /* bad length / unknown type are refused by the encoder and the decoder */
    mxl_frame_t bad = { .type = MXL_DATA, .len = 0 };
    CHECK(mxl_encode(&bad, w, sizeof w) == 0);
    bad.type = 5; bad.len = 1;
    CHECK(mxl_encode(&bad, w, sizeof w) == 0);
    CHECK(mxl_encode(&f, w, 10) == 0);                   /* too small */

    /* back-to-back frames, shared flag, leading noise */
    mxl_deframer_t d; mxl_deframer_init(&d);
    uint8_t stream[2 * MXL_MAX_WIRE + 3]; size_t m = 0;
    stream[m++] = 0x55; stream[m++] = 0xAA;
    m += mxl_encode(&a, stream + m, sizeof stream - m);
    m += mxl_encode(&a, stream + m, sizeof stream - m);
    int got = 0;
    for (size_t i = 0; i < m; i++) got += mxl_deframer_feed(&d, stream[i], &g);
    CHECK(got == 2);
}

/* ---- two links over a lossy channel ---------------------------------- */

#define BYTE_US 10u                     /* 1 Mbaud, 10 bits per byte */
#define RXFIFO  512                     /* each node's receive FIFO, channel 1 */

typedef struct {
    mxl_link_t link;
    mxl_deframer_t def;
    uint32_t busy_until;                /* transmitter free at this time */
    struct { uint32_t at; uint8_t b; } pipe[4096];
    unsigned head, tail;
    /* application: a counting byte stream on channel 1, into a bounded FIFO */
    uint8_t next_tx, expect_byte;
    uint32_t rx_bytes, tx_bytes;
    unsigned fill, overflow;            /* bytes in the FIFO; deliveries that overflowed it */
    unsigned drain_us;                  /* consumer: one byte per drain_us; 0 = at once */
    bool hold;                          /* consumer stopped */
    bool counting;                      /* check the stream's contents */
    int ups, downs, modems;
    uint8_t other_seen;                 /* last MODEM state delivered */
} node_t;

typedef struct {
    unsigned flip_ppm, drop_ppm, ins_ppm;   /* per byte, parts per million */
    bool cut;                               /* wire disconnected */
    bool drop_credit;                       /* lose every CREDIT frame */
} chan_t;

static uint32_t rng = 12345;
static uint32_t rnd(void) { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return rng; }

static void n_deliver(void *c, const mxl_frame_t *f)
{
    node_t *n = c;
    if (f->type == MXL_DATA && f->chan == 1) {
        for (int i = 0; n->counting && i < f->len; i++) {
            if (f->payload[i] != n->expect_byte) { CHECK(!"stream corrupted"); n->counting = false; }
            n->expect_byte++;
        }
        n->rx_bytes += f->len;
        n->fill += f->len;
        if (n->fill > RXFIFO) n->overflow++;
    } else if (f->type == MXL_MODEM) {
        n->other_seen = f->payload[0];
        n->modems++;
    }
}
static void n_up(void *c)   { ((node_t *)c)->ups++; }
static void n_down(void *c) { ((node_t *)c)->downs++; }

static void node_init(node_t *n, uint32_t seed)
{
    memset(n, 0, sizeof *n);
    mxl_ops_t ops = { n_deliver, n_up, n_down };
    mxl_link_init(&n->link, &ops, n, seed, 128);
    mxl_deframer_init(&n->def);
    mxl_link_set_rx_room(&n->link, 1, RXFIFO);
    n->counting = true;
}

/* One transmit opportunity for 'from', delivering through chan to 'to'. */
static void pump_tx(node_t *from, node_t *to, chan_t *ch, uint32_t now)
{
    if ((int32_t)(now - from->busy_until) < 0) return;
    mxl_frame_t f;
    if (!mxl_link_next_tx(&from->link, now, &f)) return;
    uint8_t w[MXL_MAX_WIRE];
    size_t len = mxl_encode(&f, w, sizeof w);
    CHECK(len > 0);
    bool lose = ch->cut || (ch->drop_credit && f.type == MXL_CREDIT);
    uint32_t t = now;
    for (size_t i = 0; i < len; i++) {
        t += BYTE_US;
        if (lose) continue;
        if (rnd() % 1000000 < ch->drop_ppm) continue;
        uint8_t b = w[i];
        if (rnd() % 1000000 < ch->flip_ppm) b ^= (uint8_t)(1u << (rnd() & 7));
        to->pipe[to->head % 4096].at = t; to->pipe[to->head++ % 4096].b = b;
        if (rnd() % 1000000 < ch->ins_ppm) {
            to->pipe[to->head % 4096].at = t; to->pipe[to->head++ % 4096].b = (uint8_t)rnd();
        }
    }
    from->busy_until = t;
}

static void pump_rx(node_t *n, uint32_t now)
{
    while (n->tail != n->head && (int32_t)(now - n->pipe[n->tail % 4096].at) >= 0) {
        mxl_frame_t f;
        uint8_t b = n->pipe[n->tail++ % 4096].b;
        if (mxl_deframer_feed(&n->def, b, &f)) mxl_link_rx(&n->link, now, &f);
    }
}

static void app_send(node_t *n)
{
    if (!mxl_link_up(&n->link)) return;
    uint8_t buf[MXL_MAX_PAYLOAD];
    unsigned want = 1 + rnd() % 64;
    for (unsigned i = 0; i < want; i++) buf[i] = (uint8_t)(n->next_tx + i);
    size_t k = mxl_link_send_data(&n->link, 1, buf, want);
    n->next_tx += (uint8_t)k;
    n->tx_bytes += (uint32_t)k;
}

static uint32_t T;
static void app_drain(node_t *n)
{
    if (n->hold || !n->fill) return;
    if (!n->drain_us) n->fill = 0;
    else if (T % n->drain_us == 0) n->fill--;
    mxl_link_set_rx_room(&n->link, 1, (uint16_t)(n->fill < RXFIFO ? RXFIFO - n->fill : 0));
}

enum { A_TO_B = 1, B_TO_A = 2 };

/* Run both nodes for 'span' us, streaming in the directions given. */
static void run(node_t *a, node_t *b, chan_t *ab, chan_t *ba, uint32_t span, int streams)
{
    uint32_t end = T + span;
    for (; (int32_t)(T - end) < 0; T += 5) {
        if (streams & A_TO_B) app_send(a);
        if (streams & B_TO_A) app_send(b);
        app_drain(a); app_drain(b);
        pump_rx(a, T); pump_rx(b, T);
        pump_tx(a, b, ab, T);
        pump_tx(b, a, ba, T);
    }
}

static void test_link(const char *name, unsigned flip, unsigned drop, unsigned ins,
                      uint32_t span_us)
{
    node_t a, b;
    chan_t ab = { flip, drop, ins, false, false }, ba = ab;
    node_init(&a, 1); node_init(&b, 2);
    T = 1000;
    run(&a, &b, &ab, &ba, 200000, 0);                     /* handshake */
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link));
    uint32_t t0 = T;
    run(&a, &b, &ab, &ba, span_us, A_TO_B);
    run(&a, &b, &ab, &ba, 200000, 0);                     /* let the last frames land */
    int resets = a.link.stats.resets + b.link.stats.resets;
    printf("%-22s %6.2fs  tx %8u rx %8u  retx %5u rej %4u  crc-bad %4u  resets %d\n",
           name, (T - t0) / 1e6, a.tx_bytes, b.rx_bytes, a.link.stats.retransmissions,
           b.link.stats.rejs_sent, b.def.crc_errors, resets);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link));
    CHECK(a.tx_bytes == b.rx_bytes);                       /* nothing lost or duplicated */
    CHECK(b.rx_bytes > 0);
    CHECK(b.overflow == 0);
    CHECK(a.link.stats.lost_on_reset == 0);
}

/* So many errors that eight retries sometimes fail: the link resets, and must
 * come back each time.  Data is lost only across a reset; a slow consumer
 * keeps the FIFO full, so credit carried across a reset would overflow it. */
static void test_harsh(void)
{
    node_t a, b;
    chan_t ab = { 10000, 5000, 5000, false, false }, ba = ab;
    node_init(&a, 5); node_init(&b, 6);
    a.counting = b.counting = false;
    a.drain_us = b.drain_us = 400;                         /* 2.5 kB/s */
    T = 1000;
    run(&a, &b, &ab, &ba, 5000000, A_TO_B | B_TO_A);
    ab.flip_ppm = ab.drop_ppm = ab.ins_ppm = 0; ba = ab;
    run(&a, &b, &ab, &ba, 300000, 0);
    printf("%-22s resets %u/%u  lost %u frames  rx %u/%u  FIFO overflows %u/%u\n",
           "harsh (1% errors)", a.link.stats.resets, b.link.stats.resets,
           a.link.stats.lost_on_reset + b.link.stats.lost_on_reset, a.rx_bytes, b.rx_bytes,
           a.overflow, b.overflow);
    CHECK(a.link.stats.resets > 1);                        /* the case really was exercised */
    CHECK(a.overflow == 0 && b.overflow == 0);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link));
    /* and a clean stream flows again afterwards */
    a.drain_us = b.drain_us = 0;
    run(&a, &b, &ab, &ba, 50000, 0);
    uint32_t before = b.rx_bytes;
    uint8_t buf[8] = {0};
    CHECK(mxl_link_send_data(&a.link, 1, buf, 8) == 8);
    run(&a, &b, &ab, &ba, 20000, 0);
    CHECK(b.rx_bytes == before + 8);
}

/* Every CREDIT frame is lost while both sides stream, so neither is ever
 * idle: the periodic STATUS alone must keep credit flowing. */
static void test_credit_loss(void)
{
    node_t a, b;
    chan_t ab = { 0, 0, 0, false, true }, ba = ab;
    node_init(&a, 11); node_init(&b, 12);
    a.drain_us = b.drain_us = 20;                          /* 50 kB/s, slower than the link */
    T = 1000;
    run(&a, &b, &ab, &ba, 100000, 0);
    run(&a, &b, &ab, &ba, 2000000, A_TO_B | B_TO_A);
    a.drain_us = b.drain_us = 0;
    run(&a, &b, &ab, &ba, 200000, 0);
    printf("%-22s 2.00s  a->b %u  b->a %u bytes, CREDIT frames all lost\n", "credit via STATUS",
           b.rx_bytes, a.rx_bytes);
    CHECK(b.rx_bytes > 20000 && a.rx_bytes > 20000);       /* 512 bytes per 20 ms at least */
    CHECK(a.tx_bytes == b.rx_bytes && b.tx_bytes == a.rx_bytes);
    CHECK(a.overflow == 0 && b.overflow == 0);
}

static void test_down_and_recover(void)
{
    node_t a, b;
    chan_t ab = {0}, ba = {0};
    node_init(&a, 7); node_init(&b, 8);
    T = 500;
    run(&a, &b, &ab, &ba, 100000, 0);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link) && a.ups == 1 && b.ups == 1);

    /* MODEM goes through, state-sequenced */
    uint8_t m = 0x03;
    CHECK(mxl_link_send(&a.link, MXL_MODEM, 1, &m, 1));
    run(&a, &b, &ab, &ba, 20000, 0);
    CHECK(b.modems == 1 && b.other_seen == 3);

    /* cut the wire: both sides declare the link down within ~100 ms */
    ab.cut = ba.cut = true;
    run(&a, &b, &ab, &ba, 150000, 0);
    CHECK(!mxl_link_up(&a.link) && !mxl_link_up(&b.link));
    CHECK(a.downs == 1 && b.downs == 1);
    CHECK(!mxl_link_send(&a.link, MXL_MODEM, 1, &m, 1));   /* nothing queues while down */

    /* restore: HELLO handshake brings it back with fresh sequence numbers */
    ab.cut = ba.cut = false;
    run(&a, &b, &ab, &ba, 100000, 0);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link) && a.ups == 2);

    /* one side restarts: its HELLO resets the survivor */
    node_t c; node_init(&c, 99);
    T += 10;
    run(&a, &c, &ab, &ba, 100000, 0);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&c.link));
    CHECK(a.link.stats.resets == 3);
}

/* The HELLO_ACK is lost, so the peer repeats its HELLO with the same
 * session: the side already up answers without resetting, and frames it sent
 * meanwhile still arrive. */
static void test_lost_hello_ack(void)
{
    node_t a, b;
    chan_t ab = {0}, ba = {0};
    node_init(&a, 21); node_init(&b, 22);
    T = 1000;
    /* b's HELLO reaches a; a's HELLO_ACK and HELLO are cut */
    ab.cut = true;
    run(&a, &b, &ab, &ba, 3000, 0);
    CHECK(mxl_link_up(&a.link) && !mxl_link_up(&b.link));
    uint8_t m = 0x05;
    CHECK(mxl_link_send(&a.link, MXL_MODEM, 1, &m, 1));    /* sent while b is not listening */
    run(&a, &b, &ab, &ba, 2000, 0);
    ab.cut = false;
    run(&a, &b, &ab, &ba, 100000, 0);
    CHECK(mxl_link_up(&a.link) && mxl_link_up(&b.link));
    CHECK(a.link.stats.resets == 1);                       /* b's repeated HELLO did not reset a */
    CHECK(b.modems == 1 && b.other_seen == 5);             /* retransmitted, not lost */
}

static void test_credit(void)
{
    node_t a, b;
    chan_t ab = {0}, ba = {0};
    node_init(&a, 3); node_init(&b, 4);
    b.hold = true; b.counting = false;
    T = 100;
    run(&a, &b, &ab, &ba, 100000, 0);
    CHECK(mxl_link_credit(&a.link, 1) == RXFIFO);
    /* the receiver consumes nothing: the sender must stop at exactly the limit */
    uint8_t buf[64] = {0};
    size_t total = 0;
    for (int i = 0; i < 100; i++) {
        total += mxl_link_send_data(&a.link, 1, buf, 64);
        run(&a, &b, &ab, &ba, 2000, 0);
    }
    printf("%-22s credit stop at %zu bytes\n", "flow control", total);
    CHECK(total == RXFIFO);
    CHECK(b.fill == RXFIFO && b.overflow == 0);
    CHECK(mxl_link_credit(&a.link, 1) == 0);
    /* consume 256: credit returns */
    b.fill -= 256;
    mxl_link_set_rx_room(&b.link, 1, RXFIFO - b.fill);
    run(&a, &b, &ab, &ba, 20000, 0);
    CHECK(mxl_link_credit(&a.link, 1) == 256);
    /* counters wrap at 16 bits */
    a.link.tx_count[1] = 0xFFF0; a.link.tx_limit[1] = 0x0010;
    CHECK(mxl_link_credit(&a.link, 1) == 0x20);
}

int main(void)
{
    test_crc();
    test_framing();
    test_down_and_recover();
    test_lost_hello_ack();
    test_credit();
    test_credit_loss();
    test_link("clean", 0, 0, 0, 1000000);
    test_link("1e-4 bit errors", 100, 0, 0, 2000000);
    test_link("1e-3 errors+drops", 1000, 1000, 0, 2000000);
    test_link("3e-3 + insertions", 3000, 2000, 1000, 3000000);
    test_harsh();
    printf(fails ? "%d FAILED\n" : "all passed\n", fails);
    return fails != 0;
}
