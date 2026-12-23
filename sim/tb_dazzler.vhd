-- tb_dazzler.vhd -- GHDL smoke bench for Components/DAZZLER/dazzler.vhd (R48).
-- Lane: sim/run_dazzler.sh (make -C sim dazzler).
-- Colour expectations per doc/DAZZLER.md §10: nybble bits D0=R D1=G D2=B D3=I,
-- guns off $00 / low $55 / high $FF.  Geometry: normal-res 64-cell page in a
-- 2K buffer, cells 8x8 px in the 512-px box, one pixel per clock, on a raster
-- like that of Components/VT220/vt_timing.vhd.
library ieee;
  use ieee.std_logic_1164.all;
  use ieee.numeric_std.all;

entity tb_dazzler is end entity;

architecture sim of tb_dazzler is
  signal clk        : std_logic := '0';
  signal n_reset    : std_logic := '0';
  signal addr       : std_logic_vector(7 downto 0) := (others => '0');
  signal wdata      : std_logic_vector(7 downto 0) := (others => '0');
  signal n_wr       : std_logic := '1';
  signal rdata      : std_logic_vector(7 downto 0);
  signal mem_wr     : std_logic := '0';
  signal mem_addr   : std_logic_vector(15 downto 0) := (others => '0');
  signal mem_wdata  : std_logic_vector(7 downto 0) := (others => '0');
  signal show       : std_logic;
  signal rr, gg, bb : std_logic_vector(7 downto 0);
  signal hpos       : unsigned(10 downto 0) := (others => '0');
  signal vpos       : unsigned(9 downto 0) := (others => '0');
  signal title      : std_logic := '0';
  signal short      : boolean := true;
  constant T : time := 20 ns;
begin
  -- the raster of vt_timing; while `short` is set, lines 26 to 659 are left out
  raster : process (clk)
  begin
    if rising_edge(clk) then
      hpos <= hpos + 1;
      if hpos = 1249 then
        hpos <= (others => '0');
        vpos <= vpos + 1;
        if vpos = 666 then vpos <= (others => '0');
        elsif vpos = 25 and short then vpos <= to_unsigned(660, 10);
        end if;
      end if;
    end if;
  end process;

  uut : entity work.dazzler(rtl)
    port map (clk, hpos, vpos, n_reset, addr, wdata, n_wr, rdata,
              mem_wr, mem_addr, mem_wdata, show, rr, gg, bb, title);

  clk <= not clk after T/2;

  stim : process
    procedure outp(a, d : std_logic_vector(7 downto 0)) is
    begin
      addr <= a; wdata <= d; n_wr <= '0';
      wait for 100 ns; n_wr <= '1'; wait for 20 ns;
    end procedure;
    procedure mw(a : std_logic_vector(15 downto 0); d : std_logic_vector(7 downto 0)) is
    begin
      mem_addr <= a; mem_wdata <= d; mem_wr <= '1';
      wait for 100 ns; mem_wr <= '0'; wait for 20 ns;
    end procedure;
    procedure wait_px(n : natural) is   -- n picture pixels = n clks
    begin
      for i in 0 to n-1 loop wait until rising_edge(clk); end loop;
    end procedure;
    impure function magenta return boolean is
    begin return rr = x"55" and gg = x"00" and bb = x"55"; end function;
    impure function redok return boolean is
    begin return rr = x"55" and gg = x"00" and bb = x"00"; end function;
    impure function blk return boolean is
    begin return rr = x"00" and gg = x"00" and bb = x"00"; end function;
    impure function white return boolean is
    begin return rr = x"FF" and gg = x"FF" and bb = x"FF"; end function;
    impure function cyanb return boolean is
    begin return rr = x"00" and gg = x"FF" and bb = x"FF"; end function;
    procedure chk(c : boolean; msg : string) is
    begin
        assert c report msg severity error;
    end procedure;
    variable ok         : boolean;
    variable gap        : integer;
    variable pm         : boolean;
  begin
    n_reset <= '0'; wait for 200 ns; n_reset <= '1'; wait for 40 ns;

    -- enable, base $0200; normal resolution, colour, 2K buffer
    outp(x"0E", x"81");
    outp(x"0F", x"30");
    chk(show = '1', "show not asserted after enable");

    -- TL quadrant row 0: byte0 $15 -> cell0 low nibble 5 (R+B) dark
    -- magenta, cell1 high nibble 1 (R) dark red; byte1 $F0 -> cell2 black,
    -- cell3 white.
    mw(x"0200", x"15");
    mw(x"0201", x"F0");
    -- TR quadrant (offset 512) row 0 byte $0E -> cell32 low nibble E
    -- (G+B+I) bright cyan, cell33 high nibble 0 black.
    mw(x"0400", x"0E");
    -- offset 16 = byte row 1, col 0: cell(0,1) black, cell(1,1) bright
    -- cyan -- regression for the vertical cell scan (cellY must advance
    -- once every cpx lines; a horizontal-only probe cannot see this).
    mw(x"0210", x"E0");
    -- beyond the 2K window (offset 2560): must NOT alias onto offset 512
    -- (0x2F low nibble F would make cell32 white instead of cyan)
    mw(x"0C00", x"2F");

    -- The box's first non-black pixel is cell(0,0): dark magenta at px 0
    ok := false;
    while now < 40 ms loop
      wait until rising_edge(clk);
      if magenta then ok := true; exit; end if;
    end loop;
    chk(ok, "cell(0,0) dark magenta never appeared");

    -- the box starts at pixel 224 of line 14; the colours are 9 clocks late
    chk(hpos = 224 + 9 and vpos = 14, "box starts at " & integer'image(to_integer(hpos))
        & "," & integer'image(to_integer(vpos)));

    -- cells are 8 px wide: magenta persists to px7, dark red from px8,
    -- black px16 (cell2), white px24 (cell3)
    wait_px(7);
    chk(magenta, "dark magenta did not persist across cell(0,0)");
    wait_px(1);
    chk(redok,  "cell(1,0) not dark red");
    wait_px(8);
    chk(blk,    "cell(2,0) not black");
    wait_px(8);
    chk(white,  "cell(3,0) not white");

    -- TR cell (32,0): px256, i.e. 232 px after cell(3,0) at px24
    wait_px(232);
    chk(cyanb,  "TR cell(32,0) not bright cyan");
    wait_px(3);
    chk(cyanb,  "TR cell did not persist");

    -- writes while disabled must not capture: disable, scribble at the
    -- window start, re-enable; next frame's cell(0,0) must STILL be dark
    -- magenta (byte still $15, not the scribbled $F0)
    outp(x"0E", x"00");
    chk(show = '0', "show still high after disable");
    mw(x"0200", x"F0");
    outp(x"0E", x"81");
    ok := false;
    while now < 80 ms loop
      wait until rising_edge(clk);
      if magenta then ok := true; exit; end if;
    end loop;
    chk(ok, "disabled-window write leaked / cell lost");

    -- wrap sanity: byte just below base ($01FF, offset 0xFFFF) must not
    -- capture anywhere; cell(63,0) (px 504, TR-column 31 -> fb offset 543,
    -- never written) stays black
    outp(x"0E", x"00"); mw(x"01FF", x"FF"); outp(x"0E", x"81");
    ok := false;
    while now < 120 ms loop
      wait until rising_edge(clk);
      if magenta then ok := true; exit; end if;
    end loop;
    chk(ok, "no magenta after re-enable (wrap test prep lost)");
    wait_px(504);
    chk(blk, "out-of-window write appeared at cell(63,0)");

    -- Vertical cell-scan regression: byte $0210 (byte row 1 = cell row 1,
    -- 8 lines) places bright cyan at cell(1,1).  Lock onto the dark-magenta
    -- pixel at cell(0,0) -- which only exists on cell-row-0 lines -- skip
    -- exactly one cell row (8 lines x 1250 clk), and expect cyan at cell
    -- x-pixel 8 on the first line of cell row 1.  If cellY were frozen at 0
    -- (in_box gating bug), this line would replay row 0 and pixel 8 would
    -- still be dark red, so the cyan check fails.
    ok := false;
    for i in 0 to 900000 loop          -- > one full frame
      wait until rising_edge(clk);
      if magenta then ok := true; exit; end if;
    end loop;
    chk(ok, "no cell-row-0 line start for vertical test");
    for i in 0 to 8*1250-1 loop wait until rising_edge(clk); end loop;
    wait_px(8);
    chk(cyanb, "cell(1,1) bright cyan absent -- vertical cell scan broken");
    wait_px(6);
    chk(cyanb, "cell(1,1) cyan did not persist across the cell");
    wait_px(2);
    chk(blk, "cell(2,1) not black after cell(1,1)");

    -- Status over one frame: bit 6 is low outside the box's lines 14..525, i.e.
    -- for 155 lines of 25 us; bit 7 is the parity of the cell row, held after it.
    -- And nothing is drawn outside the box.
    short <= false;
    wait until rising_edge(clk) and vpos = 660 and hpos = 0;
    gap := 0; ok := true; pm := true;
    for i in 1 to 667*1250 loop
      wait until rising_edge(clk);
      if rdata(6) = '0' then gap := gap + 1; end if;
      if (rdata(6) = '1') /= (vpos >= 14 and vpos <= 525) then ok := false; end if;
      if vpos >= 14 and vpos <= 525 and hpos = 800
         and (rdata(7) = '1') /= (((to_integer(vpos) - 14) / 8) mod 2 = 0) then ok := false; end if;
      if not blk and (vpos < 14 or vpos > 525 or hpos < 224 + 9 or hpos >= 736 + 9) then pm := false; end if;
    end loop;
    short <= true;
    chk(gap = 155*1250, "end of frame lasts " & integer'image(gap) & " clocks, not 193750");
    chk(ok, "IN $0E bits 6 and 7 do not follow the picture");
    chk(pm, "drawn outside the box");

    -- status bits: low six always 1
    chk(rdata(5 downto 0) = "111111", "IN $0E low bits");

    -- the other cell sizes: x4 resolution, 2K buffer: 128 cells of 4 px, white.
    -- Byte 0 = 01 lights the first cell only
    outp(x"0E", x"81"); outp(x"0F", x"7F");
    mw(x"0200", x"01"); mw(x"0201", x"00");
    wait until rising_edge(clk) and vpos = 14 and hpos = 224 + 9;
    chk(white, "128 cells: first pixel");
    wait_px(3); chk(white, "128 cells: fourth pixel");
    wait_px(1); chk(blk, "128 cells: fifth pixel");
    outp(x"0F", x"5F");                     -- 512 bytes: 64 cells of 8 px
    wait until rising_edge(clk) and vpos = 14 and hpos = 224 + 9;
    wait_px(7); chk(white, "64 cells: eighth pixel");
    wait_px(1); chk(blk, "64 cells: ninth pixel");
    outp(x"0F", x"10");                     -- normal, 512 bytes: 32 cells of 16 px
    wait until rising_edge(clk) and vpos = 14 and hpos = 224 + 9;
    wait_px(15); chk(redok, "32 cells: 16th pixel");
    wait_px(1);  chk(blk, "32 cells: 17th pixel");

    -- below the title line the box takes lines 24..535
    title <= '1';
    short <= false;
    wait until rising_edge(clk) and vpos = 665 and hpos = 0;
    gap := 0; ok := true; pm := true;
    for i in 1 to 667*1250 loop
      wait until rising_edge(clk);
      if rdata(6) = '0' then gap := gap + 1; end if;
      if (rdata(6) = '1') /= (vpos >= 24 and vpos <= 535) then ok := false; end if;
      if not blk and (vpos < 24 or vpos > 535) then pm := false; end if;
      if vpos = 24 and hpos = 224 + 9 and not redok then pm := false; end if;
    end loop;
    chk(gap = 155*1250, "title line: end of frame lasts " & integer'image(gap) & " clocks");
    chk(ok, "title line: IN $0E bit 6 does not follow the picture");
    chk(pm, "title line: the box is not at lines 24 to 535");

    report "PASS: tb_dazzler";
    wait;
  end process;
end architecture;
