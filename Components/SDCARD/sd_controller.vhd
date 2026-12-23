-- VHDL SD card interface
-- Reads and writes a single block of data as a data stream

-- Adapted from design by Steven J. Merrifield, June 2008
-- Read states are derived from the Apple II emulator by Stephen Edwards

-- This version of the code contains modifications copyright by Grant Searle 2013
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
-- Minor changes by foofoobedoo@gmail.com
-- Additional functionality to provide SDHC support and 25 MHz SPI-clock by Rienk Koolstra.
--
-- This design uses the SPI interface and supports "standard capacity" (SDSC) and
-- "high capacity" (SDHC) cards.

-- Address Register
--    0    SDDATA        read/write data
--    1    SDSTATUS      read
--    1    SDCONTROL     write
--    2    SDLBA0        write-only
--    3    SDLBA1        write-only
--    4    SDLBA2        write-only (only bits 6:0 are valid)
--
-- For both SDSC and SDHC (high capacity) cards, the block size is 512bytes (9-bit value) and the
-- SDLBA registers select the block number. SDLBA2 is most significant, SDLBA0 is least significant.
--
-- For SDSC, the read/write address parameter is a 512-byte aligned byte address. ie, it has 9 low
-- address bits explicitly set to 0. 23 of the 24 programmable address bits select the 512-byte block.
-- This gives an address capacity of 2^23 * 512 = 4GB .. BUT maximum SDSC capacity is 2GByte.
--
-- The SDLBA registers are used like this:
--
-- 31 30 29 28.27 26 25 24.23 22 21 20.19 18 17 16.15 14 13 12.11 10 09 08.07 06 05 04.03 02 01 00
--+------- SDLBA2 -----+------- SDLBA1 --------+------- SDLBA0 --------+ 0  0  0  0  0  0  0  0  0
--
-- For SDHC cards, the read/write address parameter is the ordinal number of 512-byte block ie, the
-- 9 low address bits are implicity 0. The 24 programmable address bits select the 512-byte block.
-- SDLBA3 (register 5, write only) supplies the top 8 bits, for a 32-bit block number: 2 TByte,
-- the whole of any SDHC/SDXC card.  It is cleared by reset, so a driver that writes only
-- SDLBA0-2 addresses the low 8 GByte as before.  SDSC cards ignore it.
--
-- The SDLBA registers are used like this:
--
-- 31 30 29 28.27 26 25 24.23 22 21 20.19 18 17 16.15 14 13 12.11 10 09 08.07 06 05 04.03 02 01 00
--+------- SDLBA3 --------+---------- SDLBA2 -----+------- SDLBA1 --------+------- SDLBA0 --------+
--
-- The end result of all this is that the addressing looks the same for SDSC and SDHC cards.
--
-- SDSTATUS (RO)
--    b7     Write Data Byte can be accepted
--    b6     Read Data Byte available
--    b5     Block Busy
--    b4     Init Busy
--    b3     Unused. Read 0
--    b2     Last command failed: the card rejected it, could not read or
--           write the block, or did not answer in time (the card is then
--           initialised again, so b4 is set until a card is ready).
--           Cleared by the next command.
--    b1     Unused. Read 0
--    b0     Unused. Read 0
--
-- SDCONTROL (WO)
--    b7:0   0x00 Read block
--           0x01 Write block
--           0x02 Read capacity: 4 bytes, the number of 512-byte blocks,
--                least significant byte first
--
-- The capacity comes from the card's CSD register (CMD9), decoded here for
-- SDSC and SDHC/SDXC cards.  hps_blockdev has the same command.
--
-- To read the capacity:
-- Wait until SDSTATUS=0x80 (mask 0xF0)
-- Write 2 to SDCONTROL
-- Loop 4 times:
--     Wait until SDSTATUS=0xE0 (mask 0xE0), read byte from SDDATA
-- A controller without this command ignores it and SDSTATUS stays 0x80.
--
-- To read a 512-byte block from the SDCARD:
-- Wait until SDSTATUS=0x80 (ensures previous cmd has completed)
-- Write SDLBA0, SDLBA1 SDLBA2 to select block index to read from
-- Write 0 to SDCONTROL to issue read command
-- Loop 512 times:
--     Wait until SDSTATUS=0xE0 (read byte ready, block busy)
--     Read byte from SDDATA
--
-- To write a 512-byte block to the SDCARD:
-- Wait until SDSTATUS=0x80 (ensures previous cmd has completed)
-- Write SDLBA0, SDLBA1 SDLBA2 to select block index to write to
-- Write 1 to SDCONTROL to issue write command
-- Loop 512 times:
--     Wait until SDSTATUS=0xA0 (block busy)
--     Write byte to SDDATA
-- Wait until SDSTATUS=0x80 (mask 0xF0), then check b2: only now is it known
-- whether the card has stored the block
--
-- At HW level each data transfer is 515 bytes: a start byte, 512 data bytes,
-- 2 CRC bytes. CRC need not be valid in SPI mode, *except* for CMD0.
--
-- SDCARD specification can be downloaded from
-- https://www.sdcard.org/downloads/pls/
-- All you need is the "Part 1 Physical Layer Simplified Specification"

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.std_logic_unsigned.all;

entity sd_controller is
generic (
        constant CLKEDGE_DIVIDER : integer := 100;	-- 50MHz / 100 gives edges at 500kHz ie output
																	-- or sdSCLK of 250kHz to be used during init phase
        -- Divider after initialisation: sdSCLK = clk / (2 * HS_DIVIDER), so 1 =
        -- 25 MHz, 2 = 12.5 MHz, 4 = 6.25 MHz.  Data is sampled just before the
        -- rising edge of sdSCLK, so the card output delay plus the round trip
        -- through the FPGA pins and the board wiring (clock out, data back)
        -- has to fit in half a clock period.  At 25 MHz (20 ns) that does not
        -- work on a MiSTer I/O board: reads returned corrupt data.
        constant HS_DIVIDER : integer := 4;
        -- Longest wait for the card after initialisation, in FSM steps of
        -- HS_DIVIDER clocks: 1 s (a card may take 100 ms to start a read and
        -- 500 ms to finish a write).
        constant DATA_TIMEOUT : integer := 12500000
);
port (
	sdCS : out std_logic;
	sdMOSI : out std_logic;
	sdMISO : in std_logic;
	sdSCLK : out std_logic;
	sdCD : in std_logic := '0';	-- card detect from the framework ('1' = no card); diagnostic only
	n_reset : in std_logic;
	n_rd : in std_logic;
	n_wr : in std_logic;
	dataIn : in std_logic_vector(7 downto 0);
	dataOut : out std_logic_vector(7 downto 0);
	regAddr : in std_logic_vector(2 downto 0);
	clk : in std_logic;
	driveLED : out std_logic := '1'
);

end sd_controller;

architecture rtl of sd_controller is
type states is (
	rst,
	init,
	cmd0,
	cmd8,
	cmd55,
	acmd41,
	poll_cmd,
	cmd58,
	cardsel,
	idle,	-- wait for read or write pulse
	read_block_cmd,
	read_block_wait,
	read_block_data,
	capacity_data,
	error_clocks,
	send_cmd,
	send_regreq,
	receive_ocr_wait,
	receive_byte_wait,
	receive_byte,
	write_block_cmd,
	write_block_init,		-- initialise write command
	write_block_data,		-- loop through all data bytes
	write_block_byte,		-- send one byte
	write_block_wait,		-- wait until not busy
	write_status,			-- ask for the card status (CMD13)
	write_status_byte,		-- its second byte
	write_status_check
);


-- one start byte, plus 512 bytes of data, plus two ff end bytes (crc)
constant write_data_size : integer := 515;


signal state, return_state : states;
signal sclk_sig : std_logic := '0';
signal cmd_out : std_logic_vector(55 downto 0);
-- at different times holds 8-bit data, 8-bit R1 response or 40-bit R7 response
signal recv_data : std_logic_vector(39 downto 0);

-- 7 bits: CLKEDGE_DIVIDER (100) does not fit in the 6 bit counter this used
-- to be, which wrapped at 64 and so never produced the intended divide-by-100
signal clkCount : std_logic_vector(6 downto 0) := (others => '0');
signal hsCount : integer range 0 to HS_DIVIDER - 1 := 0;
signal clkEn : std_logic;
signal HighSpeed : std_logic := '0';		-- flag to switch to the HS_DIVIDER clock after init and back
signal status : std_logic_vector(7 downto 0) := x"00";

-- Register accesses, sampled by clk.  A write acts when its strobe starts; a
-- data read is acknowledged when its strobe ends, because dout changes then.
signal wr_q, wr_q2, rd_q : std_logic := '0';
signal addr_q : std_logic_vector(2 downto 0) := "000";
signal din_q : std_logic_vector(7 downto 0) := x"00";
signal wr_start : std_logic;
signal rd_end : std_logic;

signal block_read : std_logic := '0';
signal block_write : std_logic := '0';
signal block_capacity : std_logic := '0';	-- "read capacity" requested
signal cap_xfer : std_logic := '0';		-- the read in progress is of the CSD
signal csd_bl_len : unsigned(3 downto 0) := (others => '0');	-- READ_BL_LEN
signal capacity : unsigned(31 downto 0) := (others => '0');
signal cmd_error : std_logic := '0';
signal write_sent : std_logic := '0';	-- the block has been sent: the status is the write's result
signal write_refused : std_logic := '0';	-- the data response was not "accepted"
signal token_bit : unsigned(2 downto 0) := (others => '0');	-- bit of the byte being waited for
signal data_to : unsigned(23 downto 0) := (others => '0');
signal block_start_ack : std_logic := '0';

signal cmd_mode : std_logic := '1';
signal response_mode : std_logic := '1';
signal data_sig : std_logic_vector(7 downto 0) := x"00";
signal din_latched : std_logic_vector(7 downto 0) := x"00";
signal dout : std_logic_vector(7 downto 0) := x"00";

signal sdhc : std_logic := '0';

signal sd_read_flag : std_logic := '0';
signal host_read_flag : std_logic := '0';

signal sd_write_flag : std_logic := '0';
signal host_write_flag : std_logic := '0';

signal init_busy : std_logic := '1';
signal block_busy : std_logic := '0';

signal address: std_logic_vector(31 downto 0) :=x"00000000";

signal cs_sig : std_logic := '1';

-- Init response timeout: while the card is being initialised, a response
-- that never arrives (no card, card not yet inserted, card left in a odd
-- state by earlier software) restarts the init sequence rather than waiting
-- forever.  rsp_to counts FSM steps (one per clkEn, 2 us at 250 kHz SPI).
signal rsp_to : std_logic_vector(14 downto 0) := (others => '0');	-- ~65 ms
-- Number of init restarts since reset (saturates at 7), readable in reg 7.
signal retries : std_logic_vector(2 downto 0) := (others => '0');

signal dbg_state : std_logic_vector(7 downto 0);
signal dbg_step : std_logic_vector(7 downto 0);
signal dbg_pins : std_logic_vector(7 downto 0);

-- FSM state number, readable in reg 5 (and the state of an init step in
-- reg 6) to see where a stuck initialisation is waiting.
function state_code(s : states) return std_logic_vector is
begin
	case s is
		when rst => return x"00";
		when init => return x"01";
		when cmd0 => return x"02";
		when cmd8 => return x"03";
		when cmd55 => return x"04";
		when acmd41 => return x"05";
		when poll_cmd => return x"06";
		when cmd58 => return x"07";
		when cardsel => return x"08";
		when idle => return x"09";
		when read_block_cmd => return x"0A";
		when read_block_wait => return x"0B";
		when read_block_data => return x"0C";
		when send_cmd => return x"0D";
		when send_regreq => return x"0E";
		when receive_ocr_wait => return x"0F";
		when receive_byte_wait => return x"10";
		when receive_byte => return x"11";
		when write_block_cmd => return x"12";
		when write_block_init => return x"13";
		when write_block_data => return x"14";
		when write_block_byte => return x"15";
		when write_block_wait => return x"16";
		when capacity_data => return x"17";
		when error_clocks => return x"18";
		when write_status => return x"19";
		when write_status_byte => return x"1A";
		when write_status_check => return x"1B";
		when others => return x"FF";
	end case;
end function;

signal led_on_count : integer range 0 to 200;

begin
	clock_enable: process(clk)
	begin
		if rising_edge(clk) then
			if clkCount < (CLKEDGE_DIVIDER - 1) then
				clkCount <= clkCount + 1;
			else
				clkCount <= (others=>'0');
			end if;
			if hsCount < HS_DIVIDER - 1 then
				hsCount <= hsCount + 1;
			else
				hsCount <= 0;
			end if;
		end if;
	end process;

	clkEn <= '1' when ( HighSpeed = '0' and clkCount = 0 ) or ( HighSpeed = '1' and hsCount = 0 ) else '0';

	-- n_wr, n_rd, regAddr and dataIn are synchronous to clk; an access is one
	-- low period of a strobe, however long.
	sample_bus: process(clk)
	begin
		if rising_edge(clk) then
			wr_q <= not n_wr;
			wr_q2 <= wr_q;
			rd_q <= not n_rd;
			addr_q <= regAddr;
			din_q <= dataIn;
		end if;
	end process;

	wr_start <= wr_q and not wr_q2;
	rd_end <= rd_q and n_rd;	-- addr_q is still the address of the read

	wr_adrs_reg: process(clk)
	begin
	-- sdsc address 0..8 (first 9 bits) always zero because each sector is 512 bytes
		if rising_edge(clk) then
			if n_reset = '0' then
				address <= (others => '0');
			elsif wr_start = '1' then
				if sdhc = '0' then	-- SDSC card
					if addr_q = "010" then
						address(16 downto 9) <= din_q;
					elsif addr_q = "011" then
						address(24 downto 17) <= din_q;
					elsif addr_q = "100" then
						address(31 downto 25) <= din_q(6 downto 0);
					end if;
				else	-- SDHC card
				-- SDHC address is the 512 bytes block address. starts at bit 0
					if addr_q = "010" then
						address(7 downto 0) <= din_q;	-- 128 k
					elsif addr_q = "011" then
						address(15 downto 8) <= din_q;	-- 32 M
					elsif addr_q = "100" then
						address(23 downto 16) <= din_q;	-- addresses upto 8 G
					elsif addr_q = "101" then
						address(31 downto 24) <= din_q;	-- addresses upto 2 T
					end if;
				end if;
			end if;
		end if;
	end process;

        -- output data is MUXed externally based on CS so only need to
        -- drive 0 by default if dataOut is being ORed externally
	dataOut <= dout      when regAddr = "000" else
		   status    when regAddr = "001" else
		   dbg_state when regAddr = "101" else
		   dbg_step  when regAddr = "110" else
		   dbg_pins  when regAddr = "111" else
		   x"00";

	-- Diagnostics (read only), for working out why an initialisation does
	-- not finish:
	--   reg 5: current FSM state number (see state_code)
	--   reg 6: state that follows the current command/response step; while
	--          the FSM waits for a response this identifies the command
	--          (cmd8 = waiting for the CMD0 response, cmd55 = CMD8, ...)
	--   reg 7: b7 sdMISO (live), b6 sdCS, b5 sdSCLK, b4 SDHC card,
	--          b3 sdCD (framework card detect, 1 = no card),
	--          b2:0 init restarts since reset (saturating)
	dbg_state <= state_code(state);
	dbg_step  <= state_code(return_state);
	dbg_pins  <= sdMISO & cs_sig & sclk_sig & sdhc & sdCD & retries;
	sdCS <= cs_sig;

	wr_dat_reg: process(clk)
	begin
		if rising_edge(clk) then
			if wr_start = '1' and addr_q = "000" and sd_write_flag = host_write_flag then
				din_latched <= din_q;
				host_write_flag <= not host_write_flag;
			end if;
		end if;
	end process;

	rd_dat_reg: process(clk)
	begin
		if rising_edge(clk) then
			if rd_end = '1' and addr_q = "000" and sd_read_flag /= host_read_flag then
				host_read_flag <= not host_read_flag;
			end if;
		end if;
	end process;

	wr_cmd_reg: process(clk)
	begin
		if rising_edge(clk) then
			if init_busy='1' or block_start_ack='1' then
				block_read <= '0';
				block_write <= '0';
				block_capacity <= '0';
			elsif wr_start = '1' and addr_q = "001" then
				if din_q = "00000000" then
					block_read <= '1';
				end if;
				if din_q = "00000001" then
					block_write <= '1';
				end if;
				if din_q = "00000010" then
					block_capacity <= '1';
				end if;
			end if;
		end if;
	end process;

	fsm: process(clk, clkEn, n_reset)
		variable byte_counter : integer range 0 to write_data_size;
		variable bit_counter : integer range 0 to 160;
	begin
		if (n_reset='0') then
			state <= rst;
			sclk_sig <= '0';
			cs_sig <= '1';
			HighSpeed <= '0';
			rsp_to <= (others => '0');
			retries <= (others => '0');
			cmd_error <= '0';
			block_busy <= '0';
			data_to <= (others => '0');
		elsif rising_edge(clk) and clkEn = '1' then

			-- time how long a response takes while initialising
			if (state = receive_byte_wait or state = receive_ocr_wait) and init_busy = '1' then
				rsp_to <= rsp_to + 1;
			else
				rsp_to <= (others => '0');
			end if;

			-- count the bits after R1, modulo 8
			if state /= read_block_wait then
				token_bit <= (others => '0');
			elsif sclk_sig = '0' then
				token_bit <= token_bit + 1;
			end if;

			case state is

				when rst =>
--					HighSpeed <= '0';
					sd_read_flag <= host_read_flag;
					sd_write_flag <= host_write_flag;
					sclk_sig <= '0';
					cmd_out <= (others => '1');
					byte_counter := 0;
					cmd_mode <= '1';	-- 0=data, 1=command
					response_mode <= '1';	-- 0=data, 1=command
					bit_counter := 160;
					cs_sig <= '1';
					state <= init;
					init_busy <= '1';
					block_start_ack <= '0';

				when init =>		-- cs=1, send 80 clocks, cs=0
					if (bit_counter = 0) then
						cs_sig <= '0';
						state <= cmd0;
					else
						bit_counter := bit_counter - 1;
						sclk_sig <= not sclk_sig;
					end if;

				when cmd0 =>
					cmd_out <= x"ff400000000095";	-- GO_IDLE_STATE here, Select SPI
					bit_counter := 55;
					return_state <= cmd8;
					state <= send_cmd;

				when cmd8 =>
					cmd_out <= x"ff48000001aa87";	-- SEND_IF_COND
					bit_counter := 55;
					return_state <= cmd55;
					state <= send_regreq;

				-- cmd55 is the "prefix" command for ACMDs
				when cmd55 =>
					cmd_out <= x"ff770000000001";	-- APP_CMD
					bit_counter := 55;
					return_state <= acmd41;
					state <= send_cmd;

				when acmd41 =>
					cmd_out <= x"ff694000000077";	-- SD_SEND_OP_COND
					bit_counter := 55;
					return_state <= poll_cmd;
					state <= send_cmd;

				when poll_cmd =>
					if (recv_data(0) = '0') then
						state <= cmd58;
					else
						-- still busy; go round and do it again
						state <= cmd55;
					end if;

				when cmd58 =>
					cmd_out <= x"ff7a00000000fd";	-- READ_OCR
					bit_counter := 55;
					return_state <= cardsel;
					state <= send_regreq;

				when cardsel =>
					if (recv_data(31) = '0' ) then	-- power up not completed
						state <= cmd58;
					else
						sdhc <= recv_data(30);	-- CCS bit
						state <= idle;
					end if;

				when idle =>
					HighSpeed <= '1';
					sd_read_flag <= host_read_flag;
					sd_write_flag <= host_write_flag;
					sclk_sig <= '0';
					cmd_out <= (others => '1');
					data_sig <= (others => '1');
					byte_counter := 0;
					cmd_mode <= '1';	-- 0=data, 1=command
					response_mode <= '1';	-- 0=data, 1=command

					block_busy <= '0';
					init_busy <= '0';
					dout <= (others => '0');

					cap_xfer <= block_capacity;
					if (block_read = '1' or block_write = '1' or block_capacity = '1') then
						cmd_error <= '0';
					end if;

					if (block_read = '1' or block_capacity = '1') then
						state <= read_block_cmd;
						block_start_ack <= '1';
					elsif (block_write='1') then
						-- errors stay in the card status until it is read, so
						-- clear out what earlier commands have left there
						write_sent <= '0';
						state <= write_status;
						block_start_ack <= '1';
					else
						state <= idle;
					end if;

				when read_block_cmd =>
					block_busy <= '1';
					block_start_ack <= '0';
					if (cap_xfer = '1') then
						cmd_out <= x"ff4900000000af";	-- CMD9 SEND_CSD
					else
						cmd_out <= x"ff" & x"51" & address & x"ff";     -- CMD17 read single block
					end if;
					bit_counter := 55;
					return_state <= read_block_wait;
					state <= send_cmd;

				-- wait until data token read (= 11111110).  A card that cannot
				-- deliver the data (a block past its end, or an unreadable one)
				-- sends an error token (= 0000xxxx) instead.  Bytes follow R1
				-- without a gap, so the position of the first 0 tells which.
				when read_block_wait =>
					if (recv_data(6 downto 0) /= "0000000") or	-- R1: command rejected
					   (sclk_sig='0' and sdMISO='0' and token_bit = 0) then	-- error token
						byte_counter := write_data_size;
						bit_counter := 7;
						state <= error_clocks;
					elsif (sclk_sig='0' and sdMISO='0') then
						state <= receive_byte;
						if (cap_xfer = '1') then
							byte_counter := 17; -- CSD plus crc
						else
							byte_counter := 513; -- data plus crc
						end if;
						bit_counter := 8; -- ???????????????????????????????
						return_state <= read_block_data;
					end if;
					sclk_sig <= not sclk_sig;

				when read_block_data =>
					-- CSD byte n has just arrived when byte_counter = 17 - n.
					-- recv_data is one bit ahead: the byte is in bits 8..1,
					-- the ones before it above that.
					if (cap_xfer = '1' and byte_counter = 12) then	-- byte 5
						csd_bl_len <= unsigned(recv_data(4 downto 1));
					elsif (cap_xfer = '1' and byte_counter = 7) then	-- bytes 6..10
						if (sdhc = '1') then	-- (C_SIZE + 1) * 1024
							capacity <= shift_left(resize(unsigned(recv_data(30 downto 9)), 32) + 1, 10);
						else	-- (C_SIZE + 1) * 2^(C_SIZE_MULT + 2 + READ_BL_LEN - 9)
							capacity <= shift_left(resize(unsigned(recv_data(34 downto 23)), 32) + 1,
								to_integer(resize(unsigned(recv_data(10 downto 8)), 4) + csd_bl_len - 7));
						end if;
					end if;
					if (byte_counter = 1) then -- crc byte 1 - ignore
						byte_counter := byte_counter - 1;
						return_state <= read_block_data;
						bit_counter := 7;
						state <= receive_byte;
					elsif (byte_counter = 0) then -- crc byte 2 - ignore
						bit_counter := 7;
						if (cap_xfer = '1') then
							return_state <= capacity_data;
						else
							return_state <= idle;
						end if;
						state <= receive_byte;
					elsif (sd_read_flag /= host_read_flag) then
						state <= read_block_data; -- stay here until previous byte read
					else
						byte_counter := byte_counter - 1;
						return_state <= read_block_data;
						bit_counter := 7;
						state <= receive_byte;
					end if;

				-- After an error the card needs clocks to finish its response
				-- and get ready: a command sent straight after an error token
				-- fails.  Give it as many as a whole block takes, with MOSI
				-- high, and only then report the error.
				when error_clocks =>
					if (sclk_sig = '1') then
						if (bit_counter /= 0) then
							bit_counter := bit_counter - 1;
						elsif (byte_counter /= 0) then
							byte_counter := byte_counter - 1;
							bit_counter := 7;
						else
							cmd_error <= '1';
							state <= idle;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				-- hand over the capacity, a byte each time the last was read
				when capacity_data =>
					if (sd_read_flag = host_read_flag) then
						if (byte_counter = 4) then
							state <= idle;
						else
							dout <= std_logic_vector(capacity(7 downto 0));
							capacity <= x"00" & capacity(31 downto 8);
							sd_read_flag <= not sd_read_flag;
							byte_counter := byte_counter + 1;
						end if;
					end if;

				when send_cmd =>
					if (sclk_sig = '1') then	-- sending command
						if (bit_counter = 0) then	-- command sent
							state <= receive_byte_wait;
						else
							bit_counter := bit_counter - 1;
							cmd_out <= cmd_out(54 downto 0) & '1';
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				when send_regreq =>
					if (sclk_sig = '1') then	-- sending command
						if (bit_counter = 0) then	-- command sent
							state <= receive_ocr_wait;
						else
							bit_counter := bit_counter - 1;
							cmd_out <= cmd_out(54 downto 0) & '1';
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				when receive_ocr_wait =>
					if (sclk_sig = '0') then
						if (sdMISO = '0') then	-- wait for zero bit
							recv_data <= (others => '0');
							bit_counter := 38;	-- already read bit 39
							state <= receive_byte;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				when receive_byte_wait =>
					if (sclk_sig = '0') then
						-- the data response is xxx0sss1: skip the undefined bits
						if (response_mode = '0' and bit_counter /= 0) then
							bit_counter := bit_counter - 1;
						elsif (sdMISO = '0') then	-- wait for start bit
							recv_data <= (others => '0');
							if (response_mode='0') then	-- data mode
								bit_counter := 3;	-- already read bits 7..4
							else	-- command mode
								bit_counter := 6;	-- already read bit 7 (start bit)
							end if;
							state <= receive_byte;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				-- read 8-bit data or 8-bit R1 response or 40-bit R7 response
				when receive_byte =>
					if (sclk_sig = '0') then
						recv_data <= recv_data(38 downto 0) & sdMISO;	-- read next bit
						if (bit_counter = 0) then
							state <= return_state;
							-- if real data received then flag it (byte counter = 0 for both crc bytes)
							if return_state= read_block_data and byte_counter > 0 and cap_xfer = '0' then
								sd_read_flag <= not sd_read_flag;
								dout <= recv_data(7 downto 0);
							end if;
						else
							bit_counter := bit_counter - 1;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				when write_block_cmd =>
					cmd_mode <= '1';
					cmd_out <= x"ff" & x"58" & address & x"ff";	-- CMD24 write single block
					bit_counter := 55;
					return_state <= write_block_init;
					state <= send_cmd;

				when write_block_init =>
					if (recv_data(6 downto 0) /= "0000000") then	-- R1: command rejected
						byte_counter := write_data_size;
						bit_counter := 7;
						state <= error_clocks;
					else
						cmd_mode <= '0';
						byte_counter := write_data_size;
						state <= write_block_data;
					end if;

				when write_block_data =>
					if byte_counter = 0 then
						state <= receive_byte_wait;
						return_state <= write_block_wait;
						response_mode <= '0';
						bit_counter := 3;	-- undefined bits before the start bit
					else
						if ((byte_counter = 2) or (byte_counter = 1)) then
							data_sig <= x"ff"; -- two crc bytes
							bit_counter := 7;
							state <= write_block_byte;
							byte_counter := byte_counter - 1;
						elsif byte_counter = write_data_size then
							data_sig <= x"fe"; -- start byte, single block
							bit_counter := 7;
							state <= write_block_byte;
							byte_counter := byte_counter - 1;
						elsif host_write_flag /= sd_write_flag then -- only send if flag set
							data_sig <= din_latched;
							bit_counter := 7;
							state <= write_block_byte;
							byte_counter := byte_counter - 1;
							sd_write_flag <= not sd_write_flag;
						end if;
					end if;

				when write_block_byte =>
					if (sclk_sig = '1') then
						if bit_counter=0 then
							state <= write_block_data;
						else
							data_sig <= data_sig(6 downto 0) & '1';
							bit_counter := bit_counter - 1;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				-- bit_counter is 0 here at first, after the data response.  The
				-- card is ready when it has kept MISO high for a whole byte.
				when write_block_wait =>
					cmd_mode <= '1';
					response_mode <= '1';
					if (recv_data(3 downto 0) = "0101") then	-- data accepted
						write_refused <= '0';
					else	-- 1011 = CRC error, 1101 = write error
						write_refused <= '1';
					end if;
					if sclk_sig='0' then
						if sdMISO='0' then
							bit_counter := 0;
						elsif bit_counter = 7 then
							write_sent <= '1';
							state <= write_status;
						else
							bit_counter := bit_counter + 1;
						end if;
					end if;
					sclk_sig <= not sclk_sig;

				-- The response to CMD13 is R1 and a second byte with the errors
				-- since the last CMD13.  A card that fails while programming the
				-- block, or whose block is write protected, reports it only here.
				when write_status =>
					block_busy <= '1';
					block_start_ack <= '0';
					cmd_out <= x"ff4d000000000d";	-- CMD13 SEND_STATUS
					bit_counter := 55;
					return_state <= write_status_byte;
					state <= send_cmd;

				when write_status_byte =>
					bit_counter := 7;
					return_state <= write_status_check;
					state <= receive_byte;

				when write_status_check =>
					if (write_sent = '0') then
						state <= write_block_cmd;
					elsif (write_refused = '1' or recv_data(14 downto 0) /= "000000000000000") then
						byte_counter := write_data_size;
						bit_counter := 7;
						state <= error_clocks;
					else
						state <= idle;
					end if;

				when others =>
					state <= idle;
			end case;

			-- waited too long for the card after initialisation (it was removed,
			-- say): report an error and look for a card again
			if init_busy = '0' and (state = receive_byte_wait or
			   state = read_block_wait or state = write_block_wait) then
				data_to <= data_to + 1;
				if data_to = DATA_TIMEOUT then
					cmd_error <= '1';
					block_busy <= '0';
					init_busy <= '1';
					HighSpeed <= '0';
					state <= rst;
				end if;
			else
				data_to <= (others => '0');
			end if;

			-- no response while initialising: start the init sequence over
			if (state = receive_byte_wait or state = receive_ocr_wait)
			   and init_busy = '1' and rsp_to = "111111111111111" then
				state <= rst;
				if retries /= "111" then
					retries <= retries + 1;
				end if;
			end if;
		end if;
	end process;

	sdSCLK <= sclk_sig;
	sdMOSI <= cmd_out(55) when cmd_mode='1' else data_sig(7);

	status(7) <= '1' when host_write_flag=sd_write_flag else '0'; -- tx byte empty when equal
	status(6) <= '0' when host_read_flag=sd_read_flag else '1'; -- rx byte ready when not equal
	status(5) <= block_busy;
	status(4) <= init_busy;
	status(2) <= cmd_error;

	-- Make sure the drive LED is on for a visible amount of time
	ctl_led: process (clk, block_busy,init_busy)
	begin
		if block_busy='1' or init_busy = '1' then
			led_on_count <= 200; -- ensure on for at least 200ms (assuming 1MHz clk)
			driveLED <= '0';
		elsif (rising_edge(clk)) then
			if led_on_count>0 then
				led_on_count <= led_on_count-1;
				driveLED <= '0';
			else
				driveLED <= '1';
			end if;
		end if;
	end process;

end rtl;
