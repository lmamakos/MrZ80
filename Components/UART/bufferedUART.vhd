-- 6850 ACIA COMPATIBLE UART WITH HARDWARE INPUT BUFFER AND HANDSHAKE

-- This file is copyright by Grant Searle 2013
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
    use ieee.numeric_std.all;
    use ieee.std_logic_unsigned.all;

-- Everything runs on the rising edge of clk.  n_wr, n_rd, regSel and dataIn must
-- be synchronous to clk; an access is one low period of a strobe, two clocks or
-- longer.  A write acts when it starts and a data read takes its byte when it
-- starts, so nothing depends on the end of a strobe.  rxd and n_cts may be
-- asynchronous.

entity bufferedUART is
    generic (
        -- RX input buffer depth, at least 16; one slot is kept empty, so usable
        -- capacity is RX_BUFFER_SIZE-1.  MicrocomputerZ80CPM overrides this
        -- default to 4096.  See the assertion in the architecture body.
        RX_BUFFER_SIZE : positive := 64
    );
    port (
        clk     : in std_logic;
        n_wr    : in  std_logic;
        n_rd    : in  std_logic;
        regSel  : in  std_logic;
        dataIn  : in  std_logic_vector(7 downto 0);
        dataOut : out std_logic_vector(7 downto 0);
        n_int   : out std_logic;
        rxClock : in  std_logic; -- 16 x baud rate; sampled by clk, so each
        txClock : in  std_logic; -- level must last at least one clk period
        rxd     : in  std_logic;
        txd     : out std_logic;
        n_rts   : out std_logic :='0'; -- start in ready to recieve state
        n_cts   : in  std_logic;
        n_dcd   : in  std_logic
    );
end bufferedUART;

architecture rtl of bufferedUART is

signal n_int_internal   : std_logic := '1';
signal statusReg : std_logic_vector(7 downto 0) := (others => '0');
signal controlReg : std_logic_vector(7 downto 0) := "00000000";

signal rxBitCount: std_logic_vector(3 DOWNTO 0);
signal txBitCount: std_logic_vector(3 DOWNTO 0);

signal rxClockCount: std_logic_vector(5 DOWNTO 0);
signal txClockCount: std_logic_vector(5 DOWNTO 0);

signal rxCurrentByteBuffer: std_logic_vector(7 DOWNTO 0);
signal txBuffer: std_logic_vector(7 DOWNTO 0);

signal txByteLatch: std_logic_vector(7 DOWNTO 0);

-- txByteLatch holds a character that the transmitter has not taken yet
signal txPending : std_logic := '0';

type serialStateType is ( idle, dataBit, stopBit );
signal rxState : serialStateType := idle;
signal txState : serialStateType := idle;

-- CPU accesses, registered; the _q2 copies find the start of a strobe
signal wr_q, rd_q, sel_q : std_logic := '0';
signal wr_q2, rd_q2      : std_logic := '0';
signal din_q             : std_logic_vector(7 downto 0) := (others => '0');
signal wr_start, reset   : std_logic;

-- one clk per falling edge of rxClock / txClock
signal rxClock_q, txClock_q : std_logic := '0';
signal rxTick, txTick       : std_logic;

signal rxd_s, n_cts_s : std_logic_vector(1 downto 0) := "11"; -- synchronisers

-- RTS hysteresis thresholds, scaled with the buffer depth: 1/16 and 1/8 of it,
-- for the default 64-byte buffer the original 4 and 8.  In a smaller buffer,
-- meant for a sender that stops within a character or two, 1/4 and 1/2: a few
-- characters typed ahead must not stop the sender.  RX_BUFFER_SIZE
-- must be at least 16 so both stay nonzero and RTS_RELEASE < RTS_ASSERT
-- (guarded by the assertion at the start of the architecture body, which
-- is enforced in simulation only - see the note there).
-- Any size >= 16 works; the pointers wrap by compare, not by masking.
function rts_level(large, small : positive) return integer is
begin
    if RX_BUFFER_SIZE >= 64 then return RX_BUFFER_SIZE / large; end if;
    return RX_BUFFER_SIZE / small;
end function;
constant RTS_RELEASE : integer := rts_level(16, 4);
constant RTS_ASSERT  : integer := rts_level(8, 2);

type rxBuffArray is array (0 to RX_BUFFER_SIZE-1) of std_logic_vector(7 downto 0); -- RX_BUFFER_SIZE byte receive buffer
signal rxBuffer : rxBuffArray;
-- Every read of rxBuffer that is used is of a byte written on an earlier clock
-- (rxValid is low otherwise), so what a simultaneous write would return is unimportant
attribute ramstyle : string;
attribute ramstyle of rxBuffer : signal is "no_rw_check";
signal rxNext     : std_logic_vector(7 downto 0) := (others => '0'); -- rxBuffer(rxReadPointer)
signal rxValid    : std_logic := '0';   -- rxNext is the next character
signal rxHeld     : std_logic_vector(7 downto 0) := (others => '0'); -- rxNext, frozen during a read
signal rxHeldValid : std_logic := '0';

signal rxInPointer: integer range 0 to RX_BUFFER_SIZE-1 :=0;
signal rxReadPointer: integer range 0 to RX_BUFFER_SIZE-1 :=0;
signal rxBuffCount: integer range 0 to RX_BUFFER_SIZE-1 :=0;
signal next_rxInPointer: integer range 0 to RX_BUFFER_SIZE-1;

signal rxFilter : integer range 0 to 50;

signal rxdFiltered : std_logic := '1';

begin

    -- Check on the RX_BUFFER_SIZE generic.  It depends only on the generic, so
    -- it fires once at the start of a simulation.
    --
    -- SIMULATION-ONLY GUARD: Quartus 17.0 ignores VHDL assertion statements
    -- during synthesis.  Confirmed on this core - a compile carrying this
    -- assertion reported nothing about it in MrZ80.map.rpt or the message DB.
    -- An RX_BUFFER_SIZE below 16 would therefore build silently, with little
    -- or no room after RTS is raised.  The GHDL lanes enforce it:
    -- e.g. `make -C sim terminal`.  See HARDWARE.md, "ACIA UART".
    assert RX_BUFFER_SIZE >= 16
        report "bufferedUART: RX_BUFFER_SIZE must be at least 16"
        severity failure;

    -- minimal 6850 compatibility
    -- R44: while the control register holds a master reset (bits 1:0 = 11)
    -- the status reads RDRF=0 and TDRE=0, as on a real 6850 (RomWBW's ACIA
    -- driver detects the chip that way).  The next control write ends it.
    statusReg(0) <= '1' when rxValid='1' and controlReg(1 downto 0)/="11" else '0';
    statusReg(1) <= '1' when txPending='0' and controlReg(1 downto 0)/="11" else '0';
    statusReg(2) <= n_dcd;
    statusReg(3) <= n_cts_s(1);
    statusReg(7) <= not(n_int_internal);

    -- interrupt mask
    n_int <= n_int_internal;
    n_int_internal <= '0' when rxValid='1' and controlReg(7)='1'
            else '0' when txPending='0' and controlReg(6)='0' and controlReg(5)='1'
            else '1';

-- n_rts is driven from the receive buffer fill level (hysteresis process
-- below), not from the 6850 control register; the real 6850 behaviour would be:
--  6850 implementation = n_rts <= '1' when controlReg(6)='1' and controlReg(5)='0' else '0';

    rxBuffCount <= 0 + rxInPointer - rxReadPointer when rxInPointer >= rxReadPointer
        else RX_BUFFER_SIZE + rxInPointer - rxReadPointer;

    next_rxInPointer <= 0 when rxInPointer = RX_BUFFER_SIZE-1 else rxInPointer + 1;

    -- RTS with hysteresis
    -- enable flow (n_rts low) if fewer than RTS_RELEASE characters in buffer
    -- stop flow (n_rts high) if more than RTS_ASSERT characters in buffer
    -- The remaining space (RX_BUFFER_SIZE-1-RTS_ASSERT) absorbs characters
    -- still in flight after RTS is raised.
    process (clk)
    begin
        if rising_edge(clk) then
            if rxBuffCount < RTS_RELEASE then
                n_rts <= '0';
            elsif rxBuffCount > RTS_ASSERT then
                n_rts <= '1';
            end if;
        end if;
    end process;

--  n_rts <= '1' when rxBuffCount > 24 else '0';

    -- control reg
    --     7               6                     5              4          3        2         1         0
    -- Rx int en | Tx control (INT/RTS) | Tx control (RTS) | ignored | ignored | ignored | reset A | reset B
    --             [        0                   1         ] = RTS LOW
    --                                                                             RESET = [  1         1  ]

    -- status reg
    --     7              6                5         4          3        2         1         0
    --    irq   |   parity error      | overrun | frame err | n_cts  | n_dcd |  tx empty | rx full
    --            always 0 (no parity)    n/a        n/a

    wr_start <= wr_q and not wr_q2;

    -- write of xxxxxx11 to control reg will reset
    reset <= '1' when wr_start = '1' and sel_q = '0' and din_q(1 downto 0) = "11" else '0';

    rxTick <= rxClock_q and not rxClock;
    txTick <= txClock_q and not txClock;

    process (clk)
    begin
        if rising_edge(clk) then
            wr_q  <= not n_wr;
            rd_q  <= not n_rd;
            sel_q <= regSel;
            din_q <= dataIn;
            wr_q2 <= wr_q;
            rd_q2 <= rd_q;
            rxClock_q <= rxClock;
            txClock_q <= txClock;
            rxd_s   <= rxd_s(0) & rxd;
            n_cts_s <= n_cts_s(0) & n_cts;
        end if;
    end process;

    -- RX de-glitcher - important because the FPGA is very sensistive
    -- Filtered RX will not switch low to high until there is 50 more high samples than lows
    -- hysteresis will then not switch high to low until there is 50 more low samples than highs.
    -- Introduces a minor (1uS) delay with 50MHz clock
    -- However, then makes serial comms 100% reliable
    process (clk)
    begin
        if rising_edge(clk) then
            if rxd_s(1) = '1' and rxFilter=50 then
                rxdFiltered <= '1';
            end if;
            if rxd_s(1) = '1' and rxFilter /= 50 then
                rxFilter <= rxFilter+1;
            end if;
            if rxd_s(1) = '0' and rxFilter=0 then
                rxdFiltered <= '0';
            end if;
            if rxd_s(1) = '0' and rxFilter/=0 then
                rxFilter <= rxFilter-1;
            end if;
        end if;
    end process;

    -- The data register follows the buffer between reads, so its value is there
    -- when a read starts and does not change during it.
    dataOut <= rxHeld when regSel='1' else statusReg;

    process (clk)
    begin
        if rising_edge(clk) then
            rxNext <= rxBuffer(rxReadPointer);
            if rxInPointer /= rxReadPointer then
                rxValid <= '1';
            else
                rxValid <= '0';
            end if;
            if rd_q = '0' then
                rxHeldValid <= rxValid;
                if rxValid = '1' then
                    rxHeld <= rxNext;
                end if;
            elsif rd_q2 = '0' and sel_q = '1' and rxHeldValid = '1' then
                if rxReadPointer < RX_BUFFER_SIZE-1 then
                    rxReadPointer <= rxReadPointer+1;
                else
                    rxReadPointer <= 0;
                end if;
            end if;
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if wr_start = '1' and sel_q = '0' then
                controlReg <= din_q;
            end if;
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if reset='1' then
                rxState <= idle;
                rxBitCount<=(others=>'0');
                rxClockCount<=(others=>'0');
            elsif rxTick='1' then
                case rxState is
                when idle =>
                    if rxdFiltered='1' then -- high so idle
                        rxBitCount<=(others=>'0');
                        rxClockCount<=(others=>'0');
                    else -- low so in start bit
                        if rxClockCount= 7 then -- wait to half way through bit
                            rxClockCount<=(others=>'0');
                            rxState <=dataBit;
                        else
                            rxClockCount<=rxClockCount+1;
                        end if;
                    end if;
                when dataBit =>
                    if rxClockCount= 15 then -- 1 bit later - sample
                        rxClockCount<=(others=>'0');
                        rxBitCount <=rxBitCount+1;
                        rxCurrentByteBuffer <= rxdFiltered & rxCurrentByteBuffer(7 downto 1);
                        if rxBitCount= 7 then -- 8 bits read - handle stop bit
                            rxState<=stopBit;
                        end if;
                    else
                        rxClockCount<=rxClockCount+1;
                    end if;
                when stopBit =>
                    if rxClockCount= 15 then
                        if next_rxInPointer /= rxReadPointer then  -- Only write if buffer not full
                            rxBuffer(rxInPointer) <= rxCurrentByteBuffer;
                            rxInPointer <= next_rxInPointer;
                        end if;
                        rxClockCount<=(others=>'0');
                        rxState <=idle;
                    else
                        rxClockCount<=rxClockCount+1;
                    end if;
                end case;
            end if;
        end if;
    end process;

    process (clk)
    begin
        if rising_edge(clk) then
            if reset='1' then
                txState <= idle;
                txBitCount<=(others=>'0');
                txClockCount<=(others=>'0');
                txPending <= '0';
            else
                if txTick='1' then
                    case txState is
                    when idle =>
                        txd <= '1';
                        if txPending='1' and n_cts_s(1)='0' and n_dcd='0' then
                            txBuffer <= txByteLatch;
                            txPending <= '0';
                            txState <=dataBit;
                            txd <= '0'; -- start bit
                            txBitCount<=(others=>'0');
                            txClockCount<=(others=>'0');
                        end if;
                    when dataBit =>
                        if txClockCount= 15 then -- 1 bit later
                            txClockCount<=(others=>'0');
                            if txBitCount= 8 then -- 8 bits read - handle stop bit
                                txd <= '1';
                                txState<=stopBit;
                            else
                                txd <= txBuffer(0);
                                txBuffer <= '0' & txBuffer(7 downto 1);
                                txBitCount <=txBitCount+1;
                            end if;
                        else
                            txClockCount<=txClockCount+1;
                        end if;
                    when stopBit =>
                        if txClockCount= 15 then
                            txState <=idle;
                        else
                            txClockCount<=txClockCount+1;
                        end if;
                    end case;
                end if;
                -- after the above, so that a write at the same clock is not lost
                if wr_start='1' and sel_q='1' then
                    txByteLatch <= din_q;
                    txPending <= '1';
                end if;
            end if;
        end if;
    end process;
 end rtl;
