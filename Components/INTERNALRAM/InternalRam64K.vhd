-- InternalRam64K.vhd -- the 64K x 8 on-chip RAM at physical 8000000h (M10K).
--
-- Port A: the Z-80 and the OSD's block-RAM download, read and write.  A read of the
-- address being written returns the new data.
-- Port B: a second port, for the displays.  When one port writes the address that the
-- other one reads in the same clock, what is read is undefined for that clock.
--
-- Both ports register the address and not the output: q and q_b follow the clock edge
-- that takes the address.
--
-- Written by hand with fixed parameters, like ssp/rtl/ssp_sdp_ram.vhd: do not open it in
-- the MegaWizard.  sim/behav_ram_rom.vhd is its model for GHDL; keep the ports the same.
-- MrZ80.sdc finds the RAM by the entity name and the instance name, ram1.

LIBRARY ieee;
USE ieee.std_logic_1164.all;

LIBRARY altera_mf;
USE altera_mf.altera_mf_components.all;

ENTITY InternalRam64K IS
	PORT
	(
		address		: IN STD_LOGIC_VECTOR (15 DOWNTO 0);
		clock		: IN STD_LOGIC  := '1';
		data		: IN STD_LOGIC_VECTOR (7 DOWNTO 0);
		wren		: IN STD_LOGIC ;
		q		: OUT STD_LOGIC_VECTOR (7 DOWNTO 0);
		address_b	: IN STD_LOGIC_VECTOR (15 DOWNTO 0);
		data_b		: IN STD_LOGIC_VECTOR (7 DOWNTO 0) := (OTHERS => '0');
		wren_b		: IN STD_LOGIC := '0';
		q_b		: OUT STD_LOGIC_VECTOR (7 DOWNTO 0)
	);
END InternalRam64K;


ARCHITECTURE SYN OF internalram64k IS

BEGIN

	altsyncram_component : altsyncram
	GENERIC MAP (
		address_reg_b => "CLOCK0",
		clock_enable_input_a => "BYPASS",
		clock_enable_input_b => "BYPASS",
		clock_enable_output_a => "BYPASS",
		clock_enable_output_b => "BYPASS",
		indata_reg_b => "CLOCK0",
		intended_device_family => "Cyclone V",
		lpm_hint => "ENABLE_RUNTIME_MOD=NO",
		lpm_type => "altsyncram",
		numwords_a => 65536,
		numwords_b => 65536,
		operation_mode => "BIDIR_DUAL_PORT",
		outdata_aclr_a => "NONE",
		outdata_aclr_b => "NONE",
		outdata_reg_a => "UNREGISTERED",
		outdata_reg_b => "UNREGISTERED",
		power_up_uninitialized => "FALSE",
		ram_block_type => "M10K",
		read_during_write_mode_mixed_ports => "DONT_CARE",
		read_during_write_mode_port_a => "NEW_DATA_NO_NBE_READ",
		read_during_write_mode_port_b => "NEW_DATA_NO_NBE_READ",
		widthad_a => 16,
		widthad_b => 16,
		width_a => 8,
		width_b => 8,
		width_byteena_a => 1,
		width_byteena_b => 1,
		wrcontrol_wraddress_reg_b => "CLOCK0"
	)
	PORT MAP (
		address_a => address,
		address_b => address_b,
		clock0 => clock,
		data_a => data,
		data_b => data_b,
		wren_a => wren,
		wren_b => wren_b,
		q_a => q,
		q_b => q_b
	);

END SYN;
