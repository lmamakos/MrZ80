-- tb_sd_controller.vhd - self-checking testbench for sd_controller
-- (Components/SDCARD/sd_controller.vhd, the SPI SD card controller at I/O
-- ports $88-$8F) against a bit-level behavioural SPI SD card model.
--
-- The model implements mode 0 SPI, start-bit hunting for commands, CMD0, CMD8,
-- CMD55/ACMD41 (idle for POLLS polls), CMD58 (SDHC), CMD17 (read block) and
-- CMD24 (write block with data response and busy).  The host process drives
-- the register interface exactly like the Z-80 test programs do (poll STATUS
-- before every byte).
-- The capacity command is checked against the card's CSD (CMD9).
--
-- Generics (see sim/run_sd_controller.sh for the configurations run):
--   NCR_BITS      idle bits before the response (card access time)
--   POLLS         ACMD41 polls answered "idle" before the card is ready
--   V1            card is SDSC v1 (CMD8 is an illegal command)
--   INSERT_US     the card is "inserted" (starts responding) at this time
--   PROBE_US      if non-zero, print status and the diagnostic registers at this time
--   HS_DIV        sd_controller HS_DIVIDER (SPI clock after init = 50 MHz / (2*HS_DIV))
--   MISO_NS       delay of the card output plus board wiring (round trip), in ns
--   EXPECT_NOCARD the card never appears: check that the controller stays in
--                 init, keeps retrying and reports where it waits
--   CSD, CAPACITY the card's CSD register (hex) and the block count it means
--   BUSY_LATE     idle bits between the data response and the busy signal
--   STALL         after the usual tests, check a rejected read and write, a
--                 read answered with an error token, writes that fail in each
--                 way a card can report, a
--                 write the card never finishes, and a removed card
--   DBG           print every command the card sees

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_sd_controller is
  generic (HS_DIV : integer := 4; MISO_NS : integer := 0; EXPECT_NOCARD : boolean := false; INSERT_US : integer := 0; PROBE_US : integer := 0; NCR_BITS : integer := 8; POLLS : integer := 4; V1 : boolean := false; DBG : boolean := true; HOLD_MISO_HIGH : boolean := false;
           CSD : string := "400E00325B590000EDC87F800A4040DF"; CAPACITY : integer := 62333952; STALL : boolean := false; BUSY_LATE : integer := 0);
end entity;

architecture sim of tb_sd_controller is
  signal gone     : boolean := false;   -- the card has been taken out
  signal wr_resp  : integer := 16#E5#;  -- the data response: accepted
  signal wr_fault : integer := 0;       -- status byte left behind by a write
  signal stored   : integer := 0;       -- blocks the card has stored
  signal wr_stuck : boolean := false;   -- the card stays busy after a write
  function hexval(c : character) return integer is
  begin
    if c <= '9' then return character'pos(c) - character'pos('0');
    else return character'pos(c) - character'pos('A') + 10; end if;
  end;
  signal clk      : std_logic := '0';
  signal n_reset  : std_logic := '0';
  signal n_rd, n_wr : std_logic := '1';
  signal dataIn   : std_logic_vector(7 downto 0) := (others=>'0');
  signal dataOut  : std_logic_vector(7 downto 0);
  signal regAddr  : std_logic_vector(2 downto 0) := "000";
  signal sdCS, sdMOSI, sdSCLK, driveLED : std_logic;
  signal sdMISO   : std_logic := '1';
  signal done     : boolean := false;
  signal sdhc_card : boolean := true;
  signal card_arg : unsigned(31 downto 0) := (others => '0');   -- last CMD17 argument
begin
  clk <= not clk after 10 ns when not done;

  initcnt: process
  begin
    << signal .tb_sd_controller.dut.clkCount : std_logic_vector(6 downto 0) >> <= force "0000000";
    wait for 15 ns;
    << signal .tb_sd_controller.dut.clkCount : std_logic_vector(6 downto 0) >> <= release;
    wait;
  end process;

  dut: entity work.sd_controller
    generic map (HS_DIVIDER => HS_DIV, DATA_TIMEOUT => 12500)   -- 1 ms at HS_DIV 4
    port map (sdCS=>sdCS, sdMOSI=>sdMOSI, sdMISO=>sdMISO, sdSCLK=>sdSCLK,
              n_reset=>n_reset, n_rd=>n_rd, n_wr=>n_wr, dataIn=>dataIn,
              dataOut=>dataOut, regAddr=>regAddr, clk=>clk, driveLED=>driveLED);

  ---------------------------------------------------------------------------
  -- SPI SD card model (mode 0, bit level)
  ---------------------------------------------------------------------------
  card: process(sdSCLK, sdCS)
    type bitq_t is array (0 to 8191) of std_logic;
    variable q : bitq_t;
    variable qlen, qpos : integer := 0;
    variable cnt : integer := 0;          -- bits collected of a command
    variable sh  : std_logic_vector(47 downto 0);
    variable mode : integer := 0;         -- 0 cmd hunt, 1 wait write token, 2 collect write data
    variable wcnt : integer := 0;
    variable wdata : std_logic_vector(7 downto 0);
    variable wk : integer := 0;
    type store_t is array (0 to 511) of integer;
    variable wr_store : store_t;
    variable wr_arg : unsigned(31 downto 0);
    variable have_wr : boolean := false;
    variable init_ok : boolean := false;
    variable acmd : boolean := false;
    variable deaf : integer := 0;         -- clocks until ready again after an error
    variable idle_polls : integer := 0;
    variable too_soon : boolean := false;
    variable r2 : integer := 0;           -- status byte: errors since the last CMD13
    variable cmd : integer; variable arg : unsigned(31 downto 0);
    variable lba_addr : unsigned(31 downto 0);
    procedure push(b : std_logic) is begin q(qlen) := b; qlen := qlen+1; end;
    procedure push_byte(v : integer) is
      variable u : unsigned(7 downto 0) := to_unsigned(v,8);
    begin for i in 7 downto 0 loop push(u(i)); end loop; end;
    procedure start_resp is
    begin qlen := 0; qpos := 0; for i in 1 to NCR_BITS loop push('1'); end loop; end;
  begin
    if gone or now < INSERT_US * 1 us then
      sdMISO <= transport '1' after MISO_NS * 1 ns;
      cnt := 0; mode := 0; qlen := 0; qpos := 0;
    elsif sdCS = '1' then
      cnt := 0; mode := 0; qlen := 0; qpos := 0;
      sdMISO <= transport '1' after MISO_NS * 1 ns;
    elsif rising_edge(sdSCLK) then
      -- sample MOSI
      if deaf > 0 then deaf := deaf - 1; end if;
      if mode = 0 then
        if cnt = 0 then
          if sdMOSI = '0' then sh(47) := '0'; cnt := 1; too_soon := deaf > 0; end if;
        elsif cnt = 1 then
          if sdMOSI = '1' then sh(46) := '1'; cnt := 2; else cnt := 1; end if;
        else
          sh(47-cnt) := sdMOSI; cnt := cnt + 1;
          if cnt = 48 then
            cnt := 0;
            cmd := to_integer(unsigned(sh(45 downto 40)));
            arg := unsigned(sh(39 downto 8));
            start_resp;
            if DBG then report "card: CMD" & integer'image(cmd) & " arg=" & integer'image(to_integer(arg(30 downto 0))); end if;
            if too_soon and cmd /= 13 then push_byte(16#04#); cmd := -1; end if;
            case cmd is
              when -1 => null;
              when 0 => push_byte(16#01#); init_ok := false; acmd := false; idle_polls := 0;
              when 8 => if V1 then push_byte(16#05#); else push_byte(16#01#); push_byte(0); push_byte(0); push_byte(1); push_byte(16#AA#); end if;
              when 55 => if init_ok then push_byte(0); else push_byte(1); end if; acmd := true;
              when 41 =>
                if acmd then
                  idle_polls := idle_polls + 1;
                  if idle_polls >= POLLS then init_ok := true; push_byte(0); else push_byte(1); end if;
                else push_byte(16#05#); end if;
                acmd := false;
              when 58 => push_byte(0); if V1 then push_byte(16#80#); else push_byte(16#C0#); end if; push_byte(16#FF#); push_byte(16#80#); push_byte(0);
              when 13 => push_byte(0); push_byte(r2); r2 := 0;
              when 9 =>
                push_byte(0);
                for i in 1 to 16 loop push('1'); end loop;
                push_byte(16#FE#);
                for i in 0 to 15 loop push_byte(hexval(CSD(2*i+1))*16 + hexval(CSD(2*i+2))); end loop;
                push_byte(16#12#); push_byte(16#34#);
              when 17 =>
                card_arg <= arg;
                if arg = x"0000FFFF" then push_byte(16#40#);   -- refused in R1
                elsif arg = x"0000FFFE" then                   -- accepted, then an error token
                  push_byte(0);
                  for i in 1 to 16 loop push('1'); end loop;
                  push_byte(16#08#); r2 := 16#80#;
                  deaf := qlen + 16;   -- not ready for a command until two bytes later
                else
                push_byte(0);
                for i in 1 to 16 loop push('1'); end loop;
                push_byte(16#FE#);
                for i in 0 to 511 loop
                  if have_wr and arg = wr_arg then
                    push_byte(wr_store(i));
                  elsif V1 then
                    push_byte((i + to_integer(arg(16 downto 9))*3) mod 256);
                  else
                    push_byte((i + to_integer(arg(7 downto 0))*3) mod 256);
                  end if;
                end loop;
                push_byte(16#FF#); push_byte(16#FF#);
                end if;
              when 24 =>
                if arg = x"0000FFFF" then push_byte(16#40#);
                else
                push_byte(0);
                lba_addr := arg;
                mode := 1; wcnt := 0;
                end if;
              when others => push_byte(16#04#);
            end case;
            if cmd /= 55 then acmd := (cmd = 55); end if;
          end if;
        end if;
      elsif mode = 1 then   -- wait for start token (first 0 bit)
        if sdMOSI = '0' then mode := 2; wk := 0; end if;   -- hunting FE: last bit
      elsif mode = 2 then
        wk := wk + 1;
        if wk <= 4096 then
          wdata := wdata(6 downto 0) & sdMOSI;
          if wk mod 8 = 0 then wr_store(wk/8 - 1) := to_integer(unsigned(wdata)); end if;
        end if;
        if wk = 4096 + 16 then
          if wr_resp mod 32 = 5 and wr_fault = 0 then stored <= stored + 1; end if;
          wr_arg := lba_addr; have_wr := true;
          if wr_fault /= 0 then r2 := wr_fault; end if;
          -- data response then busy
          qlen := 0; qpos := 0;
          push_byte(wr_resp);
          for i in 1 to BUSY_LATE loop push('1'); end loop;
          for i in 1 to 2000 loop push('0'); end loop;
          if wr_resp mod 32 /= 5 or wr_fault /= 0 then deaf := qlen + 40; end if;
          mode := 0; cnt := 0;
          if DBG then report "card: write data received"; end if;
        end if;
      end if;
    elsif falling_edge(sdSCLK) then
      if HOLD_MISO_HIGH then sdMISO <= transport '1' after MISO_NS * 1 ns;
      elsif wr_stuck and have_wr and wr_arg = x"0000000B" and qlen > 1000 and qlen < 3000 and qpos > 100 then sdMISO <= transport '0' after MISO_NS * 1 ns;
      elsif qpos < qlen then sdMISO <= transport q(qpos) after MISO_NS * 1 ns; qpos := qpos + 1;
      else sdMISO <= transport '1' after MISO_NS * 1 ns; end if;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- host
  ---------------------------------------------------------------------------
  meas: process(sdSCLK)
    variable last : time := 0 ns; variable n : integer := 0;
  begin
    if rising_edge(sdSCLK) then
      if n < 3 or n = 150 then report "sclk period " & time'image(now-last) & " (edge " & integer'image(n) & ")"; end if;
      n := n + 1; last := now;
    end if;
  end process;

  host: process
    variable s : std_logic_vector(7 downto 0);
    variable d : std_logic_vector(7 downto 0);
    variable t : integer;
    procedure wr(r : integer; v : integer) is
    begin
      regAddr <= std_logic_vector(to_unsigned(r,3));
      dataIn  <= std_logic_vector(to_unsigned(v,8));
      wait for 100 ns; n_wr <= '0'; wait for 200 ns; n_wr <= '1'; wait for 100 ns;
    end;
    procedure rd(r : integer; v : out std_logic_vector(7 downto 0)) is
    begin
      regAddr <= std_logic_vector(to_unsigned(r,3));
      wait for 100 ns; n_rd <= '0'; wait for 150 ns;
      v := dataOut;
      wait for 50 ns; n_rd <= '1'; wait for 100 ns;
    end;
    procedure wait_status(mask : std_logic_vector(7 downto 0); val : std_logic_vector(7 downto 0);
                          limit_us : integer; ok : out boolean) is
      variable st : std_logic_vector(7 downto 0);
      variable n : integer := 0;
    begin
      ok := false;
      while n < limit_us*3 loop
        rd(1, st);
        if (st and mask) = val then ok := true; return; end if;
        n := n + 1;
      end loop;
    end;
    variable ok : boolean;
    variable b : std_logic_vector(7 downto 0);
    variable mism : integer;
    variable vi : integer := 0;
    variable tp : time;
    procedure check_capacity is
      variable v : unsigned(31 downto 0);
    begin
      wr(1, 2);
      for i in 0 to 3 loop
        wait_status(x"E0", x"E0", 1000, ok);
        assert ok report "capacity byte timeout" severity failure;
        rd(0, b); v(8*i+7 downto 8*i) := unsigned(b);
      end loop;
      wait_status(x"FF", x"80", 1000, ok);
      assert ok report "capacity: not idle afterwards" severity failure;
      assert v = to_unsigned(CAPACITY, 32) report "capacity mismatch: got " & to_hstring(v) severity failure;
    end;
    -- write a block and check the final status, and the number stored
    procedure try_write(what : string; resp, fault : integer; good : boolean) is
      variable n : integer;
    begin
      n := stored; wr_resp <= resp; wr_fault <= fault;
      wr(1, 1);
      for i in 0 to 511 loop
        wait_status(x"E4", x"A0", 5000, ok);
        assert ok report what & ": write byte timeout" severity failure;
        wr(0, i mod 256);
      end loop;
      wait_status(x"F0", x"80", 5000, ok);
      rd(1, s);
      if good then
        assert ok and s = x"80" and stored = n + 1 report what & ": status should be 80h" severity failure;
      else
        assert ok and s = x"84" and stored = n report what & ": status should be 84h" severity failure;
        check_capacity;
      end if;
      wr_resp <= 16#E5#; wr_fault <= 0;
    end;
    procedure recover(what : string) is
    begin
      wait_status(x"FF", x"94", 3000, ok);
      assert ok report what & ": status should be 94h" severity failure;
      gone <= false; wr_stuck <= false;
      wait_status(x"FF", x"84", 200000, ok);
      assert ok report what & ": card should be picked up again (84h)" severity failure;
      check_capacity;
    end;
  begin
    wait for 200 ns;
    n_reset <= '1';
    report "reset released";
    rd(1, s); report "status after reset: " & integer'image(to_integer(unsigned(s)));
    if PROBE_US > 0 then
      wait for PROBE_US * 1 us;
      rd(1,s); report "probe: status=" & integer'image(to_integer(unsigned(s)));
      rd(5,s); report "probe: reg5 state=" & integer'image(to_integer(unsigned(s)));
      rd(6,s); report "probe: reg6 step=" & integer'image(to_integer(unsigned(s)));
      rd(7,s); report "probe: reg7 pins=0x" & to_hstring(s);
    end if;
    if EXPECT_NOCARD then
      rd(1, s);
      assert s = x"90" report "no card: status should stay 90h" severity failure;
      rd(5, s); assert s = x"10" report "no card: reg5 should be 10h (receive_byte_wait)" severity failure;
      rd(6, s); assert s = x"03" report "no card: reg6 should be 03h (waiting for CMD0 response)" severity failure;
      rd(7, s); assert unsigned(s(2 downto 0)) >= 1 report "no card: retries should be >= 1" severity failure;
      assert s(3) = '0' report "sdCD input" severity failure;
      report "PASS: tb_sd_controller (no card: stays in init, retries, reports where)";
      done <= true; wait;
    end if;
    wait_status(x"F0", x"80", 1000000, ok);
    if not ok then
      rd(1, s);
      report "INIT NEVER COMPLETED, status=" & integer'image(to_integer(unsigned(s))) severity failure;
    end if;
    report "init done at " & time'image(now);
    rd(5,s); report "reg5 state=" & integer'image(to_integer(unsigned(s)));
    rd(6,s); report "reg6 step=" & integer'image(to_integer(unsigned(s)));
    rd(7,s); report "reg7 pins=0x" & to_hstring(s);
    check_capacity;
    -- read block 5
    wr(2, 5); wr(3, 0); wr(4, 0); wr(1, 0);
    -- the SPI clock after init is 50 MHz / (2 * HS_DIV)
    wait until rising_edge(sdSCLK); tp := now;
    wait until rising_edge(sdSCLK);
    report "data phase sclk period " & time'image(now - tp);
    assert now - tp = HS_DIV * 40 ns report "wrong SPI clock period after init" severity failure;
    mism := 0;
    if V1 then vi := 1; end if;
    for i in 0 to 511 loop
      wait_status(x"E0", x"E0", 1000, ok);
      if not ok then report "read byte timeout at " & integer'image(i) severity failure; end if;
      rd(0, b);
      if to_integer(unsigned(b)) /= (i + 15) mod 256 then mism := mism + 1;
        if mism < 5 then report "mismatch at " & integer'image(i) & " got " & integer'image(to_integer(unsigned(b))); end if;
      end if;
    end loop;
    wait_status(x"F0", x"80", 1000, ok);
    report "read block done ok=" & boolean'image(ok) & " mismatches=" & integer'image(mism);
    -- write block 7
    wr(2, 7); wr(3, 0); wr(4, 0); wr(1, 1);
    for i in 0 to 511 loop
      wait_status(x"E0", x"A0", 5000, ok);
      if not ok then report "write byte timeout at " & integer'image(i) severity failure; end if;
      wr(0, i mod 256);
    end loop;
    wait_status(x"F0", x"80", 5000, ok);
    report "write block done ok=" & boolean'image(ok);
    rd(1, s); assert s = x"80" report "write: status should be 80h" severity failure;
    assert ok report "write did not return to idle" severity failure;
    -- read the written block back
    wr(2, 7); wr(3, 0); wr(4, 0); wr(1, 0);
    mism := 0;
    for i in 0 to 511 loop
      wait_status(x"E0", x"E0", 1000, ok);
      if not ok then report "readback byte timeout at " & integer'image(i) severity failure; end if;
      rd(0, b);
      if to_integer(unsigned(b)) /= i mod 256 then mism := mism + 1; end if;
    end loop;
    wait_status(x"F0", x"80", 1000, ok);
    assert ok report "readback did not return to idle" severity failure;
    assert mism = 0 report "write/readback mismatch" severity failure;
    assert mism = 0 report "read data mismatch" severity failure;
    -- LBA3 (register 5): the top byte of an SDHC block number; SDSC ignores it
    wr(5, 2); wr(2, 9); wr(3, 0); wr(4, 0); wr(1, 0);
    for i in 0 to 511 loop
      wait_status(x"E0", x"E0", 1000, ok);
      if not ok then report "LBA3 read byte timeout at " & integer'image(i) severity failure; end if;
      rd(0, b);
    end loop;
    wait_status(x"F0", x"80", 1000, ok);
    if V1 then
      assert card_arg = to_unsigned(9 * 512, 32) report "SDSC address with LBA3 written" severity failure;
    else
      assert card_arg = x"02000009" report "SDHC address with LBA3" severity failure;
    end if;
    check_capacity;
    if STALL then
      wr(5, 0); wr(2, 255); wr(3, 255); wr(4, 0);
      for c in 0 to 1 loop
        wr(1, c);
        wait_status(x"FF", x"84", 2000, ok);
        assert ok report "rejected command: status should be 84h" severity failure;
        check_capacity;                 -- works, and clears the flag
      end loop;
      wr(2, 254); wr(1, 0);
      wait_status(x"FF", x"84", 2000, ok);
      assert ok report "error token: status should be 84h" severity failure;
      check_capacity;
      -- the error token has left an error in the card status: not this write's
      wr(2, 9); wr(3, 0);
      try_write("write after a failed read", 16#E5#, 0, true);
      try_write("CRC error", 16#EB#, 0, false);
      try_write("write error", 16#ED#, 0, false);
      try_write("programming error", 16#E5#, 16#04#, false);
      try_write("write protected", 16#E5#, 16#20#, false);
      try_write("undefined bits 0, accepted", 16#05#, 0, true);
      try_write("undefined bits 0, write error", 16#0D#, 0, false);
      try_write("write after failed ones", 16#E5#, 0, true);
      wr_stuck <= true;
      wr(2, 11); wr(3, 0); wr(1, 1);
      for i in 0 to 511 loop
        wait_status(x"E0", x"A0", 5000, ok);
        wr(0, 0);
      end loop;
      recover("write never finished");
      gone <= true; wr(1, 2);
      recover("card removed");
    end if;
    report "PASS: tb_sd_controller";
    done <= true;
    wait;
  end process;
end architecture;
