-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- bitmap.vhd -- the bitmap graphics page: 320 pixels a row, 8 bits each, kept in the
-- 64 KB on-chip RAM and read through that RAM's port B (doc/GRAPHICS_DESIGN.md).
--
-- Registers ("reg", ports DCh to DFh):
--   0  R/W  7: show the picture, 0: size.  Bits 6:1 read 0
--   1  R    7: 1 while no line of the picture is being drawn.  Bits 6:0 read 0
--   2  R/W  the row of memory shown first, 0 to 203; larger values are ignored
--   3       reserved, reads 0
-- Size 0 is 320x200 at twice the size, in the middle of the picture; size 1 is 320x180
-- at three times the size, all of it.  A frame shows what the registers held at the
-- beginning of raster line 590; vt_display chooses the page at the same moment.
--
-- Memory: 51 rows of 320 bytes in each 16 KB, the last 64 bytes of which are not used,
-- so 204 rows.  Row 203 is followed by row 0.
--
-- hpos and vpos are the raster position (vt_timing).  The colors follow it by 9
-- clocks, like those of every other source:
--   6 v_addr   7 or 8 v_q   9 r, g, b
-- The TMS9918A uses the same port of the RAM.  v_own is low when v_q is not this page's
-- byte, because the other device had the port one clock ago; never twice in succession.
-- An address stays for 2 or 3 clocks, so one of the first two brings the byte.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity bitmap is
    port (
        clk     : in  std_logic;
        n_reset : in  std_logic;
        hpos    : in  unsigned(10 downto 0);
        vpos    : in  unsigned(9 downto 0);
        -- Z-80; n_wr is low for several clocks and qualified by the address decode
        reg     : in  std_logic_vector(1 downto 0);
        n_wr    : in  std_logic;
        wdata   : in  std_logic_vector(7 downto 0);
        rdata   : out std_logic_vector(7 downto 0);
        -- the RAM: v_q follows v_addr by one clock
        v_addr  : out std_logic_vector(15 downto 0);
        v_q     : in  std_logic_vector(7 downto 0);
        v_own   : in  std_logic := '1';
        -- to vt_display
        show    : out std_logic;
        full    : out std_logic;                -- size 1: there is no room for a title line
        r, g, b : out std_logic_vector(7 downto 0)
    );
end entity bitmap;

architecture rtl of bitmap is
    constant ROWS_MEM  : natural := 204;
    constant PAGE_ROWS : natural := 51;
    constant COLS      : natural := 320;

    -- registers
    signal en       : std_logic := '0';
    signal size_r   : std_logic := '0';
    signal first_r  : unsigned(7 downto 0) := (others => '0');

    -- this frame
    signal size     : std_logic := '0';
    signal first    : unsigned(7 downto 0) := (others => '0');

    -- the row being drawn
    signal page     : unsigned(1 downto 0) := (others => '0');          -- of the first row
    signal in_page  : unsigned(5 downto 0) := (others => '0');          -- 0 to 50
    signal row_addr : unsigned(15 downto 0) := (others => '0');
    signal line     : natural range 0 to 2 := 0;    -- raster line within the row
    signal live     : std_logic := '0';             -- this raster line has picture

    -- along the raster line
    signal run      : std_logic := '0';
    signal px       : natural range 0 to 2 := 0;
    signal col      : natural range 0 to COLS-1 := 0;
    signal addr     : unsigned(15 downto 0) := (others => '0');
    signal run_q, run_q2     : std_logic := '0';
    signal start_q, start_q2 : std_logic := '0';                -- the first clock of a pixel
    signal held     : std_logic_vector(7 downto 0) := (others => '0');
begin
    show   <= en;
    full   <= size_r;
    v_addr <= std_logic_vector(addr);

    with reg select rdata <=
        en & "000000" & size_r      when "00",
        not live & "0000000"        when "01",
        std_logic_vector(first_r)   when "10",
        x"00"                       when others;

    process (clk)
    begin
        if rising_edge(clk) then
            if n_reset = '0' then
                en      <= '0';
                size_r  <= '0';
                first_r <= (others => '0');
            elsif n_wr = '0' then
                if reg = "00" then
                    en     <= wdata(7);
                    size_r <= wdata(0);
                elsif reg = "10" and unsigned(wdata) < ROWS_MEM then
                    first_r <= unsigned(wdata);
                end if;
            end if;
        end if;
    end process;

    process (clk)
        variable last : natural range 1 to 2;           -- raster lines, or clocks, less 1
        variable x0   : natural range 0 to 160;
        variable p    : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clk) then
            if size = '1' then last := 2; x0 := 0; else last := 1; x0 := 160; end if;

            -- ---- between frames ---------------------------------------------------
            if hpos = 0 then
                case to_integer(vpos) is
                    when 590 =>
                        size  <= size_r;
                        first <= first_r;
                    when 591 =>
                        page    <= "00";
                        in_page <= first(5 downto 0);
                        for i in 1 to 3 loop
                            if first >= i * PAGE_ROWS then
                                page    <= to_unsigned(i, 2);
                                in_page <= resize(first - i * PAGE_ROWS, 6);
                            end if;
                        end loop;
                    when 592 =>                         -- page * 16384 + in_page * 320
                        row_addr <= (page & in_page & x"00") + ("0000" & in_page & "000000");
                        line     <= 0;
                    when others => null;
                end case;
            end if;

            -- ---- after the last pixel of a line: the next one ----------------------
            if hpos = 1100 then
                if live = '1' then
                    if line /= last then
                        line <= line + 1;
                    else
                        line <= 0;
                        if in_page = PAGE_ROWS - 1 then
                            in_page  <= (others => '0');
                            row_addr <= row_addr + COLS + 64;       -- to the next 16 KB
                        else
                            in_page  <= in_page + 1;
                            row_addr <= row_addr + COLS;
                        end if;
                    end if;
                end if;
                if size = '1' then
                    if    vpos = 666 then live <= '1';
                    elsif vpos = 539 then live <= '0'; end if;
                else
                    if    vpos = 69  then live <= '1';
                    elsif vpos = 469 then live <= '0'; end if;
                end if;
            end if;

            -- ---- 6: along the line --------------------------------------------------
            if hpos = x0 + 5 then
                run  <= live;
                addr <= row_addr;
                px   <= 0;
                col  <= 0;
            elsif run = '1' then
                if px /= last then
                    px <= px + 1;
                else
                    px <= 0;
                    if col = COLS - 1 then
                        run <= '0';
                    else
                        col  <= col + 1;
                        addr <= addr + 1;
                    end if;
                end if;
            end if;
            run_q    <= run;                            -- 7
            run_q2   <= run_q;                          -- 8
            start_q  <= '0';
            if px = 0 then start_q <= '1'; end if;
            start_q2 <= start_q;
            p := held;
            if v_own = '1' then p := v_q; end if;
            held <= p;

            -- ---- 9: RRRGGGBB ----------------------------------------------------------
            if run_q2 = '1' then
                if start_q2 = '1' then
                    r <= p(7 downto 5) & p(7 downto 5) & p(7 downto 6);
                    g <= p(4 downto 2) & p(4 downto 2) & p(4 downto 3);
                    b <= p(1 downto 0) & p(1 downto 0) & p(1 downto 0) & p(1 downto 0);
                end if;
            else
                r <= x"00"; g <= x"00"; b <= x"00";
            end if;
        end if;
    end process;
end architecture rtl;
