//============================================================================
//  Grant�s multi computer
// 
//  Port to MiSTer.
//
//  Based on Grant�s multi computer
//  http://searle.hostei.com/grant/
//  http://searle.hostei.com/grant/Multicomp/index.html
//	 and WiSo's collector blog (MiST port)
//	 https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-1/
//	 https://ws0.org/building-your-own-custom-computer-with-the-mist-fpga-board-part-2/
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//============================================================================

module emu
(
	//Master input clock
	input         CLK_50M,

	//Async reset from top-level module.
	//Can be used as initial reset.
	input         RESET,

	//Must be passed to hps_io module
	inout  [48:0] HPS_BUS,

	//Base video clock. Usually equals to CLK_SYS.
	output        CLK_VIDEO,

	//Multiple resolutions are supported using different CE_PIXEL rates.
	//Must be based on CLK_VIDEO
	output        CE_PIXEL,

	//Video aspect ratio for HDMI. Most retro systems have ratio 4:3.
	//if VIDEO_ARX[12] or VIDEO_ARY[12] is set then [11:0] contains scaled size instead of aspect ratio.
	output [12:0] VIDEO_ARX,
	output [12:0] VIDEO_ARY,

	output  [7:0] VGA_R,
	output  [7:0] VGA_G,
	output  [7:0] VGA_B,
	output        VGA_HS,
	output        VGA_VS,
	output        VGA_DE,    // = ~(VBlank | HBlank)
	output        VGA_F1,
	output [1:0]  VGA_SL,
	output        VGA_SCALER, // Force VGA scaler
	output        VGA_DISABLE, // analog out is off

	input  [11:0] HDMI_WIDTH,
	input  [11:0] HDMI_HEIGHT,
	output        HDMI_FREEZE,
	output        HDMI_BLACKOUT,

`ifdef MISTER_FB
	// Use framebuffer in DDRAM
	// FB_FORMAT:
	//    [2:0] : 011=8bpp(palette) 100=16bpp 101=24bpp 110=32bpp
	//    [3]   : 0=16bits 565 1=16bits 1555
	//    [4]   : 0=RGB  1=BGR (for 16/24/32 modes)
	//
	// FB_STRIDE either 0 (rounded to 256 bytes) or multiple of pixel size (in bytes)
	output        FB_EN,
	output  [4:0] FB_FORMAT,
	output [11:0] FB_WIDTH,
	output [11:0] FB_HEIGHT,
	output [31:0] FB_BASE,
	output [13:0] FB_STRIDE,
	input         FB_VBL,
	input         FB_LL,
	output        FB_FORCE_BLANK,

`ifdef MISTER_FB_PALETTE
	// Palette control for 8bit modes.
	// Ignored for other video modes.
	output        FB_PAL_CLK,
	output  [7:0] FB_PAL_ADDR,
	output [23:0] FB_PAL_DOUT,
	input  [23:0] FB_PAL_DIN,
	output        FB_PAL_WR,
`endif
`endif

	output        LED_USER,  // 1 - ON, 0 - OFF.

	// b[1]: 0 - LED status is system status OR'd with b[0]
	//       1 - LED status is controled solely by b[0]
	// hint: supply 2'b00 to let the system control the LED.
	output  [1:0] LED_POWER,
	output  [1:0] LED_DISK,

	// I/O board button press simulation (active high)
	// b[1]: user button
	// b[0]: osd button
	output  [1:0] BUTTONS,

	input         CLK_AUDIO, // 24.576 MHz
	output [15:0] AUDIO_L,
	output [15:0] AUDIO_R,
	output        AUDIO_S,   // 1 - signed audio samples, 0 - unsigned
	output  [1:0] AUDIO_MIX, // 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

	//ADC
	inout   [3:0] ADC_BUS,

	//SD-SPI
	output        SD_SCK,
	output        SD_MOSI,
	input         SD_MISO,
	output        SD_CS,
	input         SD_CD,

	//High latency DDR3 RAM interface
	//Use for non-critical time purposes
	output        DDRAM_CLK,
	input         DDRAM_BUSY,
	output  [7:0] DDRAM_BURSTCNT,
	output [28:0] DDRAM_ADDR,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output        DDRAM_RD,
	output [63:0] DDRAM_DIN,
	output  [7:0] DDRAM_BE,
	output        DDRAM_WE,

	//SDRAM interface with lower latency
	output        SDRAM_CLK,
	output        SDRAM_CKE,
	output [12:0] SDRAM_A,
	output  [1:0] SDRAM_BA,
	inout  [15:0] SDRAM_DQ,
	output        SDRAM_DQML,
	output        SDRAM_DQMH,
	output        SDRAM_nCS,
	output        SDRAM_nCAS,
	output        SDRAM_nRAS,
	output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
	//Secondary SDRAM
	//Set all output SDRAM_* signals to Z ASAP if SDRAM2_EN is 0
	input         SDRAM2_EN,
	output        SDRAM2_CLK,
	output [12:0] SDRAM2_A,
	output  [1:0] SDRAM2_BA,
	inout  [15:0] SDRAM2_DQ,
	output        SDRAM2_nCS,
	output        SDRAM2_nCAS,
	output        SDRAM2_nRAS,
	output        SDRAM2_nWE,
`endif

	input         UART_CTS,
	output        UART_RTS,
	input         UART_RXD,
	output        UART_TXD,
	output        UART_DTR,
	input         UART_DSR,

	// Open-drain User port.
	// 0 - D+/RX
	// 1 - D-/TX
	// 2..6 - USR2..USR6
	// Set USER_OUT to 1 to read from USER_IN.
	input   [6:0] USER_IN,
	output  [6:0] USER_OUT,

	input         OSD_STATUS
);


// User Port - extra USB 3.1A style connector on MiSTer
//
// USB	P7	Name PIN	Mister	emu wire     USB 3.0 signal
// 1	+5V	+5V					VBUS  (Red)
// 2	2	TX	SDA	AH9	USER_IO[1]	D-    (White)
// 3	1	RX	SCL	AG11	USER_IO[0]	D+    (Green)
// 4	GND	GND					GND   (Black)
// 5	8	DSR	IO10	AF15	USER_IO[5]	RX-   (Blue)
// 6	7	DTR	IO11	AG16	USER_IO[4]	RX+   (Yellow)
// 7	6	CTS	IO12	AH11	USER_IO[3]	GND_DRAIN?
// 8	5	RTS	IO13	AH12	USER_IO[2]	TX-   (Purple)
// 9	10	IO6	IO8	AF17	USER_IO[6]	TX+   (Orange)

//   Note: USB3 TX+/TX-/RX+/RX- from the perspective of the A connector;
//   the B connector has the TX/RX reversed.  The pins marked on the USB3
//   breakout board is from the perspective of the B connector signals.
   
// FT232 USB to serial cable
//          sig     usb io connector
// Red	 	5V
// Black 	GND		GND
// White	RXD		2
// Green	TXD		3
// Yellow	RTS		7
// Blue		CTS		8

// Define meaningful names for USER_IO signals
// Input pins (USER_IN)
wire user_rx      = USER_IN[0];    // Serial RX from USER_IO port
wire user_cts     = USER_IN[3];    // CTS from USER_IO port 
// USER_IN[1] unused
// USER_IN[2] unused
wire user_sw_sr   = USER_IN[4];    // shift-register data in (future front panel)
// USER_IN[5:6] unused

// Output pins (USER_OUT) 
// Active high enables for input pins
wire user_rx_en   = USER_OUT[0];    // Enable RX input
wire user_tx      = USER_OUT[1];    // Serial TX to USER_IO port
wire user_rts     = USER_OUT[2];    // RTS to USER_IO port
wire user_cts_en  = USER_OUT[3];    // Enable CTS input
// USER_OUT[4] unused (spare, stays high-Z)
wire user_clk_500k = USER_OUT[5];   // 500 kHz clock out (front panel)
wire user_fpLED_serial = USER_OUT[6]; // front panel LED string

assign ADC_BUS  = 'Z;
//assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;

// ===========================================================================
// 128 MB SDRAM (XSDS dual-AS4C32M16SB) controller instance.
//
// Uses the CoCo3 core's sdram_32r8w controller (Components/SDRAM/sdram2.sv),
// which is written for exactly this dual-AS4C32M16SB board and correctly
// handles byte-write masking (the bug that defeated the earlier
// sdram_simple / N64-derived controllers). It runs at ~112 MHz (clk_ram),
// whereas the Z-80 CPM core's SDRAM client FSM runs at 50 MHz (clk_sys),
// so an explicit clock-domain crossing is performed below.
//
// Upstream (50 MHz, clk_sys) interface from the CPM core:
//   sdram_addr_mux[26:0]  full 27-bit byte address (128 MB). bit 26 = device
//                         select, bits [25:1] = per-device word address,
//                         bit 0 = byte within the 16-bit word.
//   sdram_din_mux[7:0]    write data
//   sdram_we_mux          write strobe (held until ready)
//   sdram_rd_mux          read strobe  (held until ready)
//   sdram_dout_mux[7:0]   read data back to CPM core
//   sdram_ready_mux       1-cycle (clk_sys) completion pulse to CPM core
//
// CDC scheme: the CPM FSM asserts we/rd and holds it stable until it sees
// ready. We synchronize that level into clk_ram, edge-detect it to make a
// single sdram_cpu_req to the controller, wait for the controller's
// sdram_cpu_ready, capture+byte-select the 16-bit dout, then pulse a
// completion flag that is synchronized back into clk_sys as
// sdram_ready_mux. Because the request level is held stable across the
// whole transaction, simple 2-FF synchronizers are sufficient.
// ===========================================================================

// ---- clk_ram (112 MHz) domain signals ----
wire        sdram_busy;
wire        sdram_cpu_ack;
wire        sdram_cpu_ready;     // controller: dout valid / accepted
wire [15:0] sdram_dout16;        // controller 16-bit read data

// SDRAM controller init, synchronized into clk_ram (driven further below,
// next to sdram_init_reset). Declared here because the controller instance
// uses it before that point.
reg  [1:0]  init_sync = 2'b11;   // asserted at power-up, like the controller's own startup
wire        sdram_init_ram = init_sync[1];

// Request level from the 50 MHz domain, synchronized into clk_ram.
reg  [1:0]  req_sync = 2'b00;    // 2-FF synchronizer for (we|rd)
reg         req_seen = 1'b0;     // edge-detect: previous synced request
wire        cpu_req_level = sdram_we_mux | sdram_rd_mux;

reg         ram_req  = 1'b0;     // level to controller (sdram_cpu_req)
reg         ram_rnw  = 1'b1;     // 1=read, 0=write  (sdram_cpu_rnw)
reg  [7:0]  ram_byte = 8'h00;    // captured read byte
reg         ram_done = 1'b0;     // completion level toggled in clk_ram
reg [31:0]  ram_line = 32'd0;    // the 4 bytes around it (burst of 2 words, addressed one first)
reg         ram_half2 = 1'b0;    // the other word of the line is on sdram_dout16

// Latch the address/data/direction at request time so they are stable for
// the controller. These come from the 50 MHz domain but are guaranteed
// stable for the whole held-request window, so they need no synchronizer.
// The controller takes the full 27-bit byte address (128 MB): bit 0 selects
// the byte within the 16-bit word, bit 26 selects the device, and bits
// [25:1] are the per-device word address. Pass it straight through.
reg  [26:0] ram_addr = 27'd0;
reg  [7:0]  ram_din  = 8'h00;

always @(posedge clk_ram) begin
	req_sync <= {req_sync[0], cpu_req_level};
	req_seen <= req_sync[1];

	// Rising edge of the held request -> latch the transaction and raise
	// ram_req. Hold ram_req until the controller acks (it may be busy with
	// refresh when the request arrives), then drop it. The controller's
	// STATE_IDLE only accepts a request while (req & !ack), and clears ack
	// when req falls, so this level handshake is correct.
	if (req_sync[1] & ~req_seen) begin
		ram_req  <= 1'b1;
		ram_rnw  <= ~sdram_we_mux;            // read when not a write
		ram_addr <= sdram_addr_mux[26:0];     // full 27-bit byte address (128 MB)
		ram_din  <= sdram_din_mux;
	end else if (sdram_cpu_ack) begin
		ram_req  <= 1'b0;                     // controller accepted it
	end

	// Controller signalled completion: capture the selected byte and flag
	// the 50 MHz side. addr bit 0 selects high/low byte of the 16-bit word.
	if (sdram_cpu_ready) begin
		ram_byte <= ram_addr[0] ? sdram_dout16[15:8] : sdram_dout16[7:0];
		ram_done <= ~ram_done;                // toggle completion level
	end

	// The second word of a read follows one clk_ram cycle later, more than a
	// clk_sys period before the completion is seen there.
	ram_half2 <= sdram_cpu_ready & ram_rnw;
	if ((sdram_cpu_ready & ram_rnw) | ram_half2) begin
		if (ram_addr[1] ^ ram_half2) ram_line[31:16] <= sdram_dout16;
		else                         ram_line[15:0]  <= sdram_dout16;
	end
end

// ---- back into clk_sys (50 MHz) ----
reg  [1:0]  done_sync = 2'b00;
reg         done_seen = 1'b0;
always @(posedge clk_sys) begin
	done_sync <= {done_sync[0], ram_done};
	done_seen <= done_sync[1];
end
// One clk_sys pulse when the completion level toggled.
assign sdram_ready_mux = (done_sync[1] ^ done_seen);
assign sdram_dout_mux  = ram_byte;

sdram_32r8w sdram_inst
(
	.init        (sdram_init_ram),
	.clk         (clk_ram),

	.SDRAM_DQ    (SDRAM_DQ),
	.SDRAM_A     (SDRAM_A),
	.SDRAM_DQML  (SDRAM_DQML),
	.SDRAM_DQMH  (SDRAM_DQMH),
	.SDRAM_BA    (SDRAM_BA),
	.SDRAM_nCS   (SDRAM_nCS),
	.SDRAM_nWE   (SDRAM_nWE),
	.SDRAM_nRAS  (SDRAM_nRAS),
	.SDRAM_nCAS  (SDRAM_nCAS),
	.SDRAM_CKE   (SDRAM_CKE),
	.SDRAM_CLK   (SDRAM_CLK),

	.sdram_cpu_addr  (ram_addr),
	.sdram_dout      (sdram_dout16),
	.sdram_cpu_din   (ram_din),
	.sdram_cpu_req   (ram_req),
	.sdram_cpu_rnw   (ram_rnw),
	.sdram_cpu_ack   (sdram_cpu_ack),
	.sdram_cpu_ready (sdram_cpu_ready),

	// Video read port unused.
	.sdram_vid_addr  (27'd0),
	.sdram_vid_req   (1'b0),
	.sdram_vid_ack   (),
	.sdram_vid_ready (),

	.sdram_busy      (sdram_busy)
);

assign DDRAM_CLK = clk_sys;             // the rest of DDRAM_*: ddr3_port

//assign UART_RTS = UART_CTS;
assign UART_DTR = UART_DSR;

assign LED_POWER = 0;
assign BUTTONS = 0;

assign VIDEO_ARX = 16;
assign VIDEO_ARY = 9;
assign VGA_SL = 0;
assign VGA_F1 = 0;
assign VGA_SCALER = 1;

// Dual YM2149 PSG (I/O $50/$51, $68/$60) inside the CPM core: signed
// 16-bit stereo. Panning is done in the PSG mixers (OSD "PSG Stereo"), so
// the framework's own L/R mix stays off.
wire [15:0] psg_audio_l, psg_audio_r;
assign AUDIO_S = 1;
assign AUDIO_MIX = 0;

// The bell of the two video terminals is added to it (OSD "Terminal Bell").
wire z80_vt_bell, ssp_vt_bell, tek_bell;
vt_bell vt_bell
(
    .clk    (clk_sys),
    .enable (~status[6]),
    .ring   (z80_vt_bell | ssp_vt_bell | tek_bell),
    .in_l   (psg_audio_l),
    .in_r   (psg_audio_r),
    .out_l  (AUDIO_L),
    .out_r  (AUDIO_R)
);

`include "build_id.v"
parameter CONF_STR = {
	"MrZ80;;",
	// Four pages: the main page, P1, P2 and P3.  A page holds 15 lines and a line 28
	// characters ("Label:value" at most 27); a longer label is cut off.  An item
	// keeps its status bits and file index wherever it is placed.
	// File and mount items MUST be on the main page: older MiSTer releases do not
	// find a launcher's (.mgl) items elsewhere, and load the file as the first
	// item, the boot ROM.  sim/check_osd.py checks all of this.
	"FC1,BINROM,Boot Rom Image;",                     // index 1: boot ROM image -> SDRAM @ 0x000000 (or block RAM if OD set). No built-in ROM: CPU is held in reset until one is loaded
	"FC2,DSKRAM,8MB Disk Image;",                     // index 2: RAM-disk image (.DSK or .RAM) -> SDRAM, top 8 MB first
	                                                  // indices 3,4: reserved for larger RAM-disk images (SDRAM, DSK-style slots)
	"S,IMG,SD card image;",
	"FC5,FPP,Front Panel Profiles;",                // index 5: front-panel LED profiles -> FrontPanel_Subsystem (not SDRAM)
	"FC6,MRZ,SSP Monitor ROM;",                     // index 6: SSP monitor ROM image -> ssp_top MROM (128 KiB; never SDRAM, never resets the Z-80)
	"FC7,*,SSP Source File;",                       // index 7: any file -> SDRAM window for SSP Forth (resets nothing)
	"-;",
	"P1,SSP Monitor;",
	"P2,Settings;",
	"P3,Terminal;",
	"-;",
	"H0-,Load a Boot ROM to start;",                  // status_menumask[0]: hidden once a boot image is loaded
	"R0,Reset;",                                     // status[0]: OSD Reset (CPU reset only; keeps loaded image)

	"P1RL,Enter SSP Monitor;",                       // status[21]: trigger (closes the OSD): park the Z80 and enter the monitor, OM not needed
	"P1OO,SSP Console,Serial,Video;",                // status[24]: where "Enter SSP Monitor" puts the monitor console
	"P1-;",
	"P1OK,SSP Enable,Off,On;",                       // status[20]: SSP (System Support Processor) enable (osd_ok); Off = indistinguishable from absent
	"P1OM,Serial Escape,Off,On;",                    // status[22]: escape byte on the serial port at $82 enters the SSP monitor
	"P1OU,SSP Autoload,Off,On;",                     // status[30]: the SSP monitor loads block 0 of each new source file
	"P1-;",
	"P1TN,Reset SSP;",                               // status[23]: pulse -> ~1 ms RV core reset (host hatch)

	"P2OC,Serial at $82,HPS Port,User Port;",        // status[12]: which serial port answers at $82/$83; the other one is at $84/$85
	"P2O9B,Baud Rate,115200,38400,19200,9600,4800,2400;", // status[11:9]
	"P2OE,Flow Control,None,RTS/CTS;",               // status[14]
	"P2OR,ESP Link,Off,Loopback Test;",              // status[27]: MuxLink on USER_IO[2]/[3] (doc/MUXLINK_DESIGN.md); byte echo for the electrical test
	"P2-;",
	"P2OPQ,PSG Stereo,Mono,ABC,ACB;",                // status[26:25]: YM2149 pan: Mono / A-left B-centre C-right / A-left C-centre B-right
	"P2o23,Graphics Device,Auto,Bitmap,TMS9918A,Off;", // status[35:34]: Auto = the one turned on last is shown; Off = no picture, the Dazzler's neither: back to the terminal
	"P2-;",
	"P2OGJ,Panel Profile,Software,0,1,2,3,4,5,6,7;", // status[19:16]: 0=Z-80 selects (port $A7), 1..8 = force profile 0..7 on the fly
	"P2OST,Panel Lamps,Software,Snapshot,LED,Incandescent;", // status[29:28]: 0=Z-80 selects (port $A4 bits 3:2, LED at reset), 1..3 = force lamp model 0..2
	"P2-;",
	"P2o01,CPU Speed,25 MHz,16.7 MHz,10 MHz;",       // status[33:32]: acts at once; see cpu_speed
	"P2OD,Boot Load Target,SDRAM,Block RAM;",        // status[13]: 0=BIN->SDRAM (default), 1=BIN->block RAM (debug, manual load only; NOT valid with "FC" auto-load)

	"P3O1,Terminal Width,80,132;",                   // status[1]: video terminal ($80/$81); this page's items act when changed,
	"P3O23,Terminal Rows,25,24,27;",                 // status[3:2]   at ESC c and at a reset.  A new size clears the screen
	"P3O7,Title Line,On,Off;",                       // status[7]: at the top of the picture, for every page
	"P3O4,Terminal Type,PC ANSI,VT220;",             // status[4]
	"P3O5,Backspace Key,BS (08),DEL (7F);",          // status[5]: also for the SSP monitor's screen
	"P3O6,Terminal Bell,On,Off;",                    // status[6]: both screens; at once
	"P3-;",
	"P3o4,Tektronix Speed,Original,Full;",           // status[36]: of the 4014 (doc/TEK4014_DESIGN.md); at once
	"P3o56,Erase Flash,Tube,Explosion,Off;",         // status[38:37]: when its screen is erased; from the next one on
	// Not a line of the menu: the names in the MiSTer's "Define joystick buttons", for bits
	// 4 to 7 of joystick_N, and which buttons of a known gamepad they are at first.
	// "J", not "J1": that would take the keyboard for a joystick.
	"J,Button 1,Button 2,Button 3,Button 4;",
	"jn,A,B,X,Y;",
	"V,v",`BUILD_DATE
};

// Status Bit Map:
//             Upper                             Lower              
// 0         1         2         3          4         5         6   
// 01234567890123456789012345678901 23456789012345678901234567890123
// 0123456789ABCDEFGHIJKLMNOPQRSTUV 0123456789ABCDEFGHIJKLMNOPQRSTUV
// XXXXXXXX XXXXXX     (bit 0 = Reset via "R0"; bit 13 = Boot Load Target ("OD"); bit 14 = Flow Control; bit 15 unused, but may be set in
//                       a saved configuration from an earlier core: do not reuse it without a new default)
// bit 1 = Terminal Width ("O1"), bits 2-3 = Terminal Rows ("O23"): 0 = 25, 1 = 24, 2 = 27 (3 unused, treated as 25),
// bit 4 = Terminal Type ("O4"), bit 5 = Backspace Key ("O5"), bit 6 = Terminal Bell ("O6"): 0 = On,
// bit 7 = Title Line ("O7"): 0 = On
// bits 16-19 = Panel Profile ("OGJ"): 0 = Software, 1..8 = profile 0..7
// bit 20 = SSP Enable ("OK"), bit 21 = Enter SSP Monitor (trigger "RL"), bit 22 = Serial Escape ("OM"),
// bit 23 = Reset SSP (trigger "TN"), bit 24 = SSP Console Serial/Video ("OO")
// bits 25-26 = PSG Stereo ("OPQ"): 0 = Mono, 1 = ABC, 2 = ACB (3 unused, treated as Mono)
// bit 27 = ESP Link ("OR")
// bits 28-29 = Panel Lamps ("OST"): 0 = Software, 1 = Snapshot, 2 = LED, 3 = Incandescent
// bits 32-33 = CPU Speed ("o01"), bits 34-35 = Graphics Device ("o23"): 0 = Auto, 1 = Bitmap, 2 = TMS9918A, 3 = Off
// bit 36 = Tektronix Speed ("o4"): 0 = Original; bits 37-38 = Erase Flash ("o56"): 0 = Tube, 1 = Explosion, 2 = Off (3 unused, treated as Off)
   
//////////////////   HPS I/O   ///////////////////
wire  [1:0] buttons;
wire [127:0] status;

wire [10:0] ps2_key;    // decoded key event: toggle, pressed, extended, scan code
wire [24:0] ps2_mouse;  // toggle, dy, dx, their signs and the buttons (Components/TEK4014/tek_gin.vhd)

wire forced_scandoubler;

wire [31:0] sd_lba[1];
wire        sd_rd;
wire        sd_wr;
wire        sd_ack;
wire  [8:0] sd_buff_addr;
wire  [7:0] sd_buff_dout;
wire  [7:0] sd_buff_din[1];
wire        sd_buff_wr;
wire        img_mounted;
wire        boot_image_loaded;  // hides the OSD line "Load a Boot ROM to start"
wire        img_readonly;
wire [63:0] img_size;

// ARM -> FPGA download (OSD-loaded .BIN boot image / .DSK RAM-disk image).
// hps_io runs on clk_sys (the core's PLL clock), so every hps_io output
// (ioctl_*, status, buttons, the sd_* block interface, img_*) is already
// synchronous to the logic that consumes it. Running it from CLK_50M instead
// created an unsynchronised, untimed (async clock group) crossing into
// clk_sys that made the boot-source latch and the block-device buffer
// fit-dependent.
wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wait;

// Host time (BCD + toggle in bit 64) for the DS12887 RTC. Updated by the
// HPS at core load and once a minute; synchronised inside the RTC model.
wire [64:0] hps_rtc;

// Game controllers 1 and 2, for the Cromemco D+7A joystick ports $18-$1F.
wire [31:0] joystick_0, joystick_1;
wire [15:0] joystick_l_analog_0, joystick_l_analog_1;

hps_io #(
	.CONF_STR(CONF_STR)
	) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),

	.buttons(buttons),
	.status(status),
	.forced_scandoubler(forced_scandoubler),

	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),

	.sd_lba(sd_lba),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),

	.status_menumask({15'd0, boot_image_loaded}),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),

	.joystick_0(joystick_0),
	.joystick_1(joystick_1),
	.joystick_l_analog_0(joystick_l_analog_0),
	.joystick_l_analog_1(joystick_l_analog_1),

	.RTC(hps_rtc)
);

///////////////////////   CLOCKS   ///////////////////////////////
//
// SDRAM controller clock select.
//   - Default (this define commented out): clk_ram = outclk_1 ~112 MHz.
//   - Fallback (uncomment SDRAM_CLK_100): clk_ram = outclk_2 ~100 MHz, for
//     use if 112 MHz fails timing closure on the SDRAM paths. The CoCo3
//     sdram_32r8w controller runs correctly at either frequency (its
//     refresh interval constant is conservative at 100 MHz).
//
// EITHER WAY the PLL must be regenerated in MegaWizard so that the chosen
// output clock is actually emitted (the stock IP only emits outclk_0). The
// PLL's saved parameter set already describes outclk_1 = 112 MHz and a
// 100 MHz tap, so the multiply/divide is known-good. See REQUIREMENTS.md
// "SDRAM controller: CoCo3 sdram_32r8w port".
//
`define SDRAM_CLK_100
///////////////////////////////////////////////////////////////////
wire clk_sys, locked;
wire clk_ram;           // SDRAM controller clock (112 MHz, or 100 MHz fallback)
wire clk_ram_112;       // PLL outclk_1 ~112 MHz
wire clk_ram_100;       // PLL outclk_2 ~100 MHz (fallback)

`ifdef SDRAM_CLK_100
	// Fallback: 100 MHz from outclk_2. Regenerate the PLL with BOTH
	// outclk_1 (112) and outclk_2 (100), or set outclk_1 itself to 100 and
	// leave this define off. Here we route the dedicated 100 MHz tap.
	assign clk_ram = clk_ram_100;
	pll pll
	(
		.refclk(CLK_50M),
		.rst(0),
		.outclk_0(clk_sys),
		.outclk_1(clk_ram_112),
		.outclk_2(clk_ram_100),
		.locked(locked)
	);
`else
	// Default: 112 MHz from outclk_1. Only outclk_0 + outclk_1 are needed,
	// so the PLL can be regenerated with just two outputs.
	assign clk_ram     = clk_ram_112;
	assign clk_ram_100 = 1'b0;        // unused in this configuration
	pll pll
	(
		.refclk(CLK_50M),
		.rst(0),
		.outclk_0(clk_sys),
		.outclk_1(clk_ram_112),
		.locked(locked)
	);
`endif

/////////////////  RESET  /////////////////////////

// The framework RESET comes from another clock domain: synchronise it once
// and use only the synchronised copy below.
reg  [1:0] reset_s = 2'b11;
always @(posedge clk_sys) reset_s <= {reset_s[0], RESET};
wire       RESET_sync = reset_s[1];

// The SSP monitor's RESET SYSTEM (ssp_top.sys_rst_req, from CTRL.SYS_RST_REQ)
// starts this self-clearing stretch of 65536 clocks (about 1.3 ms).  It is
// deliberately NOT cleared by reset_sys (which it itself raises), so a
// one-clock request holds the whole core in reset for the full count; the SSP
// is reset by it too (ssp_top.rst_n = ~reset_sys), which drops the request, so it
// cannot re-fire.  Boot image, mounts and SDRAM contents survive (bin_loaded and
// sdram_init_reset are untouched).  A future front-panel RESET button ORs into
// the same request.
wire ssp_sys_rst_req;

reg ssp_sys_reset = 0;
reg [15:0] reset_counter = 0;

always @(posedge clk_sys) begin
    if(ssp_sys_rst_req) begin
        ssp_sys_reset <= 1;
        reset_counter <= 0;
    end else if(ssp_sys_reset) begin
        if(reset_counter < 16'hffff)
            reset_counter <= reset_counter + 1;
        else
            ssp_sys_reset <= 0;
    end
end

// ---- OSD-download boot-source latch and post-download auto-reset ----
//
// There is no built-in boot ROM. bin_loaded persists the "a boot image has
// been loaded" decision: it is set when a .BIN download finishes and stays set
// until a deliberate hard reset (rising edge of the
// framework RESET; the user button, buttons[1], only resets the CPU like OSD
// Reset). While bin_loaded is clear the CPU is held in reset (see
// `reset` below). The OSD Reset item (status[0]) and the post-download
// auto-reset only reset the CPU, so the loaded image is restarted rather
// than discarded; its bytes are still in SDRAM because the SDRAM controller
// is not re-initialized by them. After a hard reset the boot image must be
// selected again from the OSD ("Boot Rom Image").
//
// The clear is EDGE-triggered, and the download-complete set has priority,
// so a hard reset that is still held when a download completes cannot wipe
// the freshly set flag.
reg        bin_loaded = 1'b0;
assign     boot_image_loaded = bin_loaded;
reg        ioctl_download_d = 1'b0;
reg        hard_reset_d = 1'b0;
reg        dl_reset_stretch = 1'b0;
reg [15:0] dl_reset_counter = 16'd0;
wire       hard_reset_req = RESET_sync;   // NOT status[0]: OSD Reset restarts the loaded image
always @(posedge clk_sys) begin
    ioctl_download_d <= ioctl_download;
    hard_reset_d     <= hard_reset_req;

    if (ioctl_download_d & ~ioctl_download & dl_is_bin) begin
        // Falling edge of a .BIN download: latch boot-from-BIN.
        bin_loaded <= 1'b1;
    end else if (hard_reset_req & ~hard_reset_d) begin
        // Rising edge of a hard reset clears the boot-source latch; the CPU
        // is then held in reset until a boot image is loaded again.
        // OSD Reset (status[0]) does not.
        bin_loaded <= 1'b0;
    end

    // On the falling edge of ANY download, hold the CPU in reset for a
    // short stretch so it restarts cleanly into the new memory image.
    // The SSP's downloads are excluded: an SSP ROM mount (index 6) must not
    // touch the Z-80 (D-16; ssp_top runs its own monitor-only reset for it),
    // and an SSP source file (index 7) resets nothing at all.
    if (ioctl_download_d & ~ioctl_download & ~dl_is_mrom & ~dl_is_file) begin
        dl_reset_stretch <= 1'b1;
        dl_reset_counter <= 16'd0;
    end else if (dl_reset_stretch) begin
        if (dl_reset_counter < 16'hffff)
            dl_reset_counter <= dl_reset_counter + 1'b1;
        else
            dl_reset_stretch <= 1'b0;
    end
end

// CPU is held in reset during a download (other than the SSP's two), for
// the post-download stretch, and for as long as no boot image has been loaded
// (no built-in boot ROM). ~bin_loaded is deliberately NOT part of
// sdram_init_reset below, nor of reset_sys: the SSP (which has its own ROM)
// runs whether or not a Z-80 boot image has been loaded.
// (buttons[1], the user button, resets the CPU only, like OSD Reset.)
wire dl_guest  = ioctl_download & ~dl_is_mrom & ~dl_is_file;   // downloads that own the Z-80 side
wire reset_sys = RESET_sync | status[0] | buttons[1] | ssp_sys_reset
               | dl_guest | dl_reset_stretch;

// A menu launcher (.mgl) loads several files in a row.  Hold the Z-80 (not
// the SSP, hence not part of reset_sys) until the loading has been quiet for
// BOOT_HOLD_MS, so that it starts once, with everything in place.  Any other
// download, an image mount, or the OSD Reset the HPS asserts while it loads
// the remembered files extends a hold in progress; none of them starts one.
// The time must exceed the HPS's longest pause between two files, measured at
// 2.1 s (after the RAM disk image, when MrZ80.mgl boots RomWBW).
localparam BOOT_HOLD_MS = 3000;
wire boot_hold;
boot_hold #(.CLK_KHZ(50000), .HOLD_MS(BOOT_HOLD_MS)) boot_hold_i (
	.clk  (clk_sys),
	.arm  (dl_guest),
	.busy (ioctl_download | img_mounted | status[0]),
	.hold (boot_hold)
);

wire reset     = reset_sys | ~bin_loaded | boot_hold;

// The SDRAM controller must NOT be re-initialized during a download (that
// would wipe the bytes we are streaming in, and would stall the HPS forever
// waiting on ioctl_wait) or during the post-download CPU-reset stretch.
//
// In particular status[0] (OSD Reset) is deliberately NOT part of this
// term. The HPS holds status[0]=1 while it auto-loads "FC" config-string
// files at core start; if that kept the controller in its init state, the
// first download byte would never complete, ioctl_wait would stay asserted
// and the HPS would hang in its first transfer. The controller still
// initializes itself at configuration (power-up) and on a genuine hard
// RESET (core reload); OSD Reset, the user button and the SSP's system reset only
// reset the CPU.
wire sdram_init_reset = RESET_sync;

// Cross sdram_init_reset into clk_ram properly: first register the OR in
// clk_sys (so a glitch between its three sources can't reach clk_ram), then
// a 2-FF synchronizer in clk_ram. Every controller register therefore sees
// init change on the same clk_ram edge. Costs ~3-4 clk_ram cycles of latency
// on assertion/release, negligible against the controller's init sequence.
reg sdram_init_reset_r = 1'b1;
always @(posedge clk_sys) sdram_init_reset_r <= sdram_init_reset;
always @(posedge clk_ram) init_sync <= {init_sync[0], sdram_init_reset_r};

/////////////////  SDCARD  ////////////////////////
//
// Two independent SD-style storage devices, active at the same time:
//
//  * sd_controller (inside MicrocomputerZ80CPM, I/O ports $88-$8F) speaks
//    SPI and is wired ONLY to the physical SD socket pins below. It never
//    touches the HPS image interface.
//  * hps_blockdev (inside MicrocomputerZ80CPM, I/O ports $90-$97) has the
//    same register layout but no SPI/SD protocol: it moves 512-byte blocks
//    to/from the image file mounted from the OSD ("S,IMG" entry) through
//    the hps_io block interface (sd_lba/sd_rd/sd_wr/sd_ack/sd_buff_*).
//
// (This replaces the earlier image_card SPI-card emulation and the vsd_sel
// switch that routed the single sd_controller either to the socket or to
// the image.)

wire sdclk;
wire sdmosi;
wire sdmiso = SD_MISO;
wire sdss;

assign SD_CS   = sdss;
assign SD_SCK  = sdclk;
assign SD_MOSI = sdmosi;

// hps_blockdev <-> hps_io (the block interface carries one device: VDNUM=1)
wire [31:0] bd_lba;
wire  [7:0] bd_buff_din;
wire        bd_activity;     // block device busy / recent activity
assign sd_lba[0]      = bd_lba;
assign sd_buff_din[0] = bd_buff_din;

reg sd_act;

always @(posedge clk_sys) begin
	reg old_mosi, old_miso;
	integer timeout = 0;

	old_mosi <= sdmosi;
	old_miso <= sdmiso;

	sd_act <= 0;
	if(timeout < 1000000) begin
		timeout <= timeout + 1;
		sd_act <= 1;
	end

	if((old_mosi ^ sdmosi) || (old_miso ^ sdmiso)) timeout <= 0;
end

// LED_USER: activity of EITHER storage device: the SD-socket SPI lines
// (sd_act) OR the HPS block device (bd_activity).
reg [23:0] link_err_led = 0;   // MuxLink error stretch, driven below
assign LED_USER  = sd_act | bd_activity | (link_err_led != 0);
// Disk LED: lit by activity of either device (driveLED is the active-low
// sd_controller activity). LED_DISK[1]=1 -> LED follows bit 0 only.
assign LED_DISK  = {1'b1, (~driveLED) | bd_activity};

// Two serial ports, both always present: the HPS port (UART_*, the MiSTer's Linux) and
// the user port (USER_IO).  This says which of them the Z80 sees at $82/$83; the other
// one is at $84/$85.  The SSP monitor uses the one at $82 as well.
wire user_at_82 = status[12];            // 0 = HPS port, 1 = user port

// Flow control enable
wire flow_control_enable = status[14];    // 0 = No flow control, 1 = RTS/CTS enabled

// MuxLink (doc/MUXLINK_DESIGN.md): when on, USER_IO[2] (was RTS) is the
// link transmit line and USER_IO[3] (was CTS) the link receive line, and the
// user-port console runs without hardware flow control.
wire esp_link = status[27];
wire link_rxd = USER_IN[3];
wire link_txd;
wire link_err;

// Serial interface routing (rtl/serial_route.v, below): ssp_top sits between the
// port at $82 and its ACIA
wire serial_rx;      // RX of the port at $82, to ssp_top
wire serial_tx;      // TX of the port at $82: from ssp_top (monitor or Z80 passthrough)
wire z80_rx;         // RX of the ACIA at $82 (from ssp_top)
wire z80_tx;         // TX of the ACIA at $82
wire ser_own;        // the monitor reads the port at $82
wire user_acia_rx, user_acia_tx, user_acia_rts, user_acia_cts;   // the two ACIAs, each
wire hps_acia_rx, hps_acia_tx, hps_acia_rts, hps_acia_cts;       // fixed to its port
wire user_txd, user_rts_n;
wire fpLED_serial;   // Front-panel WS2812 line, routed to USER_OUT[6]

localparam INIT_TIMEOUT = 24'd50000; // 1ms at 50MHz clock
reg [23:0] init_counter = 0;
reg init_complete = 0;

always @(posedge clk_sys) begin
    if (reset) begin
        init_complete <= 0;
        init_counter <= 0;
    end
    else if (!init_complete) begin
        if (init_counter == INIT_TIMEOUT) begin
            init_complete <= 1;
        end
        else begin
            init_counter <= init_counter + 1;
        end
    end
end

serial_route serial_route
(
    .user_at_82      (user_at_82),
    .flow            (flow_control_enable),
    .cts_enable      (init_complete),
    .esp_link        (esp_link),
    .user_rxd        (user_rx),
    .user_txd        (user_txd),
    .user_rts_n      (user_rts_n),
    .user_cts_n      (user_cts),
    .hps_rxd         (UART_RXD),
    .hps_txd         (UART_TXD),
    .hps_rts_n       (UART_RTS),
    .hps_cts_n       (UART_CTS),
    .hps_dsr_n       (UART_DSR),       // Linux's DTR
    .user_acia_rxd   (user_acia_rx),
    .user_acia_txd   (user_acia_tx),
    .user_acia_rts_n (user_acia_rts),
    .user_acia_cts_n (user_acia_cts),
    .hps_acia_rxd    (hps_acia_rx),
    .hps_acia_txd    (hps_acia_tx),
    .hps_acia_rts_n  (hps_acia_rts),
    .hps_acia_cts_n  (hps_acia_cts),
    .mon_rxd         (serial_rx),
    .mon_txd         (serial_tx),
    .z80_rxd         (z80_rx),
    .z80_txd         (z80_tx),
    .ser_own         (ser_own)
);


// USER_IO port control - single assignment for all outputs.
// USER_OUT[6] carries the front-panel WS2812 single-wire serial line
//
// USER_OUT[5] is a 500 kHz square wave for future front-panel work:
// clk_sys/100, toggle every 50 cycles.  Note the framework's open-drain
// mechanics (sys/sys_top.v): writing 0 drives the pin low, writing 1
// releases it to high-Z.  The rising edge is formed by the FPGA's weak
// internal pull-up on USER_IO[*] (MrZ80.qsf), not by the fabric -- fine
// at 500 kHz into a light load; a stiff high side on the target board is
// still recommended.  Requires board DIP SW[1] OFF (SW[1] on routes
// HDMI_LRCLK to this pin instead).

reg [5:0] clk500k_div = 0;
always @(posedge clk_sys) begin
	if (reset) clk500k_div <= 0;
	else if (clk500k_div == 49) clk500k_div <= 0;
	else clk500k_div <= clk500k_div + 1;
end
wire clk_500k = clk500k_div == 49;   // one-cycle 500 kHz tick ...

reg clk_500k_q = 0;
always @(posedge clk_sys) begin
	if (reset)            clk_500k_q <= 0;
	else if (clk_500k)    clk_500k_q <= ~clk_500k_q;   // ... drives the output reg: 500 kHz out
end

// R50 front-panel switch interface (ssp/rtl/fp_capture.v, below).  FP_LIVE
// selects what USER_IO[5] carries: 0 (today, no panel board yet) = the
// free-running 500 kHz clock above, and the data pin is ignored (no board:
// no switch, no lever, monitor enabled); 1 = fp_capture's framed shift-clock
// bursts, and the board's debounced switches drive the panel engine, the
// bridge mirrors and the Z80 sense ports.  Flip it once the board's latch
// circuit has been checked against the framing in fp_capture.v (OQ-27).
// Either way the SSP can plug in a virtual board (R51: FP_VCTRL/FP_VFRAMEn,
// the monitor's PANEL command), scanned through the same path.
localparam FP_LIVE = 1'b0;
wire fp_sclk;

assign USER_OUT = {
    fpLED_serial,                                                      // [6] front-panel WS2812 data
    FP_LIVE ? fp_sclk : clk_500k_q,                                    // [5] panel shift clock / 500 kHz (open-drain: 0=low, 1=pull-up high)
    1'b1,                                                              // [4] unused (released)
    1'b1,                                                              // [3] CTS input / MuxLink receive (released)
    esp_link ? link_txd : user_rts_n | ~flow_control_enable,           // [2] RTS output / MuxLink transmit (open-drain, far end pulls up)
    user_txd,                                                          // [1] TX output
    1'b1                                                               // [0] RX input (released)
};

// MuxLink phase 1: echo received bytes for the electrical loopback test
// (esp32/linktest).  1 Mbaud = clk_sys/50.  A framing error or echo-FIFO
// overflow lights LED_USER for ~0.17 s.
mux_linktest #(.CLK_DIV(50)) mux_linktest (
	.clk   (clk_sys),
	.reset (RESET_sync | ~esp_link),   // independent of the Z-80: runs with no boot ROM loaded
	.rxd   (link_rxd),
	.txd   (link_txd),
	.err   (link_err)
);

always @(posedge clk_sys) begin
	if (~esp_link)              link_err_led <= 0;
	else if (link_err)          link_err_led <= 24'h800000;
	else if (link_err_led != 0) link_err_led <= link_err_led - 24'd1;
end

// Connect the read-only signals to the USER_OUT bits for monitoring
assign user_rx_en 	= USER_OUT[0];
assign user_tx 		= USER_OUT[1];
assign user_rts 	= USER_OUT[2];
assign user_cts_en 	= USER_OUT[3];
assign user_fpLED_serial = USER_OUT[6];

// USER_IN[4] (DTR, AG16): switch-shift-register data for the future
// front-panel input stage.  Synchronised here so consumers get a clean
// clk_sys-domain level; no consumer yet, so synthesis will prune the
// flops -- wire name and synchroniser are the interface contract.
reg [1:0] user_sw_sr_sync = 2'b11;
always @(posedge clk_sys) user_sw_sr_sync <= {user_sw_sr_sync[0], user_sw_sr};
wire user_sw_sr_in = user_sw_sr_sync[1];

// R50: the switch interface -- frames the 74HC165 chain on the user-port pair,
// rejects frames from an absent board, debounces every input and decodes the
// encoder.  One source for the panel engine (in ssp_top), the bridge mirrors
// and the Z80 sense ports $FB..$FF (in the CPM core).  Reset with the core
// (reset_sys): after a RESET SYSTEM the board is re-acquired from scratch, so
// a lever still held when the reset ends is the new baseline, never an edge.
wire        fp_present, fp_esc, fp_enc_commit, fp_enc_dbl;
wire [31:0] fp_sw;
wire [17:0] fp_fn;
wire [7:0]  fp_enc_cnt;
wire        fp_ven, fp_frame_tick, fp_frame_valid;   // R51 virtual board
wire [71:0] fp_vframe, fp_frame;
fp_capture #(.LIVE(FP_LIVE)) fp_capture
(
    .clk         (clk_sys),
    .rst_n       (~reset_sys),
    .sclk        (fp_sclk),
    .sdata       (user_sw_sr_in),
    .ven         (fp_ven),
    .vframe      (fp_vframe),
    .present     (fp_present),
    .sw          (fp_sw),
    .fn          (fp_fn),
    .esc         (fp_esc),
    .enc_cnt     (fp_enc_cnt),
    .enc_commit  (fp_enc_commit),
    .enc_dbl     (fp_enc_dbl),
    .last_frame  (fp_frame),
    .frame_tick  (fp_frame_tick),
    .frame_valid (fp_frame_valid)
);
   
///////////////////////////////////////////////////

assign CLK_VIDEO = clk_sys;

typedef enum {baud115200='b000, baud38400='b001, baud19200='b010, baud9600='b011, baud4800='b100, baud2400='b101} baud_rate_enum;
wire [2:0] baud_rate = status[11:9];

wire hblank, vblank;
wire hs, vs;
wire driveLED;

// Z-80 core SDRAM client bus (overridden by the OSD download path below).
wire [26:0] z80_sdram_addr;
wire [7:0]  z80_sdram_din;
wire        z80_sdram_we;
wire        z80_sdram_rd;

// Final SDRAM client signals routed into sdram_z80_inst.
wire [26:0] sdram_addr_mux;
wire [7:0]  sdram_din_mux;
wire        sdram_we_mux;
wire        sdram_rd_mux;
wire [7:0]  sdram_dout_mux;
wire        sdram_ready_mux;


// Add baud rate selection logic
reg [15:0] baud_increment;
always @(*) begin
    case(baud_rate)
        baud115200: baud_increment = 16'd2416;  // 115200
        baud38400:  baud_increment = 16'd805;   // 38400
        baud19200:  baud_increment = 16'd403;   // 19200
        baud9600:   baud_increment = 16'd201;   // 9600
        baud4800:   baud_increment = 16'd101;   // 4800
        baud2400:   baud_increment = 16'd50;    // 2400
        default:    baud_increment = 16'd2416;  // Default to 115200
    endcase
end

//////////////  OSD FILE DOWNLOAD -> SDRAM  ///////////////
//
// .BIN boot images and .DSK RAM-disk images selected in the OSD are
// streamed in by hps_io as a byte stream (ioctl_wr pulses, ioctl_addr =
// byte offset within the file). We write each byte into SDRAM through the
// SAME CPU-port CDC adapter used by the Z-80 client: during a download the
// CPU is held in reset (see RESET section), so the adapter is otherwise
// idle and there is no contention.
//
// Target physical address:
//   .BIN (index 1): physical 0x000000 + ioctl_addr   (boots at 0x0000)
//   .DSK/.RAM (index 2): physical base + ioctl_addr, where the first
//                   RAM-disk sits in the top 8 MB and each further image is
//                   placed 8 MB lower. The slot number is ioctl_index[15:8],
//                   above the extension index in bits 7:6 (0 for .DSK, 1 for
//                   .RAM, which must land in the same place); it is 0 for
//                   every load the HPS makes today, giving the top-8 MB
//                   base.

localparam [26:0] SDRAM_TOP      = 27'h8000000;          // 128 MB
localparam [26:0] DSK_IMAGE_SIZE = 27'h0800000;          //   8 MB

// ioctl_index from hps_io will be: 
//        ioctl_index[5:0] = index(explicit or auto)
//        ioctl_index[7:6] = extension index   

//
// File index map:
//   1       .BIN boot image               -> SDRAM @ 0 (or block RAM)
//   2,3,4   RAM-disk style images         -> SDRAM, top-of-memory slots
//           (2 = "FC2" DSK/RAM; 3 and 4 are RESERVED for the contemplated
//           larger RAM-disk work. They use the same slot-from-
//           ioctl_index[15:8] base as index 2, so they never touch the
//           boot image; that work must choose its own slot/base so it
//           does not collide with a DSK loaded at index 2, and will
//           probably need to revisit DSK_IMAGE_SIZE.)
//   5       front-panel profile file      -> FrontPanel_Subsystem; NEVER
//           written to SDRAM (the SDRAM download FSM below ignores it)
//   6       SSP monitor ROM image (.MRZ)  -> ssp_top MROM; NEVER SDRAM, and
//           the Z-80 keeps running (no CPU reset, SDRAM stays the Z-80's)
//   7       SSP source file (any name) -> SDRAM window below the first DSK
//           slot (the place of DSK slot 1); the Z-80 is paused, not reset
//           (ssp/rtl/ssp_filedl.v)
wire        dl_is_bin  = (ioctl_index[5:0] == 6'd1);
wire        dl_is_dsk  = (ioctl_index[5:0] >= 6'd2) && (ioctl_index[5:0] <= 6'd4);
wire        dl_is_fpp  = (ioctl_index[5:0] == 6'd5);
wire        dl_is_mrom = (ioctl_index[5:0] == 6'd6);
wire        dl_is_file = (ioctl_index[5:0] == 6'd7);
// Downloads that are written to SDRAM (BIN + DSK-style); everything else
// (e.g. the profile file) must leave the SDRAM download FSM idle.
wire        dl_to_sdram = ioctl_download & (dl_is_bin | dl_is_dsk);
wire [9:0]  dl_dsk_slot = {2'b00, ioctl_index[15:8]};    // 0 = first DSK; bits 7:6 are the extension
// base = 128MB - (slot+1)*8MB  -> first DSK at 0x7800000 (top 8 MB)
wire [26:0] dl_dsk_base = SDRAM_TOP - ((dl_dsk_slot + 1'b1) * DSK_IMAGE_SIZE);
wire [26:0] dl_addr     = dl_is_dsk ? (dl_dsk_base + ioctl_addr) : ioctl_addr;

// Debug option (status[13]): SDRAM is the default (status[13]=0). When set,
// the first 64 KB of a .BIN is loaded
// into the on-chip 64 KB block RAM instead of SDRAM. Block RAM stays
// enabled, so this isolates a faulty SDRAM path from a faulty load. Any
// bytes beyond the first 64 KB (ioctl_addr >= 0x10000) do not fit in block
// RAM and are written to SDRAM at their file offset, so larger images no
// longer wrap around and overwrite the start of the block RAM. Only BIN
// images use this; DSK images are 8 MB and always go to SDRAM. A block-RAM
// write completes in one cycle, so it bypasses the SDRAM handshake below.
//
// LIMITATION: this option only works for a file loaded MANUALLY from the
// OSD. Files auto-loaded at core start by "FC" config-string entries are
// streamed by the HPS before it restores the saved status word, so
// status[13] always reads 0 at that point and the BIN goes to SDRAM
// regardless of the saved setting. Treat "FC" auto-load as SDRAM-only.
// The selection is evaluated per byte (ioctl_addr is stable while ioctl_wr
// is being synchronized, since HPS is held off by ioctl_wait / the slow SPI
// byte rate).
wire        dl_to_bram = ioctl_download & dl_is_bin & status[13]
                       & (ioctl_addr[26:16] == 11'd0);

// Edge-detect the ioctl_wr strobe. hps_io now runs on clk_sys, so this is
// no longer a clock-domain crossing; the shift register is kept only as a
// harmless pipeline (the strobe is one clk_sys cycle wide).
reg  [2:0]  iowr_sync = 3'b000;
always @(posedge clk_sys) iowr_sync <= {iowr_sync[1:0], ioctl_wr};
wire        dl_wr_edge = iowr_sync[1] & ~iowr_sync[2];

// Download write handshake (clk_sys). On each ioctl_wr, latch addr/data,
// raise dl_we and HOLD it high for the whole transaction. The CDC adapter
// sees dl_we (via sdram_we_mux) as a held request level: it 2-FF
// synchronizes it into clk_ram, edge-detects the rise, and drives the
// controller; it pulses sdram_ready_mux back when the write completes.
// dl_we must stay high until that completion (exactly like the Z-80
// client's sdram_we_reg), so a single-cycle pulse is NOT sufficient.
// ioctl_wait is asserted for the whole busy window so HPS pauses the
// byte stream until each byte is committed.
//
// SDRAM-BOOT FIX (streamed-write recovery cooldown).
// --------------------------------------------------
// The sdram_32r8w controller asserts its write completion (sdram_cpu_ready,
// from which sdram_ready_mux is derived) in STATE_RW1 -- at the moment the
// WRITE command is issued -- and only THEN walks through STATE_DLY1/DLY2
// back to STATE_IDLE. So "ready" is signalled before the write's
// auto-precharge / write-recovery (tWR/tRP) has elapsed and before the
// controller can accept another command. The Z-80 client never hit this
// because each CPU write is paced by a full instruction; but the OSD
// download streams bytes back-to-back, so dropping dl_we and immediately
// re-raising it on the next byte could launch the next ACTIVE before the
// previous write settled -- corrupting the loaded image (observed as the
// non-deterministic boot-from-SDRAM failure, while the CPU-paced memory
// test passed). Fix: after each write completes, hold dl_busy/ioctl_wait
// for a short fixed cooldown so the controller fully drains to IDLE before
// the next byte is launched. DL_WR_COOLDOWN clk_sys (50 MHz) cycles cover
// many clk_ram (~100 MHz) controller cycles, comfortably spanning the
// DLY1/DLY2 + recovery window with margin.
localparam [3:0] DL_WR_COOLDOWN = 4'd8;
reg         dl_we      = 1'b0;
reg  [26:0] dl_addr_r  = 27'd0;
reg  [7:0]  dl_din_r   = 8'h00;
reg         dl_busy    = 1'b0;
reg  [3:0]  dl_cool    = 4'd0;
always @(posedge clk_sys) begin
	if (!dl_to_sdram || dl_to_bram) begin
		// Idle the SDRAM download FSM during block-RAM-targeted loads
		// and during downloads that don't target SDRAM at all (profile
		// file): dl_we/dl_busy stay low, so ioctl_wait is never asserted.
		dl_we   <= 1'b0;
		dl_busy <= 1'b0;
		dl_cool <= 4'd0;
	end else if (!dl_busy) begin
		if (dl_wr_edge) begin
			dl_addr_r <= dl_addr;
			dl_din_r  <= ioctl_dout;
			dl_we     <= 1'b1;   // held until completion
			dl_busy   <= 1'b1;
		end
	end else if (dl_we) begin
		// in-flight: hold the request level until the controller reports
		// completion, then drop it so the adapter clears its edge-detect
		// and start the recovery cooldown (dl_busy stays high meanwhile).
		if (sdram_ready_mux) begin
			dl_we   <= 1'b0;
			dl_cool <= DL_WR_COOLDOWN;
		end
	end else begin
		// recovery cooldown: keep dl_busy/ioctl_wait asserted so HPS does
		// not present the next byte until the controller has fully drained.
		if (dl_cool != 4'd0)
			dl_cool <= dl_cool - 1'b1;
		else
			dl_busy <= 1'b0;
	end
end

// Block-RAM download write strobe: one clk_sys pulse per ioctl byte. Block
// RAM accepts a write every cycle, so no handshake/stall is needed; just
// register the byte+address aligned with the write enable.
reg         dl_bram_we_r   = 1'b0;
reg  [15:0] dl_bram_addr_r = 16'd0;
reg  [7:0]  dl_bram_data_r = 8'h00;
always @(posedge clk_sys) begin
	dl_bram_we_r <= 1'b0;
	if (dl_to_bram && dl_wr_edge) begin
		dl_bram_addr_r <= ioctl_addr[15:0];
		dl_bram_data_r <= ioctl_dout;
		dl_bram_we_r   <= 1'b1;
	end
end

// SSP monitor ROM mount (index 6, R43): the bytes go straight into the
// ssp_top MROM (single-cycle M10K writes). ssp_top holds the RV core in
// reset for the whole download, first clears the 128 KiB MROM (ssp_mnt_busy,
// ~0.66 ms, which holds the HPS off through ioctl_wait), and restarts the
// monitor when the download ends. Bytes past the 128 KiB are dropped.
wire        ssp_mnt_active = ioctl_download & dl_is_mrom;
wire        ssp_mnt_in_rom = (ioctl_addr[26:17] == 10'd0);   // 128 KiB MROM
wire        ssp_mnt_busy;
reg         ssp_mnt_wr   = 1'b0;
reg  [16:0] ssp_mnt_addr = 17'd0;
reg  [7:0]  ssp_mnt_data = 8'h00;
always @(posedge clk_sys) begin
	ssp_mnt_wr <= 1'b0;
	if (ssp_mnt_active && ssp_mnt_in_rom && dl_wr_edge) begin
		ssp_mnt_addr <= ioctl_addr[16:0];
		ssp_mnt_data <= ioctl_dout;
		ssp_mnt_wr   <= 1'b1;
	end
end

// Hold HPS off until the byte is committed. SDRAM path uses the busy
// window; block-RAM path completes immediately (single-cycle write); the
// SSP ROM mount only while ssp_top clears the MROM.
assign ioctl_wait = dl_busy | ssp_mnt_busy | file_wait;

// SSP source file (index 7): ssp_filedl pauses the Z-80 and writes the file
// to the 8 MB below the first DSK slot.  Its length and status registers
// are cleared by a hard reset only, as the bytes are.
wire        file_busrq, file_grant, file_wait, file_sel, file_we;
wire [26:0] file_addr;
wire  [7:0] file_din;
wire [27:0] file_base;
wire [23:0] file_len;
wire [31:0] file_stat;
ssp_filedl #(.BASE(SDRAM_TOP - (DSK_IMAGE_SIZE << 1)), .WIN_BITS(23),
             .COOL(DL_WR_COOLDOWN)) ssp_filedl
(
	.clk        (clk_sys),
	.clr        (hard_reset_req & ~hard_reset_d),
	.autoload   (status[30]),
	.active     (ioctl_download & dl_is_file),
	.wr         (ioctl_download & dl_is_file & dl_wr_edge),
	.addr       (ioctl_addr),
	.data       (ioctl_dout),
	.cpu_reset  (reset),
	.core_grant (file_grant),
	.mem_ready  (sdram_ready_mux),
	.busrq      (file_busrq),
	.ioctl_wait (file_wait),
	.sel        (file_sel),
	.we         (file_we),
	.mem_addr   (file_addr),
	.mem_din    (file_din),
	.file_base  (file_base),
	.file_len   (file_len),
	.file_stat  (file_stat)
);

// SDRAM client mux. During an OSD download the download path overrides
// the Z-80 client (CPU is in reset). Address/data pass through
// unconditionally; with we=rd=0 the controller stays idle. NOT during an SSP
// ROM mount: the Z-80 keeps running then and keeps its SDRAM (dl_guest).
assign sdram_addr_mux  = dl_guest ? dl_addr_r : file_sel ? file_addr : z80_sdram_addr;
assign sdram_din_mux   = dl_guest ? dl_din_r  : file_sel ? file_din  : z80_sdram_din;
assign sdram_we_mux    = dl_guest ? dl_we     : file_sel ? file_we   : z80_sdram_we;
assign sdram_rd_mux    = dl_guest ? 1'b0      : file_sel ? 1'b0      : z80_sdram_rd;


// Front-panel profile file (index 5). The bytes go straight into
// FrontPanel_Subsystem (single-cycle writes, so no ioctl_wait needed).
// fp_profile_clear: one clk_sys pulse on the rising edge of a HARD reset
// (RESET / user button, not OSD Reset) discards the loaded profile file,
// like bin_loaded; a download completing in the same window wins (that
// priority is implemented inside FrontPanel_Subsystem).
wire        fp_dl_active     = ioctl_download & dl_is_fpp;
wire        fp_dl_we         = ioctl_wr & dl_is_fpp;
wire        fp_profile_clear = hard_reset_req & ~hard_reset_d;
// OSD profile override (status[19:16]): 0 = "Software" -> no override
// (4'hF); 1..8 -> profile 0..7. Takes effect at the next LED refresh frame;
// no CPU reset, no handshake with the Z-80. Anything else = no override.
wire  [3:0] fp_osd_profile = (status[19:16] >= 4'd1 && status[19:16] <= 4'd8)
                             ? (status[19:16] - 4'd1) : 4'hF;
// OSD lamp-model override (status[29:28]): 0 = "Software" -> no override
// (3'b100: port $A4 bits 3:2 select); 1..3 -> force model 0..2 (snapshot,
// LED, incandescent). Sampled once per LED frame, invisible to the Z-80.
wire  [2:0] fp_osd_lamp = (status[29:28] == 2'd0) ? 3'b100
                                                  : {1'b0, status[29:28] - 2'd1};

// SSP seam nets (ssp_top instance below, after the core)
// R44: SSP video terminal (ssp_vdu, below) -- also steers the Z80 terminal's keys
wire        ssp_vdu_show, ssp_vdu_tx_valid, ssp_vdu_tx_ready;
wire        ssp_vdu_rx_valid, ssp_vdu_rx_take;
wire  [7:0] ssp_vdu_tx_data, ssp_vdu_rx_data;
wire        ssp_busrq_n, ssp_z_reset_n, ssp_z_wait_n, ssp_z_cen_gate, ssp_freeze_any;
wire        ssp_int_hold;   // R39: INT blocked during single-step sequence
wire        ssp_tramp_arm, ssp_tramp_done;
wire [15:0] ssp_tramp_target;
wire        ssp_eng_own, ssp_eng_mreq_n, ssp_eng_iorq_n, ssp_eng_rd_n, ssp_eng_wr_n;
wire        ssp_eng_m1_n, ssp_eng_mrd_t1;
wire [15:0] ssp_eng_addr;
wire [7:0]  ssp_eng_dout;
wire        ssp_cpu_cen, ssp_cpu_wait_n, ssp_busack_n, ssp_halt_n, ssp_m1_n;
wire        ssp_alt, ssp_would_boundary;
wire [7:0]  ssp_cpu_din;
wire [2:0]  ssp_mc, ssp_ts;
wire [211:0] ssp_t80_reg;
// R50 breakpoints: bridge slots + gating out, ssp_bp hit report back
wire [127:0] ssp_bp_cfg;
wire        ssp_bp_arm, ssp_bp_xsup, ssp_bp_hit;
// D-48 register write: bridge -> T80 DIRSet port, settle NOP override
wire [211:0] ssp_reg_dir;
wire        ssp_reg_dirset, ssp_reg_unhalt, ssp_reg_nop_inj;
wire [3:0]  ssp_bp_slots;
wire [2:0]  ssp_bp_type;
wire [27:0] ssp_bp_addr;
wire [15:0] ssp_bp_pc;
wire        ssp_hist_ev;                 // instruction history: one pulse per instruction start
wire [15:0] ssp_hist_addr;
wire [27:0] ssp_hist_phys;
wire [111:0] ssp_hist_regs;              // {A F B C D E H L SP IX IY} at that instruction's start
wire        ssp_irq, ssp_rv_alive;
// M3 (R40): parked physical memory client seam (ssp_mem_client lives in the core)
wire        ssp_ph_req, ssp_ph_we, ssp_ph_done, ssp_ph_err;
wire [27:0] ssp_ph_addr;
wire [7:0]  ssp_ph_wdata, ssp_ph_rdata;

// Video (Components/VT220): vt_display draws the Z80's terminal, the SSP
// monitor's screen, the bitmap graphics page (doc/GRAPHICS_DESIGN.md) or the
// Dazzler page (doc/DAZZLER.md) on one raster.  vt_key
// is packed as described in MicrocomputerZ80CPM.vhd.
wire [16:0] vt_key;
wire [10:0] vt_hpos;
wire  [9:0] vt_vpos;
wire [12:0] vt_addr;
wire  [4:0] vt_row;
wire        z80_vt_req, ssp_vt_req;
wire [39:0] z80_vt_cell, ssp_vt_cell;
wire [14:0] z80_vt_base, ssp_vt_base;
wire [33:0] z80_vt_disp, ssp_vt_disp;
wire        dz_show;
wire        bm_show, bm_full;
wire  [7:0] bm_r, bm_g, bm_b;
wire        bm_tms;                         // bm_* is the TMS9918A's picture (doc/TMS9918_DESIGN.md)
wire        vt_title_on = ~status[7];
wire [17:0] z80_vt_title, ssp_vt_title;
// The Tektronix 4014, beside the Z-80's terminal (doc/TEK4014_DESIGN.md)
wire        tek_ok, tek_enter, tek_active, tek_used, tek_wanted, tek_home, tek_page;
wire        tek_valid, tek_ready, tek_req, tek_take;
wire  [7:0] tek_data;
wire [47:0] tek_reply;
wire        tek_short, tek_gin, tek_key;
wire  [4:0] tek_move;
wire  [2:0] tek_click;
wire        tek_show;
wire  [7:0] tek_r, tek_g, tek_b;
// The board's DDR3 memory (Components/DDR3/ddr3_port.vhd).  Bit 0 of the readers and writers, and
// the low bits of their addresses, lengths and data, come first when several wait:
//   readers  0 the terminal's text (vt_text), 1 the 4014's rows, 2 the 4014's picture memory
//   writers  0 the terminal's text, 1 the 4014
wire        mem_ready, mem_stuck, mem_last;
wire  [2:0] mem_rreq, mem_rtake, mem_valid;
wire [74:0] mem_raddr;
wire [23:0] mem_rlen;
wire  [7:0] mem_word;
wire [63:0] mem_rdata;
wire  [1:0] mem_wreq, mem_wtake;
wire [49:0] mem_waddr;
wire [39:0] text_cell;
wire [63:0] tek_wdata;
wire  [7:0] tek_wbe;
wire  [3:0] fp_ind_sel;
wire  [7:0] fp_ind_level;
wire        fp_ind_used;
wire  [7:0] dz_r, dz_g, dz_b;

// CPU speed for the machine: 0 = 10 MHz, 1 = 16.7 MHz, 2 = 25 MHz.  The OSD item
// lists them the other way round, because a setting that was never saved is 0
// and the default is 25 MHz.
wire  [1:0] cpu_speed = {status[33:32] == 2'd0, status[33:32] == 2'd1};

MicrocomputerZ80CPM MicrocomputerZ80CPM
(
    .N_RESET(~reset),
    .clk(clk_sys),
    .baud_increment(baud_increment),
    .cpu_speed(cpu_speed),
    // video terminal: keys, OSD settings, screen contents for vt_display
    .vt_key  (vt_key),
    .vt_title_on (vt_title_on),
    .vt_title    (z80_vt_title),
    .fp_ind_sel  (fp_ind_sel),
    .fp_ind_level(fp_ind_level),
    .fp_ind_used (fp_ind_used),
    .vt_cfg  ({status[1], status[3:2], status[4], status[5]}),
    .vt_req  (z80_vt_req),
    .vt_addr (vt_addr),
    .vt_cell (z80_vt_cell),
    .vt_row  (vt_row),
    .vt_base (z80_vt_base),
    .vt_disp (z80_vt_disp),
    .vt_bell (z80_vt_bell),
    .tek_ok     (tek_ok),
    .tek_enter  (tek_enter),
    .tek_active (tek_active),
    .tek_used   (tek_used),
    .tek_shown  (tek_wanted),
    .tek_home   (tek_home),
    .tek_page   (tek_page),
    .tek_valid  (tek_valid),
    .tek_data   (tek_data),
    .tek_ready  (tek_ready),
    .tek_req    (tek_req),
    .tek_reply  (tek_reply),
    .tek_take   (tek_take),
    .tek_short  (tek_short),
    .tek_gin    (tek_gin),
    .tek_key    (tek_key),
    .tek_move   (tek_move),
    .tek_click  (tek_click),
    // the terminal's cells
    .vt_late    (),
    .tm_ready   (mem_ready),
    .tm_stuck   (mem_stuck),
    .tm_rreq    (mem_rreq[0]),
    .tm_raddr   (mem_raddr[24:0]),
    .tm_rlen    (mem_rlen[7:0]),
    .tm_rtake   (mem_rtake[0]),
    .tm_valid   (mem_valid[0]),
    .tm_last    (mem_last),
    .tm_word    (mem_word),
    .tm_rdata   (mem_rdata[39:0]),
    .tm_wreq    (mem_wreq[0]),
    .tm_waddr   (mem_waddr[24:0]),
    .tm_wdata   (text_cell),
    .tm_wtake   (mem_wtake[0]),
    .vt_hpos (vt_hpos),
    .vt_vpos (vt_vpos),
	.sdCS		(sdss),
	.sdMOSI		(sdmosi),
	.sdMISO		(sdmiso),
	.sdSCLK		(sdclk),
	.sdCD		(SD_CD),
    .driveLED(driveLED),
    // serial port 1 is the user port, 2 the HPS port
    .serial_swap(~user_at_82),
    .rxd1(user_acia_rx),
    .txd1(user_acia_tx),
    .rts1(user_acia_rts),
    .cts1(user_acia_cts),
    .rxd2(hps_acia_rx),
    .txd2(hps_acia_tx),
    .rts2(hps_acia_rts),
    .cts2(hps_acia_cts),
    .fpLED_serial(fpLED_serial),
    .fp_dl_active(fp_dl_active),
    .fp_dl_we(fp_dl_we),
    .fp_dl_data(ioctl_dout),
    .fp_profile_clear(fp_profile_clear),
    .fp_osd_profile(fp_osd_profile),
    .fp_osd_lamp(fp_osd_lamp),
    .sdram_addr (z80_sdram_addr),
    .sdram_din  (z80_sdram_din),
    .sdram_we   (z80_sdram_we),
    .sdram_rd   (z80_sdram_rd),
    .sdram_dout (sdram_dout_mux),
    .sdram_line (ram_line),
    .sdram_ready(sdram_ready_mux),
    .bin_loaded (bin_loaded),
    .boot_to_blockram(status[13]),
    .dl_bram_addr(dl_bram_addr_r),
    .dl_bram_data(dl_bram_data_r),
    .dl_bram_we  (dl_bram_we_r),
    .hps_rtc     (hps_rtc),

    // Dual YM2149 PSG sound
    .audio_l     (psg_audio_l),
    .audio_r     (psg_audio_r),
    .psg_stereo  (status[26:25]),
    .joy0        (joystick_0[7:0]),
    .joy1        (joystick_1[7:0]),
    .joy0_ana    (joystick_l_analog_0),
    .joy1_ana    (joystick_l_analog_1),

    // HPS image-backed block device ($90-$97)
    .bd_lba          (bd_lba),
    .bd_rd           (sd_rd),
    .bd_wr           (sd_wr),
    .bd_ack          (sd_ack),
    .bd_buff_addr    (sd_buff_addr),
    .bd_buff_dout    (sd_buff_dout),
    .bd_buff_din     (bd_buff_din),
    .bd_buff_wr      (sd_buff_wr),
    .bd_img_mounted  (img_mounted),
    .bd_img_readonly (img_readonly),
    .bd_img_size     (img_size),
    .bd_activity     (bd_activity),

    // SSP seam (z80_bus_mux + ssp_tramp live in the core)
    .ssp_busrq_n        (ssp_busrq_n),
    .ext_busrq          (file_busrq),
    .ext_grant          (file_grant),
    .ssp_z_reset_n      (ssp_z_reset_n),
    .ssp_tramp_arm      (ssp_tramp_arm),
    .ssp_tramp_target   (ssp_tramp_target),
    .ssp_freeze_any     (ssp_freeze_any),
    .ssp_int_hold       (ssp_int_hold),
    .ssp_eng_own        (ssp_eng_own),
    .ssp_eng_addr       (ssp_eng_addr),
    .ssp_eng_dout       (ssp_eng_dout),
    .ssp_eng_mreq_n     (ssp_eng_mreq_n),
    .ssp_eng_iorq_n     (ssp_eng_iorq_n),
    .ssp_eng_rd_n       (ssp_eng_rd_n),
    .ssp_eng_wr_n       (ssp_eng_wr_n),
    .ssp_eng_m1_n       (ssp_eng_m1_n),
    .ssp_eng_mrd_t1     (ssp_eng_mrd_t1),
    .ssp_tramp_done     (ssp_tramp_done),
    .ssp_cpu_cen        (ssp_cpu_cen),
    .ssp_cpu_din        (ssp_cpu_din),
    .ssp_cpu_wait_n     (ssp_cpu_wait_n),
    .ssp_busack_n       (ssp_busack_n),
    .ssp_halt_n         (ssp_halt_n),
    .ssp_m1_n           (ssp_m1_n),
    .ssp_mc             (ssp_mc),
    .ssp_ts             (ssp_ts),
    .ssp_alt            (ssp_alt),
    .ssp_would_boundary (ssp_would_boundary),
    .ssp_ph_req         (ssp_ph_req),
    .ssp_ph_we          (ssp_ph_we),
    .ssp_ph_addr        (ssp_ph_addr),
    .ssp_ph_wdata       (ssp_ph_wdata),
    .ssp_ph_done        (ssp_ph_done),
    .ssp_ph_err         (ssp_ph_err),
    .ssp_ph_rdata       (ssp_ph_rdata),
    .ssp_t80_reg        (ssp_t80_reg),
    .ssp_bp_cfg         (ssp_bp_cfg),           // R50 breakpoints
    .ssp_bp_arm         (ssp_bp_arm),
    .ssp_bp_xsup        (ssp_bp_xsup),
    .ssp_reg_dir        (ssp_reg_dir),          // D-48 register write
    .ssp_reg_dirset     (ssp_reg_dirset),
    .ssp_reg_unhalt     (ssp_reg_unhalt),
    .ssp_reg_nop_inj    (ssp_reg_nop_inj),
    .ssp_bp_hit         (ssp_bp_hit),
    .ssp_bp_slots       (ssp_bp_slots),
    .ssp_bp_type        (ssp_bp_type),
    .ssp_bp_addr        (ssp_bp_addr),
    .ssp_bp_pc          (ssp_bp_pc),
    .ssp_hist_ev        (ssp_hist_ev),          // instruction history
    .ssp_hist_addr      (ssp_hist_addr),
    .ssp_hist_phys      (ssp_hist_phys),
    .ssp_hist_regs      (ssp_hist_regs),
    .fp_sense_sw        (fp_sw),                // R50 panel sense ports $FC-$FF
    .fp_sense_enc       (fp_enc_cnt),           //     and $FB
    .ssp_vdu_own        (ssp_vdu_show),         // R44: keys to the SSP terminal
    .dz_show            (dz_show),              // R48: Dazzler page
    .dz_r               (dz_r),
    .dz_g               (dz_g),
    .dz_b               (dz_b),
    .gfx_sel            (status[35:34]),
    .bm_tms             (bm_tms),
    .bm_show            (bm_show),              // bitmap graphics page, or TMS9918A
    .bm_full            (bm_full),
    .bm_r               (bm_r),
    .bm_g               (bm_g),
    .bm_b               (bm_b)
);

//////////////  SSP (System Support Processor)  ////////////////
//
// The SSP's serial console is the port at $82, so ssp_top sits
// AFTER the port-select mux: snac_rxd is that port's RX pin, snac_txd
// is its TX (monitor output, or the Z80's TX passed through),
// and the ACIA at $82 hangs off z80_rxd/z80_txd. With "SSP Enable" Off
// (status[20]=0) ssp_top is a bit-transparent wire in both directions (P-B,
// R-43). The SSP UART has no flow control of its own; ser_own keeps RTS on for it.
// "Reset SSP" (status[23], a trigger item): stretch the pulse to ~1.3 ms so the
// RV core sees a clean reset whatever the OSD pulse width.
// rst_n = ~reset_sys: the SSP resets with the Z-80's reset sources but NOT
// with ~bin_loaded -- it boots from its own ROM whether or not a Z-80 image
// has been loaded. An SSP ROM mount (index 6) resets only the monitor
// (inside ssp_top, D-16).
reg [15:0] ssp_rv_rst_cnt = 16'd0;
always @(posedge clk_sys) begin
    if (status[23])                  ssp_rv_rst_cnt <= 16'hFFFF;
    else if (ssp_rv_rst_cnt != 16'd0) ssp_rv_rst_cnt <= ssp_rv_rst_cnt - 16'd1;
end
wire ssp_rv_rst_n = (ssp_rv_rst_cnt == 16'd0);

// "Enter SSP Monitor" (status[21], an R-type trigger: it also closes the OSD,
// so the keyboard is back with the core): one clk_sys pulse on its rising edge.
// ssp_top treats it like the serial escape, without needing OM, and routes the
// console by "SSP Console" (status[24]: 0 = serial, 1 = the SSP's own video
// terminal below).
reg  ssp_enter_q = 1'b0;
always @(posedge clk_sys) ssp_enter_q <= status[21];
wire ssp_osd_enter = status[21] & ~ssp_enter_q;

// The SSP's own screen (ssp/rtl/ssp_vdu.vhd): while the monitor owns the console
// with video output, it is shown instead of the Z80's terminal and gets the
// keyboard (the Z80's terminal keeps no keys then).
ssp_vdu ssp_vdu
(
    .clk      (clk_sys),
    .n_reset  (~reset_sys),
    .show     (ssp_vdu_show),
    .tx_valid (ssp_vdu_tx_valid),
    .tx_data  (ssp_vdu_tx_data),
    .tx_ready (ssp_vdu_tx_ready),
    .rx_valid (ssp_vdu_rx_valid),
    .rx_data  (ssp_vdu_rx_data),
    .rx_take  (ssp_vdu_rx_take),
    .bsdel    (status[5]),
    .key      (vt_key),
    .r_req    (ssp_vt_req),
    .r_addr   (vt_addr),
    .r_cell   (ssp_vt_cell),
    .r_row    (vt_row),
    .r_base   (ssp_vt_base),
    .bell     (ssp_vt_bell),
    .title    (ssp_vt_title),
    .disp     (ssp_vt_disp)
);

vt_keys vt_keys
(
    .clk      (clk_sys),
    .ps2_key  (ps2_key),
    .k_valid  (vt_key[16]),
    .k_kind   (vt_key[15:13]),
    .k_code   (vt_key[12:5]),
    .k_shift  (vt_key[4]),
    .k_alt    (vt_key[3]),
    .k_ctrl   (vt_key[2]),
    .k_num    (vt_key[1]),
    .k_repeat (vt_key[0])
);

// Instruction history (T command): HIST_AW = log2 of the entries kept (12 = 4096),
// HIST_RW = log2 of how many of the newest also keep the Z80 registers (10 = 1024; 0 =
// none).  Each address entry is 40 bits, each register entry 112: M10K blocks used are
// about 4 x 2**(AW-10) + 12 x 2**(RW-10).
ssp_top #(.MROM_INIT("ssp/fw/forth_rom.mif"), .DICT_BASE(17'h05000),
          .RAM_BYTES(28'h0018000),       // 96 KB: goes with RamEnde in ssp/fw/mecrisp-quintus-ssp.s
          .HIST_AW(12), .HIST_RW(10)) ssp_top
(
    .clk            (clk_sys),
    .rst_n          (~reset_sys),
    .osd_ok         (status[20]),
    .osd_esc_en     (status[22]),
    .osd_enter      (ssp_osd_enter),        // R44: OSD "Enter SSP Monitor"
    .osd_vid        (status[24]),           // R44: OSD "SSP Console" = Video
    .z_hold         (file_busrq),           // OSD file download owns SDRAM
    .file_base      (file_base),
    .file_len       (file_len),
    .file_stat      (file_stat),
    .fp_present     (fp_present),           // R50 front panel (fp_capture)
    .fp_esc         (fp_esc),               //     frame bit 32: monitor disable
    .fp_sw          (fp_sw),
    .fp_fn          (fp_fn),
    .fp_enc_cnt     (fp_enc_cnt),
    .fp_enc_commit  (fp_enc_commit),
    .fp_enc_dbl     (fp_enc_dbl),
    .fp_ven         (fp_ven),               // R51 virtual panel board
    .fp_vframe      (fp_vframe),
    .fp_frame       (fp_frame),
    .fp_frame_tick  (fp_frame_tick),
    .fp_frame_valid (fp_frame_valid),
    .baud_increment (baud_increment),       // the O9B value the Z80 UART uses

    .cpu_clk_en_raw (ssp_cpu_cen),
    .cpu_din        (ssp_cpu_din),
    .cpu_wait_n     (ssp_cpu_wait_n),
    .z_busack_n     (ssp_busack_n),
    .z_halt_n       (ssp_halt_n),
    .z_m1_n         (ssp_m1_n),
    .z_mc           (ssp_mc),
    .z_ts           (ssp_ts),
    .z_alt          (ssp_alt),
    .z_would_boundary (ssp_would_boundary),
    .t80_reg        (ssp_t80_reg),
    .z_busrq_n      (ssp_busrq_n),
    .z_reset_n      (ssp_z_reset_n),
    .z_wait_n       (ssp_z_wait_n),         // CTRL.Z_WAIT_N / CEN_GATE: not wired in P1a
    .z_cen_gate     (ssp_z_cen_gate),
    .tramp_arm      (ssp_tramp_arm),
    .tramp_target   (ssp_tramp_target),
    .tramp_done     (ssp_tramp_done),
    .freeze_any     (ssp_freeze_any),
    .int_hold       (ssp_int_hold),
    .bp_cfg         (ssp_bp_cfg),           // R50 breakpoints (ssp_bp in the core)
    .bp_arm         (ssp_bp_arm),
    .bp_xsup        (ssp_bp_xsup),
    .reg_dir        (ssp_reg_dir),          // D-48 register write (T80 DIRSet)
    .reg_dirset     (ssp_reg_dirset),
    .reg_unhalt     (ssp_reg_unhalt),
    .reg_nop_inj    (ssp_reg_nop_inj),
    .bp_hit         (ssp_bp_hit),
    .bp_hit_slots   (ssp_bp_slots),
    .bp_hit_type    (ssp_bp_type),
    .bp_hit_addr    (ssp_bp_addr),
    .bp_hit_pc      (ssp_bp_pc),
    .hist_ev        (ssp_hist_ev),          // instruction history (ssp_hist in the bridge)
    .hist_addr      (ssp_hist_addr),
    .hist_phys      (ssp_hist_phys),
    .hist_regs      (ssp_hist_regs),
    .sys_rst_req    (ssp_sys_rst_req),
    .eng_own        (ssp_eng_own),
    .eng_addr       (ssp_eng_addr),
    .eng_dout       (ssp_eng_dout),
    .eng_mreq_n     (ssp_eng_mreq_n),
    .eng_iorq_n     (ssp_eng_iorq_n),
    .eng_rd_n       (ssp_eng_rd_n),
    .eng_wr_n       (ssp_eng_wr_n),
    .eng_m1_n       (ssp_eng_m1_n),
    .eng_mrd_t1     (ssp_eng_mrd_t1),

    .ph_req         (ssp_ph_req),
    .ph_we          (ssp_ph_we),
    .ph_addr        (ssp_ph_addr),
    .ph_wdata       (ssp_ph_wdata),
    .ph_done        (ssp_ph_done),
    .ph_err         (ssp_ph_err),
    .ph_rdata       (ssp_ph_rdata),

    .rv_rst_n       (ssp_rv_rst_n),

    .snac_rxd       (serial_rx),
    .snac_txd       (serial_tx),
    .ser_own        (ser_own),
    .z80_rxd      (z80_rx),
    .z80_txd      (z80_tx),

    .ssp_irq        (ssp_irq),
    .rv_alive       (ssp_rv_alive),
    .mnt_active     (ssp_mnt_active),       // OSD SSP ROM mount (R43)
    .mnt_wr         (ssp_mnt_wr),
    .mnt_addr       (ssp_mnt_addr),
    .mnt_data       (ssp_mnt_data),
    .mnt_busy       (ssp_mnt_busy),
    .vdu_show       (ssp_vdu_show),         // R44: SSP video terminal
    .vdu_tx_valid   (ssp_vdu_tx_valid),
    .vdu_tx_data    (ssp_vdu_tx_data),
    .vdu_tx_ready   (ssp_vdu_tx_ready),
    .vdu_rx_valid   (ssp_vdu_rx_valid),
    .vdu_rx_data    (ssp_vdu_rx_data),
    .vdu_rx_take    (ssp_vdu_rx_take),
    .dbg_rom_illegal_writes (),
    .dbg_bus_errs   ()
);

ddr3_port #(.READERS(3), .WRITERS(2)) ddr3_port
(
    .clk            (clk_sys),
    .reset          (RESET_sync),       // the framework's, not the machine's
    .long_ok        (1'b1),
    .ready          (mem_ready),
    .stuck          (mem_stuck),
    .r_req          (mem_rreq),
    .r_addr         (mem_raddr),
    .r_len          (mem_rlen),
    .r_take         (mem_rtake),
    .r_valid        (mem_valid),
    .r_last         (mem_last),
    .r_word         (mem_word),
    .r_data         (mem_rdata),
    .w_req          (mem_wreq),
    .w_addr         (mem_waddr),
    .w_data         ({tek_wdata, 24'd0, text_cell}),
    .w_be           ({tek_wbe, 8'hFF}),
    .w_take         (mem_wtake),
    .waiting        (),
    .extra          (),
    .ddr_busy       (DDRAM_BUSY),
    .ddr_burstcnt   (DDRAM_BURSTCNT),
    .ddr_addr       (DDRAM_ADDR),
    .ddr_dout       (DDRAM_DOUT),
    .ddr_dout_ready (DDRAM_DOUT_READY),
    .ddr_rd         (DDRAM_RD),
    .ddr_din        (DDRAM_DIN),
    .ddr_be         (DDRAM_BE),
    .ddr_we         (DDRAM_WE)
);

tek4014 tek4014
(
    .clk            (clk_sys),
    .n_reset        (~reset),           // the machine's, as the terminal's
    .fast           (status[36]),
    .flash          (status[38:37]),
    .ok             (tek_ok),
    .enter          (tek_enter),
    .active         (tek_active),
    .used           (tek_used),
    .wanted         (tek_wanted),
    .home           (tek_home),
    .page           (tek_page),
    .b_valid        (tek_valid),
    .b_data         (tek_data),
    .b_ready        (tek_ready),
    .q_req          (tek_req),
    .q_data         (tek_reply),
    .q_short        (tek_short),
    .q_take         (tek_take),
    .gin            (tek_gin),
    .key            (tek_key),
    .move           (tek_move),
    .click          (tek_click),
    .mouse          (ps2_mouse),
    .bell           (tek_bell),
    .covered        (ssp_vdu_show | bm_show | dz_show),
    .title          (vt_title_on),
    .hpos           (vt_hpos),
    .vpos           (vt_vpos),
    .show           (tek_show),
    .r              (tek_r),
    .g              (tek_g),
    .b              (tek_b),
    .late           (),
    .p_ready        (mem_ready),
    .p_stuck        (mem_stuck),
    .r_req          (mem_rreq[2:1]),
    .r_addr         (mem_raddr[74:25]),
    .r_len          (mem_rlen[23:8]),
    .r_take         (mem_rtake[2:1]),
    .r_valid        (mem_valid[2:1]),
    .r_last         (mem_last),
    .r_word         (mem_word),
    .r_data         (mem_rdata),
    .w_req          (mem_wreq[1]),
    .w_addr         (mem_waddr[49:25]),
    .w_data         (tek_wdata),
    .w_be           (tek_wbe),
    .w_take         (mem_wtake[1])
);

wire [7:0] vt_r, vt_g, vt_b;

vt_display vt_display
(
    .clk      (clk_sys),
    .hpos     (vt_hpos),
    .vpos     (vt_vpos),
    .z80_req  (z80_vt_req),
    .z80_cell (z80_vt_cell),
    .z80_base (z80_vt_base),
    .z80_disp (z80_vt_disp),
    .ssp_show (ssp_vdu_show),
    .ssp_req  (ssp_vt_req),
    .ssp_cell (ssp_vt_cell),
    .ssp_base (ssp_vt_base),
    .ssp_disp (ssp_vt_disp),
    .title    (vt_title_on),
    .z80_title(z80_vt_title),
    .ssp_title(ssp_vt_title),
    .ind_sel  (fp_ind_sel),
    .ind_level(fp_ind_level),
    .ind_used (fp_ind_used),
    .addr     (vt_addr),
    .row      (vt_row),
    .dz_show  (dz_show),
    .dz_r     (dz_r),
    .dz_g     (dz_g),
    .dz_b     (dz_b),
    .bm_show  (bm_show),
    .bm_full  (bm_full),
    .bm_tms   (bm_tms),
    .bm_r     (bm_r),
    .bm_g     (bm_g),
    .bm_b     (bm_b),
    .tk_show  (tek_show),
    .tk_r     (tek_r),
    .tk_g     (tek_g),
    .tk_b     (tek_b),
    .r        (vt_r),
    .g        (vt_g),
    .b        (vt_b),
    .hsync    (hs),
    .vsync    (vs),
    .hblank   (hblank),
    .vblank   (vblank)
);

assign CE_PIXEL = 1'b1;

video_cleaner video_cleaner
(
    .clk_vid(CLK_VIDEO),
    .ce_pix(CE_PIXEL),

    .R(vt_r),
    .G(vt_g),
    .B(vt_b),
    .HSync(hs),
    .VSync(vs),
    .HBlank(hblank),
    .VBlank(vblank),

    .VGA_R(VGA_R),
    .VGA_G(VGA_G),
    .VGA_B(VGA_B),
    .VGA_VS(VGA_VS),
    .VGA_HS(VGA_HS),
    .VGA_DE(VGA_DE)
);

endmodule
