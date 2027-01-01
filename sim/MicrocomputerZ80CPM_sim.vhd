-- This file is copyright by Grant Searle 2014
-- You are free to use this file in your own projects but must never charge for it nor use it without
-- acknowledgement.
-- Please ask permission from Grant Searle before republishing elsewhere.
-- If you use this file or any part of it, please add an acknowledgement to myself and
-- a link back to my main web site http://searle.hostei.com/grant/    
-- and to the "multicomp" page at http://searle.hostei.com/grant/Multicomp/index.html
--
-- Please check on the above web pages to see if there are any updates before using this file.
-- If for some reason the page is no longer available, please search for "Grant Searle"
-- on the internet to see if I have moved to another web hosting service.
--
-- Grant Searle
-- eMail address available on my main web page link above.

library ieee;
use ieee.std_logic_1164.all;
use  ieee.numeric_std.all;   -- SIM-ONLY redirect pair replaces the two
use  work.sim_compat_pkg.all; -- STD_LOGIC_ARITH/UNSIGNED lines; see sim/sim_compat_pkg.vhd

entity MicrocomputerZ80CPM is
	generic(
		RX_BUFFER_SIZE	: positive := 4096;	-- receive buffer of serial port 1, see bufferedUART
		RX_BUFFER_SIZE2	: positive := 1024	-- the same for serial port 2, whose far end buffers and obeys RTS; fills one M10K
	);
	port(
		N_RESET	   		: in std_logic;
		clk				: in std_logic;
		baud_increment	: in std_logic_vector(15 downto 0);
		-- CPU speed: 00 = 10 MHz, 01 = 16.7 MHz, 1x = 25 MHz.  It may change at
		-- any time.
		cpu_speed		: in std_logic_vector(1 downto 0) := "00";

		-- Two serial ports, each with a 6850 ACIA of its own: serial_swap = '0'
		-- puts port 1 at $82/$83 and port 2 at $84/$85, '1' the other way round.
		-- It may change at any time.
		serial_swap		: in std_logic := '0';

		rxd1			: in std_logic;
		txd1			: out std_logic;
		rts1			: out std_logic;
		cts1			: in std_logic;

		rxd2			: in std_logic;
		txd2			: out std_logic;
		rts2			: out std_logic;
		cts2			: in std_logic := '0';
		
		-- Video terminal $80/$81 (Components/VT220).  vt_key: the outputs of
		-- vt_keys: 16 valid, 15:13 kind, 12:5 code, 4 shift, 3 alt, 2 ctrl,
		-- 1 Num Lock, 0 repeat.  vt_cfg: the OSD's settings: 4 132 columns,
		-- 3:2 rows, 1 VT220 profile, 0 Backspace sends 7F.  vt_title_on: the
		-- title line is shown.  fp_ind_*: its indicators.  The rest connects
		-- to vt_display, which draws the screen.
		vt_key			: in std_logic_vector(16 downto 0) := (others => '0');
		vt_cfg			: in std_logic_vector(4 downto 0) := (others => '0');
		vt_req			: in std_logic := '0';
		vt_addr			: in std_logic_vector(12 downto 0) := (others => '0');
		vt_cell			: out std_logic_vector(39 downto 0);
		vt_row			: in std_logic_vector(4 downto 0) := (others => '0');
		vt_base			: out std_logic_vector(14 downto 0);
		vt_disp			: out std_logic_vector(33 downto 0);
		vt_bell			: out std_logic;
		vt_title_on		: in std_logic := '0';
		vt_title		: out std_logic_vector(17 downto 0);
		-- Tektronix 4014 (Components/TEK4014), beside the terminal: while
		-- tek_active is high it takes the bytes the Z-80 writes to $81.  The
		-- others are described in vt_core.
		tek_ok			: in std_logic := '0';
		tek_enter		: out std_logic;
		tek_active		: in std_logic := '0';
		tek_used		: in std_logic := '0';
		tek_shown		: in std_logic := '0';
		tek_home		: out std_logic;
		tek_page		: out std_logic;
		tek_valid		: out std_logic;
		tek_data		: out std_logic_vector(7 downto 0);
		tek_ready		: in std_logic := '1';
		tek_req			: in std_logic := '0';
		tek_reply		: in std_logic_vector(47 downto 0) := (others => '0');
		tek_take		: out std_logic;
		tek_short		: in std_logic := '0';
		tek_gin			: in std_logic := '0';
		tek_key			: out std_logic;
		tek_move		: out std_logic_vector(4 downto 0);
		tek_click		: in std_logic_vector(2 downto 0) := "000";
		-- The terminal's cells: a reader and a writer of ddr3_port (Components/DDR3).  vt_late
		-- is high for each cell that came too late for the picture; for simulation.
		vt_late			: out std_logic;
		tm_ready		: in std_logic := '0';
		tm_stuck		: in std_logic := '0';
		tm_rreq			: out std_logic;
		tm_raddr		: out std_logic_vector(24 downto 0);
		tm_rlen			: out std_logic_vector(7 downto 0);
		tm_rtake		: in std_logic := '0';
		tm_valid		: in std_logic := '0';
		tm_last			: in std_logic := '0';
		tm_word			: in std_logic_vector(7 downto 0) := (others => '0');
		tm_rdata		: in std_logic_vector(39 downto 0) := (others => '0');
		tm_wreq			: out std_logic;
		tm_waddr		: out std_logic_vector(24 downto 0);
		tm_wdata		: out std_logic_vector(39 downto 0);
		tm_wtake		: in std_logic := '0';
		fp_ind_sel		: in std_logic_vector(3 downto 0) := (others => '0');
		fp_ind_level	: out std_logic_vector(7 downto 0);
		fp_ind_used		: out std_logic;
		-- raster position, for the Dazzler
		vt_hpos			: in std_logic_vector(10 downto 0) := (others => '0');
		vt_vpos			: in std_logic_vector(9 downto 0) := (others => '0');

		sdCS			: out std_logic;
		sdMOSI			: out std_logic;
		sdMISO			: in std_logic;
		sdSCLK			: out std_logic;
		sdCD			: in std_logic := '0';
		driveLED		: out std_logic :='1';

		-- usbCS			: out std_logic;
		-- usbMOSI			: out std_logic;
		-- usbMISO			: in std_logic;
		-- usbSCLK			: out std_logic;

		-- Front-panel WS2812/SK6812 single-wire serial output. Initial
		-- integration: 8 bits latched from I/O port 0xFF drive an 8-bit
		-- transparent capture chain into the FrontPanel_Subsystem,
		-- which then shifts a single-wire colour stream out to the LED
		-- string.
		fpLED_serial	: out std_logic;

		-- Front-panel profile file download (MiSTer OSD "FC5" file).
		-- fp_dl_active is high for the whole download, fp_dl_we pulses
		-- once per byte (byte on fp_dl_data). fp_profile_clear is a
		-- one-clk pulse on a hard reset that discards the loaded file.
		fp_dl_active	: in  std_logic := '0';
		fp_dl_we		: in  std_logic := '0';
		fp_dl_data		: in  std_logic_vector(7 downto 0) := (others => '0');
		fp_profile_clear	: in  std_logic := '0';
		-- OSD front-panel profile override: 0..7 = force that profile,
		-- "1xxx" = none (Z-80 port $A7 selects). See FrontPanel_Subsystem.
		fp_osd_profile	: in  std_logic_vector(3 downto 0) := "1111";
		-- OSD front-panel lamp-model override: "0mm" = force model mm
		-- (00 snapshot, 01 LED, 10 incandescent), "1xx" = none (Z-80
		-- port $A4 bits 3:2 select). See FrontPanel_Subsystem.
		fp_osd_lamp		: in  std_logic_vector(2 downto 0) := "100";

		-- SDRAM client interface. The Z-80's logical address is
		-- translated by the on-core MMU; any physical address that
		-- does not fall inside the low 64 KB block-RAM region exits
		-- through these ports to the SDRAM controller in MrZ80.sv.
		sdram_addr		: out std_logic_vector(26 downto 0);
		sdram_din		: out std_logic_vector(7 downto 0);
		sdram_we		: out std_logic;
		sdram_rd		: out std_logic;
		sdram_dout		: in  std_logic_vector(7 downto 0);
		sdram_line		: in  std_logic_vector(31 downto 0) := (others => '0');	-- the 4 bytes around it, byte 0 in 7:0
		sdram_ready		: in  std_logic;

		-- High when a .BIN boot image has been downloaded from the MiSTer
		-- OSD / HPS. When set, the MMU reset map points logical frame 0 at
		-- SDRAM page 0 so the Z-80 boots the loaded image from 0x0000.
		-- There is no built-in boot ROM: the top level holds the CPU in
		-- reset until an image has been loaded.
		bin_loaded		: in  std_logic := '0';

		-- Debug aid: when high, the .BIN was loaded into the on-chip 64 KB
		-- block RAM rather than SDRAM. Lets us isolate whether unpredictable
		-- behaviour comes from the SDRAM path or the load itself. In this
		-- mode the MMU's frame 0 is kept pointing at the block RAM page (the
		-- bin_loaded -> SDRAM-page-0 remap is suppressed), so the Z-80 boots
		-- the image from 0x0000 out of block RAM. When low (default), a
		-- loaded .BIN lives in SDRAM and frame 0 maps to SDRAM page 0.
		boot_to_blockram	: in  std_logic := '0';

		-- Block-RAM download write port (MiSTer ioctl side). Active only
		-- while a .BIN download targeting block RAM is in progress; the
		-- Z-80 is held in reset then, so there is no contention with the
		-- CPU's own block-RAM accesses.
		dl_bram_addr	: in  std_logic_vector(15 downto 0) := (others => '0');
		dl_bram_data	: in  std_logic_vector(7 downto 0)  := (others => '0');
		dl_bram_we		: in  std_logic := '0';

		-- MiSTer hps_io real-time-clock bus (BCD time + toggle in bit 64),
		-- feeds the DS12887 RTC at I/O ports $70/$71.
		hps_rtc			: in  std_logic_vector(64 downto 0) := (others => '0');

		-- Game controllers, as hps_io gives them (joystick_N(7:0) and
		-- joystick_l_analog_N), for the Cromemco D+7A at I/O ports $18-$1F.
		joy0			: in  std_logic_vector(7 downto 0) := (others => '0');
		joy1			: in  std_logic_vector(7 downto 0) := (others => '0');
		joy0_ana		: in  std_logic_vector(15 downto 0) := (others => '0');
		joy1_ana		: in  std_logic_vector(15 downto 0) := (others => '0');

		-- Dual YM2149 PSG at I/O ports $50/$51 and $68/$60 (MrZ80_PSG):
		-- signed 16-bit stereo for the MiSTer audio path, and the OSD
		-- "PSG Stereo" choice (0 = Mono, 1 = ABC, 2 = ACB).
		audio_l			: out std_logic_vector(15 downto 0);
		audio_r			: out std_logic_vector(15 downto 0);
		psg_stereo		: in  std_logic_vector(1 downto 0) := "00";

		-- MiSTer hps_io block-storage interface, serving the image-backed
		-- block device (hps_blockdev) at I/O ports $90-$97. The SPI sd_controller
		-- at $88-$8F is NOT connected to this; it only drives the physical
		-- SD card pins (sdCS/sdMOSI/sdMISO/sdSCLK).
		bd_lba			: out std_logic_vector(31 downto 0);
		bd_rd			: out std_logic;
		bd_wr			: out std_logic;
		bd_ack			: in  std_logic := '0';
		bd_buff_addr	: in  std_logic_vector(8 downto 0) := (others => '0');
		bd_buff_dout	: in  std_logic_vector(7 downto 0) := (others => '0');
		bd_buff_din		: out std_logic_vector(7 downto 0);
		bd_buff_wr		: in  std_logic := '0';
		bd_img_mounted	: in  std_logic := '0';
		bd_img_readonly	: in  std_logic := '0';
		bd_img_size		: in  std_logic_vector(63 downto 0) := (others => '0');
		bd_activity		: out std_logic;

		-- SSP (System Support Processor) seam, D-26/D-33. ssp_top lives in
		-- MrZ80.sv (Verilog); everything Z80-side is in this core. Every
		-- input defaults to its idle value so a core without the SSP (and
		-- the GHDL benches) behaves exactly as before.
		ssp_busrq_n		: in  std_logic := '1';	-- park request to the T80
		-- SSP file download (ssp_filedl): it needs the Z80 off the bus;
		-- grant = parked and the SDRAM port idle
		ext_busrq		: in  std_logic := '0';
		ext_grant		: out std_logic;
		ssp_z_reset_n	: in  std_logic := '1';	-- low = vent the Z80 CPU
		ssp_tramp_arm	: in  std_logic := '0';	-- G aaaa: arm reset-vector JP
		ssp_tramp_target	: in  std_logic_vector(15 downto 0) := (others => '0');
		ssp_freeze_any	: in  std_logic := '0';
		ssp_int_hold		: in  std_logic := '0';	-- R39: block INT while stepping
		ssp_eng_own		: in  std_logic := '0';	-- engine master (mux B)
		ssp_eng_addr	: in  std_logic_vector(15 downto 0) := (others => '0');
		ssp_eng_dout	: in  std_logic_vector(7 downto 0) := (others => '0');
		ssp_eng_mreq_n	: in  std_logic := '1';
		ssp_eng_iorq_n	: in  std_logic := '1';
		ssp_eng_rd_n	: in  std_logic := '1';
		ssp_eng_wr_n	: in  std_logic := '1';
		ssp_eng_m1_n	: in  std_logic := '1';
		ssp_eng_mrd_t1	: in  std_logic := '0';
		ssp_tramp_done	: out std_logic;
		ssp_cpu_cen		: out std_logic;		-- ungated cpu_cen (engine clock)
		ssp_cpu_din		: out std_logic_vector(7 downto 0);	-- cpuDataIn (engine reads)
		ssp_cpu_wait_n	: out std_logic;
		ssp_busack_n	: out std_logic;
		ssp_halt_n		: out std_logic;
		ssp_m1_n		: out std_logic;		-- raw T80 M1
		ssp_mc			: out std_logic_vector(2 downto 0);
		ssp_ts			: out std_logic_vector(2 downto 0);
		ssp_alt			: out std_logic;
		ssp_would_boundary	: out std_logic;
		-- M3 (R40): parked PHYSICAL memory client (ssp_mem_client). A request
		-- level from the bridge; borrows the SDRAM client port below while the
		-- Z80 is parked and the primary SDRAM FSM is idle.  Defaults = idle.
		ssp_ph_req		: in  std_logic := '0';
		ssp_ph_we		: in  std_logic := '0';
		ssp_ph_addr		: in  std_logic_vector(27 downto 0) := (others => '0');
		ssp_ph_wdata	: in  std_logic_vector(7 downto 0) := (others => '0');
		ssp_ph_done		: out std_logic;
		ssp_ph_err		: out std_logic;
		ssp_ph_rdata	: out std_logic_vector(7 downto 0);
		ssp_t80_reg		: out std_logic_vector(211 downto 0);
		-- R50 breakpoints (ssp_bp, D-42): the four slots as the bridge holds
		-- them, the bridge's arm (a park can follow, R49 B1) and its
		-- execute-match suppression (a step is running), and the hit report.
		ssp_bp_cfg		: in  std_logic_vector(127 downto 0) := (others => '0');
		ssp_bp_arm		: in  std_logic := '0';
		ssp_bp_xsup		: in  std_logic := '0';
		-- D-48 register write: the T80's direct register load (DIRSet/DIR,
		-- the write side of REG) and the settle step's NOP override in ssp_bp
		ssp_reg_dir		: in  std_logic_vector(211 downto 0) := (others => '0');
		ssp_reg_dirset	: in  std_logic := '0';
		ssp_reg_unhalt	: in  std_logic := '0';
		ssp_reg_nop_inj	: in  std_logic := '0';
		ssp_bp_hit		: out std_logic;
		ssp_bp_slots	: out std_logic_vector(3 downto 0);
		ssp_bp_type		: out std_logic_vector(2 downto 0);
		ssp_bp_addr		: out std_logic_vector(27 downto 0);
		ssp_bp_pc		: out std_logic_vector(15 downto 0);
		-- instruction history (ssp_hist): one pulse per instruction the T80
		-- starts, with the logical and physical address of its opcode fetch.
		ssp_hist_ev		: out std_logic;
		ssp_hist_addr	: out std_logic_vector(15 downto 0);
		ssp_hist_phys	: out std_logic_vector(27 downto 0);
		ssp_hist_regs	: out std_logic_vector(111 downto 0);	-- {A F B C D E H L SP IX IY}
		-- R50 front-panel sense ports (D-05, SSP_DESIGN 11.6): the debounced
		-- toggle bank S31..S0 and the encoder cursor, read by the Z80 at
		-- $FC-$FF and $FB.  All zero while no panel board is present.
		fp_sense_sw		: in  std_logic_vector(31 downto 0) := (others => '0');
		fp_sense_enc	: in  std_logic_vector(7 downto 0) := (others => '0');
		-- R44: the SSP's own terminal is on screen and takes the keyboard;
		-- this terminal then keeps no keys (they are still decoded)
		ssp_vdu_own		: in  std_logic := '0';

		-- Cromemco Dazzler page (R48, doc/DAZZLER.md). dz_show gates the
		-- 8-bit RGB page generated by the snooped frame buffer; the final
		-- page mux (SSP monitor > bitmap > Dazzler > terminal) is vt_display.
		dz_show			: out std_logic;
		dz_r			: out std_logic_vector(7 downto 0);
		dz_g			: out std_logic_vector(7 downto 0);
		dz_b			: out std_logic_vector(7 downto 0);
		-- The OSD's Graphics Device: 0 the one turned on last is shown, 1 only the bitmap
		-- graphics page, 2 only the TMS9918A, 3 no picture, the Dazzler's neither
		-- (doc/TMS9918_DESIGN.md)
		gfx_sel			: in std_logic_vector(1 downto 0) := "00";
		-- bm_tms: the picture is the TMS9918A's
		bm_tms			: out std_logic;
		-- The picture of these two (doc/GRAPHICS_DESIGN.md), in the same way.
		-- bm_full: it covers the whole picture, the title line's place too.
		bm_show			: out std_logic;
		bm_full			: out std_logic;
		bm_r			: out std_logic_vector(7 downto 0);
		bm_g			: out std_logic_vector(7 downto 0);
		bm_b			: out std_logic_vector(7 downto 0)
		);
end MicrocomputerZ80CPM;

architecture struct of MicrocomputerZ80CPM is

    signal reset_counter : unsigned(15 downto 0) := (others => '0');
    signal reset_n_internal : std_logic := '0';  -- Active low internal reset

	signal n_WR						: std_logic;
	signal n_RD						: std_logic;
	signal cpuAddress				: std_logic_vector(15 downto 0);
	signal cpuDataOut				: std_logic_vector(7 downto 0);
	signal cpuDataIn				: std_logic_vector(7 downto 0);
	signal cpuDbgRegisters			: std_logic_vector(211 downto 0);
	-- instruction history: the active register set the T80 exports in REG
	-- (BC/DE/HL follow EXX), packed {A F B C D E H L SP IX IY}
	signal hist_regs_in				: std_logic_vector(111 downto 0);

	-- T80 pins before z80_bus_mux (the names above are the Z80 nets
	-- AFTER the mux: n_MREQ/n_IORQ/n_RD/n_WR/n_M1, cpuAddress, cpuDataOut,
	-- cpu_mrd_t1).
	signal t80_addr					: std_logic_vector(15 downto 0);
	signal t80_dout					: std_logic_vector(7 downto 0);
	signal t80_mreq_n				: std_logic;
	signal t80_iorq_n				: std_logic;
	signal t80_rd_n					: std_logic;
	signal t80_wr_n					: std_logic;
	signal t80_m1_n					: std_logic;
	signal t80_rfsh_n				: std_logic;	-- T80 refresh phase (M1 T3/T4, HALT retries): I:R on the address bus
	signal t80_mrd_t1				: std_logic;
	signal t80_rst_n				: std_logic;
	signal t80_din					: std_logic_vector(7 downto 0);	-- cpuDataIn + trampoline
	signal t80_mc					: std_logic_vector(2 downto 0);
	signal t80_ts					: std_logic_vector(2 downto 0);
	signal t80_alt					: std_logic;
	signal t80_would_boundary		: std_logic;
	signal t80_insn_start			: std_logic;	-- R50: M1 of an instruction's first byte
	signal tramp_din				: std_logic_vector(7 downto 0);	-- cpuDataIn + trampoline
	signal tramp_active				: std_logic;

	-- Define some T80 control signals that are hardwired for the moment, but
	-- future cleverness awaits.   This allows us to wire these up to the
	-- signal chain thing now.
	signal n_INT   : std_logic;
	signal n_INT_ssp : std_logic;	-- R39: n_INT as seen by the T80
	signal n_NMI   : std_logic;
	signal n_BUSRQ : std_logic;
	signal n_M1    : std_logic;
	signal n_HALT  : std_logic;
	signal n_BUSAK : std_logic;

	-- Symbolic names for the CPU debug register vector (REG of T80s).
	-- Layout of cpuDbgRegisters (see T80.vhd), MSB first:
	--   [211] IFF2  [210] IFF1  [209:208] interrupt mode
	--   [207:192] IY   [191:176] HL'  [175:160] DE'  [159:144] BC'
	--   [143:128] IX   [127:112] HL   [111:96]  DE   [95:80]   BC
	--   [79:64]   PC   [63:48]   SP   [47:40] R  [39:32] I
	--   [31:24] F'  [23:16] A'  [15:8] F  [7:0] A
	-- (Primed = alternate register set; HL/DE/BC are always the CURRENT
	-- set, T80 swaps the slots when EXX is executed.)
	signal dbgReg_A					: std_logic_vector(7 downto 0);
	signal dbgReg_F					: std_logic_vector(7 downto 0);
	signal dbgReg_A_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_F_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_B					: std_logic_vector(7 downto 0);
	signal dbgReg_C					: std_logic_vector(7 downto 0);
	signal dbgReg_B_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_C_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_D					: std_logic_vector(7 downto 0);
	signal dbgReg_E					: std_logic_vector(7 downto 0);
	signal dbgReg_D_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_E_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_H					: std_logic_vector(7 downto 0);
	signal dbgReg_L					: std_logic_vector(7 downto 0);
	signal dbgReg_H_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_L_alt				: std_logic_vector(7 downto 0);
	signal dbgReg_IX				: std_logic_vector(15 downto 0);
	signal dbgReg_IY				: std_logic_vector(15 downto 0);
	signal dbgReg_PC				: std_logic_vector(15 downto 0);
	signal dbgReg_SP				: std_logic_vector(15 downto 0);
	signal dbgReg_IFF1				: std_logic;
	signal dbgReg_IFF2				: std_logic;
	signal dbgReg_IM				: std_logic_vector(1 downto 0);

	signal internalRam1DataOut		: std_logic_vector(7 downto 0);
	-- Block RAM port muxed between the CPU and the OSD download write path.
	signal bram_address				: std_logic_vector(15 downto 0);
	signal bram_data				: std_logic_vector(7 downto 0);
	signal bram_wren				: std_logic;
	signal bm_addr					: std_logic_vector(15 downto 0);	-- the display's port of the block RAM
	signal bm_q						: std_logic_vector(7 downto 0);
	signal n_bitmapCS				: std_logic :='1';   -- bitmap graphics page at 0xDC..0xDF
	signal bitmapDataOut			: std_logic_vector(7 downto 0);
	-- the two graphics devices: the same port as each of them uses it, and their pictures
	signal bmp_addr					: std_logic_vector(15 downto 0);
	signal tms_addr					: std_logic_vector(13 downto 0);
	signal tms_data					: std_logic_vector(7 downto 0);
	signal tms_we, bm_we			: std_logic;
	signal tms_req, tms_gnt			: std_logic;
	signal tms_gnt_q				: std_logic := '0';
	signal bmp_enable, tms_enable	: std_logic;
	signal dz_enable, dz_n_reset	: std_logic;
	signal bmp_show_q, tms_show_q	: std_logic := '0';
	signal tms_last					: std_logic := '0';		-- the one turned on last
	signal gfx_tms					: std_logic;			-- the TMS9918A is to be shown
	signal gfx_tms_q				: std_logic := '0';		-- and it is, in this frame
	signal bmp_n_reset				: std_logic;
	signal bmp_show, tms_show		: std_logic;
	signal bmp_full					: std_logic;
	signal bmp_r, bmp_g, bmp_b		: std_logic_vector(7 downto 0);
	signal tms_r, tms_g, tms_b		: std_logic_vector(7 downto 0);
	signal n_tmsCS					: std_logic :='1';   -- TMS9918A at 0x98/0x99
	signal tmsDataOut				: std_logic_vector(7 downto 0);
	signal n_int_tms				: std_logic;
	signal interface1DataOut		: std_logic_vector(7 downto 0);
	signal interface2DataOut		: std_logic_vector(7 downto 0);
	signal interface3DataOut		: std_logic_vector(7 downto 0);
	signal sdCardDataOut			: std_logic_vector(7 downto 0);
	signal fpSubsysDataOut			: std_logic_vector(7 downto 0);
	signal timerDataOut				: std_logic_vector(7 downto 0);
	signal rtcDataOut				: std_logic_vector(7 downto 0);

	signal n_memWR					: std_logic :='1';
	signal n_memRD 					: std_logic :='1';

	signal n_ioWR					: std_logic :='1';
	signal n_ioRD 					: std_logic :='1';
	
	signal n_MREQ					: std_logic :='1';
	signal n_IORQ					: std_logic :='1';	

	signal n_int1					: std_logic;
	signal n_int2					: std_logic;	-- the ACIA at $82, whichever port that is
	signal n_int3					: std_logic;	-- the ACIA at $84
	signal n_int_ser1, n_int_ser2	: std_logic;	-- serial ports 1 and 2
	signal serial_swap_q			: std_logic := '0';
	signal n_ser82CS, n_ser84CS		: std_logic :='1';
	
	signal n_internalRam1CS			: std_logic :='1';
	signal n_interface1CS			: std_logic :='1';
	signal term_key_valid			: std_logic;	-- key for this terminal, not the SSP's
	signal term_tx_valid, term_tx_ready	: std_logic;
	signal text_valid, text_ready	: std_logic;	-- the same, for vt_core
	signal term_rx_valid, term_rx_take	: std_logic;
	signal term_rx_flush			: std_logic;
	signal term_tx_data, term_rx_data	: std_logic_vector(7 downto 0);
	signal n_interface2CS			: std_logic :='1';	-- serial port 1
	signal n_interface3CS			: std_logic :='1';	-- serial port 2
	signal n_sdCardCS				: std_logic :='1';
	signal n_blockDevCS				: std_logic :='1';   -- hps_blockdev at $90-$97
	signal blockDevDataOut			: std_logic_vector(7 downto 0);
	signal n_fpLatchCS				: std_logic :='1';   -- output latches 0xF8..0xFF (write)
	signal n_fpSenseCS				: std_logic :='1';   -- R50: panel sense reads $F8-$FF
	signal fpSenseDataOut			: std_logic_vector(7 downto 0);
	signal n_fpSubsysCS				: std_logic :='1';   -- FrontPanel_Subsystem 8-port window at 0xA0..0xA7
	signal n_mmuCS					: std_logic :='1';   -- MMU 16-port window at 0xB0..0xBF
	signal n_timerCS				: std_logic :='1';   -- BenchTimer 16-port window at 0xC0..0xCF
	signal n_itimerCS				: std_logic :='1';   -- IntervalTimer 8-port window at 0xD0..0xD7
	signal itimerDataOut			: std_logic_vector(7 downto 0);
	signal n_int_itimer				: std_logic :='1';   -- IntervalTimer interrupt request (active low)
	signal n_rtcCS					: std_logic :='1';   -- DS12887 RTC index/data pair at 0x70/0x71
	signal n_fpIndCS				: std_logic :='1';   -- its second window at 0xA8..0xAF: title line indicators
	signal n_dazzlerCS				: std_logic :='1';   -- Cromemco Dazzler pair at 0x0E/0x0F (R48)
	signal dazzlerDataOut			: std_logic_vector(7 downto 0);
	signal n_joyCS					: std_logic :='1';   -- Cromemco D+7A (joysticks) at 0x18..0x1F
	signal joyDataOut				: std_logic_vector(7 downto 0);
	signal n_fppCS					: std_logic :='1';   -- floating point unit at 0xDA/0xDB
	signal fppDataOut				: std_logic_vector(7 downto 0);
	signal dz_mem_wr				: std_logic := '1';    -- raw CPU memory-write strobe (active high)
	signal n_psg1SelCS				: std_logic :='1';   -- PSG device 1 SELECT at 0x50
	signal n_psg1DatCS				: std_logic :='1';   -- PSG device 1 DATA at 0x51
	signal n_psg2SelCS				: std_logic :='1';   -- PSG device 2 SELECT at 0x68
	signal n_psg2DatCS				: std_logic :='1';   -- PSG device 2 DATA at 0x60
	signal psgDataOut				: std_logic_vector(7 downto 0);
	signal psg_cs_sel1, psg_cs_dat1	: std_logic;          -- active-high copies for the
	signal psg_cs_sel2, psg_cs_dat2	: std_logic;          -- (Verilog) PSG component
	signal psg_io_wr				: std_logic;

	-- Components/PSG/MrZ80_PSG.sv (SystemVerilog, so a component
	-- declaration; GHDL lanes bind it to sim/MrZ80_PSG_stub.vhd).
	component MrZ80_PSG is
		generic (
			CLK_HZ        : integer := 50000000;
			PSG_HZ        : integer := 1789772;
			DAC_BITS      : integer := 10;
			SETTLE_CYCLES : integer := 10000000
		);
		port (
			clk         : in  std_logic;
			reset_n     : in  std_logic;
			stereo_mode : in  std_logic_vector(1 downto 0);
			cs_sel1     : in  std_logic;
			cs_dat1     : in  std_logic;
			cs_sel2     : in  std_logic;
			cs_dat2     : in  std_logic;
			io_wr       : in  std_logic;
			din         : in  std_logic_vector(7 downto 0);
			dout        : out std_logic_vector(7 downto 0);
			audio_l     : out std_logic_vector(15 downto 0);
			audio_r     : out std_logic_vector(15 downto 0)
		);
	end component;

	-- DS12887 RTC plumbing (index/data port pair)
	signal rtc_idx					: std_logic_vector(6 downto 0) := (others => '0');
	signal rtc_stb_d1				: std_logic := '0';
	signal rtc_stb_d2				: std_logic := '0';
	signal rtc_pulse				: std_logic;
	signal rtc_req					: std_logic;
	signal rtc_wrt					: std_logic;
	signal rtc_dbi					: std_logic_vector(7 downto 0);
	signal rtc_rdata				: std_logic_vector(7 downto 0) := (others => '1');

	-- MMU plumbing. The MMU translates the Z-80's 16-bit logical address
	-- into a 28-bit physical address (physical_page_bits = 14), covering a
	-- 256 MB physical space (16384 pages x 16 KB). Physical pages 0..8191
	-- are the 128 MB of SDRAM; physical page 8192 (physical 0x8000000) is
	-- the relocated 64 KB on-chip block RAM, sitting just above the SDRAM.
	-- The same block exposes the four mapping registers, a direct-access
	-- pointer, and a direct-access data port, all through an external
	-- chip-select (mmu_io_cs) tied to the 0xB0..0xBF window.
	signal mmu_phys_addr			: std_logic_vector(27 downto 0);
	signal mmu_dataOut				: std_logic_vector(7 downto 0);
	signal mmu_io_cs				: std_logic;
	signal mmu_req_mem_in			: std_logic;
	signal mmu_req_io_in			: std_logic;
	signal mmu_req_read				: std_logic;
	signal mmu_req_write			: std_logic;
	signal mmu_req_mem_out			: std_logic;
	signal mmu_req_io_out			: std_logic;
	signal mmu_cpu_wait				: std_logic;
	signal mmu_reset				: std_logic;
	-- bin_loaded as seen by the MMU reset map. The frame-0 -> SDRAM-page-0
	-- remap is suppressed while booting a .BIN out of block RAM (debug
	-- path), so frame 0 stays pointed at the block RAM page in that mode.
	signal mmu_bin_loaded			: std_logic;

	-- Physical-memory decode. The block RAM has been relocated to physical
	-- page 8192 (physical 0x8000000, the 64 KB window at phys_addr(27:16) =
	-- "100000000000"), just above the 128 MB SDRAM. SDRAM occupies physical
	-- 0x0000000..0x7FFFFFF (phys_addr(27) = '0'). The two regions are now
	-- disjoint, so SDRAM is no longer shadowed and its full 128 MB is
	-- addressable.
	signal phys_in_blockram			: std_logic;
	signal phys_in_sdram			: std_logic;

	-- SDRAM client (see "SDRAM CLIENT FSM" below): the state of the CPU's access.
	type sdram_state_t is (S_IDLE, S_LOOK, S_MISS, S_REQ, S_HOLD, S_DONE, S_WHOLD);
	signal sdram_state				: sdram_state_t := S_IDLE;
	signal sdram_wait_n				: std_logic := '1';
	signal sdram_spec				: std_logic := '0';  -- current read is speculative
	signal sdram_lk_addr			: std_logic_vector(26 downto 0) := (others => '0');  -- its address
	signal sdram_cpu_acc			: std_logic;         -- CPU strobe cycle to SDRAM
	signal sdram_spec_go			: std_logic;         -- T1 of an SDRAM memory read
	signal sdram_match				: std_logic;         -- CPU reads sdram_lk_addr
	signal cpu_mrd_t1				: std_logic;         -- T80s MRD_T1
	-- The request to the SDRAM controller. Address and data are latched when it is
	-- raised and held for the clock-domain crossing.
	signal sdram_we_reg				: std_logic := '0';
	signal sdram_rd_reg				: std_logic := '0';
	signal sdram_addr_r				: std_logic_vector(26 downto 0) := (others => '0');
	signal sdram_din_r				: std_logic_vector(7 downto 0) := (others => '0');
	signal sdram_free				: std_logic;         -- a request may be raised
	-- Between two requests the level (sdram_we/rd) must stay low long enough for
	-- the 2-FF synchroniser in the clk_ram domain (MrZ80.sv) to see it low, else
	-- the next request is not seen as a new one and the controller deadlocks:
	-- 2 clk are >= 3 clk_ram edges at 96.7 MHz; the synchroniser needs 2.
	signal sdram_gap_cnt			: unsigned(1 downto 0) := (others => '0');
	-- Combinational early release: high in the clk cycle in which the
	-- completion pulse (sdram_ready) arrives in S_REQ for a confirmed read
	-- (or a speculative read is confirmed in S_HOLD), one cycle before the
	-- registered sdram_wait_n goes high.
	signal sdram_release			: std_logic;
	-- Cache for SDRAM reads (Components/CACHE/sdram_cache.vhd)
	signal cache_en					: std_logic;
	signal cache_spd				: std_logic := '0';  -- CPU speed setting above 10 MHz
	signal cache_on					: std_logic;
	signal cache_hit				: std_logic;
	signal cache_q					: std_logic_vector(7 downto 0);
	signal cache_q_r				: std_logic_vector(7 downto 0) := (others => '0');
	signal cache_sel				: std_logic := '0';  -- the read is answered by cache_q_r
	signal cache_upd				: std_logic := '0';
	signal cache_fill				: std_logic;
	signal sdram_rdata				: std_logic_vector(7 downto 0);

	-- M3 (R40): parked physical memory client borrows the SDRAM client port.
	signal ph_c_addr				: std_logic_vector(26 downto 0);
	signal ph_c_din					: std_logic_vector(7 downto 0);
	signal ph_c_we					: std_logic;
	signal ph_c_rd					: std_logic;
	signal ph_borrow				: std_logic;
	signal ph_parked				: std_logic;
	signal ph_prim_idle				: std_logic;

	-- Combined wait_n into the t80s core: AND of MMU's wait request and
	-- the SDRAM FSM's stall.
	signal cpu_wait_n				: std_logic;

	-- Output latches at ports $F8 (0) to $FF (7), shown on the capture chain.
	type fp_latches_t is array (0 to 7) of std_logic_vector(7 downto 0);
	signal fpLatches				: fp_latches_t := (others => (others => '0'));
	signal fpLatch					: std_logic_vector(7 downto 0);	-- the one at $FF

	-- Front-panel refresh tick: ~60 Hz pulse (one clk-wide) generated
	-- from the 50 MHz system clock to drive a frame of LED updates.
	-- 50_000_000 / 60 = 833_333 cycles per tick.
	signal fpRefreshCount			: unsigned(19 downto 0) := (others => '0');
	signal fpRefreshTick			: std_logic := '0';

	-- Capture-chain wiring between the front-panel chain segments. The
	-- segments are daisy-chained toward the FrontPanel_Subsystem, shifting
	-- MSB-first, so the signal that leaves one segment enters the next:
	--
	--   fpChainLatches [304-367] --fpChainLatchesOut--> fpChainCache   [300-303]
	--   fpChainCache   [300-303] --fpChainCacheOut-->  fpChainStrobe   [292-299]
	--   fpChainStrobe  [292-299] --fpChainStrobeOut--> fpChainEnd      [260-291]
	--   fpChainEnd     [260-291] --fpChainEndOut-->    fpChainCPUctl   [252-259]
	--   fpChainCPUctl  [252-259] --fpChainCPUctlOut--> fpChainPhysAddrBus [224-251]
	--   PhysAddrBus    [224-251] --fpChainPhysAddr-->   fpChainRegs     [32-223]
	--   fpChainRegs    [32-223]  --fpChainRegsOut-->    fpChainStaticTest [8-31]
	--   StaticTest     [8-31]    --fpChainStatic-->     fpChain         [0-7]
	--   fpChain        [0-7]     --fpChainSerial-->     FrontPanel_Subsystem
	--
	-- One signal per segment boundary (VHDL cannot wire two component
	-- ports together directly). Listed in chain order, lowest bits first.
	--
	-- All segments additionally share a freeze input (fpChainFreeze, from
	-- fpSubsys): the refresh hold-off. While the T80 asserts RFSH_n (M1
	-- T3/T4 / HALT retries, I:R on the address bus) and the $A4 bit-1
	-- enable is set (it resets to 1), the capture registers of every
	-- segment hold their previous value, so a frame latch can never
	-- sample refresh-phase bus state. latch/shift_en and the shift
	-- registers are unaffected. See Components/FRONTPANEL/README.md and
	-- doc/SIGNAL-CAPTURES.md.
	--
	-- NOTE: Any change to the chain segments below (add/remove/reorder,
	-- width or signal changes) MUST be reflected in SIGNAL-CAPTURES.md,
	-- the authoritative bit-allocation reference for this chain.
	signal fpChainSerial			: std_logic;  -- fpChain           -> FrontPanel_Subsystem
	signal fpChainStatic			: std_logic;  -- fpChainStaticTest -> fpChain
	signal fpChainRegsOut			: std_logic;  -- fpChainRegs     -> fpChainStaticTest
	signal fpChainPhysAddr			: std_logic;  -- PhysAddrBus     -> fpChainRegs
	signal fpChainCPUctlOut			: std_logic;  -- fpChainCPUctl   -> fpChainPhysAddrBus
	signal fpChainEndOut			: std_logic;  -- fpChainEnd      -> fpChainCPUctl
	signal fpChainStrobeOut			: std_logic;  -- fpChainStrobe   -> fpChainEnd
	-- Capture-chain control, fanned out to every segment:
	signal fpChainLatch				: std_logic;
	signal fpChainShiftEn			: std_logic;
	signal fpChainFreeze			: std_logic;	-- refresh hold-off (from fpSubsys, enabled by $A4 bit 1, on at reset)
	-- Chain 8-31 capture data: address bus plus the data bus seen by the
	-- CPU (bus contents during reads/idle, CPU-driven value during writes).
	-- Hoisted into a signal because VHDL does not allow when/else conditional
	-- expressions in port associations (same reason as mmu_reset above).
	signal fpStaticBusData			: std_logic_vector(23 downto 0);
	signal fpStaticDataBus			: std_logic_vector(7 downto 0);
	signal serialClkCount				: unsigned(15 downto 0);
	-- clk cycles per T-state at the three speeds. MrZ80.sdc reads the smallest,
	-- CPU_DIV_MIN, for its multicycle constraints: no speed may use fewer, and
	-- "constant CPU_DIV_MIN : ... := N;" must stay on one line. 1 does not work
	-- with the SDRAM state machine.
	constant CPU_DIV_10MHZ			: integer range 2 to 63 := 5;
	constant CPU_DIV_MID			: integer range 2 to 63 := 3;
	constant CPU_DIV_MIN			: integer range 2 to 63 := 2;
	signal cpuClkCount				: std_logic_vector(5 downto 0) := (others => '0');
	signal cpu_div					: integer range 2 to 63 := CPU_DIV_10MHZ;	-- the speed asked for
	signal cpu_slow					: std_logic := '1';	-- the SSP needs 10 MHz
	-- CPU speed port ($D8): a speed selected by software instead of the OSD's
	signal n_speedCS				: std_logic;
	signal speed_osd				: std_logic_vector(1 downto 0) := "00";	-- cpu_speed, 1 clk ago
	signal speed_sw					: std_logic_vector(1 downto 0) := "00";
	signal speed_sel				: std_logic := '0';		-- '1': speed_sw counts
	signal speed_now				: std_logic_vector(1 downto 0);
	signal speedDataOut				: std_logic_vector(7 downto 0);
	signal cpu_data_bp				: std_logic;		-- a data breakpoint is armed
	-- performance counters (port $D9)
	signal n_perfCS					: std_logic;
	signal perfDataOut				: std_logic_vector(7 downto 0);
	signal perf_waiting				: std_logic;		-- this T-state is a wait state
	signal perf_skip				: std_logic;		-- the SSP's doing, not the program's
	signal insn_ev					: std_logic;		-- 1 clk per instruction started
	signal bp_injecting				: std_logic;
	-- 1 clk per CPU access that looked in the cache:
	-- write miss (3), write hit (2), read miss (1), read hit (0)
	signal cache_ev					: std_logic_vector(3 downto 0) := "0000";
	signal cache_looked				: std_logic := '0';	-- the read in progress did
	-- the same as lamps: pulses of equal length, bit CACHE_PULSE_LEN-1 is the output
	constant CACHE_PULSE_LEN			: integer := 5;
	type cache_pulse_t is array (0 to 3) of std_logic_vector(CACHE_PULSE_LEN-1 downto 0);
	signal cache_pulse				: cache_pulse_t := (others => (others => '0'));
	signal fpChainCacheOut			: std_logic;
	signal fpChainLatchesOut		: std_logic;	-- fpChainLatches -> fpChainCache
	signal cpu_tdiv					: integer range 2 to 63;	-- clk cycles of this T-state
	signal sdClkCount				: std_logic_vector(5 downto 0); 	
	-- CPU clock enable. The T80 is clocked by clk (50 MHz) and advances
	-- one T-state on each clk edge at which cpu_cen = '1'; see SYSTEM CLOCKS.
	signal cpu_cen					: std_logic := '0';
	signal serialClock				: std_logic;
	signal sdClock					: std_logic;

	
begin
process(clk)
begin
	if rising_edge(clk) then
		if N_RESET = '0' then
			reset_counter <= (others => '0');
			reset_n_internal <= '0';
		else
			if reset_counter /= unsigned'(X"FFFF") then
				reset_counter <= reset_counter + 1;
				reset_n_internal <= '0';
			else
				reset_n_internal <= '1';
			end if;
		end if;
	end if;
end process;

-- ____________________________________________________________________________________
-- CPU CHOICE GOES HERE

cpu1 : entity work.t80s
generic map(mode => 1, t2write => 1, iowait => 0)
port map(
	reset_n => t80_rst_n,
	clk_n => clk,
	cen => cpu_cen,
	wait_n => cpu_wait_n,
	int_n => n_INT_ssp,	-- R39: gated by ssp_int_hold (step mask)
	nmi_n => n_NMI,
	busrq_n => n_BUSRQ,
	mreq_n => t80_mreq_n,
	iorq_n => t80_iorq_n,
	rd_n => t80_rd_n,
	wr_n => t80_wr_n,
	m1_n => t80_m1_n,
	rfsh_n => t80_rfsh_n,	-- refresh phase (feeds fpSubsys refresh hold-off, $A4 bit 1)
	halt_n => n_HALT,
	busak_n => n_BUSAK,
	a => t80_addr,
	di => t80_din,
	do => t80_dout,
	mrd_t1 => t80_mrd_t1,
	mc => t80_mc,
	ts => t80_ts,
	alt => t80_alt,
	would_boundary => t80_would_boundary,
	insn_start => t80_insn_start,
	-- LOCAL (D-25): FREEZE_req_n is a dead port in the T80 (R28 erratum);
	-- the park request is BUSRQ_n. FREEZE_any is the P1b step-mode hook.
	FREEZE_req_n => '1', FREEZE_any => ssp_freeze_any,
        REG => cpuDbgRegisters,
	DIRSet => ssp_reg_dirset,
	DIRUnhalt => ssp_reg_unhalt,
	DIR => ssp_reg_dir
);

-- SSP boundary (D-26, R25): the single Z80 bus master mux sits at the T80
-- output boundary. With the SSP idle (busrq_n high, eng_own low) it is a
-- pass-through of the T80 pins.
bus_mux : entity work.z80_bus_mux
port map (
	clk          => clk,
	rst_n        => reset_n_internal,
	t80_addr     => t80_addr,
	t80_dout     => t80_dout,
	t80_mreq_n   => t80_mreq_n,
	t80_iorq_n   => t80_iorq_n,
	t80_rd_n     => t80_rd_n,
	t80_wr_n     => t80_wr_n,
	t80_m1_n     => t80_m1_n,
	t80_mrd_t1   => t80_mrd_t1,
	t80_busack_n => n_BUSAK,
	busrq_n      => n_BUSRQ,
	eng_own      => ssp_eng_own,
	eng_addr     => ssp_eng_addr,
	eng_dout     => ssp_eng_dout,
	eng_mreq_n   => ssp_eng_mreq_n,
	eng_iorq_n   => ssp_eng_iorq_n,
	eng_rd_n     => ssp_eng_rd_n,
	eng_wr_n     => ssp_eng_wr_n,
	eng_m1_n     => ssp_eng_m1_n,
	eng_mrd_t1   => ssp_eng_mrd_t1,
	cpu_addr     => cpuAddress,
	cpu_dout     => cpuDataOut,
	cpu_mreq_n   => n_MREQ,
	cpu_iorq_n   => n_IORQ,
	cpu_rd_n     => n_RD,
	cpu_wr_n     => n_WR,
	cpu_m1_n     => n_M1,
	cpu_mrd_t1   => cpu_mrd_t1
);

-- Z80-CPU reset vent + reset-vector JP injector for "G aaaa" (D-02, R28).
-- Idle: t80_rst_n = reset_n_internal and t80_din = cpuDataIn.
tramp : entity work.ssp_tramp
port map (
	clk       => clk,
	cen       => cpu_cen,
	sys_rst_n => reset_n_internal,
	z_reset_n => ssp_z_reset_n,
	t80_rst_n => t80_rst_n,
	arm       => ssp_tramp_arm,
	target    => ssp_tramp_target,
	done      => ssp_tramp_done,
	active    => tramp_active,
	addr      => cpuAddress,
	mreq_n    => n_MREQ,
	rd_n      => n_RD,
	din_in    => cpuDataIn,
	din_out   => tramp_din
);

-- Breakpoints (R50, D-42): physical-address compare on the T80's own memory
-- cycles (its pins before z80_bus_mux, MMU output) and the execute-breakpoint
-- JR $ injection, chained after the trampoline on the CPU data input.  Idle
-- (no slot enabled, or ssp_bp_arm low): t80_din = tramp_din.
bp : entity work.ssp_bp
port map (
	clk        => clk,
	rst_n      => t80_rst_n,
	cfg        => ssp_bp_cfg,
	arm        => ssp_bp_arm,
	x_sup      => ssp_bp_xsup,
	tramp_act  => tramp_active,
	nop_inj    => ssp_reg_nop_inj,
	busak_n    => n_BUSAK,
	m1_n       => t80_m1_n,
	mreq_n     => t80_mreq_n,
	rd_n       => t80_rd_n,
	wr_n       => t80_wr_n,
	halt_n     => n_HALT,
	insn_start => t80_insn_start,
	addr       => t80_addr,
	phys       => mmu_phys_addr,
	regs       => hist_regs_in,
	din_in     => tramp_din,
	din_out    => t80_din,
	hit        => ssp_bp_hit,
	hit_slots  => ssp_bp_slots,
	hit_type   => ssp_bp_type,
	hit_addr   => ssp_bp_addr,
	hit_pc     => ssp_bp_pc,
	injecting  => bp_injecting,
	istart      => insn_ev,
	istart_addr => ssp_hist_addr,
	istart_phys => ssp_hist_phys,
	istart_regs => ssp_hist_regs
);

ssp_hist_ev        <= insn_ev;
ssp_cpu_cen        <= cpu_cen;
ssp_cpu_din        <= cpuDataIn;
ssp_cpu_wait_n     <= cpu_wait_n;
ssp_busack_n       <= n_BUSAK;
ssp_halt_n         <= n_HALT;
ssp_m1_n           <= t80_m1_n;
ssp_mc             <= t80_mc;
ssp_ts             <= t80_ts;
ssp_alt            <= t80_alt;
ssp_would_boundary <= t80_would_boundary;
ssp_t80_reg        <= cpuDbgRegisters;
hist_regs_in       <= cpuDbgRegisters(7 downto 0)     & cpuDbgRegisters(15 downto 8)    -- A, F
                    & cpuDbgRegisters(95 downto 80)   & cpuDbgRegisters(111 downto 96)  -- BC, DE
                    & cpuDbgRegisters(127 downto 112) & cpuDbgRegisters(63 downto 48)   -- HL, SP
                    & cpuDbgRegisters(143 downto 128) & cpuDbgRegisters(207 downto 192);-- IX, IY

-- The bus-request input is driven by the SSP. INT comes from the
-- IntervalTimer ($D0-$D7), the Terminal and the ACIA devices
-- (io1/io2/io3); the Z80 runs in interrupt mode 1 and software polls
-- the sources at $38.
n_INT   <= n_int_itimer and n_int1 and n_int2 and n_int3 and n_int_tms;

-- R39 single-step interrupt mask (owner ruling): while the SSP step
-- sequencer is armed (ssp_int_hold), INT is forced inactive for the T80.
-- This is what keeps an IntervalTimer tick from hijacking a single-step trace
-- (it would INT-acknowledge instead of executing the stepped instruction).
n_INT_ssp <= '1' when ssp_int_hold = '1' else n_INT;   -- held INACTIVE (active-low)
n_NMI   <= '1';
n_BUSRQ <= ssp_busrq_n and not ext_busrq;

-- ____________________________________________________________________________________
-- MMU GOES HERE

-- Active-high request signals for the MMU. The MMU uses synchronous,
-- active-high request semantics; the Z-80 native signals are active-low.
-- A separate `mmu_reset` signal is used because VHDL-93 (Quartus default)
-- does not allow expressions in port associations.
mmu_req_mem_in <= not n_MREQ;
mmu_req_io_in  <= not n_IORQ;
mmu_req_read   <= not n_RD;
mmu_req_write  <= not n_WR;
mmu_reset      <= not N_RESET;
mmu_bin_loaded <= bin_loaded and not boot_to_blockram;

-- physical_page_bits => 14 gives a 28-bit / 256 MB physical address space
-- (16384 pages x 16 KB). block_ram_page => 8192 places the relocated 64 KB
-- block RAM at physical 0x8000000, just above the 128 MB SDRAM (pages
-- 0..8191). bin_loaded steers the reset map of frame 0 (block RAM page by
-- default, SDRAM page 0 when a .BIN boot image is loaded).
mmu1 : entity work.MMU
generic map(physical_page_bits => 14, block_ram_page => 8192)
port map(
	clk            => clk,
	reset          => mmu_reset,
	address_in     => cpuAddress,
	address_out    => mmu_phys_addr,
	cpu_data_in    => cpuDataOut,
	cpu_data_out   => mmu_dataOut,
	cpu_wait       => mmu_cpu_wait,
	req_mem_in     => mmu_req_mem_in,
	req_mem_out    => mmu_req_mem_out,
	req_io_in      => mmu_req_io_in,
	req_io_out     => mmu_req_io_out,
	io_cs          => mmu_io_cs,
	req_read       => mmu_req_read,
	req_write      => mmu_req_write,
	bin_loaded     => mmu_bin_loaded
);

-- Physical-memory decode. The block RAM has been relocated to physical
-- page 8192 (physical 0x8000000): its 64 KB window is selected when
-- phys_addr(27:16) = "100000000000". SDRAM occupies the low 128 MB,
-- selected when phys_addr(27) = '0'. The regions are disjoint, so the
-- choice of whether logical 0x0000 sees block RAM or SDRAM is made purely
-- by the MMU's frame-0 mapping (driven by bin_loaded inside the MMU), not
-- by force-enabling/disabling the block RAM here.
phys_in_blockram <= '1' when mmu_phys_addr(27 downto 16) = "100000000000" else '0';
phys_in_sdram    <= '1' when mmu_phys_addr(27) = '0' else '0';

-- Combined wait_n into the CPU. cpu_wait_n = '0' stalls the Z-80.
-- sdram_release lets the T80 see the end of an SDRAM wait in the same clk
-- cycle as the completion pulse instead of one cycle later; the T80 only
-- samples WAIT_n on cpu_cen edges, and this is an ordinary single-cycle
-- clk path (done_sync/done_seen -> T80), so it is STA-checked.
sdram_release <= '1' when (sdram_state = S_REQ and sdram_ready = '1' and
                           (sdram_spec = '0' or sdram_match = '1')) or
                          (sdram_state = S_HOLD and sdram_match = '1') else '0';
cpu_wait_n <= (not mmu_cpu_wait) and (sdram_wait_n or sdram_release);
-- ____________________________________________________________________________________
-- RAM GOES HERE

-- Block RAM is addressed by the MMU's physical output (low 16 bits). It is
-- the backing store for the relocated block RAM page 8192..8195 (physical
-- 0x8000000..0x800FFFF). Writes are qualified by both the memory-write
-- strobe and the physical decode (phys_in_blockram).
-- During a block-RAM-targeted .BIN download the CPU is in reset, so the
-- download write port drives the block RAM's address/data/wren. Otherwise
-- the CPU's MMU-translated physical address and write strobe are used.
bram_address <= dl_bram_addr when dl_bram_we = '1' else mmu_phys_addr(15 downto 0);
bram_data    <= dl_bram_data when dl_bram_we = '1' else cpuDataOut;
-- The write strobe is the MMU's promoted memory write (req_mem_out AND
-- req_write), not n_memWR: n_memWR only covers ordinary memory cycles, so
-- writes through the MMU direct-access data port (+12, an I/O cycle that
-- the MMU turns into a physical memory cycle) were silently dropped when
-- the pointer addressed block RAM. Found by testing/sdramstress.asm, whose
-- block-RAM reference run does OTIR through the port. For ordinary memory
-- cycles this is identical to the old not(n_memWR) term.
bram_wren    <= '1' when dl_bram_we = '1' else
                (mmu_req_mem_out and mmu_req_write and not n_internalRam1CS);

ram1: entity work.InternalRam64K
port map
(
	address => bram_address,
	clock => clk,
	data => bram_data,
	wren => bram_wren,
	q => internalRam1DataOut,
	address_b => bm_addr,
	data_b => tms_data,
	wren_b => bm_we,
	q_b => bm_q
);

-- ____________________________________________________________________________________
-- INPUT/OUTPUT DEVICES GO HERE	


-- Video terminal: 6850 registers, and the terminal behind them.  While the SSP
-- monitor's screen is up, the keys go there.
term_key_valid <= vt_key(16) and not ssp_vdu_own;
-- Bytes for the terminal go to its 4014 while that is active.
text_valid    <= term_tx_valid and not tek_active;
tek_valid     <= term_tx_valid and tek_active;
tek_data      <= term_tx_data;
term_tx_ready <= tek_ready when tek_active = '1' else text_ready;

io1 : entity work.vt_acia
port map (
	clk => clk,
	n_reset => N_RESET,
	n_wr => n_interface1CS or n_ioWR,
	n_rd => n_interface1CS or n_ioRD,
	reg_sel => cpuAddress(0),
	data_in => cpuDataOut,
	data_out => interface1DataOut,
	n_int => n_int1,
	tx_valid => term_tx_valid,
	tx_data => term_tx_data,
	tx_ready => term_tx_ready,
	rx_valid => term_rx_valid,
	rx_data => term_rx_data,
	rx_take => term_rx_take,
	rx_flush => term_rx_flush
);

term1 : entity work.vt_core
port map (
	clk => clk,
	n_reset => N_RESET,
	cfg_wide => vt_cfg(4),
	cfg_rows => vt_cfg(3 downto 2),
	cfg_vt220 => vt_cfg(1),
	cfg_bsdel => vt_cfg(0),
	cfg_title => vt_title_on,
	title => vt_title,
	tek_ok => tek_ok,
	tek_enter => tek_enter,
	tek_used => tek_used,
	tek_shown => tek_shown,
	tek_home => tek_home,
	tek_page => tek_page,
	tek_req => tek_req,
	tek_reply => tek_reply,
	tek_take => tek_take,
	tek_short => tek_short,
	tek_gin => tek_gin,
	tek_key => tek_key,
	tek_move => tek_move,
	tek_click => tek_click,
	tx_valid => text_valid,
	tx_data => term_tx_data,
	tx_ready => text_ready,
	rx_valid => term_rx_valid,
	rx_data => term_rx_data,
	rx_take => term_rx_take,
	rx_flush => term_rx_flush,
	k_valid => term_key_valid,
	k_kind => vt_key(15 downto 13),
	k_code => vt_key(12 downto 5),
	k_shift => vt_key(4),
	k_alt => vt_key(3),
	k_ctrl => vt_key(2),
	k_num => vt_key(1),
	k_repeat => vt_key(0),
	bell => vt_bell,
	r_req => vt_req,
	r_addr => ieee.numeric_std.unsigned(vt_addr),
	r_cell => vt_cell,
	r_row => ieee.numeric_std.unsigned(vt_row),
	std_logic_vector(r_base) => vt_base(12 downto 0),
	r_size => vt_base(14 downto 13),
	d_wide => vt_disp(0),
	std_logic_vector(d_rows) => vt_disp(5 downto 1),
	std_logic_vector(d_cx) => vt_disp(13 downto 6),
	std_logic_vector(d_cy) => vt_disp(18 downto 14),
	d_cursor => vt_disp(19),
	d_blink => vt_disp(20),
	d_shape => vt_disp(22 downto 21),
	d_reverse => vt_disp(23),
	std_logic_vector(d_view) => vt_disp(32 downto 24),
	d_dead => vt_disp(33),
	late => vt_late,
	m_ready => tm_ready,
	m_stuck => tm_stuck,
	m_rreq => tm_rreq,
	m_raddr => tm_raddr,
	m_rlen => tm_rlen,
	m_rtake => tm_rtake,
	m_valid => tm_valid,
	m_last => tm_last,
	m_word => tm_word,
	m_rdata => tm_rdata,
	m_wreq => tm_wreq,
	m_waddr => tm_waddr,
	m_wdata => tm_wdata,
	m_wtake => tm_wtake
);

-- Cromemco "TV Dazzler" colour graphics (doc/DAZZLER.md). Port pair
-- $0E/$0F; draws its snooped frame buffer on the common raster as an
-- alternate video page (dz_* outputs), which vt_display shows below the SSP
-- monitor and above the terminal.
-- Keyboard stays with the terminal: the Dazzler has no input side.
dazzler1 : entity work.dazzler
port map (
	clk => clk,
	hpos => ieee.numeric_std.unsigned(vt_hpos),
	vpos => ieee.numeric_std.unsigned(vt_vpos),
	n_reset => dz_n_reset,
	addr => cpuAddress(7 downto 0),
	wdata => cpuDataOut,
	n_wr => n_dazzlerCS or n_ioWR,
	rdata => dazzlerDataOut,
	mem_wr => dz_mem_wr,
	mem_addr => cpuAddress,
	mem_wdata => cpuDataOut,
	show => dz_show,
	r => dz_r,
	g => dz_g,
	b => dz_b,
	title => vt_title_on
);

-- Cromemco D+7A with two JS-1 joysticks, the Dazzler's game controls. Ports $18-$1F, reads
-- only: writes go to the board's analog outputs, which do nothing here.
joystick1 : entity work.cromemco_d7a
port map (
	clk => clk,
	reg => cpuAddress(2 downto 0),
	rdata => joyDataOut,
	joy0 => joy0,
	joy1 => joy1,
	ana0 => joy0_ana,
	ana1 => joy1_ana
);

-- Floating point unit (Components/FPP): decimal like North Star's FPB-A, and IEEE single
-- precision. Ports $DA (bytes in and out) and $DB (start, status).
fpp1 : entity work.fpp_io
port map (
	clk => clk,
	n_reset => reset_n_internal,
	cs => not n_fppCS,
	n_wr => n_ioWR,
	a0 => cpuAddress(0),
	wdata => cpuDataOut,
	rdata => fppDataOut
);

-- The bitmap graphics page (doc/GRAPHICS_DESIGN.md): shows the block RAM, which the
-- Z-80 reaches through the MMU like any other memory.  Ports $DC-$DF.
bitmap1 : entity work.bitmap
port map (
	clk => clk,
	n_reset => bmp_n_reset,
	hpos => ieee.numeric_std.unsigned(vt_hpos),
	vpos => ieee.numeric_std.unsigned(vt_vpos),
	reg => cpuAddress(1 downto 0),
	n_wr => n_bitmapCS or n_ioWR,
	wdata => cpuDataOut,
	rdata => bitmapDataOut,
	v_addr => bmp_addr,
	v_q => bm_q,
	v_own => not tms_gnt_q,
	show => bmp_show,
	full => bmp_full,
	r => bmp_r,
	g => bmp_g,
	b => bmp_b
);

-- The TMS9918A (doc/TMS9918_DESIGN.md), ports $98/$99.  Its 16 KB of video memory are the
-- block RAM's last page, 8195.
tms1 : entity work.tms9918
port map (
	clk => clk,
	n_reset => N_RESET,
	enable => tms_enable,
	hpos => ieee.numeric_std.unsigned(vt_hpos),
	vpos => ieee.numeric_std.unsigned(vt_vpos),
	mode => cpuAddress(0),
	n_rd => n_tmsCS or n_ioRD,
	n_wr => n_tmsCS or n_ioWR,
	wdata => cpuDataOut,
	rdata => tmsDataOut,
	n_int => n_int_tms,
	v_req => tms_req,
	v_gnt => tms_gnt,
	v_addr => tms_addr,
	v_data => tms_data,
	v_we => tms_we,
	v_q => bm_q,
	show => tms_show,
	r => tms_r,
	g => tms_g,
	b => tms_b
);

-- A device that the OSD rules out is held in reset.
bmp_enable  <= not gfx_sel(1);
tms_enable  <= not gfx_sel(0);
dz_enable   <= not (gfx_sel(1) and gfx_sel(0));
bmp_n_reset <= N_RESET and bmp_enable;
dz_n_reset  <= N_RESET and dz_enable;

-- The block RAM's second port: the TMS9918A gets it when it asks, but not in two
-- successive clocks, and the bitmap page has it the rest of the time.
tms_gnt <= tms_req and not tms_gnt_q;
bm_addr <= "11" & tms_addr when tms_gnt = '1' else bmp_addr;
bm_we   <= tms_gnt and tms_we;

-- Whose picture is shown: the device's that was turned on last, or the other one's if that
-- is off.  The change comes at the moment when vt_display chooses the page.
gfx_tms <= tms_show and (tms_last or not bmp_show);
bm_show <= tms_show or bmp_show;
bm_full <= bmp_full and not gfx_tms;
bm_tms  <= gfx_tms_q;
process (clk)
begin
	if rising_edge(clk) then
		tms_gnt_q  <= tms_gnt;
		bmp_show_q <= bmp_show;
		tms_show_q <= tms_show;
		if bmp_show = '1' and bmp_show_q = '0' then
			tms_last <= '0';
		elsif tms_show = '1' and tms_show_q = '0' then
			tms_last <= '1';
		end if;
		if vt_vpos = 590 and vt_hpos = 0 then
			gfx_tms_q <= gfx_tms;
		end if;
	end if;
end process;
bm_r <= tms_r when gfx_tms_q = '1' else bmp_r;
bm_g <= tms_g when gfx_tms_q = '1' else bmp_g;
bm_b <= tms_b when gfx_tms_q = '1' else bmp_b;

-- Serial ports.  serial_swap exchanges their chip selects, never during an access.
process (clk)
begin
	if rising_edge(clk) then
		if n_ioWR = '1' and n_ioRD = '1' then
			serial_swap_q <= serial_swap;
		end if;
	end if;
end process;

n_interface2CS <= n_ser82CS when serial_swap_q = '0' else n_ser84CS;
n_interface3CS <= n_ser84CS when serial_swap_q = '0' else n_ser82CS;
n_int2 <= n_int_ser1 when serial_swap_q = '0' else n_int_ser2;
n_int3 <= n_int_ser2 when serial_swap_q = '0' else n_int_ser1;

io2 : entity work.bufferedUART
generic map(
	RX_BUFFER_SIZE => RX_BUFFER_SIZE
)
port map(
	clk => clk,
	n_wr => n_interface2CS or n_ioWR,
	n_rd => n_interface2CS or n_ioRD,
	n_int => n_int_ser1,
	regSel => cpuAddress(0),
	dataIn => cpuDataOut,
	dataOut => interface2DataOut,
	rxClock => serialClock,
	txClock => serialClock,
	rxd => rxd1,
	txd => txd1,
	n_cts => cts1,
	n_dcd => '0',
	n_rts => rts1
);

io3 : entity work.bufferedUART
generic map(
	RX_BUFFER_SIZE => RX_BUFFER_SIZE2
)
port map(
	clk => clk,
	n_wr => n_interface3CS or n_ioWR,
	n_rd => n_interface3CS or n_ioRD,
	n_int => n_int_ser2,
	regSel => cpuAddress(0),
	dataIn => cpuDataOut,
	dataOut => interface3DataOut,
	rxClock => serialClock,
	txClock => serialClock,
	rxd => rxd2,
	txd => txd2,
	n_cts => cts2,
	n_dcd => '0',
	n_rts => rts2
);

    sd1 : entity work.sd_controller
    port map(
        sdCS => sdCS,
        sdMOSI => sdMOSI,
        sdMISO => sdMISO,
        sdSCLK => sdSCLK,
        sdCD => sdCD,
        n_wr => n_sdCardCS or n_ioWR,
        n_rd => n_sdCardCS or n_ioRD,
        n_reset => N_RESET,
        dataIn => cpuDataOut,
        dataOut => sdCardDataOut,
        regAddr => cpuAddress(2 downto 0),
        driveLED => driveLED,
        clk => clk
    );

    -- Image-backed block device (HPS file), same register layout as sd_controller.
    bd1 : entity work.hps_blockdev
    port map(
        clk => clk,
        n_reset => N_RESET,
        n_wr => n_blockDevCS or n_ioWR,
        n_rd => n_blockDevCS or n_ioRD,
        dataIn => cpuDataOut,
        dataOut => blockDevDataOut,
        regAddr => cpuAddress(2 downto 0),
        sd_lba => bd_lba,
        sd_rd => bd_rd,
        sd_wr => bd_wr,
        sd_ack => bd_ack,
        sd_buff_addr => bd_buff_addr,
        sd_buff_dout => bd_buff_dout,
        sd_buff_din => bd_buff_din,
        sd_buff_wr => bd_buff_wr,
        img_mounted => bd_img_mounted,
        img_readonly => bd_img_readonly,
        img_size => bd_img_size,
        activity => bd_activity
    );


-- ____________________________________________________________________________________
-- FRONT PANEL GOES HERE

-- Ports $F8-$FF: eight 8-bit output latches, driven onto the front-panel
-- capture chain. Write only: reads of these ports are the sense switches
-- (n_fpSenseCS).
process(clk)
begin
	if rising_edge(clk) then
		if N_RESET = '0' then
			fpLatches <= (others => (others => '0'));
		elsif n_fpLatchCS = '0' then
			for i in 0 to 7 loop
				if cpuAddress(2 downto 0) = i then
					fpLatches(i) <= cpuDataOut;
				end if;
			end loop;
		end if;
	end if;
end process;
fpLatch <= fpLatches(7);

-- ~60 Hz refresh tick (one clk cycle wide) from the 50 MHz system
-- clock. 50_000_000 / 60 = 833_333. The fpRefreshCount comparison
-- against the integer literal works under the std_logic_arith
-- package family used throughout this wrapper.
-- updated: to 75Hz update rate - 50_000_000 / 75 = 666_666
process(clk)
begin
	if rising_edge(clk) then
		if N_RESET = '0' then
			fpRefreshCount <= (others => '0');
			fpRefreshTick  <= '0';
		elsif fpRefreshCount = 666_666-1 then
			fpRefreshCount <= (others => '0');
			fpRefreshTick  <= '1';
		else
			fpRefreshCount <= fpRefreshCount + 1;
			fpRefreshTick  <= '0';
		end if;
	end if;
end process;

-- CPU debug registers, split out of the T80s REG vector (see the layout
-- at the cpuDbgRegisters declaration).
dbgReg_A      <= cpuDbgRegisters(7 downto 0);
dbgReg_F      <= cpuDbgRegisters(15 downto 8);
dbgReg_A_alt  <= cpuDbgRegisters(23 downto 16);
dbgReg_F_alt  <= cpuDbgRegisters(31 downto 24);
dbgReg_B      <= cpuDbgRegisters(95 downto 88);
dbgReg_C      <= cpuDbgRegisters(87 downto 80);
dbgReg_B_alt  <= cpuDbgRegisters(159 downto 152);
dbgReg_C_alt  <= cpuDbgRegisters(151 downto 144);
dbgReg_D      <= cpuDbgRegisters(111 downto 104);
dbgReg_E      <= cpuDbgRegisters(103 downto 96);
dbgReg_D_alt  <= cpuDbgRegisters(175 downto 168);
dbgReg_E_alt  <= cpuDbgRegisters(167 downto 160);
dbgReg_H      <= cpuDbgRegisters(127 downto 120);
dbgReg_L      <= cpuDbgRegisters(119 downto 112);
dbgReg_H_alt  <= cpuDbgRegisters(191 downto 184);
dbgReg_L_alt  <= cpuDbgRegisters(183 downto 176);
dbgReg_IX     <= cpuDbgRegisters(143 downto 128);
dbgReg_IY     <= cpuDbgRegisters(207 downto 192);
dbgReg_PC     <= cpuDbgRegisters(79 downto 64);
dbgReg_SP     <= cpuDbgRegisters(63 downto 48);
dbgReg_IFF2   <= cpuDbgRegisters(211);
dbgReg_IFF1   <= cpuDbgRegisters(210);
dbgReg_IM     <= cpuDbgRegisters(209 downto 208);

-- **** Signal Chain 0 - 7
-- 8-bit transparent capture chain sourced from the fpLatch register.
fpChain : entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 8
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => fpLatch,

		chain_in      => fpChainStatic,
		chain_out     => fpChainSerial    -- final output to FrontPanel_Subsystem
	);

-- **** Signal Chain 8 - 31
-- Bus data mux for chain 8-31: show what the CPU sees on the data bus
-- (reads/idle), or what it is driving during write cycles. Split into two
-- simple assignments: VHDL-93 has no parenthesised-expression production, so
-- a when/else clause cannot sit inline inside the concatenation below.
fpStaticDataBus <= t80_din when n_WR = '1' else cpuDataOut;
fpStaticBusData <= cpuAddress & fpStaticDataBus;

fpChainStaticTest : entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 24
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => fpStaticBusData,

		chain_in      => fpChainRegsOut,
		chain_out     => fpChainStatic
	);

-- **** Signal Chain 32 - 223
-- All CPU registers, in Signal Chain order: A F A' F' B C B' C' D E D' E' H L H' L'
-- IX IY PC SP (8-bit registers first, then the 16-bit ones; the first
-- listed is the MSB, i.e. the first Signal Chain bit).
fpChainRegs : entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 192
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => dbgReg_A & dbgReg_F & dbgReg_A_alt & dbgReg_F_alt &
			--       [32-39]    [40-47]    [48-55]        [56-63]
		                 dbgReg_B & dbgReg_C & dbgReg_B_alt & dbgReg_C_alt &
			--       [64-71]    [72-79]    [80-87]        [88-95]
		                 dbgReg_D & dbgReg_E & dbgReg_D_alt & dbgReg_E_alt &
			--       [96-103]   [104-111]  [112-119]      [120-127]
		                 dbgReg_H & dbgReg_L & dbgReg_H_alt & dbgReg_L_alt &
			--       [128-135]  [136-143]  [144-151]      [152-159]
		                 dbgReg_IX & dbgReg_IY & dbgReg_PC & dbgReg_SP,
			--       [160-175]  [176-191]  [192-207]      [208-223]

		chain_in      => fpChainPhysAddr,
		chain_out     => fpChainRegsOut
	);
  
-- **** Signal Chain 224 - 251
fpChainPhysAddrBus :  entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 28
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => mmu_phys_addr,

		chain_in      => fpChainCPUctlOut,
		chain_out     => fpChainPhysAddr
	);

-- **** Signal Chain 252 - 259
fpChainCPUctl :  entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 8
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => not n_WR    & not n_RD & not n_INT  & not n_NMI &
			--              [252]       [253]      [254]       [255]
		                     not n_BUSRQ & not n_M1 & not n_HALT & not n_BUSAK,
			--              [256]         [257]      [258]       [259]

		chain_in      => fpChainEndOut,
		chain_out     => fpChainCPUctlOut
	);


-- **** Signal Chain 260 - 291
fpChainEnd :  entity work.Universal_Capture_Chain
	generic map (
		TOTAL_WIDTH => 32,
                STRETCH_MASK => b"0000_0000_0000_0000_1111_1111_0000_0000"
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data =>
                    b"0000_0000" &                       -- 8 bit
                  -- [260-267]
                    dbgReg_IFF1 &      dbgReg_IFF2 &  dbgReg_IM &
                  -- [268]             [269]          [270-271]
                    not n_MREQ &       not n_IORQ &   b"00" & -- 4 bits
                  --     [272]             [273]       [274-275]
                    not n_int_itimer & not n_int1 &   not n_int2 & not n_INT_ssp & -- 4 bits
                  --     [276]             [277]           [278]        [279]
                    not n_WR &         not n_RD &     not n_MREQ & not n_IORQ &  -- 4 bits
                  --     [280]             [281]           [282]        [283]
                    b"0000_0000",                             -- 8 bits, unused
                  -- [284-291]
		chain_in      => fpChainStrobeOut,
		chain_out     => fpChainEndOut
	);

-- **** Signal Chain 292 - 299: rising-edge strobe-captured copies of the
-- stretched signals in fpChainEnd [276-283], for side-by-side comparison
-- with that Universal_Capture_Chain level stretcher (HOLD_CYCLES default
-- 1_000_000 = 20 ms @ 50 MHz). Feeds fpChainEnd's chain_in.
fpChainStrobe :  entity work.Strobe_Capture_Chain
	generic map (
		TOTAL_WIDTH => 8,
		STROBE_MASK => b"1111_1111"
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data =>
                    not n_int_itimer & not n_int1 &   not n_int2 & not n_INT_ssp & -- 4 bits
                  --     [292]             [293]           [294]        [295]
                    not n_WR &         not n_RD &     not n_MREQ & not n_IORQ,   -- 4 bits
                  --     [296]             [297]           [298]        [299]
		chain_in      => fpChainCacheOut,
		chain_out     => fpChainStrobeOut
	);

-- **** Signal Chain 300 - 303: the SDRAM cache. A lamp's brightness is the part of the
-- time its signal is high, so every event gives a pulse of the same length:
-- CACHE_PULSE_LEN clk, less than the 6 clk between two reads or two writes at 25 MHz,
-- so that pulses never merge. The brightness of hits and misses is then in
-- proportion to their numbers. No refresh hold-off here: an opcode fetch's pulse
-- reaches into the refresh, and holding it would stretch it.
process(clk)
begin
	if rising_edge(clk) then
		for i in 0 to 3 loop
			if cache_ev(i) = '1' then
				cache_pulse(i) <= (others => '1');
			else
				cache_pulse(i) <= cache_pulse(i)(CACHE_PULSE_LEN-2 downto 0) & '0';
			end if;
		end loop;
	end if;
end process;

fpChainCache : entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 4
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,

		combined_data => cache_pulse(0)(CACHE_PULSE_LEN-1) & cache_pulse(1)(CACHE_PULSE_LEN-1) &
			--       [300] read hit                 [301] read miss
		                 cache_pulse(2)(CACHE_PULSE_LEN-1) & cache_pulse(3)(CACHE_PULSE_LEN-1),
			--       [302] write hit                [303] write miss
		chain_in      => fpChainLatchesOut,
		chain_out     => fpChainCacheOut
	);

-- **** Signal Chain 304 - 367: the output latches, $F8 first, bit 7 of each first
fpChainLatches : entity work.Transparent_Capture_Chain
	generic map (
		TOTAL_WIDTH => 64
	)
	port map (
		clk           => clk,
		reset         => not N_RESET,
		latch         => fpChainLatch,
		shift_en      => fpChainShiftEn,
		freeze        => fpChainFreeze,

		combined_data => fpLatches(0) & fpLatches(1) & fpLatches(2) & fpLatches(3) &
			--       [304-311] $F8  [312-319] $F9  [320-327] $FA  [328-335] $FB
		                 fpLatches(4) & fpLatches(5) & fpLatches(6) & fpLatches(7),
			--       [336-343] $FC  [344-351] $FD  [352-359] $FE  [360-367] $FF

		chain_in      => '0',
		chain_out     => fpChainLatchesOut
	);

-- Front-panel controller. The 8-port window lives at $A0..$A7 in the
-- Z-80 I/O space (n_fpSubsysCS). NUM_LEDS is set to 64 for the initial
-- bring-up so the entire string is reachable by the default identity
-- mapping while leaving headroom to test the software framebuffer
-- mode through ports +5/+6.
fpSubsys : entity work.FrontPanel_Subsystem
	generic map (
		NUM_LEDS   => 256,
		CHAIN_BITS => 384,	-- total capture-chain bits (1..1024); LED maps can address any of them
		SYS_CLK    => 50000000
	)
	port map (
		clk          => clk,
		reset        => not N_RESET,
		refresh_tick => fpRefreshTick,

		rfsh_n       => t80_rfsh_n,	-- Z80 refresh phase -> refresh hold-off (mode $A4 bit 1)

		iorq_n       => n_IORQ,
		wr_n         => n_WR,
		rd_n         => n_RD,
		io_cs        => not n_fpSubsysCS,
		addr         => cpuAddress(7 downto 0),
		din          => cpuDataOut,
		dout         => fpSubsysDataOut,

		latch        => fpChainLatch,
		shift_en     => fpChainShiftEn,
		chain_in     => fpChainSerial,
		capture_freeze => fpChainFreeze,	-- to every chain segment's freeze input

		fp_dl_active  => fp_dl_active,
		fp_dl_we      => fp_dl_we,
		fp_dl_data    => fp_dl_data,
		profile_clear => fp_profile_clear,
		osd_profile   => fp_osd_profile,
		osd_lamp      => fp_osd_lamp,

		led_serial   => fpLED_serial,

		ind_cs       => not n_fpIndCS,
		ind_sel      => fp_ind_sel,
		ind_level    => fp_ind_level,
		ind_used     => fp_ind_used
	);

-- ____________________________________________________________________________________
-- BENCHMARK TIMERS GO HERE

-- Ports $C0-$CF: four 32-bit snapshot channels over free-running counters
-- (channels 0,1 = 1 ms/tick at $C0-$C3/$C4-$C7; channels 2,3 = 1 us/tick
-- at $C8-$CB/$CC-$CF). OUT to any port of a channel latches it; IN reads
-- the latched bytes, little-endian. Counters are never reset after FPGA
-- configuration (monotonic across CPU resets). See BenchTimer.vhd.
timer1 : entity work.BenchTimer
	generic map (
		CLK_HZ => 50000000
	)
	port map (
		clk    => clk,
		io_cs  => not n_timerCS,
		wr_n   => n_ioWR,
		addr   => cpuAddress(3 downto 0),
		dout   => timerDataOut
	);

-- ____________________________________________________________________________________
-- PERFORMANCE COUNTERS GO HERE

-- Port $D9: twelve 64-bit counters of cache hits and misses, T-states, instructions and
-- more. OUT latches and/or clears them, IN reads the latched bytes one after another.
-- Not cleared by a CPU reset. See PerfCounters.vhd.
perf_waiting <= '1' when t80_ts = "010" and cpu_wait_n = '0' else '0';
perf_skip    <= tramp_active or ssp_reg_nop_inj;
perf1 : entity work.PerfCounters
	port map (
		clk       => clk,
		rst_n     => t80_rst_n,
		cen       => cpu_cen,
		waiting   => perf_waiting,
		busak_n   => n_BUSAK,
		skip      => perf_skip,
		injecting => bp_injecting,
		istart    => insn_ev,
		m1_n      => t80_m1_n,
		mreq_n    => t80_mreq_n,
		iorq_n    => t80_iorq_n,
		rd_n      => t80_rd_n,
		wr_n      => t80_wr_n,
		cache_ev  => cache_ev,
		io_cs     => not n_perfCS,
		io_wr_n   => n_ioWR,
		io_rd_n   => n_ioRD,
		din       => cpuDataOut,
		dout      => perfDataOut
	);

-- ____________________________________________________________________________________
-- INTERVAL TIMER GOES HERE

-- Ports $D0-$D7: INTERVAL (16 bits, ms), CONTROL/STATUS, COMMAND/STATUS,
-- and $D4 = tick-counter latch (write freezes the 32-bit expiry count, reads
-- return it LSB-first; see IntervalTimer.vhd).
-- Drives n_INT (Z80 interrupt mode 1) while EXPIRED and IE are set. Cleared
-- by a Z80 reset (reset_n_internal).
itimer1 : entity work.IntervalTimer
	generic map (
		CLK_HZ => 50000000
	)
	port map (
		clk     => clk,
		reset_n => reset_n_internal,
		io_cs   => not n_itimerCS,
		wr_n    => n_ioWR,
		rd_n    => n_ioRD,
		addr    => cpuAddress(2 downto 0),
		din     => cpuDataOut,
		dout    => itimerDataOut,
		int_n   => n_int_itimer
	);

-- ____________________________________________________________________________________
-- DS12887 REAL-TIME CLOCK GOES HERE

-- Ports $70/$71, AT-style index/data pair:
--   $70  W: register index (bits 6..0; bit 7 ignored)   R: index (bit 7 = 0)
--   $71  R/W: DS12887 register selected by the index (0x00-0x7F)
-- The DS12887 model needs a 7-bit address (128 registers), which cannot be
-- decoded directly in the 8-bit I/O space, hence the index register.
--
-- The model's Register C read clears its flags on every clk cycle in which
-- req is asserted, and dbi is combinational. A Z-80 I/O strobe lasts several
-- clk cycles, so req/wrt are single-clk pulses generated on the 2nd clk of
-- the strobe (address and write data are stable by then), and read data is
-- captured into rtc_rdata on that same edge for the CPU to sample at the
-- end of the cycle.
rtc_pulse <= rtc_stb_d1 and not rtc_stb_d2;
rtc_req   <= rtc_pulse and cpuAddress(0);
rtc_wrt   <= rtc_req and (not n_ioWR);

process (clk)
begin
	if rising_edge(clk) then
		rtc_stb_d1 <= not n_rtcCS;
		rtc_stb_d2 <= rtc_stb_d1;
		if N_RESET = '0' then
			rtc_idx <= (others => '0');
		else
			if rtc_pulse = '1' then
				if n_ioWR = '0' then
					if cpuAddress(0) = '0' then
						rtc_idx <= cpuDataOut(6 downto 0);
					end if;
				else
					if cpuAddress(0) = '0' then
						rtc_rdata <= '0' & rtc_idx;
					else
						rtc_rdata <= rtc_dbi;
					end if;
				end if;
			end if;
		end if;
	end if;
end process;

rtcDataOut <= rtc_rdata;

-- irq (open-drain) is not routed to the Z-80 /INT input; software polls Register C.
rtc1 : entity work.ds12887
	generic map (
		SYS_CLK => 50_000_000
	)
	port map (
		clk_sys   => clk,
		reset     => not N_RESET,
		req       => rtc_req,
		wrt       => rtc_wrt,
		adr       => rtc_idx,
		dbo       => cpuDataOut,
		dbi       => rtc_dbi,
		irq       => open,
		sqw       => open,
		rtc       => hps_rtc,
		pof_in    => '0'
	);

-- ____________________________________________________________________________________
-- DUAL YM2149 PSG SOUND GOES HERE

-- Two AY-3-8910/YM2149 PSGs (vendored YM2149_PSG_system, Components/YM2149)
-- behind a SELECT/DATA port pair each: $50/$51 (RomWBW AYMODE_COLECO) and
-- $68/$60 (vibetune's "EB" second card). Both chips feed a left and a right
-- mixer; psg_stereo (OSD) picks Mono/ABC/ACB panning. Reset by a Z80 reset:
-- both chips come up silent (see Components/PSG/MrZ80_PSG.sv, HARDWARE.md).
psg_cs_sel1 <= not n_psg1SelCS;
psg_cs_dat1 <= not n_psg1DatCS;
psg_cs_sel2 <= not n_psg2SelCS;
psg_cs_dat2 <= not n_psg2DatCS;
psg_io_wr   <= not n_ioWR;

psg1 : MrZ80_PSG
	generic map (
		CLK_HZ => 50000000,
		PSG_HZ => 1789772
	)
	port map (
		clk         => clk,
		reset_n     => reset_n_internal,
		stereo_mode => psg_stereo,
		cs_sel1     => psg_cs_sel1,
		cs_dat1     => psg_cs_dat1,
		cs_sel2     => psg_cs_sel2,
		cs_dat2     => psg_cs_dat2,
		io_wr       => psg_io_wr,
		din         => cpuDataOut,
		dout        => psgDataOut,
		audio_l     => audio_l,
		audio_r     => audio_r
	);

-- ____________________________________________________________________________________
-- MEMORY READ/WRITE LOGIC GOES HERE

n_ioWR 	<= n_WR or n_IORQ;
n_memWR <= n_WR or n_MREQ;
n_ioRD 	<= n_RD or n_IORQ;
n_memRD <= n_RD or n_MREQ;

-- Dazzler snoop strobe (R48): a true CPU memory write. I/O cycles —
-- including the MMU's promoted direct-access port, which still asserts
-- IORQ — never snoop (doc/DAZZLER.md §5).
dz_mem_wr <= not n_memWR;

-- ____________________________________________________________________________________
-- CHIP SELECTS GO HERE

-- There is no built-in boot ROM: all boot code arrives as a .BIN image
-- loaded by the HPS (OSD "Boot Rom Image"). Port $38 (the old ROM-disable
-- trigger) is now unmapped.
n_interface1CS <= '0' when cpuAddress(7 downto 1) = "1000000" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $80-$81
n_ser82CS <= '0' when cpuAddress(7 downto 1) = "1000001" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $82-$83 (serial port 1 or 2, see serial_swap)
n_ser84CS <= '0' when cpuAddress(7 downto 1) = "1000010" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $84-$85 (the other one)
n_sdCardCS <= '0' when cpuAddress(7 downto 3) = "10001" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $88-$8F
n_blockDevCS <= '0' when cpuAddress(7 downto 3) = "10010" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $90-$97 (HPS image block device)
-- $F8-$FF: writes go to the output latches, reads return the front-panel sense
-- ports (SSP_DESIGN 11.6). The latches cannot be read back.
n_fpLatchCS <= '0' when cpuAddress(7 downto 3) = "11111" and n_ioWR = '0' else '1'; -- 8 Bytes $F8-$FF (output latches, write)
n_fpSenseCS <= '0' when cpuAddress(7 downto 3) = "11111" and n_ioRD = '0' else '1'; -- 8 Bytes $F8-$FF (panel sense, read)
fpSenseDataOut <= fp_sense_sw(31 downto 24) when cpuAddress(2 downto 0) = "111" else  -- $FF S31..S24
                  fp_sense_sw(23 downto 16) when cpuAddress(2 downto 0) = "110" else  -- $FE S23..S16
                  fp_sense_sw(15 downto 8)  when cpuAddress(2 downto 0) = "101" else  -- $FD S15..S8
                  fp_sense_sw(7 downto 0)   when cpuAddress(2 downto 0) = "100" else  -- $FC S7..S0
                  fp_sense_enc              when cpuAddress(2 downto 0) = "011" else  -- $FB encoder
                  x"00";                                                              -- $F8-$FA reserved
n_fpSubsysCS <= '0' when cpuAddress(7 downto 3) = "10100" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $A0-$A7 (front-panel subsystem)
n_fpIndCS <= '0' when cpuAddress(7 downto 3) = "10101" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $A8-$AF (title line indicators, in the same block)
n_mmuCS <= '0' when cpuAddress(7 downto 4) = "1011" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 16 Bytes $B0-$BF (MMU)
n_timerCS <= '0' when cpuAddress(7 downto 4) = "1100" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 16 Bytes $C0-$CF (benchmark timers)
n_itimerCS <= '0' when cpuAddress(7 downto 3) = "11010" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $D0-$D7 (interval timer + tick latch)
n_speedCS <= '0' when cpuAddress(7 downto 0) = x"D8" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $D8 (CPU speed)
n_perfCS <= '0' when cpuAddress(7 downto 0) = x"D9" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $D9 (performance counters)
n_bitmapCS <= '0' when bmp_enable = '1' and cpuAddress(7 downto 2) = "110111" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 4 Bytes $DC-$DF (bitmap graphics page)
n_tmsCS <= '0' when tms_enable = '1' and cpuAddress(7 downto 1) = "1001100" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $98-$99 (TMS9918A)

n_rtcCS <= '0' when cpuAddress(7 downto 1) = "0111000" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $70-$71 (DS12887 RTC index/data)

-- Cromemco Dazzler control/status pair (R48, doc/DAZZLER.md): full 8-bit
-- decode of $0E/$0F only, so no other port aliases onto it.
n_dazzlerCS <= '0' when cpuAddress(7 downto 1) = "0000111" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $0E-$0F (Dazzler)

n_joyCS <= '0' when cpuAddress(7 downto 3) = "00011" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 8 Bytes $18-$1F (Cromemco D+7A, joysticks)
n_fppCS <= '0' when cpuAddress(7 downto 1) = "1101101" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 2 Bytes $DA-$DB (floating point unit)

n_psg1SelCS <= '0' when cpuAddress(7 downto 0) = x"50" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $50 (PSG 1 SELECT)
n_psg1DatCS <= '0' when cpuAddress(7 downto 0) = x"51" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $51 (PSG 1 DATA)
n_psg2SelCS <= '0' when cpuAddress(7 downto 0) = x"68" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $68 (PSG 2 SELECT)
n_psg2DatCS <= '0' when cpuAddress(7 downto 0) = x"60" and (n_ioWR='0' or n_ioRD = '0') else '1'; -- 1 Byte $60 (PSG 2 DATA)

-- MMU.io_cs is active-high.
mmu_io_cs <= '1' when n_mmuCS = '0' else '0';

-- Block-RAM chip-select: assert whenever the MMU's physical address
-- lands in the low 64 KB region.
n_internalRam1CS <= '0' when phys_in_blockram = '1' else '1';

-- ____________________________________________________________________________________
-- BUS ISOLATION GOES HERE

    -- CPU data input mux. Order is significant:
    --   * Per-port I/O peripherals at the top (legacy entries).
    --   * MMU's own register file, only when the I/O cycle is NOT the
    --     direct-access data port at +12 (offset "1100"); on +12 the MMU
    --     promotes the cycle to a memory access and the data must come
    --     from the physical-memory path below.
    --   * Physical-memory path: block RAM for phys < 0x010000, SDRAM
    --     otherwise. Both legs are qualified by mmu_req_mem_out (a memory
    --     cycle, or the MMU's promoted direct-access port +12), because
    --     the MMU translates cpuAddress on I/O cycles too: without the
    --     qualifier an unclaimed I/O port would read back stale memory
    --     data instead of the floating-bus value.
    --   * Anything else (unclaimed I/O port): x"FF", the pulled-up bus.
    cpuDataIn <= interface1DataOut   when (n_interface1CS = '0') else
                 interface2DataOut   when (n_interface2CS = '0') else
                 interface3DataOut   when (n_interface3CS = '0') else
                 sdCardDataOut       when (n_sdCardCS = '0') else
                 blockDevDataOut     when (n_blockDevCS = '0') else
                 fpSenseDataOut      when (n_fpSenseCS = '0') else
                 fpSubsysDataOut     when (n_fpSubsysCS = '0' or n_fpIndCS = '0') else
                 timerDataOut        when (n_timerCS = '0') else
                 itimerDataOut       when (n_itimerCS = '0') else
                 speedDataOut        when (n_speedCS = '0') else
                 perfDataOut         when (n_perfCS = '0') else
                 rtcDataOut          when (n_rtcCS = '0') else
                 psgDataOut          when (n_psg1SelCS = '0' or n_psg1DatCS = '0' or
                                           n_psg2SelCS = '0' or n_psg2DatCS = '0') else
                 dazzlerDataOut      when (n_dazzlerCS = '0') else
                 joyDataOut          when (n_joyCS = '0') else
                 fppDataOut          when (n_fppCS = '0') else
                 bitmapDataOut       when (n_bitmapCS = '0') else
                 tmsDataOut          when (n_tmsCS = '0') else
                 mmu_dataOut         when (mmu_io_cs = '1' and cpuAddress(3 downto 0) /= "1100") else
                 internalRam1DataOut when (mmu_req_mem_out = '1' and phys_in_blockram = '1') else
                 sdram_rdata         when (mmu_req_mem_out = '1' and phys_in_sdram = '1') else
                 x"FF";

-- ____________________________________________________________________________________
-- SDRAM CLIENT FSM
--
-- Hands SDRAM accesses to sdram_z80_inst (MrZ80.sv: clk_sys <->
-- clk_ram request/completion synchronisers + sdram_32r8w) and stalls the
-- Z-80 via WAIT_n only as long as needed. Two halves in one process:
-- the request to the controller (sdram_we/rd_reg, sdram_free) and the CPU's
-- access (sdram_state). They are separate so that the CPU can go on, and
-- read from the cache, while a posted write is under way.
--
-- Reads:
--   * SPECULATIVE START AT T1. The T80 loads A on the edge that starts T1
--     and only drives RD_n/MREQ_n low a full T-state later, at the end of
--     T1; T80s' MRD_T1 output says, during T1, that this bus cycle will be
--     a memory read (opcode fetch or memory read). When MRD_T1 = '1' and
--     A maps to SDRAM, S_IDLE starts the read (sdram_spec = '1').
--     When RD_n then falls, the access is checked
--     (sdram_match: memory read of exactly the latched physical address);
--     only then is the CPU released. A mismatch (not expected to happen:
--     A and the MMU mapping cannot change between T1 and T2) holds the CPU
--     and redoes the access normally, from the strobe.
--   * Strobe-triggered read (fallback; I/O reads of the MMU direct-access
--     port +12, which the MMU promotes to a memory access only once IORQ_n
--     is low, and reads that the FSM was too busy to start in T1): started
--     on the first clk after RD_n falls.
--   * The CPU is released combinationally (sdram_release) in the clk cycle
--     the completion pulse sdram_ready arrives, then by the registered
--     sdram_wait_n.
-- Writes (POSTED):
--   * On the first clk after WR_n falls, the physical address and data are
--     latched (sdram_addr_r / sdram_din_r) and the request raised WITHOUT
--     stalling the CPU; the write completes in the background.
--   * An access that needs the controller while a write is still in flight (or
--     during the dead time after it) is held off with WAIT_n until
--     sdram_free, so SDRAM accesses stay strictly ordered (a read after a
--     write to the same address sees the new data).
--
-- Cache (Components/CACHE/sdram_cache.vhd), used when the CPU speed is set above 10 MHz:
--   * A read is first looked up (S_LOOK, one clk). A hit answers it without
--     the controller and without a wait state, also while a write is in flight. A
--     miss goes to the controller, which delivers a whole line (sdram_line).
--   * A write goes to SDRAM and, if it hits, to the cache in the clk
--     after it is posted (cache_upd); the next look-up is at least one clk later.
--   * Other writers: OSD downloads (CPU in reset), ext_busrq (an
--     OSD file written while the CPU is parked) and the SSP's physical client. While one
--     of them may write, cache_en is low; the cache then clears itself
--     before it is used again. The SSP's bus engine takes the CPU's place on the
--     bus and is treated like the CPU.
--   * At 10 MHz every read starts in T1 without a look-up and gets by with
--     no wait state, except when it meets a refresh or a write in flight.
--
-- State graph (the CPU's access):
--   S_IDLE : on a CPU SDRAM write strobe -> post it (S_WHOLD) as soon as
--            sdram_free; on a CPU SDRAM read strobe or, before it, on
--            MRD_T1 with an SDRAM address -> S_LOOK, or with the cache off
--            -> S_REQ as soon as sdram_free.
--   S_LOOK : hit -> S_HOLD; miss -> S_REQ, or S_MISS until sdram_free.
--   S_REQ  : read in flight, CPU held (WAIT_n only matters at the end of
--            T2). On sdram_ready: release the CPU and go to S_DONE if the
--            access is confirmed (non-speculative, or sdram_match), else
--            S_HOLD.
--   S_HOLD : data there but the CPU's strobe does not (yet)
--            match. On match release -> S_DONE; once T1 is over without a
--            match -> S_IDLE (redo/abandon; the CPU stays held if it is
--            accessing SDRAM).
--   S_DONE : CPU released; wait for it to drop RD_n/WR_n -> S_IDLE.
--   S_WHOLD: write posted; wait for the CPU to drop WR_n -> S_IDLE (which
--            would post it again).
--
-- M1 / REFRESH HAZARD (why exits and triggers key off RD/WR, not MREQ):
--   On an M1 opcode fetch the T80 asserts MREQ in T2 (data phase, with RD)
--   AND in T3 (refresh phase, RD high, refresh address I:R on the bus). If
--   that refresh address also maps to SDRAM, mmu_req_mem_out stays high
--   from the data phase into the refresh phase with no reliable MREQ=0
--   gap, so triggers and the S_DONE exit use the read/write strobes
--   (mmu_req_read / mmu_req_write), which are low in T3. MRD_T1 is low in
--   T3/T4, so the refresh phase never starts a speculative read either.
--
-- ATTEMPTED FIX, REVERTED (kept as a warning): adding `phys_in_sdram = '0'
--   or` to the S_DONE exit made testing/backtoback.asm dramatically worse
--   (1 -> 1021 mismatches of 1024): phys_in_sdram is a combinational
--   decode of whatever the address bus shows, unrelated to whether the
--   current transaction is finished. Do not reintroduce it without
--   simulating first (see HISTORY.md, and the similarly-reverted
--   cpu_wait_n_sync attempt).
--
-- READ DATA PATH: the CPU reads sdram_dout (= ram_byte in MrZ80.sv, a
--   clk_ram register) directly. ram_byte is written on the clk_ram edge
--   that toggles ram_done, and that toggle needs the 2-FF done_sync
--   (>= 2 clk_sys edges) before sdram_ready can pulse, so ram_byte is
--   stable for more than a clk_sys period before the earliest cpu_cen edge
--   at which the T80 can capture it (MrZ80.sdc: false path from
--   ram_byte). It then only changes when the next SDRAM transaction
--   completes (a posted write also rewrites it, with a don't-care byte, but
--   no read can be released before then).
--
-- ADDRESS/DATA: sdram_addr/sdram_din come from clk_sys registers latched
--   when the request is raised and held until the next request, so they
--   are stable for the whole transaction as the CDC requires (it captures
--   them >= 2 clk_ram edges after the request), even though a posted
--   write lets the CPU move on and the MMU direct-access pointer
--   post-increments.
--
-- TIMING at 25 MHz (2 clk per T-state; edge 0 starts T1): the look-up is read at
--   edge 1, a hit is known and latched at edge 2, RD_n falls after edge 2 and the
--   T80 samples WAIT_n and the data at edge 4. A miss raises its request
--   at edge 2 and takes 180-200 ns from there.
--
-- SDRAM is phys_addr(27) = '0'; the block RAM page (bit 27 set) never
-- reaches the SDRAM controller, so the low 27 bits are the SDRAM address.
-- M3 (R40): while the parked physical client (ssp_mem_client) holds a
-- transaction, `ph_borrow` hands the four request drivers to it.  The select
-- only changes while both sides' request levels are low (the client raises its
-- level in the same clk as borrow and drops borrow only after its dead time;
-- the primary FSM cannot start: the Z80 is parked and the client is admitted
-- only with sdram_state = S_IDLE), so the CDC in MrZ80.sv sees clean levels.
-- sdram_dout / sdram_ready are broadcast: the primary FSM ignores ready in
-- S_IDLE.  With the SSP idle (ph_req low) borrow is constantly 0 and the port
-- is the primary FSM's, exactly as before.
sdram_addr <= ph_c_addr when ph_borrow = '1' else sdram_addr_r;
sdram_din  <= ph_c_din  when ph_borrow = '1' else sdram_din_r;
sdram_we   <= ph_c_we   when ph_borrow = '1' else sdram_we_reg;
sdram_rd   <= ph_c_rd   when ph_borrow = '1' else sdram_rd_reg;

ph_prim_idle <= '1' when sdram_state = S_IDLE and sdram_free = '1' and ext_busrq = '0' else '0';
ext_grant <= '1' when ext_busrq = '1' and n_BUSAK = '0' and sdram_state = S_IDLE and sdram_free = '1' and
                      ph_borrow = '0' and ssp_eng_own = '0' else '0';
-- parked: BusAck given, the request still asserted, and the cycle engine not
-- holding the bus (the bridge serialises physical ops against engine cycles)
ph_parked    <= '1' when n_BUSAK = '0' and ssp_busrq_n = '0' and ssp_eng_own = '0' else '0';

mem_client : entity work.ssp_mem_client
port map (
	clk       => clk,
	rst_n     => reset_n_internal,
	ph_req    => ssp_ph_req,
	ph_we     => ssp_ph_we,
	ph_addr   => ssp_ph_addr,
	ph_wdata  => ssp_ph_wdata,
	ph_done   => ssp_ph_done,
	ph_err    => ssp_ph_err,
	ph_rdata  => ssp_ph_rdata,
	parked    => ph_parked,
	prim_idle => ph_prim_idle,
	c_addr    => ph_c_addr,
	c_din     => ph_c_din,
	c_we      => ph_c_we,
	c_rd      => ph_c_rd,
	c_dout    => sdram_dout,
	c_ready   => sdram_ready,
	borrow    => ph_borrow
);

-- A CPU bus cycle (strobe asserted) to SDRAM is in progress.
sdram_cpu_acc <= '1' when mmu_req_mem_out = '1' and phys_in_sdram = '1' and
                          (mmu_req_read = '1' or mmu_req_write = '1') else '0';
-- T1 of a memory read whose address maps to SDRAM (MREQ_n is not yet low,
-- so this uses the frame mapping; the I/O direct-access port can only be
-- recognised once IORQ_n is low and is never speculated).
sdram_spec_go <= cpu_mrd_t1 and phys_in_sdram;
-- The CPU is reading exactly the address that was looked up or read.
sdram_match <= '1' when mmu_req_mem_out = '1' and mmu_req_read = '1' and
                        phys_in_sdram = '1' and
                        mmu_phys_addr(26 downto 0) = sdram_lk_addr else '0';

sdram_free <= '1' when sdram_we_reg = '0' and sdram_rd_reg = '0' and sdram_gap_cnt = 0 else '0';

-- Nothing but the CPU's own cycles (or the SSP engine's in their place)
-- may change SDRAM while the cache is on.
cache_en <= '1' when N_RESET = '1' and cache_spd = '1' and ext_busrq = '0' and
                     (ph_borrow = '0' or ph_c_we = '0') else '0';
cache_fill  <= '1' when sdram_state = S_REQ and sdram_ready = '1' else '0';
sdram_rdata <= cache_q_r when cache_sel = '1' else sdram_dout;

cache : entity work.sdram_cache
port map (
	clk       => clk,
	enable    => cache_en,
	active    => cache_on,
	rd_addr   => mmu_phys_addr(26 downto 0),
	lk_addr   => sdram_lk_addr,
	hit       => cache_hit,
	q         => cache_q,
	upd       => cache_upd,
	upd_data  => sdram_din_r,
	fill      => cache_fill,
	fill_data => sdram_line
);

sdram_fsm: process(clk)
	procedure start_read(addr : in std_logic_vector(26 downto 0)) is
	begin
		sdram_addr_r <= addr;
		sdram_rd_reg <= '1';
		sdram_state  <= S_REQ;
	end procedure;
begin
	if rising_edge(clk) then
		if cpu_div = CPU_DIV_10MHZ then
			cache_spd <= '0';
		else
			cache_spd <= '1';
		end if;
		cache_upd <= '0';

		-- what the cache did: a write is looked up in the clk after it is posted,
		-- a read counts once the CPU has it (one started in T1 could be dropped)
		cache_ev    <= "0000";
		cache_ev(2) <= cache_upd and cache_on and cache_hit;
		cache_ev(3) <= cache_upd and cache_on and not cache_hit;

		if N_RESET = '0' then
			sdram_state   <= S_IDLE;
			sdram_we_reg  <= '0';
			sdram_rd_reg  <= '0';
			sdram_wait_n  <= '1';
			sdram_spec    <= '0';
			cache_sel     <= '0';
			sdram_gap_cnt <= (others => '0');
		else
			-- the request to the controller: up until it completes, then dead time
			if sdram_we_reg = '1' or sdram_rd_reg = '1' then
				if sdram_ready = '1' then
					sdram_we_reg  <= '0';
					sdram_rd_reg  <= '0';
					sdram_gap_cnt <= "01";
				end if;
			elsif sdram_gap_cnt /= 0 then
				sdram_gap_cnt <= sdram_gap_cnt - 1;
			end if;

			-- the CPU's access
			case sdram_state is
				when S_IDLE =>
					sdram_wait_n <= '1';
					if sdram_cpu_acc = '1' and mmu_req_write = '1' then
						if sdram_free = '1' then
							-- posted write: the CPU is not stalled
							sdram_addr_r  <= mmu_phys_addr(26 downto 0);
							sdram_lk_addr <= mmu_phys_addr(26 downto 0);
							sdram_din_r   <= cpuDataOut;
							sdram_we_reg  <= '1';
							cache_upd     <= '1';
							sdram_state   <= S_WHOLD;
						else
							sdram_wait_n <= '0';
						end if;
					elsif sdram_cpu_acc = '1' or sdram_spec_go = '1' then
						sdram_lk_addr <= mmu_phys_addr(26 downto 0);
						sdram_spec    <= not sdram_cpu_acc;
						cache_sel     <= '0';
						cache_looked  <= cache_on;
						if cache_on = '1' then
							sdram_wait_n <= '0';
							sdram_state  <= S_LOOK;
						elsif sdram_free = '1' then
							sdram_wait_n <= '0';
							start_read(mmu_phys_addr(26 downto 0));
						else
							sdram_wait_n <= not sdram_cpu_acc;
						end if;
					end if;

				when S_LOOK =>
					if cache_hit = '1' then
						cache_q_r   <= cache_q;
						cache_sel   <= '1';
						sdram_state <= S_HOLD;
					elsif sdram_free = '1' then
						start_read(sdram_lk_addr);
					else
						sdram_state <= S_MISS;
					end if;

				when S_MISS =>
					if sdram_free = '1' then
						start_read(sdram_lk_addr);
					end if;

				when S_REQ =>
					if sdram_ready = '1' then
						if sdram_spec = '0' or sdram_match = '1' then
							sdram_wait_n <= '1';
							sdram_state  <= S_DONE;
							cache_ev(1)  <= cache_looked;
						else
							sdram_state  <= S_HOLD;
						end if;
					end if;

				when S_HOLD =>
					if sdram_match = '1' then
						sdram_wait_n <= '1';
						sdram_state  <= S_DONE;
						cache_ev(0)  <= cache_sel;
						cache_ev(1)  <= cache_looked and not cache_sel;
					elsif cpu_mrd_t1 = '0' then
						-- T1 is over and the CPU is not reading what was
						-- fetched: drop it and let S_IDLE start whatever the
						-- CPU is really doing (held meanwhile if it is an
						-- SDRAM access).
						-- synthesis translate_off
						report "SDRAM FSM: speculative read not confirmed, redoing access"
							severity warning;
						-- synthesis translate_on
						sdram_wait_n  <= not sdram_cpu_acc;
						sdram_state   <= S_IDLE;
					end if;

				when S_DONE =>
					sdram_wait_n <= '1';
					if mmu_req_read = '0' and mmu_req_write = '0' then
						sdram_state <= S_IDLE;
					end if;

				when S_WHOLD =>
					sdram_wait_n <= '1';
					if mmu_req_write = '0' then
						sdram_state <= S_IDLE;
					end if;
			end case;
		end if;
	end if;
end process;

-- ____________________________________________________________________________________
-- SYSTEM CLOCKS GO HERE


-- SUB-CIRCUIT CLOCK SIGNALS 
serialClock <= serialClkCount(15);
--sdClock <= clk;

-- CPU clock enable.  The length of every T-state is decided while it runs, so
-- the speed can change from one to the next.  Two things run at 10 MHz whatever
-- the speed is:
--   * the T-state in which an I/O strobe is low (IORQ_n falls with RD_n/WR_n on
--     the edge that starts it): strobes keep their length for the devices, and
--     an interrupt acknowledge its own;
--   * everything the SSP has a hand in: the CPU parked (the SSP's own bus
--     cycles are timed by cpu_cen), stepping, the settle step of a register
--     write, the start of a program through the reset vector, and running with a
--     data breakpoint armed.  A data breakpoint has to stop the CPU within the
--     instruction that made the access (ssp_bp; sim/tb_bp.vhd, HOLD_LAT).
cpu_data_bp <= ssp_bp_arm and
               ((ssp_bp_cfg(28)  and (ssp_bp_cfg(29)  or ssp_bp_cfg(30)))  or
                (ssp_bp_cfg(60)  and (ssp_bp_cfg(61)  or ssp_bp_cfg(62)))  or
                (ssp_bp_cfg(92)  and (ssp_bp_cfg(93)  or ssp_bp_cfg(94)))  or
                (ssp_bp_cfg(124) and (ssp_bp_cfg(125) or ssp_bp_cfg(126))));

cpu_tdiv <= CPU_DIV_10MHZ when cpu_slow = '1' or n_IORQ = '0' else cpu_div;

-- CPU speed port $D8. Write: bit 7 = 1 selects the speed in bits 1:0 (as cpu_speed),
-- bit 7 = 0 goes back to the OSD's. Read: bit 7 as written, bit 6 = running at
-- 10 MHz because of a data breakpoint, bits 1:0 = the speed set, 0 to 2. The
-- latest choice counts: a change in the OSD ends the software's, as a reset does.
speed_now    <= speed_sw when speed_sel = '1' else
                "10" when speed_osd(1) = '1' else speed_osd;
speedDataOut <= speed_sel & cpu_data_bp & "0000" & speed_now;

process (clk)
begin
	if rising_edge(clk) then
		speed_osd <= cpu_speed;
		if N_RESET = '0' or cpu_speed /= speed_osd then
			speed_sel <= '0';
		elsif n_speedCS = '0' and n_ioWR = '0' then
			speed_sel <= cpuDataOut(7);
			speed_sw  <= cpuDataOut(1) & (cpuDataOut(0) and not cpuDataOut(1));
		end if;
	end if;
end process;

process (clk)
begin
	if rising_edge(clk) then
		case speed_now is
			when "00"   => cpu_div <= CPU_DIV_10MHZ;
			when "01"   => cpu_div <= CPU_DIV_MID;
			when others => cpu_div <= CPU_DIV_MIN;
		end case;
		cpu_slow <= (not n_BUSRQ) or (not n_BUSAK) or ssp_int_hold or
		            ssp_reg_nop_inj or tramp_active or cpu_data_bp;

		-- cpuClkCount: clk edges since the one that ended the last T-state.
		-- cpu_cen goes high for one clk, one edge before this T-state ends.
		if cpu_cen = '1' then
			cpuClkCount <= "000001";
			cpu_cen     <= '0';
		else
			cpuClkCount <= cpuClkCount + 1;
			if not (cpuClkCount < cpu_tdiv - 1) then
				cpu_cen <= '1';
			end if;
		end if;

		if sdClkCount < 16 then -- 5MHz
			sdClkCount <= sdClkCount + 1;
		else
			sdClkCount <= (others=>'0');
		end if;

		sdClock <= sdClkCount (3); -- divide by 8 = 6.25 Mhz
		--usbCS <= sdClkCount (4);
		--usbMOSI <= sdClkCount (3);
		--usbSCLK <= sdClkCount (2);

		-- Serial clock DDS
		-- 50MHz master input clock:
		-- Baud Increment
		-- 115200 2416
		-- 38400 805
		-- 19200 403
		-- 9600 201
		-- 4800 101
		-- 2400 50
		serialClkCount <= serialClkCount + unsigned(baud_increment);
	end if;
end process;

end;
