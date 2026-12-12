/* muxlink_codec.c - see muxlink_codec.h and doc/MUXLINK_DESIGN.md section 3. */
#include "muxlink_codec.h"

#include <string.h>

#define RETRANSMIT_US   10000u
#define RETRY_LIMIT     8
#define ACK_DELAY_US    1000u
#define ACK_BATCH       4
#define KEEPALIVE_US    20000u
#define DEAD_US         100000u
#define HELLO_US        10000u
#define HELLO_LEN       9

/* signed "a is later than b" for wrapping counters */
static inline int32_t tdiff(uint32_t a, uint32_t b) { return (int32_t)(a - b); }
static inline bool elapsed(uint32_t now, uint32_t since, uint32_t span)
{
    return tdiff(now, since) >= (int32_t)span;
}

/* ---- CRC ------------------------------------------------------------- */

uint16_t mxl_crc16(const uint8_t *p, size_t n)
{
    uint16_t crc = 0xFFFF;
    while (n--) {
        crc ^= *p++;
        for (int i = 0; i < 8; i++)
            crc = (crc & 1) ? (crc >> 1) ^ 0x8408 : crc >> 1;
    }
    return (uint16_t)~crc;
}

/* ---- frame validity -------------------------------------------------- */

static bool length_ok(uint8_t type, uint8_t len)
{
    switch (type) {
    case MXL_DATA:      return len >= 1 && len <= MXL_MAX_PAYLOAD;
    case MXL_MODEM:     return len == 1;
    case MXL_LINE:      return len == 5;
    case MXL_GPIO:      return len == 2 || len == 6;
    case MXL_ACK:
    case MXL_REJ:       return len == 0;
    case MXL_CREDIT:    return len == 2;
    case MXL_STATUS:    return len >= 2 && len <= 2 + 2 * MXL_NCHAN && !(len & 1);
    case MXL_HELLO:
    case MXL_HELLO_ACK: return len == HELLO_LEN;
    default:            return false;
    }
}

static bool sequenced(uint8_t type) { return type <= MXL_GPIO; }

static int popcount16(uint16_t v)
{
    int n = 0;
    for (; v; v &= v - 1) n++;
    return n;
}

/* ---- encoder --------------------------------------------------------- */

size_t mxl_encode(const mxl_frame_t *f, uint8_t *out, size_t cap)
{
    if (f->chan > 15 || f->ns > 15 || f->nr > 15 || !length_ok(f->type, f->len))
        return 0;

    uint8_t body[2 + MXL_MAX_PAYLOAD + 2];
    size_t n = 0;
    body[n++] = (uint8_t)(f->type << 4 | f->chan);
    body[n++] = (uint8_t)(f->ns << 4 | f->nr);
    memcpy(body + n, f->payload, f->len);
    n += f->len;
    uint16_t crc = mxl_crc16(body, n);
    body[n++] = (uint8_t)crc;
    body[n++] = (uint8_t)(crc >> 8);

    size_t o = 0;
    if (cap < 2) return 0;
    out[o++] = MXL_FLAG;
    for (size_t i = 0; i < n; i++) {
        if (body[i] == MXL_FLAG || body[i] == MXL_ESC) {
            if (o + 2 + 1 > cap) return 0;
            out[o++] = MXL_ESC;
            out[o++] = body[i] ^ 0x20;
        } else {
            if (o + 1 + 1 > cap) return 0;
            out[o++] = body[i];
        }
    }
    out[o++] = MXL_FLAG;
    return o;
}

/* ---- deframer -------------------------------------------------------- */

void mxl_deframer_init(mxl_deframer_t *d) { memset(d, 0, sizeof *d); }

bool mxl_deframer_feed(mxl_deframer_t *d, uint8_t b, mxl_frame_t *out)
{
    if (b == MXL_FLAG) {
        bool good = false;
        if (d->active && d->n > 0) {
            /* header 2 + payload + crc 2 */
            if (!d->bad && !d->esc && d->n >= 4) {
                uint8_t plen = d->n - 4;
                uint16_t crc = mxl_crc16(d->buf, d->n - 2);
                uint8_t type = d->buf[0] >> 4;
                if (crc == (uint16_t)(d->buf[d->n - 2] | d->buf[d->n - 1] << 8)
                    && length_ok(type, plen)) {
                    out->type = type;
                    out->chan = d->buf[0] & 15;
                    out->ns = d->buf[1] >> 4;
                    out->nr = d->buf[1] & 15;
                    out->len = plen;
                    memcpy(out->payload, d->buf + 2, plen);
                    good = true;
                }
            }
            if (!good) d->crc_errors++;
        }
        d->n = 0;
        d->esc = d->bad = false;
        d->active = true;
        return good;
    }
    if (!d->active) return false;       /* noise before the first flag */
    if (b == MXL_ESC) {
        if (d->esc) d->bad = true;      /* ESC ESC never occurs */
        d->esc = true;
        return false;
    }
    if (d->esc) { b ^= 0x20; d->esc = false; }
    if (d->n >= sizeof d->buf) d->bad = true;
    else d->buf[d->n++] = b;
    return false;
}

/* ---- link ------------------------------------------------------------ */

static uint32_t next_session(mxl_link_t *l)
{
    uint32_t x = l->seed ? l->seed : 0x9E3779B9u;   /* xorshift32 */
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    l->seed = x;
    return x;
}

static inline uint8_t seq_add(uint8_t a, unsigned b) { return (a + b) & (MXL_SEQ_MOD - 1); }

static void reset_state(mxl_link_t *l, uint32_t now)
{
    l->stats.lost_on_reset += l->q_count;
    l->q_base = l->q_count = l->q_sent = l->retries = 0;
    l->rx_expect = l->rx_unacked = 0;
    l->rej_sent = l->rej_pending = l->ack_pending = false;
    /* byte counts restart; bytes still in a receive FIFO from before the
     * reset are already excluded from rx_room, so limit = room is right */
    memset(l->tx_count, 0, sizeof l->tx_count);
    memset(l->tx_limit, 0, sizeof l->tx_limit);
    memset(l->rx_count, 0, sizeof l->rx_count);
    memset(l->rx_advertised, 0, sizeof l->rx_advertised);
    l->credit_pending = l->rx_active;
    l->t_last_rx = l->t_last_tx = l->t_status = now;
}

static void go_down(mxl_link_t *l)
{
    bool was_up = l->state == MXL_UP;
    l->state = MXL_DOWN;
    l->stats.lost_on_reset += l->q_count;
    l->q_count = l->q_sent = 0;
    l->peer_session = 0;
    l->session = next_session(l);
    l->hello_now = true;                /* send HELLO at once */
    if (was_up && l->ops.link_down) l->ops.link_down(l->ctx);
}

static void go_up(mxl_link_t *l, uint32_t now)
{
    reset_state(l, now);
    l->state = MXL_UP;
    l->stats.resets++;
    if (l->ops.link_up) l->ops.link_up(l->ctx);
}

void mxl_link_init(mxl_link_t *l, const mxl_ops_t *ops, void *ctx,
                   uint32_t seed, uint32_t credit_step)
{
    memset(l, 0, sizeof *l);
    l->ops = *ops;
    l->ctx = ctx;
    l->seed = seed;
    l->credit_step = credit_step ? credit_step : 1;
    l->session = next_session(l);
    l->hello_now = true;                    /* HELLO on the first poll */
}

bool mxl_link_send(mxl_link_t *l, uint8_t type, uint8_t chan,
                   const uint8_t *payload, uint8_t len)
{
    if (l->state != MXL_UP || !sequenced(type) || l->q_count >= MXL_WINDOW
        || !length_ok(type, len))
        return false;
    mxl_frame_t *f = &l->q[seq_add(l->q_base, l->q_count) % (MXL_WINDOW + 1)];
    f->type = type;
    f->chan = chan & 15;
    f->ns = seq_add(l->q_base, l->q_count);
    f->nr = 0;
    f->len = len;
    memcpy(f->payload, payload, len);
    l->q_count++;
    return true;
}

uint16_t mxl_link_credit(const mxl_link_t *l, uint8_t chan)
{
    chan &= 15;
    int16_t room = (int16_t)(l->tx_limit[chan] - l->tx_count[chan]);
    return room > 0 ? (uint16_t)room : 0;
}

size_t mxl_link_send_data(mxl_link_t *l, uint8_t chan, const uint8_t *p, size_t n)
{
    size_t room = mxl_link_credit(l, chan);
    if (n > room) n = room;
    if (n > MXL_MAX_PAYLOAD) n = MXL_MAX_PAYLOAD;
    if (!n || !mxl_link_send(l, MXL_DATA, chan, p, (uint8_t)n)) return 0;
    l->tx_count[chan & 15] += (uint16_t)n;
    return n;
}

static inline uint16_t rx_limit(const mxl_link_t *l, int c)
{
    return (uint16_t)(l->rx_count[c] + l->rx_room[c]);
}

void mxl_link_set_rx_room(mxl_link_t *l, uint8_t chan, uint16_t room)
{
    chan &= 15;
    l->rx_room[chan] = room;
    l->rx_active |= 1u << chan;
    if ((int16_t)(rx_limit(l, chan) - l->rx_advertised[chan]) >= (int32_t)l->credit_step)
        l->credit_pending |= 1u << chan;
}

/* nr acknowledges everything before it.  An ACK for frames sent before a
 * go-back is ignored; they are simply sent again. */
static void pop_acked(mxl_link_t *l, uint32_t now, uint8_t nr)
{
    unsigned n = (nr - l->q_base) & (MXL_SEQ_MOD - 1);
    if (n == 0 || n > l->q_sent) return;    /* nothing new, or nonsense */
    l->q_base = nr;
    l->q_count -= n;
    l->q_sent -= n;
    l->retries = 0;
    l->t_sent = now;
}

static void note_ack_needed(mxl_link_t *l, uint32_t now)
{
    if (!l->ack_pending) {
        l->ack_pending = true;
        l->ack_due = now + ACK_DELAY_US;
    }
    if (++l->rx_unacked >= ACK_BATCH) l->ack_due = now;
}

static void handle_hello(mxl_link_t *l, uint32_t now, const mxl_frame_t *f)
{
    if (f->payload[0] != MXL_PROTO_VERSION) return;
    uint32_t sess = f->payload[1] | f->payload[2] << 8 | f->payload[3] << 16
                    | (uint32_t)f->payload[4] << 24;
    l->hello_ack_pending = true;
    l->hello_ack_session = sess;
    /* The same session again means our HELLO_ACK was lost: answer it, but
     * keep what has been sent since.  Anything the peer dropped while it
     * waited is recovered by retransmission. */
    if (l->state == MXL_UP && sess == l->peer_session) return;
    l->peer_session = sess;
    go_up(l, now);
}

void mxl_link_rx(mxl_link_t *l, uint32_t now, const mxl_frame_t *f)
{
    l->stats.frames_rx++;
    l->t_last_rx = now;

    if (f->type == MXL_HELLO) { handle_hello(l, now, f); return; }
    if (f->type == MXL_HELLO_ACK) {
        uint32_t sess = f->payload[1] | f->payload[2] << 8 | f->payload[3] << 16
                        | (uint32_t)f->payload[4] << 24;
        if (l->state == MXL_DOWN && sess == l->session
            && f->payload[0] == MXL_PROTO_VERSION)
            go_up(l, now);
        return;
    }
    if (l->state != MXL_UP) return;

    pop_acked(l, now, f->nr);

    switch (f->type) {
    case MXL_ACK:
        break;
    case MXL_REJ:
        l->stats.rejs_rcvd++;
        if (l->q_sent) { l->q_sent = 0; l->stats.retransmissions++; }
        break;
    case MXL_CREDIT: {
        uint16_t lim = f->payload[0] | f->payload[1] << 8;
        if ((int16_t)(lim - l->tx_limit[f->chan]) > 0) l->tx_limit[f->chan] = lim;
        break;
    }
    case MXL_STATUS: {              /* channel mask, then a limit per set bit */
        uint16_t mask = f->payload[0] | f->payload[1] << 8;
        if (f->len != 2 + 2 * popcount16(mask)) break;
        const uint8_t *p = f->payload + 2;
        for (int c = 0; c < MXL_NCHAN; c++) {
            if (!(mask & (1u << c))) continue;
            uint16_t lim = p[0] | p[1] << 8;
            p += 2;
            if ((int16_t)(lim - l->tx_limit[c]) > 0) l->tx_limit[c] = lim;
        }
        break;
    }
    default:                        /* sequenced */
        if (f->ns == l->rx_expect) {
            l->rx_expect = seq_add(l->rx_expect, 1);
            l->rej_sent = false;
            note_ack_needed(l, now);
            if (f->type == MXL_DATA) {  /* keeps the limit unchanged until the app reports room */
                l->rx_count[f->chan] += f->len;
                l->rx_room[f->chan] = l->rx_room[f->chan] > f->len ? l->rx_room[f->chan] - f->len : 0;
            }
            if (l->ops.deliver) l->ops.deliver(l->ctx, f);
        } else if (((l->rx_expect - f->ns) & (MXL_SEQ_MOD - 1)) <= MXL_WINDOW + 1) {
            /* duplicate of something already accepted: our ACK was lost */
            l->ack_pending = true;
            l->ack_due = now;
        } else if (!l->rej_sent) {
            l->rej_sent = l->rej_pending = true;
        }
        break;
    }
}

static void fill(mxl_frame_t *o, uint8_t type, uint8_t chan, uint8_t ns, uint8_t nr)
{
    o->type = type; o->chan = chan; o->ns = ns; o->nr = nr; o->len = 0;
}

static void put_hello(mxl_frame_t *o, uint32_t session)
{
    o->len = HELLO_LEN;
    o->payload[0] = MXL_PROTO_VERSION;
    o->payload[1] = (uint8_t)session;
    o->payload[2] = (uint8_t)(session >> 8);
    o->payload[3] = (uint8_t)(session >> 16);
    o->payload[4] = (uint8_t)(session >> 24);
    o->payload[5] = MXL_MAX_PAYLOAD;
    o->payload[6] = MXL_WINDOW;
    o->payload[7] = MXL_SERIAL_CHANS;
    o->payload[8] = 0x01;           /* baud capabilities: 1 Mbaud */
}

bool mxl_link_next_tx(mxl_link_t *l, uint32_t now, mxl_frame_t *o)
{
    bool sent = false;

    if (l->hello_ack_pending) {
        l->hello_ack_pending = false;
        fill(o, MXL_HELLO_ACK, 0, 0, 0);
        put_hello(o, l->hello_ack_session);
        sent = true;
        goto done;
    }
    if (l->state == MXL_DOWN) {
        if (!l->hello_now && !elapsed(now, l->t_hello, HELLO_US)) return false;
        l->hello_now = false;
        l->t_hello = now;
        fill(o, MXL_HELLO, 0, 0, 0);
        put_hello(o, l->session);
        sent = true;
        goto done;
    }

    /* link supervision */
    if (elapsed(now, l->t_last_rx, DEAD_US)) { go_down(l); return false; }
    if (l->q_sent && elapsed(now, l->t_sent, RETRANSMIT_US)) {
        if (++l->retries > RETRY_LIMIT) { go_down(l); return false; }
        l->q_sent = 0;
        l->stats.retransmissions++;
    }

    if (l->rej_pending) {
        l->rej_pending = false;
        fill(o, MXL_REJ, 0, 0, l->rx_expect);
        l->stats.rejs_sent++;
        l->ack_pending = false;
        l->rx_unacked = 0;
        sent = true;
        goto done;
    }
    if (l->credit_pending) {
        for (int c = 0; c < MXL_NCHAN; c++) {
            if (!(l->credit_pending & (1u << c))) continue;
            l->credit_pending &= ~(1u << c);
            uint16_t lim = rx_limit(l, c);
            l->rx_advertised[c] = lim;
            fill(o, MXL_CREDIT, (uint8_t)c, 0, l->rx_expect);
            o->len = 2;
            o->payload[0] = (uint8_t)lim;
            o->payload[1] = (uint8_t)(lim >> 8);
            l->ack_pending = false;
            l->rx_unacked = 0;
            sent = true;
            goto done;
        }
    }
    /* STATUS every KEEPALIVE_US even under traffic: it is the only repeat of
     * the credit limits, so a lost CREDIT must not wait for an idle moment */
    if (elapsed(now, l->t_status, KEEPALIVE_US)) {
        l->t_status = now;
        fill(o, MXL_STATUS, 0, 0, l->rx_expect);
        o->payload[0] = (uint8_t)l->rx_active;
        o->payload[1] = (uint8_t)(l->rx_active >> 8);
        o->len = 2;
        for (int c = 0; c < MXL_NCHAN; c++) {
            if (!(l->rx_active & (1u << c))) continue;
            uint16_t lim = rx_limit(l, c);
            l->rx_advertised[c] = lim;
            l->credit_pending &= ~(1u << c);
            o->payload[o->len++] = (uint8_t)lim;
            o->payload[o->len++] = (uint8_t)(lim >> 8);
        }
        l->ack_pending = false;
        l->rx_unacked = 0;
        sent = true;
        goto done;
    }
    if (l->q_sent < l->q_count) {
        *o = l->q[seq_add(l->q_base, l->q_sent) % (MXL_WINDOW + 1)];
        o->nr = l->rx_expect;
        if (l->q_sent == 0) l->t_sent = now;
        l->q_sent++;
        l->ack_pending = false;
        l->rx_unacked = 0;
        sent = true;
        goto done;
    }
    if (l->ack_pending && elapsed(now, l->ack_due, 0)) {
        fill(o, MXL_ACK, 0, 0, l->rx_expect);
        l->ack_pending = false;
        l->rx_unacked = 0;
        sent = true;
        goto done;
    }
done:
    if (sent) { l->t_last_tx = now; l->stats.frames_tx++; }
    return sent;
}
