// serial_route.v -- which serial port is where
//
// The machine has two serial ports, each with an ACIA of its own that stays
// with it: the user port (pins of the USER connector) and the HPS port (the
// UART of the MiSTer's Linux).  user_at_82 says which of the two the Z80 finds at
// $82/$83; the other one is at $84/$85.  The chip selects are exchanged in
// MicrocomputerZ80CPM; this module does the rest: the SSP monitor (ssp_top)
// always sits in the line of the port at $82, between its pins and its ACIA.
//
// RTS and CTS are active low.  flow is the OSD's Flow Control.
//  - The user port's RTS and CTS pins are in use only with flow on (MrZ80.sv
//    releases RTS otherwise), and never while the ESP link has them.
//  - The HPS port's RTS is always driven: that ACIA has a small buffer, and
//    Linux waits when told to (stty crtscts).  Its CTS counts with flow on, but
//    not while hps_dsr_n (Linux's DTR) says that no program has the port open:
//    what is sent then is lost, and nobody waits for it.
//  - While the monitor reads the line at $82 (ser_own), that port's RTS stays on,
//    whatever its ACIA still holds.
// Combinational; the UARTs synchronise their inputs.

`default_nettype none
module serial_route (
    input  wire user_at_82,
    input  wire flow,
    input  wire cts_enable,     // low for a moment after a reset: CTS is ignored
    input  wire esp_link,

    // pins
    input  wire user_rxd,
    output wire user_txd,
    output wire user_rts_n,
    input  wire user_cts_n,
    input  wire hps_rxd,
    output wire hps_txd,
    output wire hps_rts_n,
    input  wire hps_cts_n,
    input  wire hps_dsr_n,

    // ACIAs
    output wire user_acia_rxd,
    input  wire user_acia_txd,
    input  wire user_acia_rts_n,
    output wire user_acia_cts_n,
    output wire hps_acia_rxd,
    input  wire hps_acia_txd,
    input  wire hps_acia_rts_n,
    output wire hps_acia_cts_n,

    // SSP monitor
    output wire mon_rxd,        // the pins of the port at $82
    input  wire mon_txd,
    input  wire z80_rxd,        // its ACIA
    output wire z80_txd,
    input  wire ser_own
);
    assign mon_rxd       = user_at_82 ? user_rxd      : hps_rxd;
    assign z80_txd       = user_at_82 ? user_acia_txd : hps_acia_txd;

    assign user_acia_rxd = user_at_82 ? z80_rxd : user_rxd;
    assign hps_acia_rxd  = user_at_82 ? hps_rxd : z80_rxd;
    assign user_txd      = user_at_82 ? mon_txd : user_acia_txd;
    assign hps_txd       = user_at_82 ? hps_acia_txd : mon_txd;

    assign user_rts_n    = user_acia_rts_n & ~(ser_own & user_at_82);
    assign hps_rts_n     = hps_acia_rts_n & ~(ser_own & ~user_at_82);

    assign user_acia_cts_n = flow & cts_enable & ~esp_link  & user_cts_n;
    assign hps_acia_cts_n  = flow & cts_enable & ~hps_dsr_n & hps_cts_n;
endmodule
`default_nettype wire
