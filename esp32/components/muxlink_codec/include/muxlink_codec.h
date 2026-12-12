/* muxlink_codec.h - MuxLink framing, retransmission and credit flow control.
 *
 * Portable C with no ESP-IDF calls (doc/MUXLINK_DESIGN.md sections 3 and 5.1).
 * The same source runs on the ESP32-S3, in host unit tests and in the
 * simulation lanes that check the FPGA's RTL against it.
 *
 * Time is a free-running 32-bit microsecond count supplied by the caller;
 * wrap-around is handled.  Nothing here blocks or allocates.
 */
#ifndef MUXLINK_CODEC_H
#define MUXLINK_CODEC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define MXL_FLAG        0x7E
#define MXL_ESC         0x7D
#define MXL_MAX_PAYLOAD 64
#define MXL_WINDOW      7           /* sequenced frames in flight */
#define MXL_SEQ_MOD     16
#define MXL_NCHAN       16
/* Worst case encoded size: flags, then every body byte stuffed. */
#define MXL_MAX_WIRE    (2 + 2 * (2 + MXL_MAX_PAYLOAD + 2))

enum {
    MXL_DATA = 0x0, MXL_MODEM = 0x1, MXL_LINE = 0x2, MXL_GPIO = 0x3,
    MXL_ACK = 0x8, MXL_REJ = 0x9, MXL_CREDIT = 0xA, MXL_STATUS = 0xB,
    MXL_HELLO = 0xC, MXL_HELLO_ACK = 0xD,
};

#define MXL_PROTO_VERSION 1
#define MXL_SERIAL_CHANS  4         /* advertised in HELLO */

typedef struct {
    uint8_t type;                   /* MXL_* */
    uint8_t chan;                   /* 0..15 */
    uint8_t ns, nr;                 /* 0..15 */
    uint8_t len;                    /* payload bytes */
    uint8_t payload[MXL_MAX_PAYLOAD];
} mxl_frame_t;

/* ---- CRC and framing ------------------------------------------------- */

/* CRC-16/X-25: init 0xFFFF, reflected 0x1021, final XOR 0xFFFF. */
uint16_t mxl_crc16(const uint8_t *p, size_t n);

/* Encode f between flags with byte stuffing.  Returns the byte count, or 0
 * if cap is too small or f is malformed. */
size_t mxl_encode(const mxl_frame_t *f, uint8_t *out, size_t cap);

typedef struct {
    uint8_t buf[2 + MXL_MAX_PAYLOAD + 2];
    uint8_t n;
    bool    esc, bad, active;
    uint32_t crc_errors;            /* frames dropped for CRC, length or type */
} mxl_deframer_t;

void mxl_deframer_init(mxl_deframer_t *d);
/* Feed one received byte.  Returns true when *out holds a good frame. */
bool mxl_deframer_feed(mxl_deframer_t *d, uint8_t b, mxl_frame_t *out);

/* ---- Link: ARQ, handshake, credit ------------------------------------ */

typedef struct {
    void (*deliver)(void *ctx, const mxl_frame_t *f); /* in order, exactly once */
    /* Called each time the link is (re)established, including a reset forced
     * by the peer while up, which has no link_down before it.  Resend MODEM,
     * LINE and GPIO state from here. */
    void (*link_up)(void *ctx);
    void (*link_down)(void *ctx);
} mxl_ops_t;

typedef enum { MXL_DOWN = 0, MXL_UP = 1 } mxl_state_t;

typedef struct {
    uint32_t retransmissions;       /* go-back-N restarts */
    uint32_t rejs_sent, rejs_rcvd;
    uint32_t frames_tx, frames_rx;
    uint32_t lost_on_reset;         /* sequenced frames discarded by a reset */
    uint32_t resets;                /* times the link came up */
} mxl_stats_t;

typedef struct {
    mxl_ops_t ops;
    void *ctx;
    uint32_t credit_step;           /* bytes of limit advance that trigger CREDIT */

    mxl_state_t state;
    uint32_t session, peer_session;
    uint32_t seed;

    /* transmit side: ring of unacknowledged-or-unsent sequenced frames */
    mxl_frame_t q[MXL_WINDOW + 1];
    uint8_t q_base;                 /* NS of the oldest unacknowledged frame */
    uint8_t q_count;                /* frames held (sent or not) */
    uint8_t q_sent;                 /* how many of them are on the wire */
    uint8_t retries;
    uint32_t t_sent;                /* when the oldest was last transmitted */

    /* receive side */
    uint8_t rx_expect;              /* next NS accepted */
    uint8_t rx_unacked;             /* accepted frames not yet acknowledged */
    bool rej_sent, rej_pending, ack_pending, hello_ack_pending, hello_now;
    uint32_t ack_due;
    uint32_t hello_ack_session;

    uint32_t t_last_rx, t_last_tx, t_hello;

    /* credit, per channel; byte counts, 16-bit wrapping, restarting at zero
     * every time the link comes up.  Receive limit = rx_count + rx_room. */
    uint16_t tx_count[MXL_NCHAN], tx_limit[MXL_NCHAN];
    uint16_t rx_count[MXL_NCHAN], rx_room[MXL_NCHAN], rx_advertised[MXL_NCHAN];
    uint16_t rx_active;             /* channels using credit: bit per channel */
    uint16_t credit_pending;        /* bit per channel */
    uint32_t t_status;

    mxl_stats_t stats;
} mxl_link_t;

/* seed makes the session id differ between power-ups: it must not repeat
 * from one start to the next (use a hardware random number, or a counter
 * sampled at an asynchronous event). */
void mxl_link_init(mxl_link_t *l, const mxl_ops_t *ops, void *ctx,
                   uint32_t seed, uint32_t credit_step);

static inline bool mxl_link_up(const mxl_link_t *l) { return l->state == MXL_UP; }

/* Queue one sequenced frame (DATA excluded: use mxl_link_send_data, which
 * accounts credit).  Returns false if the link is down or the window is full. */
bool mxl_link_send(mxl_link_t *l, uint8_t type, uint8_t chan,
                   const uint8_t *payload, uint8_t len);

/* Queue up to n bytes of stream data for chan, limited by the 64-byte frame
 * size, the peer's credit and the window.  Returns the bytes accepted. */
size_t mxl_link_send_data(mxl_link_t *l, uint8_t chan, const uint8_t *p, size_t n);

/* Bytes the peer will currently accept on chan. */
uint16_t mxl_link_credit(const mxl_link_t *l, uint8_t chan);

/* Report the free space in chan's receive FIFO.  Call it whenever the FIFO
 * drains; the codec subtracts delivered DATA itself, so a late call only
 * delays credit, never overstates it.  A CREDIT frame goes out when the limit
 * has advanced credit_step past what the peer was last told, and every
 * STATUS repeats the limits of all channels that have reported room. */
void mxl_link_set_rx_room(mxl_link_t *l, uint8_t chan, uint16_t room);

/* A frame from the deframer. */
void mxl_link_rx(mxl_link_t *l, uint32_t now_us, const mxl_frame_t *f);

/* Ask for the next frame to put on the wire.  Returns true and fills *out if
 * one is due at now_us, false if the transmitter should stay idle.  Call
 * whenever the transmitter is free, and at least every 500 us. */
bool mxl_link_next_tx(mxl_link_t *l, uint32_t now_us, mxl_frame_t *out);

#endif
