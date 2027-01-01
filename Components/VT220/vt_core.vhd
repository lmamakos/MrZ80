-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- vt_core.vhd -- a VT220-class terminal without its picture: parser, executor,
-- screen memory, replies and key encoding.  Specification:
-- doc/TERMINAL_DESIGN.md (section numbers below refer to it).
--
--   * tx_*   bytes from the host; one moves when tx_valid and tx_ready are high
--   * rx_*   bytes to the host: keys and replies.  rx_take consumes rx_data;
--            rx_flush empties the buffer
--   * k_*    key events from vt_keys
--   * r_*    the renderer's access to the screen: r_cell is the cell at r_addr
--            one clock after r_req; r_base is the address of the first cell of
--            logical row r_row, two clocks after r_row, and r_size its size:
--            0 normal, 1 double width, 2 / 3 top / bottom half of double height
--   * d_*    what the renderer needs to know besides the cells
--
-- The cells are in the board's DDR3 memory (vt_text.vhd, doc/TERMINAL_DDR3_DESIGN.md), which the
-- m_* ports lead to, or with ON_CHIP in block RAM here, for 80 columns only.
--
-- Cell, 40 bits (12.2): 9:0 glyph, 17:10 foreground, 25:18 background, 26 / 27
-- default foreground / background, 28 bold, 29 dim, 30 italic, 31 underline,
-- 32 double underline, 33 blink, 34 reverse, 35 conceal, 36 strikethrough,
-- 37 protected.
--
-- A row of the screen is found through the row map (rmap), so scrolling moves
-- map entries and not cells.  A map entry also holds the row's size.
--
-- Scrollback (17): a line that leaves the top of the main page goes into the ring
-- ring, again as a map entry; the row of cells that the ring's oldest entry had becomes
-- the new line.  Shift with Page Up, Page Down and the cursor keys moves the view; Ctrl and
-- Shift with Page Up and Page Down, to the oldest line and back to the live screen.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.vt_font_pkg.all;

entity vt_core is
    generic (
        COLS_MAX   : natural := 132;
        ROWS_MAX   : natural := 27;
        PAGES      : natural := 2;
        FIXED_SIZE : boolean := false;    -- 80x25, whatever the host asks for, and
                                          -- no character sets or UTF-8
        ON_CHIP    : boolean := false;    -- the cells are in block RAM; FIXED_SIZE only
        HIST       : natural := 458       -- lines of scrollback; ON_CHIP up to 48
    );
    port (
        clk       : in  std_logic;
        n_reset   : in  std_logic;
        -- OSD settings (11)
        cfg_wide  : in  std_logic;                      -- 132 columns
        cfg_rows  : in  std_logic_vector(1 downto 0);   -- 0: 25, 1: 24, 2: 27
        cfg_vt220 : in  std_logic;                      -- profile
        cfg_bsdel : in  std_logic;                      -- Backspace sends 7F
        cfg_title : in  std_logic := '0';               -- title line shown (16): 26 rows, not 27
        -- host
        tx_valid  : in  std_logic;
        tx_data   : in  std_logic_vector(7 downto 0);
        tx_ready  : out std_logic;
        rx_valid  : out std_logic;
        rx_data   : out std_logic_vector(7 downto 0);
        rx_take   : in  std_logic;
        rx_flush  : in  std_logic;
        -- keyboard (vt_keys)
        k_valid   : in  std_logic;
        k_kind    : in  std_logic_vector(2 downto 0);
        k_code    : in  std_logic_vector(7 downto 0);
        k_shift   : in  std_logic;
        k_alt     : in  std_logic;
        k_ctrl    : in  std_logic;
        k_num     : in  std_logic;
        k_repeat  : in  std_logic;
        bell      : out std_logic;
        -- renderer
        r_req     : in  std_logic;
        r_addr    : in  unsigned(12 downto 0);
        r_cell    : out std_logic_vector(39 downto 0);
        r_row     : in  unsigned(4 downto 0);
        r_base    : out unsigned(12 downto 0);
        r_size    : out std_logic_vector(1 downto 0);
        d_wide    : out std_logic;
        d_rows    : out unsigned(4 downto 0);
        d_cx      : out unsigned(7 downto 0);
        d_cy      : out unsigned(4 downto 0);
        d_cursor  : out std_logic;                      -- cursor visible
        d_blink   : out std_logic;                      -- cursor blinks
        d_shape   : out std_logic_vector(1 downto 0);   -- 0 underline, 1 block, 2 bar
        d_reverse : out std_logic;                      -- DECSCNM
        d_view    : out unsigned(8 downto 0);           -- scrolled back by so many lines
        d_dead    : out std_logic;                      -- the cells' memory does not answer
        late      : out std_logic;                      -- a cell came too late for the renderer
        -- titles, to vt_title (which describes the format)
        title     : out std_logic_vector(17 downto 0);
        -- the Tektronix 4014 (Components/TEK4014)
        tek_ok    : in  std_logic := '0';               -- it can be entered
        tek_enter : out std_logic;                      -- CSI ? 38 h.  The next byte is its own
        tek_used  : in  std_logic := '0';               -- since the last reset
        tek_shown : in  std_logic := '0';               -- in this terminal's place
        tek_home  : out std_logic;                      -- keys: show the other picture, ...
        tek_page  : out std_logic;                      -- ... erase the 4014's
        tek_req   : in  std_logic := '0';               -- a reply, the first byte in the low
        tek_reply : in  std_logic_vector(47 downto 0) := (others => '0');   -- bits; it stays
        tek_take  : out std_logic;                      -- until tek_take
        tek_short : in  std_logic := '0';               -- ... without its first byte
        tek_gin   : in  std_logic := '0';               -- the crosshair is shown.  A key is sent as
        tek_key   : out std_logic;                      -- the first byte of tek_reply, and tek_key
                                                        -- is high, if there is room for all of it
        tek_move  : out std_logic_vector(4 downto 0);   -- cursor keys then, see tek_gin.vhd
        tek_click : in  std_logic_vector(2 downto 0) := "000";  -- mouse buttons: as the keys l, m, r
        -- a reader and a writer of ddr3_port, unless ON_CHIP
        m_ready   : in  std_logic := '0';
        m_stuck   : in  std_logic := '0';
        m_rreq    : out std_logic;
        m_raddr   : out std_logic_vector(24 downto 0);
        m_rlen    : out std_logic_vector(7 downto 0);
        m_rtake   : in  std_logic := '0';
        m_valid   : in  std_logic := '0';
        m_last    : in  std_logic := '0';
        m_word    : in  std_logic_vector(7 downto 0) := (others => '0');
        m_rdata   : in  std_logic_vector(39 downto 0) := (others => '0');
        m_wreq    : out std_logic;
        m_waddr   : out std_logic_vector(24 downto 0);
        m_wdata   : out std_logic_vector(39 downto 0);
        m_wtake   : in  std_logic := '0'
    );
end entity vt_core;

architecture rtl of vt_core is
    -- key kinds (vt_keys)
    constant K_CHAR   : std_logic_vector(2 downto 0) := "000"; -- code = the byte
    constant K_ENTER  : std_logic_vector(2 downto 0) := "001";
    constant K_TAB    : std_logic_vector(2 downto 0) := "010";
    constant K_BS     : std_logic_vector(2 downto 0) := "011";
    constant K_CURSOR : std_logic_vector(2 downto 0) := "100"; -- code = final letter
    constant K_TILDE  : std_logic_vector(2 downto 0) := "101"; -- code = number
    constant K_PF     : std_logic_vector(2 downto 0) := "110"; -- code = final letter
    constant K_PAD    : std_logic_vector(2 downto 0) := "111"; -- code = character

    -- ---- memories ----------------------------------------------------------
    attribute ramstyle : string;
    constant SCREENS : natural := ROWS_MAX * PAGES;

    -- The place of a cell: row * 256 + column in DDR3, row * 80 + column on the chip
    subtype place_t is unsigned(16 downto 0);
    signal q       : std_logic_vector(39 downto 0);
    signal we      : std_logic := '0';
    signal waddr   : place_t := (others => '0');
    signal wdata   : std_logic_vector(39 downto 0) := (others => '0');
    signal c_room  : std_logic;                         -- cells can be written
    signal get     : std_logic;                         -- cells of row ebase are wanted,
    signal have    : std_logic;                         -- ... and can be read
    signal rd_ok   : std_logic;                         -- a cell can be read in this clock
    signal clean   : std_logic := '0';                  -- the pages have been cleared
    signal dead    : std_logic;

    -- page & logical row -> size, physical row (ROW_BITS)
    function row_bits_of(chip : boolean) return natural is
    begin if chip then return 7; else return 9; end if; end function;
    constant ROW_BITS : natural := row_bits_of(ON_CHIP);
    subtype entry_t is unsigned(ROW_BITS + 1 downto 0);
    type rmap_t is array (0 to 63) of entry_t;
    signal rmap    : rmap_t := (others => (others => '0'));
    signal er      : unsigned(4 downto 0) := (others => '0');  -- row the executor works on
    signal er_map  : entry_t;
    signal cy_map  : entry_t;
    signal ebase, cbase : place_t := (others => '0');
    signal l_row   : unsigned(4 downto 0);              -- row of the screen for the display
    signal l_map   : entry_t := (others => '0');        -- ... and its entry two clocks later
    signal r_map   : entry_t := (others => '0');

    -- The scrollback (ring): the HIST entries before h_next, the newest last, always own a
    -- row of cells each; the newest h_count of them hold a line.
    function hist_bits_of(chip : boolean) return natural is
    begin if chip then return 6; else return 9; end if; end function;
    constant HIST_BITS : natural := hist_bits_of(ON_CHIP);
    subtype hist_t is unsigned(HIST_BITS-1 downto 0);       -- an entry's place, or a number of them
    signal h_we    : std_logic := '0';
    signal h_waddr : hist_t := (others => '0');
    signal h_wdata : entry_t := (others => '0');
    signal h_next  : hist_t := (others => '0');
    signal h_count : hist_t := (others => '0');
    signal h_old   : entry_t := (others => '0');                -- the oldest entry,
    signal h_ok    : std_logic;                                 -- ... if this is high
    signal h_push  : std_logic := '0';                          -- this scroll saves lines
    signal view    : hist_t := (others => '0');                 -- lines scrolled back
    signal r_hist  : entry_t := (others => '0');                -- the entry of l_row
    signal r_inh   : std_logic := '0';                          -- l_row shows a line of it

    signal wide    : std_logic := '0';

    function row_base(e : entry_t) return place_t is
    begin
        if ON_CHIP then
            return resize(e(ROW_BITS-1 downto 0) * to_unsigned(80, 7), 17);
        end if;
        return resize(e(ROW_BITS-1 downto 0) & x"00", 17);
    end function;

    -- ---- terminal state ----------------------------------------------------
    subtype col_t is natural range 0 to COLS_MAX-1;
    subtype row_t is natural range 0 to ROWS_MAX-1;
    subtype attr_t is std_logic_vector(37 downto 10);
    -- default colours, nothing else
    constant ATTR_DEFAULT : attr_t := (26 => '1', 27 => '1', others => '0');

    signal last_c  : col_t := 79;           -- last column
    signal last_cy : col_t;                 -- the same for the cursor's row
    signal last_r  : row_t := 24;           -- last row
    signal page    : std_logic := '0';
    signal cx      : col_t := 0;
    signal cy      : row_t := 0;
    signal wrap    : std_logic := '0';      -- wrap pending
    signal top     : row_t := 0;
    signal bot     : row_t := 24;
    signal at      : attr_t := ATTR_DEFAULT;

    signal m_irm, m_lnm, m_ckm, m_rev, m_org, m_kpam, m_bkm : std_logic := '0';
    signal m_awm, m_arm, m_cblink, m_cshow, m_allow : std_logic := '1';
    signal shape   : std_logic_vector(1 downto 0) := "00";
    signal prof    : std_logic := '0';      -- 1 = VT220 profile
    signal eight   : std_logic := '0';      -- replies with 8-bit controls
    signal strip   : std_logic := '0';      -- VT100 level: 7-bit input
    signal tabs    : std_logic_vector(COLS_MAX-1 downto 0) := (others => '0');

    -- character sets (3.3): what G0 to G3 hold, G0 in the low bits
    constant SET_ASCII    : std_logic_vector(1 downto 0) := "00";
    constant SET_GRAPHICS : std_logic_vector(1 downto 0) := "01";
    constant SET_SUPPL    : std_logic_vector(1 downto 0) := "10";
    constant SET_UK       : std_logic_vector(1 downto 0) := "11";
    constant GSETS_DEFAULT : std_logic_vector(7 downto 0) := SET_SUPPL & SET_SUPPL & SET_ASCII & SET_ASCII;
    signal gsets  : std_logic_vector(7 downto 0) := GSETS_DEFAULT;
    signal gl     : unsigned(1 downto 0) := "00";
    signal gr     : unsigned(1 downto 0) := "10";
    signal ss     : unsigned(1 downto 0) := "00";  -- single shift to G2, G3; 0 = none

    type saved_t is record
        cx   : col_t;
        cy   : row_t;
        wrap : std_logic;
        org  : std_logic;
        at   : attr_t;
        sets : std_logic_vector(7 downto 0);
        gl   : unsigned(1 downto 0);
        gr   : unsigned(1 downto 0);
    end record;
    constant SAVED_DEFAULT : saved_t := (0, 0, '0', '0', ATTR_DEFAULT, GSETS_DEFAULT, "00", "10");
    type saved2_t is array (0 to 1) of saved_t;
    signal saved : saved2_t := (others => SAVED_DEFAULT);

    -- ---- parser ------------------------------------------------------------
    type parser_t is (P_GROUND, P_ESC, P_ESCINT, P_ENTRY, P_PARAM, P_INTER,
                      P_IGNORE, P_STRING);
    signal ps     : parser_t := P_GROUND;
    type params_t is array (0 to 15) of unsigned(13 downto 0);
    signal p      : params_t := (others => (others => '0'));
    signal pi     : natural range 0 to 16 := 0;     -- parameter being read; 16 = too many
    signal colon  : std_logic_vector(16 downto 0) := (others => '0');  -- follows a ':'
    signal priv   : std_logic_vector(7 downto 0) := x"00";  -- one of < = > ?
    signal inter  : std_logic_vector(7 downto 0) := x"00";  -- FF: more than one
    signal osc    : std_logic := '0';               -- string also ends at BEL
    signal strlen : unsigned(12 downto 0) := (others => '0');
    -- title strings (16.2)
    constant TITLE_MAX : natural := 60;
    constant TITLE_DZ  : natural := 1976;           -- OSC number of the Dazzler's title
    signal t_head  : std_logic := '0';              -- reading the OSC number
    signal t_num   : unsigned(13 downto 0) := (others => '0');
    signal t_act   : std_logic := '0';              -- reading a title
    signal t_esc   : std_logic := '0';              -- the title's ESC \ has begun
    signal t_page  : std_logic := '0';              -- 1 = the Dazzler's
    signal t_len   : unsigned(5 downto 0) := (others => '0');
    signal byte   : std_logic_vector(7 downto 0) := x"00";
    signal final  : std_logic_vector(7 downto 0) := x"00";
    signal glyph  : unsigned(9 downto 0) := to_unsigned(32, 10);

    -- ---- UTF-8 decoder -----------------------------------------------------
    constant GLYPH_ERROR : unsigned(9 downto 0) := to_unsigned(VT_GLYPH_ERROR, 10);
    signal utf8   : std_logic := '0';
    signal u_need : natural range 0 to 3 := 0;      -- bytes still to come
    signal u_lo, u_hi : unsigned(7 downto 0) := x"80";  -- limits of the next one
    signal u_cp   : unsigned(20 downto 0) := (others => '0');
    signal u_skip : std_logic := '0';               -- after an error: skip 80-BF
    signal u_c1   : std_logic := '0';               -- byte is a decoded C1 control
    -- table search: the last entry whose code point is not above u_cp
    signal lookup : vt_unicode_t := VT_UNICODE;
    attribute ramstyle of lookup : signal is "M10K";
    signal t_glyph : std_logic := '0';              -- glyph table, not widths
    signal t_step  : unsigned(9 downto 0) := (others => '0');  -- one bit set,
                                                    -- or none: the last read
    signal t_idx   : unsigned(9 downto 0) := (others => '0');
    signal t_try   : unsigned(9 downto 0);
    signal t_in    : std_logic := '0';              -- t_try is inside the table
    signal t_q     : std_logic_vector(29 downto 0) := (others => '0');
    signal t_code  : std_logic_vector(20 downto 0) := (others => '0');
    signal t_value : std_logic_vector(8 downto 0) := (others => '0');

    -- ---- executor ----------------------------------------------------------
    type state_t is (
        S_RIS, S_SIZE, S_MAP, S_WIPE,           -- power-up state; new size
        S_IDLE, S_BYTE, S_C0, S_ESC, S_CSI,
        S_UTF, S_UCHAR, S_FIND1, S_FIND2, S_FOUND, S_SECOND,   -- UTF-8
        S_PRINT, S_PUT, S_REP, S_INDEX, S_RINDEX,
        S_FILL, S_FILL1, S_FILL2, S_FILL3,      -- erase a stretch of cells
        S_SCROLL, S_ROT0, S_ROT, S_ROTEND,      -- scroll a region
        S_COPY1, S_COPY2, S_COPY, S_COPYEND,    -- shift part of a row
        S_TABF, S_TABB, S_MODE, S_MODEW, S_LEAVE, S_SGR, S_SGRX, S_SGRC,
        S_REPLY);
    signal st   : state_t := S_RIS;
    -- where the shared operations return to
    signal ret_fill   : state_t := S_IDLE;      -- S_FILL and S_COPY1
    signal ret_scroll : state_t := S_IDLE;      -- S_SCROLL and S_INDEX
    signal ret_print  : state_t := S_IDLE;      -- S_PRINT
    signal ret_size   : state_t := S_IDLE;      -- S_SIZE

    signal cfg_q    : std_logic_vector(2 downto 0) := "000";
    signal cfg_new  : std_logic;
    signal cfg_v, cfg_b : std_logic := '0';
    signal cfg_cap  : std_logic;                -- the title line came or went: 26 or 27 rows
    signal new_wide : std_logic := '0';
    signal new_rows : unsigned(4 downto 0) := to_unsigned(25, 5);
    signal mp       : natural range 0 to 2 := 0;    -- page, then the scrollback
    signal wipe     : place_t := (others => '0');

    signal f_row, f_erow : row_t := 0;
    signal f_col, f_ecol : col_t := 0;
    signal f_sel    : std_logic := '0';         -- spare protected cells
    signal f_whole  : std_logic := '0';         -- rows erased whole become single-size
    signal f_glyph  : unsigned(9 downto 0) := to_unsigned(32, 10);
    signal s_top, s_bot : row_t := 0;
    signal s_up     : std_logic := '0';
    signal s_n      : natural range 0 to 31 := 0;
    signal s_tmp    : entry_t := (others => '0');
    signal c_src, c_dst : integer range -1 to COLS_MAX := 0;
    signal c_n      : natural range 0 to COLS_MAX := 0;     -- cells still to read
    signal c_up     : std_logic := '0';
    signal count    : natural range 0 to 4095 := 0;
    signal idx      : natural range 0 to 16 := 0;           -- parameter being used

    -- reads by the executor: valid data in q one clock after rd_go
    signal rd_go, rd_q, rd_sel : std_logic := '0';
    signal rd_x     : place_t;
    signal rd_dst   : place_t := (others => '0');

    -- extended colour (38, 48, 58)
    type ext_t is array (0 to 4) of unsigned(13 downto 0);
    signal ext      : ext_t := (others => (others => '0'));
    signal ext_n    : natural range 0 to 15 := 0;
    signal ext_w    : natural range 0 to 15 := 0;
    signal ext_c    : std_logic := '0';                     -- ':' form
    signal ext_what : std_logic_vector(1 downto 0) := "00"; -- 0 fg, 1 bg, 2 skip

    -- ---- bytes to the host -------------------------------------------------
    type rxmem_t is array (0 to 63) of std_logic_vector(7 downto 0);
    signal rxm      : rxmem_t := (others => (others => '0'));
    signal rx_rp, rx_wp, rx_wt : unsigned(5 downto 0) := (others => '0');
    signal rx_over  : std_logic := '0';

    -- What to send, as text: C = CSI, S = SS3, A / B = numbers, # = the byte in
    -- o_fin, L = line feed, space = end; anything else is sent as it is.
    type text_t is array (0 to 14) of string(1 to 13);
    constant TEXTS : text_t := (
        "C?62;1;6;22c ", "C>1;10;0c    ", "C0n          ", "CA;BR        ",
        "C?A;BR       ", "C?13n        ", "C?21n        ", "C8;A;Bt      ",
        "C#           ", "S#           ", "C1;A#        ", "CA~          ",
        "CA;B~        ", "#            ", "#L           ");
    constant O_DA1    : natural := 0;
    constant O_DA2    : natural := 1;
    constant O_OK     : natural := 2;
    constant O_CPR    : natural := 3;
    constant O_XCPR   : natural := 4;
    constant O_NOPRN  : natural := 5;
    constant O_UDK    : natural := 6;
    constant O_SIZE   : natural := 7;
    constant O_CSI    : natural := 8;
    constant O_SS3    : natural := 9;
    constant O_CSIMOD : natural := 10;
    constant O_TILDE  : natural := 11;
    constant O_TILMOD : natural := 12;
    constant O_BYTE   : natural := 13;
    constant O_CRLF   : natural := 14;

    signal q_req    : std_logic := '0';                 -- reply waiting
    signal q_text   : natural range 0 to 14 := 0;
    signal q_a, q_b : natural range 0 to 255 := 0;
    signal kp       : std_logic := '0';                 -- key waiting
    signal kp_kind  : std_logic_vector(2 downto 0) := "000";
    signal kp_code  : std_logic_vector(7 downto 0) := x"00";
    signal kp_mod   : unsigned(2 downto 0) := "000";    -- ctrl, alt, shift
    signal kp_num   : std_logic := '0';
    signal kp_rep   : std_logic := '0';
    signal kp_click : std_logic := '0';                 -- it is a mouse button
    signal room     : std_logic;                        -- for 6 bytes
    type out_t is (O_IDLE, O_ESC, O_RUN, O_SECOND, O_GIN, O_TEK, O_END);
    signal o_st     : out_t := O_IDLE;
    signal o_text   : natural range 0 to 14 := 0;
    signal o_pos    : natural range 1 to 14 := 1;
    signal o_a, o_b : natural range 0 to 255 := 0;
    signal o_fin    : std_logic_vector(7 downto 0) := x"00";
    signal o_2nd    : std_logic_vector(7 downto 0) := x"00";
    signal o_dig    : natural range 0 to 2 := 0;
    signal o_bytes  : std_logic_vector(47 downto 0) := (others => '0');
    signal o_left   : natural range 0 to 5 := 0;        -- of its bytes, after the next one

    signal rst_q    : std_logic_vector(1 downto 0) := "00";

    -- ---- small helpers -----------------------------------------------------
    function least(a : unsigned; b : natural) return natural is
    begin   -- min(a, b)
        if a > b then return b; else return to_integer(a(7 downto 0)); end if;
    end function;

    function one_up(a : unsigned(13 downto 0)) return unsigned is
    begin   -- a missing or zero count means one
        if a = 0 then return to_unsigned(1, 14); else return a; end if;
    end function;

    -- nearest of the cube's levels 00 5F 87 AF D7 FF
    function level(a : unsigned(13 downto 0)) return natural is
    begin
        if    a < 48  then return 0;
        elsif a < 115 then return 1;
        elsif a < 155 then return 2;
        elsif a < 195 then return 3;
        elsif a < 235 then return 4;
        else               return 5;
        end if;
    end function;

    function chr(c : character) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(character'pos(c), 8));
    end function;

    function default_tabs return std_logic_vector is
        variable t : std_logic_vector(COLS_MAX-1 downto 0) := (others => '0');
    begin
        for i in 1 to COLS_MAX-1 loop
            if i mod 8 = 0 then t(i) := '1'; end if;
        end loop;
        return t;
    end function;
begin
    assert PAGES <= 2 and ROWS_MAX <= 27 and HIST >= ROWS_MAX and SCREENS + HIST <= 512
           and (not ON_CHIP or (FIXED_SIZE and COLS_MAX = 80 and HIST <= 48))
        report "vt_core: size not supported" severity failure;

    -- ---- memories ----------------------------------------------------------
    chip : if ON_CHIP generate
        constant CELLS : natural := 80 * (SCREENS + HIST);
        type cells_t is array (0 to CELLS-1) of std_logic_vector(39 downto 0);
        signal store   : cells_t;
        attribute max_depth : natural;
        attribute ramstyle  of store : signal is "M10K, no_rw_check";
        attribute max_depth of store : signal is 256;
        signal rd_addr : unsigned(12 downto 0);
        signal ring    : rmap_t;
        attribute ramstyle  of ring : signal is "MLAB, no_rw_check";
        signal v_first : hist_t := (others => '0');     -- the entry on the screen's first row
    begin
        rd_addr <= r_addr when r_req = '1' else rd_x(12 downto 0);
        process (clk)
        begin
            if rising_edge(clk) then
                if we = '1' then
                    store(to_integer(waddr)) <= wdata;
                end if;
                -- synthesis translate_off
                if to_integer(rd_addr) >= CELLS then
                    q <= (others => 'X');
                else
                -- synthesis translate_on
                q <= store(to_integer(rd_addr));
                -- synthesis translate_off
                end if;
                -- synthesis translate_on
            end if;
        end process;
        process (clk)
        begin
            if rising_edge(clk) then
                if h_we = '1' then
                    ring(to_integer(h_waddr)) <= h_wdata;
                end if;
                h_old   <= ring(to_integer(h_next - HIST));
                v_first <= h_next - view;
                r_hist  <= ring(to_integer(v_first + l_row));
            end if;
        end process;
        h_ok   <= '1';
        r_cell <= q;
        l_row  <= r_row;
        r_base <= row_base(l_map)(12 downto 0);
        r_size <= std_logic_vector(l_map(ROW_BITS+1 downto ROW_BITS));
        c_room <= '1';
        have   <= '1';
        rd_ok  <= not r_req;                            -- the renderer comes first
        dead   <= '0';
        late   <= '0';
        m_rreq <= '0'; m_raddr <= (others => '0'); m_rlen  <= (others => '0');
        m_wreq <= '0'; m_waddr <= (others => '0'); m_wdata <= (others => '0');
    end generate;

    ddr3 : if not ON_CHIP generate
        type hist_m_t is array (0 to 511) of entry_t;
        signal ring    : hist_m_t;
        attribute ramstyle of ring : signal is "M10K, no_rw_check";
        signal h_raddr : hist_t;
        signal h_q     : entry_t := (others => '0');
        signal f_map   : unsigned(10 downto 0);
        signal f_look  : std_logic;
    begin
        -- One port for reading: for a row of the display when vt_text begins with it, and
        -- otherwise for the next scroll, which needs the oldest entry.
        h_raddr <= h_next - view + l_row when f_look = '1' else h_next - HIST;
        process (clk)
        begin
            if rising_edge(clk) then
                if h_we = '1' then
                    ring(to_integer(h_waddr)) <= h_wdata;
                end if;
                h_q  <= ring(to_integer(h_raddr));
                h_ok <= not f_look;
            end if;
        end process;
        h_old  <= h_q;
        r_hist <= h_q;
        f_map  <= resize(l_map, 11);
        text : entity work.vt_text
            port map (
                clk => clk, n_reset => n_reset, wide => wide, clean => clean, dead => dead,
                x_we => we, x_row => waddr(16 downto 8), x_col => waddr(7 downto 0), x_cell => wdata,
                x_room => c_room, x_get => get, x_grow => ebase(16 downto 8), x_have => have,
                x_gcol => rd_x(7 downto 0), x_q => q,
                f_row => l_row, f_look => f_look, f_map => f_map,
                r_req => r_req, r_addr => r_addr, r_cell => r_cell, r_row => r_row, r_base => r_base,
                r_size => r_size, late => late,
                m_ready => m_ready, m_stuck => m_stuck, m_rreq => m_rreq, m_raddr => m_raddr,
                m_rlen => m_rlen, m_rtake => m_rtake, m_valid => m_valid, m_last => m_last,
                m_word => m_word, m_rdata => m_rdata, m_wreq => m_wreq, m_waddr => m_waddr,
                m_wdata => m_wdata, m_wtake => m_wtake);
        rd_ok <= c_room;
    end generate;
    d_dead <= dead;

    er_map <= rmap(to_integer(page & er));
    cy_map <= rmap(to_integer(page & to_unsigned(cy, 5)));
    last_cy <= last_c when cy_map(ROW_BITS+1 downto ROW_BITS) = "00" else last_c / 2;
    process (clk)
        variable y : hist_t;
    begin
        if rising_edge(clk) then
            ebase <= row_base(er_map);
            cbase <= row_base(cy_map);
            y := resize(l_row, HIST_BITS) - view;
            r_map  <= rmap(to_integer(page & y(4 downto 0)));
            r_inh  <= '0';
            if l_row < view then r_inh <= '1'; end if;
            if r_inh = '1' then l_map <= r_hist; else l_map <= r_map; end if;
        end if;
    end process;
    d_view <= resize(view, 9);

    -- reads by the executor
    get   <= '1' when (st = S_FILL2 and f_sel = '1') or st = S_COPY2 else '0';
    rd_x  <= ebase + to_unsigned(f_col, 8) when st = S_FILL3
             else ebase + unsigned(to_signed(c_src, 9)(7 downto 0));
    rd_go <= rd_ok when (st = S_FILL3 and f_sel = '1')
                      or (st = S_COPY and c_n /= 0) else '0';

    -- the search table
    t_try <= t_idx or t_step;
    lookup_on : if not FIXED_SIZE generate
        process (clk)
        begin
            if rising_edge(clk) then
                if t_glyph = '1' then
                    t_q <= lookup(to_integer(t_try + VT_WIDTHS));
                    if t_try < VT_CODES then t_in <= '1'; else t_in <= '0'; end if;
                else
                    t_q <= lookup(to_integer(t_try));
                    if t_try < VT_WIDTHS then t_in <= '1'; else t_in <= '0'; end if;
                end if;
            end if;
        end process;
    end generate;

    -- ---- status ------------------------------------------------------------
    -- a new OSD size goes before the next byte
    cfg_new   <= '1' when not FIXED_SIZE and cfg_q /= cfg_wide & cfg_rows else '0';
    cfg_cap   <= '1' when not FIXED_SIZE and ((cfg_title = '1' and last_r = 26)
                                              or (cfg_title = '0' and last_r = 25)) else '0';
    tx_ready  <= '1' when st = S_IDLE and cfg_new = '0' and cfg_cap = '0' and rst_q(1) = '1' else '0';
    d_wide    <= wide;
    d_rows    <= to_unsigned(last_r + 1, 5);
    d_cx      <= to_unsigned(cx, 8);
    d_cy      <= to_unsigned(cy, 5);
    d_cursor  <= m_cshow when view = 0 else '0';
    d_blink   <= m_cblink;
    d_shape   <= shape;
    d_reverse <= m_rev;
    rx_valid  <= '1' when rx_rp /= rx_wp else '0';
    rx_data   <= rxm(to_integer(rx_rp));
    room      <= '1' when rx_rp - rx_wp - 1 >= 6 else '0';
    tek_key   <= tek_gin and room when o_st = O_GIN and not FIXED_SIZE else '0';

    -- ========================================================================
    main : process (clk)
        variable b      : std_logic_vector(7 downto 0);
        variable c1     : std_logic;
        variable n      : unsigned(13 downto 0);
        variable np     : natural range 0 to 16;
        variable none   : boolean;                  -- the key has no meaning
        variable v      : unsigned(13 downto 0);
        variable mul    : unsigned(17 downto 0);
        variable r, lim : integer range -32 to 63;
        variable x      : integer range -256 to 511;
        variable blank  : std_logic_vector(39 downto 0);
        variable setting : std_logic;
        variable colour : unsigned(7 downto 0);
        variable okay   : boolean;
        variable set    : std_logic_vector(1 downto 0);
        variable cur    : natural range 0 to 1;
        variable sz     : unsigned(1 downto 0);

        procedure soft_reset is
        begin
            m_irm <= '0'; m_lnm <= '0'; m_ckm <= '0'; m_rev <= '0';
            m_org <= '0'; m_kpam <= '0'; m_awm <= '1'; m_cblink <= '1';
            m_cshow <= '1'; m_allow <= '1'; shape <= "00";
            top <= 0; bot <= last_r;
            at <= ATTR_DEFAULT;
            gsets <= GSETS_DEFAULT; gl <= "00"; gr <= "10"; ss <= "00";
            saved <= (others => SAVED_DEFAULT);
        end procedure;

        procedure home is
        begin
            cx <= 0;
            wrap <= '0';
            if m_org = '1' then cy <= top; else cy <= 0; end if;
        end procedure;

        -- absolute row from a parameter, inside the region in origin mode
        procedure set_row(a : unsigned(13 downto 0)) is
            variable t : natural range 0 to 63;
        begin
            t := least(one_up(a) - 1, 31);
            if m_org = '1' then
                t := t + top;
                if t > bot then t := bot; end if;
            elsif t > last_r then
                t := last_r;
            end if;
            cy <= t;
            wrap <= '0';
        end procedure;

        procedure set_col(a : unsigned(13 downto 0)) is
        begin
            cx <= least(one_up(a) - 1, last_c);
            wrap <= '0';
        end procedure;

        procedure move_down(a : unsigned(13 downto 0); stop : natural) is
            variable t : natural range 0 to 63;
        begin
            t := cy + least(a, 31);
            if t > stop then t := stop; end if;
            cy <= t;
            wrap <= '0';
        end procedure;

        procedure move_up(a : unsigned(13 downto 0); stop : natural) is
            variable t : integer range -32 to 63;
        begin
            t := cy - least(a, 31);
            if t < stop then t := stop; end if;
            cy <= t;
            wrap <= '0';
        end procedure;

        -- erase from (r0, k0) to (r1, k1), then go to state "after"
        procedure erase(r0, k0, r1, k1 : natural; after_that : state_t) is
        begin
            f_row <= r0; f_col <= k0; f_erow <= r1; f_ecol <= k1;
            f_glyph <= to_unsigned(32, 10);
            f_whole <= '0';
            ret_fill <= after_that;
            st <= S_FILL;
        end procedure;

        procedure erase_display(r0, k0, r1, k1 : natural; after_that : state_t) is
        begin
            erase(r0, k0, r1, k1, after_that);
            f_whole <= '1';
        end procedure;

        -- the cursor does not stay beyond the end of a double-size row
        procedure settle is
        begin
            if cx > last_cy then
                cx <= last_cy; wrap <= '0';
            end if;
        end procedure;

        procedure scroll(t, bo : natural; up : std_logic; a : unsigned(13 downto 0);
                         after_that : state_t) is
        begin
            s_top <= t; s_bot <= bo; s_up <= up;
            s_n <= least(a, bo - t + 1);
            h_push <= '0';
            f_sel <= '0';
            ret_scroll <= after_that;
            st <= S_SCROLL;
        end procedure;

        procedure resize_to(w : std_logic; rows : unsigned(4 downto 0);
                            after_that : state_t) is
        begin
            new_wide <= w;
            new_rows <= rows;
            if rows = 27 and cfg_title = '1' then new_rows <= to_unsigned(26, 5); end if;
            ret_size <= after_that;
            st <= S_SIZE;
        end procedure;

        procedure reply(t : natural; a, bb : natural) is
        begin
            q_text <= t; q_a <= a; q_b <= bb;
            st <= S_REPLY;
        end procedure;

        procedure save_cursor is
        begin
            saved(cur) <= (cx, cy, wrap, m_org, at, gsets, gl, gr);
        end procedure;

        procedure restore_cursor(s : natural) is
        begin   -- the screen may have become smaller since
            if saved(s).cx > last_c then cx <= last_c; else cx <= saved(s).cx; end if;
            if saved(s).cy > last_r then cy <= last_r; else cy <= saved(s).cy; end if;
            wrap <= saved(s).wrap;
            m_org <= saved(s).org;
            at <= saved(s).at;
            gsets <= saved(s).sets; gl <= saved(s).gl; gr <= saved(s).gr;
            ss <= "00";
        end procedure;

        procedure start_string(is_osc : std_logic) is
        begin
            ps <= P_STRING; osc <= is_osc; strlen <= (others => '0');
            t_head <= is_osc; t_num <= (others => '0');
            t_act <= '0';
        end procedure;

        -- the next character of a title
        procedure title_put(g : unsigned(9 downto 0)) is
        begin
            if t_len /= TITLE_MAX then
                title <= "01" & t_page & std_logic_vector(t_len) & std_logic_vector(g(8 downto 0));
                t_len <= t_len + 1;
            end if;
        end procedure;

        procedure title_done is
        begin
            title <= "10" & t_page & std_logic_vector(t_len) & "000000000";
        end procedure;

        -- a byte of an OSC string that does not end it
        procedure title_byte(c : std_logic_vector(7 downto 0)) is
            variable m : unsigned(17 downto 0);
        begin
            if t_head = '1' then
                if c(7 downto 4) = x"3" and c(3 downto 0) <= x"9" then
                    m := resize(t_num * to_unsigned(10, 4), 18) + unsigned(c(3 downto 0));
                    if m > 16383 then m := to_unsigned(16383, 18); end if;
                    t_num <= m(13 downto 0);
                else
                    t_head <= '0';
                    t_len  <= (others => '0');
                    t_page <= '0';
                    if c = x"3B" then
                        if t_num = 0 or t_num = 2 then
                            t_act <= '1';
                        elsif t_num = TITLE_DZ and not FIXED_SIZE then
                            t_act <= '1'; t_page <= '1';
                        end if;
                    end if;
                end if;
            elsif t_act = '1' and c(6 downto 5) /= "00" and c /= x"7F" then
                if c(7) = '1' and prof = '1' and not FIXED_SIZE then
                    title_put(to_unsigned(VT_CHARSETS(128 + to_integer(unsigned(c(6 downto 0)))), 10));
                else
                    title_put(resize(unsigned(c), 10));
                end if;
            elsif t_act = '1' and c(7 downto 5) = "100" then    -- CP437
                title_put(resize(unsigned(c), 10));
            end if;
        end procedure;

        procedure count_string is
        begin
            strlen <= strlen + 1;
            t_head <= '0';
            if strlen = 4095 then ps <= P_GROUND; t_act <= '0'; end if;
        end procedure;

        -- show U+FFFD for a decoding error, then go to state "after"
        procedure show_error(after_that : state_t) is
        begin
            st <= after_that;
            if ps = P_GROUND then
                ss <= "00";
                glyph <= GLYPH_ERROR;
                ret_print <= after_that;
                st <= S_PRINT;
            elsif ps = P_STRING then
                if t_act = '1' then title_put(GLYPH_ERROR); end if;
                count_string;
            end if;
        end procedure;

        -- the glyph of a byte in the character set that applies to it
        impure function printable(c : std_logic_vector(7 downto 0); vt : std_logic) return unsigned is
            variable g   : unsigned(1 downto 0);
            variable set : std_logic_vector(1 downto 0);
            variable c7  : unsigned(6 downto 0);
        begin
            if FIXED_SIZE or (c(7) = '1' and vt = '0') then
                return resize(unsigned(c), 10);         -- CP437
            end if;
            if ss /= 0 then g := ss;
            elsif c(7) = '1' then g := gr;
            else g := gl;
            end if;
            case g is
                when "00"   => set := gsets(1 downto 0);
                when "01"   => set := gsets(3 downto 2);
                when "10"   => set := gsets(5 downto 4);
                when others => set := gsets(7 downto 6);
            end case;
            c7 := unsigned(c(6 downto 0));
            if set = SET_GRAPHICS then
                return to_unsigned(VT_CHARSETS(to_integer(c7)), 10);
            elsif set = SET_SUPPL then
                return to_unsigned(VT_CHARSETS(128 + to_integer(c7)), 10);
            elsif c7 = 127 then
                return GLYPH_ERROR;
            elsif set = SET_UK and c7 = 16#23# then
                return to_unsigned(16#9C#, 10);         -- pound sign
            end if;
            return resize(c7, 10);
        end function;

        procedure start_csi is
        begin
            ps <= P_ENTRY;
            p <= (others => (others => '0'));
            pi <= 0; colon <= (others => '0');
            priv <= x"00"; inter <= x"00";
        end procedure;

        function rows_of(c : std_logic_vector(1 downto 0)) return unsigned is
        begin
            case c is
                when "01"   => return to_unsigned(24, 5);
                when "10"   => return to_unsigned(27, 5);
                when others => return to_unsigned(25, 5);
            end case;
        end function;

        procedure send(c : std_logic_vector(7 downto 0)) is
        begin
            if rx_wt + 1 = rx_rp then
                rx_over <= '1';
            else
                rxm(to_integer(rx_wt)) <= c;
                rx_wt <= rx_wt + 1;
            end if;
        end procedure;

        variable vw, step : hist_t;                         -- the new view
        variable ch  : character;
        variable num : natural range 0 to 255;
        variable kk  : std_logic_vector(2 downto 0);
        variable kc  : std_logic_vector(7 downto 0);
    begin
        if rising_edge(clk) then
            rst_q <= rst_q(0) & n_reset;
            bell  <= '0';
            title <= (others => '0');
            tek_enter <= '0'; tek_home <= '0'; tek_page <= '0'; tek_take <= '0';
            tek_move  <= "00000";
            we    <= '0';
            h_we  <= '0';
            vw    := view;
            if page = '1' then cur := 1; else cur := 0; end if;

            -- a blank in the current background colour (6.4)
            blank := (others => '0');
            blank(9 downto 0)   := std_logic_vector(f_glyph);
            blank(25 downto 18) := at(25 downto 18);
            blank(26)           := '1';
            blank(27)           := at(27);

            -- the second half of an executor read
            rd_q <= rd_go;
            if st = S_FILL3 then
                rd_sel <= '1';
                rd_dst <= rd_x;
            else
                rd_sel <= '0';
                rd_dst <= ebase + to_unsigned(c_dst mod 256, 8);
            end if;
            if rd_q = '1' then
                waddr <= rd_dst;
                if rd_sel = '1' then
                    we <= not q(37);
                    wdata <= blank;
                else
                    we <= '1';
                    wdata <= q;
                end if;
            end if;

            n  := one_up(p(0));
            if pi = 16 then np := 16; else np := pi + 1; end if;

            case st is
            -- ---- power-up state, sizes -----------------------------------------
            when S_RIS =>
                soft_reset;
                ps     <= P_GROUND;
                t_act  <= '0'; t_head <= '0'; t_esc <= '0';
                title(17 downto 16) <= "11";
                page   <= '0';
                m_arm  <= '1';
                eight  <= '0';
                strip  <= '0';
                utf8   <= '0'; u_need <= 0; u_skip <= '0'; u_c1 <= '0';
                prof   <= cfg_vt220;
                m_bkm  <= cfg_bsdel;
                cfg_v  <= cfg_vt220;
                cfg_b  <= cfg_bsdel;
                cfg_q  <= cfg_wide & cfg_rows;
                tabs   <= default_tabs;
                glyph  <= to_unsigned(32, 10);
                resize_to(cfg_wide, rows_of(cfg_rows), S_IDLE);

            when S_SIZE =>
                if FIXED_SIZE then
                    wide <= '0'; last_c <= 79; last_r <= 24; bot <= 24;
                else
                    wide <= new_wide;
                    if new_wide = '1' then last_c <= COLS_MAX-1; else last_c <= 79; end if;
                    last_r <= to_integer(new_rows) - 1;
                    bot    <= to_integer(new_rows) - 1;
                end if;
                top <= 0; cx <= 0; cy <= 0; wrap <= '0';
                f_glyph <= to_unsigned(32, 10);
                er <= (others => '0'); mp <= 0;
                wipe <= (others => '0');
                h_next <= (others => '0'); h_count <= (others => '0'); vw := (others => '0');
                st <= S_MAP;

            when S_MAP =>
                if mp /= 2 then
                    rmap((mp mod 2) * 32 + to_integer(er)) <= to_unsigned(mp * ROWS_MAX + to_integer(er), ROW_BITS + 2);
                    if er = ROWS_MAX-1 then
                        er <= (others => '0');
                        if mp = PAGES-1 then mp <= 2; else mp <= 1; end if;
                    else
                        er <= er + 1;
                    end if;
                else                            -- the rows that are left, to the scrollback
                    h_count <= h_count + 1;
                    h_we <= '1'; h_waddr <= h_count - HIST;
                    h_wdata <= resize(h_count, ROW_BITS + 2) + SCREENS;
                    if h_count = HIST - 1 then
                        h_count <= (others => '0');
                        st <= S_WIPE;
                    end if;
                end if;

            when S_WIPE =>
                if c_room = '1' then
                    we <= '1'; waddr <= wipe; wdata <= blank;
                    wipe <= wipe + 1;
                    if ON_CHIP then
                        if wipe = 80 * SCREENS - 1 then st <= ret_size; end if;
                    elsif wipe(7 downto 0) = last_c then
                        wipe <= (wipe(16 downto 8) + 1) & x"00";
                        if wipe(16 downto 8) = SCREENS - 1 then
                            clean <= '1';
                            st <= ret_size;
                        end if;
                    end if;
                end if;

            -- ---- the parser (6.1) ----------------------------------------------
            when S_IDLE =>
                f_sel <= '0';
                settle;
                if cfg_new = '1' then
                    cfg_q <= cfg_wide & cfg_rows;
                    resize_to(cfg_wide, rows_of(cfg_rows), S_IDLE);
                elsif cfg_cap = '1' then
                    resize_to(wide, to_unsigned(27, 5), S_IDLE);
                elsif tx_valid = '1' and rst_q(1) = '1' then
                    byte <= tx_data;
                    if strip = '1' then byte(7) <= '0'; end if;
                    if utf8 = '1' and not FIXED_SIZE then st <= S_UTF; else st <= S_BYTE; end if;
                end if;
                if cfg_v /= cfg_vt220 then
                    cfg_v <= cfg_vt220; prof <= cfg_vt220; strip <= '0';
                    utf8 <= '0'; u_need <= 0;
                end if;
                if cfg_b /= cfg_bsdel then
                    cfg_b <= cfg_bsdel; m_bkm <= cfg_bsdel;
                end if;

            -- ---- UTF-8 (3.3), before the parser ------------------------------
            when S_UTF =>
                b := byte;
                u_lo <= x"80"; u_hi <= x"BF";
                if u_need /= 0 then
                    if unsigned(b) >= u_lo and unsigned(b) <= u_hi then
                        u_cp <= u_cp(14 downto 0) & unsigned(b(5 downto 0));
                        u_need <= u_need - 1;
                        if u_need = 1 then st <= S_UCHAR; else st <= S_IDLE; end if;
                    else                        -- broken off: this byte comes again
                        u_need <= 0;
                        u_skip <= '1';
                        show_error(S_UTF);
                    end if;
                elsif b(7) = '0' then
                    u_skip <= '0';
                    st <= S_BYTE;
                elsif unsigned(b) >= 16#C2# and unsigned(b) <= 16#F4# then
                    u_skip <= '0';
                    st <= S_IDLE;
                    if b(5) = '0' then
                        u_need <= 1; u_cp <= resize(unsigned(b(4 downto 0)), 21);
                    elsif b(4) = '0' then
                        u_need <= 2; u_cp <= resize(unsigned(b(3 downto 0)), 21);
                    else
                        u_need <= 3; u_cp <= resize(unsigned(b(2 downto 0)), 21);
                    end if;
                    -- no overlong forms, surrogates or codes above 10FFFF
                    case b is
                        when x"E0"  => u_lo <= x"A0";
                        when x"ED"  => u_hi <= x"9F";
                        when x"F0"  => u_lo <= x"90";
                        when x"F4"  => u_hi <= x"8F";
                        when others => null;
                    end case;
                elsif b(6) = '0' and u_skip = '1' then
                    st <= S_IDLE;
                else
                    u_skip <= '1';
                    show_error(S_IDLE);
                end if;

            when S_UCHAR =>
                st <= S_IDLE;
                t_glyph <= '0';
                t_idx  <= (others => '0');
                t_step <= "1000000000";
                t_code <= (others => '0'); t_value <= (others => '0');
                if u_cp < 16#A0# then           -- a C1 control
                    byte <= std_logic_vector(u_cp(7 downto 0));
                    u_c1 <= '1';
                    st <= S_BYTE;
                elsif ps = P_STRING then
                    count_string;
                    if t_act = '1' and strlen /= 4095 then st <= S_FIND1; end if;
                elsif ps = P_GROUND then
                    st <= S_FIND1;
                end if;

            when S_FIND1 => st <= S_FIND2;      -- t_try -> t_q
            when S_FIND2 =>
                if t_in = '1' and unsigned(t_q(29 downto 9)) <= u_cp then
                    t_idx   <= t_try;
                    t_code  <= t_q(29 downto 9);
                    t_value <= t_q(8 downto 0);
                end if;
                t_step <= '0' & t_step(9 downto 1);
                if t_step = 0 then st <= S_FOUND; else st <= S_FIND1; end if;

            when S_FOUND =>
                st <= S_IDLE;
                if t_glyph = '0' then
                    if t_value(1 downto 0) = "10" then
                        if ps = P_STRING then
                            title_put(GLYPH_ERROR);
                            st <= S_SECOND;
                        else
                            -- two cells: both on the next line if only one is left
                            ss <= "00";
                            if cx = last_cy and m_awm = '1' then wrap <= '1'; end if;
                            glyph <= GLYPH_ERROR;
                            ret_print <= S_SECOND;
                            st <= S_PRINT;
                        end if;
                    elsif t_value(1 downto 0) = "00" then
                        t_glyph <= '1';
                        t_idx  <= (others => '0');
                        t_step <= "1000000000";
                        t_code <= (others => '0');
                        st <= S_FIND1;
                    end if;
                elsif ps = P_STRING then
                    if unsigned(t_code) = u_cp then title_put('0' & unsigned(t_value));
                    else title_put(GLYPH_ERROR); end if;
                else
                    ss <= "00";
                    glyph <= '0' & unsigned(t_value);
                    if unsigned(t_code) /= u_cp then glyph <= GLYPH_ERROR; end if;
                    ret_print <= S_IDLE;
                    st <= S_PRINT;
                end if;

            when S_SECOND =>
                if ps = P_STRING then
                    title_put(to_unsigned(32, 10));
                    st <= S_IDLE;
                else
                    glyph <= to_unsigned(32, 10);
                    ret_print <= S_IDLE;
                    st <= S_PRINT;
                end if;

            when S_BYTE =>
                st <= S_IDLE;
                b  := byte;
                c1 := u_c1;
                u_c1 <= '0';
                if prof = '1' and utf8 = '0' and b(7 downto 5) = "100" then c1 := '1'; end if;
                final <= b;
                t_esc <= '0';
                if b = x"18" or b = x"1A" then
                    ps <= P_GROUND;
                    t_act <= '0'; t_head <= '0';
                elsif b = x"1B" then
                    ps <= P_ESC; inter <= x"00";
                    t_esc <= t_act;
                    t_act <= '0'; t_head <= '0';
                elsif c1 = '1' then
                    ps <= P_GROUND;
                    t_act <= '0'; t_head <= '0';
                    if b = x"9C" and t_act = '1' then title_done; end if;
                    case b is
                        when x"90" | x"98" | x"9E" | x"9F" => start_string('0');
                        when x"9D"  => start_string('1');
                        when x"9B"  => start_csi;
                        when others =>          -- as ESC and a letter
                            inter <= x"00";
                            final <= '0' & '1' & b(5 downto 0);
                            st <= S_ESC;
                    end case;
                elsif ps = P_STRING then
                    strlen <= strlen + 1;
                    if strlen = 4095 or (osc = '1' and b = x"07") then
                        ps <= P_GROUND;
                        t_act <= '0'; t_head <= '0';
                        if t_act = '1' and b = x"07" then title_done; end if;
                    else
                        title_byte(b);
                    end if;
                elsif b(7 downto 5) = "000" then
                    st <= S_C0;                 -- also inside a sequence
                elsif ps = P_GROUND then
                    if b = x"7F" then
                        if prof = '0' and cx /= 0 then
                            cx <= cx - 1; wrap <= '0';
                            erase(cy, cx - 1, cy, cx - 1, S_IDLE);
                        end if;
                    else
                        glyph <= printable(b, prof);
                        ss <= "00";
                        ret_print <= S_IDLE;
                        st <= S_PRINT;
                    end if;
                elsif b = x"7F" or b(7) = '1' then
                    null;                       -- no part of any sequence
                else
                    case ps is
                    when P_ESC | P_ESCINT =>
                        if b(7 downto 4) = x"2" then
                            if ps = P_ESC then inter <= b; else inter <= x"FF"; end if;
                            ps <= P_ESCINT;
                        else
                            ps <= P_GROUND;
                            if ps = P_ESC and t_esc = '1' and b = x"5C" then
                                title_done;
                            elsif ps = P_ESC and b = chr('[') then
                                start_csi;
                            elsif ps = P_ESC and b = chr(']') then
                                start_string('1');
                            elsif ps = P_ESC and (b = chr('P') or b = chr('X')
                                                  or b = chr('^') or b = chr('_')) then
                                start_string('0');
                            else
                                st <= S_ESC;
                            end if;
                        end if;
                    when P_ENTRY | P_PARAM =>
                        if b(7 downto 4) = x"3" then
                            ps <= P_PARAM;
                            if b(3 downto 0) <= x"9" then
                                if pi < 16 then
                                    mul := resize(p(pi) * to_unsigned(10, 4), 18)
                                           + unsigned(b(3 downto 0));
                                    if mul > 16383 then mul := to_unsigned(16383, 18); end if;
                                    p(pi) <= mul(13 downto 0);
                                end if;
                            elsif b = x"3A" or b = x"3B" then
                                if pi < 16 then
                                    pi <= pi + 1;
                                    if b = x"3A" then colon(pi + 1) <= '1'; end if;
                                end if;
                            elsif ps = P_ENTRY then
                                priv <= b;
                            else
                                ps <= P_IGNORE;
                            end if;
                        elsif b(7 downto 4) = x"2" then
                            inter <= b;
                            ps <= P_INTER;
                        else
                            ps <= P_GROUND;
                            st <= S_CSI;
                        end if;
                    when P_INTER =>
                        if b(7 downto 4) = x"2" then
                            inter <= x"FF";
                        elsif b(7 downto 4) = x"3" then
                            ps <= P_IGNORE;
                        else
                            ps <= P_GROUND;
                            st <= S_CSI;
                        end if;
                    when others =>              -- P_IGNORE: wait for the final byte
                        if b(6) = '1' then ps <= P_GROUND; end if;
                    end case;
                end if;

            -- ---- control characters (6.2) ------------------------------------
            when S_C0 =>
                st <= S_IDLE;
                case byte is
                    when x"07" => bell <= '1';
                    when x"08" =>
                        wrap <= '0';
                        if cx /= 0 then cx <= cx - 1; end if;
                    when x"09" => count <= 1; st <= S_TABF;
                    when x"0A" | x"0B" | x"0C" =>
                        if byte = x"0C" and prof = '0' then
                            home;
                            erase_display(0, 0, last_r, last_c, S_IDLE);
                        else
                            if m_lnm = '1' then cx <= 0; end if;
                            ret_scroll <= S_IDLE;
                            st <= S_INDEX;
                        end if;
                    when x"0D" => cx <= 0; wrap <= '0';
                    when x"0E" => if not FIXED_SIZE then gl <= "01"; end if;      -- SO
                    when x"0F" => gl <= "00";                                  -- SI
                    when others => null;
                end case;

            -- ---- ESC sequences -----------------------------------------------
            when S_ESC =>
                st <= S_IDLE;
                if inter = x"00" then
                    case final is
                        when x"44" => ret_scroll <= S_IDLE; st <= S_INDEX;            -- D  IND
                        when x"45" => cx <= 0; ret_scroll <= S_IDLE; st <= S_INDEX;   -- E  NEL
                        when x"4D" => st <= S_RINDEX;                           -- M  RI
                        when x"48" => tabs(cx) <= '1';                          -- H  HTS
                        when x"37" => save_cursor;                              -- 7  DECSC
                        when x"38" => restore_cursor(cur);                      -- 8  DECRC
                        when x"3D" => m_kpam <= '1';                            -- =  DECKPAM
                        when x"3E" => m_kpam <= '0';                            -- >  DECKPNM
                        when x"5A" => reply(O_DA1, 0, 0);                       -- Z  DECID
                        when x"63" => st <= S_RIS;                              -- c  RIS
                        when x"4E" => if not FIXED_SIZE then ss <= "10"; end if;    -- N  SS2
                        when x"4F" => if not FIXED_SIZE then ss <= "11"; end if;    -- O  SS3
                        when x"6E" => if not FIXED_SIZE then gl <= "10"; end if;    -- n  LS2
                        when x"6F" => if not FIXED_SIZE then gl <= "11"; end if;    -- o  LS3
                        when x"7E" => if not FIXED_SIZE then gr <= "01"; end if;    -- ~  LS1R
                        when x"7D" => if not FIXED_SIZE then gr <= "10"; end if;    -- }  LS2R
                        when x"7C" => if not FIXED_SIZE then gr <= "11"; end if;    -- |  LS3R
                        when others => null;
                    end case;
                elsif inter(7 downto 2) = "001010" then         -- ( ) * +  SCS
                    if not FIXED_SIZE then
                        case final is
                            when x"30"  => set := SET_GRAPHICS;
                            when x"3C"  => set := SET_SUPPL;
                            when x"41"  => set := SET_UK;
                            when others => set := SET_ASCII;
                        end case;
                        case inter(1 downto 0) is
                            when "00"   => gsets(1 downto 0) <= set;
                            when "01"   => gsets(3 downto 2) <= set;
                            when "10"   => gsets(5 downto 4) <= set;
                            when others => gsets(7 downto 6) <= set;
                        end case;
                    end if;
                elsif inter = x"25" and (final = x"47" or final = x"40") then   -- % G, % @
                    if not FIXED_SIZE then utf8 <= final(0); end if;
                    u_need <= 0; u_skip <= '0';
                elsif inter = x"23" and final = x"38" then      -- # 8  DECALN
                    top <= 0; bot <= last_r;
                    cx <= 0; cy <= 0; wrap <= '0';
                    at <= ATTR_DEFAULT;
                    erase_display(0, 0, last_r, last_c, S_IDLE);
                    f_glyph <= to_unsigned(character'pos('E'), 10);
                elsif inter = x"23" and final(7 downto 3) = "00110"
                      and unsigned(final(2 downto 0)) >= 3 and unsigned(final(2 downto 0)) <= 6 then
                    wrap <= '0';                                -- # 3 4 5 6  line size
                    case final(2 downto 0) is
                        when "011"  => sz := "10";
                        when "100"  => sz := "11";
                        when "110"  => sz := "01";
                        when others => sz := "00";
                    end case;
                    rmap(to_integer(page & to_unsigned(cy, 5))) <= sz & cy_map(ROW_BITS-1 downto 0);
                    if sz /= "00" then          -- the right half is lost
                        erase(cy, last_c / 2 + 1, cy, last_c, S_IDLE);
                    end if;
                elsif inter = x"20" and final = x"46" then      -- SP F  S7C1T
                    eight <= '0';
                elsif inter = x"20" and final = x"47" then      -- SP G  S8C1T
                    if strip = '0' then eight <= '1'; end if;
                end if;

            -- ---- CSI sequences -----------------------------------------------
            when S_CSI =>
                st  <= S_IDLE;
                idx <= 0;
                if final = x"6D" and priv = x"00" and inter = x"00" then
                    st <= S_SGR;
                elsif colon /= (colon'range => '0') then
                    null;
                elsif priv = x"3F" and inter = x"00" then
                    case final is
                        when x"68" | x"6C" => st <= S_MODE;
                        when x"4A" | x"4B" =>
                            f_sel <= '1';
                            if final = x"4A" then lim := last_r; else lim := cy; end if;
                            r := cy;
                            if final = x"4A" then r := 0; end if;
                            if p(0) = 0 then
                                erase(cy, cx, lim, last_c, S_IDLE);
                            elsif p(0) = 1 then
                                erase(r, 0, cy, cx, S_IDLE);
                            elsif p(0) = 2 then
                                erase(r, 0, lim, last_c, S_IDLE);
                            end if;
                        when x"6E" =>
                            if p(0) = 6 then
                                if m_org = '1' then r := cy - top; else r := cy; end if;
                                reply(O_XCPR, r + 1, cx + 1);
                            elsif p(0) = 15 then reply(O_NOPRN, 0, 0);
                            elsif p(0) = 25 then reply(O_UDK, 0, 0);
                            end if;
                        when others => null;
                    end case;
                elsif priv = x"3E" and inter = x"00" then
                    if final = x"63" and p(0) = 0 then reply(O_DA2, 0, 0); end if;
                elsif priv /= x"00" then
                    null;
                elsif inter = x"21" then
                    if final = x"70" then soft_reset; end if;               -- DECSTR
                elsif inter = x"22" then
                    if final = x"71" then                                   -- DECSCA
                        if p(0) = 1 then at(37) <= '1';
                        elsif p(0) = 0 or p(0) = 2 then at(37) <= '0';
                        end if;
                    elsif final = x"70" and (p(0) = 61 or p(0) = 62) then   -- DECSCL
                        soft_reset;
                        prof <= '1'; utf8 <= '0';
                        if p(0) = 61 then
                            strip <= '1'; eight <= '0';
                        else
                            strip <= '0';
                            if p(1) = 1 then eight <= '0'; else eight <= '1'; end if;
                        end if;
                    end if;
                elsif inter = x"20" then
                    if final = x"71" and p(0) <= 6 then                     -- DECSCUSR
                        case p(0)(2 downto 0) is
                            when "000"         => shape <= "00";
                            when "001" | "010" => shape <= "01";
                            when "011" | "100" => shape <= "00";
                            when others        => shape <= "10";
                        end case;
                        if p(0) = 0 then m_cblink <= '1'; else m_cblink <= p(0)(0); end if;
                    end if;
                elsif inter = x"00" then
                    case final is
                        when x"41" =>                                       -- A  CUU
                            if cy >= top then move_up(n, top); else move_up(n, 0); end if;
                        when x"42" =>                                       -- B  CUD
                            if cy <= bot then move_down(n, bot); else move_down(n, last_r); end if;
                        when x"43" | x"61" =>                               -- C a  CUF HPR
                            x := cx + least(n, 255);
                            if x > last_c then x := last_c; end if;
                            cx <= x; wrap <= '0';
                        when x"44" =>                                       -- D  CUB
                            x := cx - least(n, 255);
                            if x < 0 then x := 0; end if;
                            cx <= x; wrap <= '0';
                        when x"45" =>                                       -- E  CNL
                            if cy <= bot then move_down(n, bot); else move_down(n, last_r); end if;
                            cx <= 0;
                        when x"46" =>                                       -- F  CPL
                            if cy >= top then move_up(n, top); else move_up(n, 0); end if;
                            cx <= 0;
                        when x"47" | x"60" => set_col(p(0));                -- G `  CHA HPA
                        when x"64" => set_row(p(0));                        -- d  VPA
                        when x"65" =>                                       -- e  VPR
                            if m_org = '1' then move_down(n, bot); else move_down(n, last_r); end if;
                        when x"48" | x"66" => set_row(p(0)); set_col(p(1)); -- H f  CUP HVP
                        when x"49" => count <= least(n, 255); st <= S_TABF; -- I  CHT
                        when x"5A" => count <= least(n, 255); st <= S_TABB; -- Z  CBT
                        when x"67" =>                                       -- g  TBC
                            if p(0) = 0 then tabs(cx) <= '0';
                            elsif p(0) = 3 then tabs <= (others => '0');
                            end if;
                        when x"72" =>                                       -- r  DECSTBM
                            r := least(n, 32) - 1;
                            lim := least(p(1), last_r + 1) - 1;
                            if lim < 0 then lim := last_r; end if;
                            if r < lim then
                                top <= r; bot <= lim;
                                cx <= 0; wrap <= '0';
                                if m_org = '1' then cy <= r; else cy <= 0; end if;
                            end if;
                        when x"53" => scroll(top, bot, '1', n, S_IDLE);     -- S  SU
                                      h_push <= '1';
                        when x"54" => scroll(top, bot, '0', n, S_IDLE);     -- T  SD
                        when x"4C" | x"4D" =>                               -- L M  IL DL
                            if cy >= top and cy <= bot then
                                scroll(cy, bot, final(0), n, S_IDLE);
                                cx <= 0; wrap <= '0';
                            end if;
                        when x"4A" =>                                       -- J  ED
                            if p(0) = 0 then
                                erase_display(cy, cx, last_r, last_c, S_IDLE);
                            elsif p(0) = 1 then
                                erase_display(0, 0, cy, cx, S_IDLE);
                            elsif p(0) = 2 then
                                if prof = '0' then home; end if;
                                erase_display(0, 0, last_r, last_c, S_IDLE);
                            elsif p(0) = 3 then                 -- the scrollback only
                                h_count <= (others => '0'); vw := (others => '0');
                            end if;
                        when x"4B" =>                                       -- K  EL
                            if p(0) = 0 then erase(cy, cx, cy, last_c, S_IDLE);
                            elsif p(0) = 1 then erase(cy, 0, cy, cx, S_IDLE);
                            elsif p(0) = 2 then erase(cy, 0, cy, last_c, S_IDLE);
                            end if;
                        when x"58" =>                                       -- X  ECH
                            x := cx + least(n, 255) - 1;
                            if x > last_c then x := last_c; end if;
                            erase(cy, cx, cy, x, S_IDLE);
                        when x"40" | x"50" =>                               -- @ P  ICH DCH
                            wrap <= '0';
                            x := least(n, last_cy - cx + 1);
                            f_row <= cy; f_erow <= cy;
                            f_glyph <= to_unsigned(32, 10);
                            f_whole <= '0';
                            c_n <= last_cy - cx + 1 - x;
                            er <= to_unsigned(cy, 5);
                            if final = x"40" then
                                c_up <= '0'; c_src <= last_cy - x; c_dst <= last_cy;
                                f_col <= cx; f_ecol <= cx + x - 1;
                            else
                                c_up <= '1'; c_src <= cx + x; c_dst <= cx;
                                f_col <= last_cy + 1 - x; f_ecol <= last_cy;
                            end if;
                            ret_fill <= S_IDLE;
                            st <= S_COPY1;
                        when x"62" =>                                       -- b  REP
                            count <= to_integer(resize(n, 12));
                            if n > (last_c + 1) * (last_r + 1) then
                                count <= (last_c + 1) * (last_r + 1);
                            end if;
                            st <= S_REP;
                        when x"68" | x"6C" => st <= S_MODE;                 -- h l  SM RM
                        when x"6E" =>                                       -- n  DSR
                            if p(0) = 5 then
                                reply(O_OK, 0, 0);
                            elsif p(0) = 6 then
                                if m_org = '1' then r := cy - top; else r := cy; end if;
                                reply(O_CPR, r + 1, cx + 1);
                            end if;
                        when x"63" =>                                       -- c  DA
                            if p(0) = 0 then reply(O_DA1, 0, 0); end if;
                        when x"73" => save_cursor;                          -- s
                        when x"75" => restore_cursor(cur);                  -- u
                        when x"74" =>                                       -- t  size (6.7)
                            if p(0) = 18 then
                                reply(O_SIZE, last_r + 1, last_c + 1);
                            elsif FIXED_SIZE then
                                null;
                            elsif p(0) = 24 or p(0) = 25 or p(0) = 27
                                  or (p(0) = 26 and cfg_title = '1') then
                                resize_to(wide, p(0)(4 downto 0), S_IDLE);
                            elsif p(0) = 8 then
                                okay := p(1) = 0 or p(1) = 24 or p(1) = 25 or p(1) = 27
                                        or (p(1) = 26 and cfg_title = '1');
                                setting := wide;
                                if p(2) = 80 then setting := '0';
                                elsif p(2) = 132 then setting := '1';
                                elsif p(2) /= 0 then okay := false;
                                end if;
                                if setting /= wide and m_allow = '0' then okay := false; end if;
                                if okay then
                                    if p(1) = 0 then
                                        resize_to(setting, to_unsigned(last_r + 1, 5), S_IDLE);
                                    else
                                        resize_to(setting, p(1)(4 downto 0), S_IDLE);
                                    end if;
                                end if;
                            end if;
                        when others => null;
                    end case;
                end if;

            -- ---- printing ----------------------------------------------------
            when S_PRINT =>
                if wrap = '1' then
                    wrap <= '0';
                    if m_awm = '1' then
                        cx <= 0;
                        ret_scroll <= S_PRINT;
                        st <= S_INDEX;
                    end if;
                elsif m_irm = '1' and cx /= last_cy then
                    er <= to_unsigned(cy, 5);
                    c_up <= '0'; c_src <= last_cy - 1; c_dst <= last_cy;
                    c_n <= last_cy - cx;
                    f_whole <= '0';
                    f_row <= cy; f_erow <= cy; f_col <= cx; f_ecol <= cx;
                    ret_fill <= S_PUT;
                    st <= S_COPY1;
                else
                    st <= S_PUT;
                end if;

            when S_PUT =>
                if c_room = '1' then
                    we <= '1';
                    waddr <= cbase + to_unsigned(cx, 8);
                    wdata <= "00" & at & std_logic_vector(glyph);
                    if cx = last_cy then
                        wrap <= m_awm;
                    else
                        cx <= cx + 1;
                    end if;
                    st <= ret_print;
                end if;

            when S_REP =>
                if count = 0 then
                    st <= S_IDLE;
                else
                    count <= count - 1;
                    ret_print <= S_REP;
                    st <= S_PRINT;
                end if;

            -- ---- one line down or up, scrolling at the margin ------------------
            when S_INDEX =>
                wrap <= '0';
                if cy = bot then
                    s_top <= top; s_bot <= bot; s_up <= '1'; s_n <= 1;
                    h_push <= '1';
                    st <= S_SCROLL;
                else
                    if cy /= last_r then cy <= cy + 1; end if;
                    st <= ret_scroll;
                end if;

            when S_RINDEX =>
                wrap <= '0';
                st <= S_IDLE;
                if cy = top then
                    scroll(top, bot, '0', to_unsigned(1, 14), S_IDLE);
                elsif cy /= 0 then
                    cy <= cy - 1;
                end if;

            -- ---- erase cells ---------------------------------------------------
            when S_FILL =>
                er <= to_unsigned(f_row, 5);
                st <= S_FILL1;
            when S_FILL1 =>                     -- er -> ebase
                st <= S_FILL2;
                if f_whole = '1' and f_sel = '0' and f_col = 0
                   and (f_row /= f_erow or f_ecol = last_c) then
                    rmap(to_integer(page & er)) <= "00" & er_map(ROW_BITS-1 downto 0);
                end if;
            when S_FILL2 =>
                if f_sel = '0' or have = '1' then st <= S_FILL3; end if;
            when S_FILL3 =>
                if (f_sel = '0' and c_room = '1') or (f_sel = '1' and rd_ok = '1') then
                    if f_sel = '0' then
                        we <= '1'; waddr <= rd_x; wdata <= blank;
                    end if;
                    if f_row = f_erow and f_col = f_ecol then
                        st <= ret_fill;
                    elsif f_col = last_c then
                        f_col <= 0;
                        f_row <= f_row + 1;
                        st <= S_FILL;
                    else
                        f_col <= f_col + 1;
                    end if;
                end if;

            -- ---- scroll s_top..s_bot by s_n lines --------------------------------
            when S_SCROLL =>
                f_glyph <= to_unsigned(32, 10);
                if s_n = 0 then
                    st <= ret_scroll;
                else
                    s_n <= s_n - 1;
                    if s_up = '1' then er <= to_unsigned(s_top, 5);
                    else er <= to_unsigned(s_bot, 5); end if;
                    st <= S_ROT0;
                end if;
            when S_ROT0 =>
                s_tmp <= er_map;
                if s_top = s_bot then
                    st <= S_ROTEND;
                else
                    if s_up = '1' then er <= er + 1; else er <= er - 1; end if;
                    st <= S_ROT;
                end if;
            when S_ROT =>
                if s_up = '1' then
                    rmap(to_integer(page & (er - 1))) <= er_map;
                    if er = s_bot then st <= S_ROTEND; else er <= er + 1; end if;
                else
                    rmap(to_integer(page & (er + 1))) <= er_map;
                    if er = s_top then st <= S_ROTEND; else er <= er - 1; end if;
                end if;
            when S_ROTEND =>                    -- er is the exposed row
              if h_ok = '1' then
                if h_push = '1' and s_top = 0 and page = '0' then
                    -- off the top of the main page: into the scrollback
                    rmap(to_integer(page & er)) <= "00" & h_old(ROW_BITS-1 downto 0);
                    h_we <= '1'; h_waddr <= h_next; h_wdata <= s_tmp;
                    h_next <= h_next + 1;
                    if h_count /= HIST then h_count <= h_count + 1; end if;
                    -- what is looked at stays where it is, until it is the oldest line
                    if view /= 0 and view /= HIST then vw := view + 1; end if;
                else
                    rmap(to_integer(page & er)) <= "00" & s_tmp(ROW_BITS-1 downto 0);
                end if;
                f_row <= to_integer(er); f_erow <= to_integer(er);
                f_col <= 0; f_ecol <= last_c;
                f_whole <= '0';
                ret_fill <= S_SCROLL;
                st <= S_FILL;
              end if;

            -- ---- shift cells within row er, then erase f_col..f_ecol ------------
            when S_COPY1 => st <= S_COPY2;      -- er -> ebase
            when S_COPY2 =>
                if have = '1' then st <= S_COPY; end if;
            when S_COPY =>
                if c_n = 0 then
                    st <= S_COPYEND;
                elsif rd_ok = '1' then
                    c_n <= c_n - 1;
                    if c_up = '1' then
                        c_src <= c_src + 1; c_dst <= c_dst + 1;
                    else
                        c_src <= c_src - 1; c_dst <= c_dst - 1;
                    end if;
                end if;
            when S_COPYEND =>
                st <= S_FILL;

            -- ---- tabs ------------------------------------------------------------
            when S_TABF =>
                if count = 0 or cx = last_cy then
                    st <= S_IDLE;
                else
                    cx <= cx + 1; wrap <= '0';
                    if tabs(cx + 1) = '1' then count <= count - 1; end if;
                end if;
            when S_TABB =>
                wrap <= '0';
                if count = 0 or cx = 0 then
                    st <= S_IDLE;
                else
                    cx <= cx - 1;
                    if tabs(cx - 1) = '1' then count <= count - 1; end if;
                end if;

            -- ---- modes (6.6), one parameter per pass ----------------------------
            when S_MODE =>
                if final = x"68" then setting := '1'; else setting := '0'; end if;
                if idx = np or idx = 16 then
                    st <= S_IDLE;
                else
                    idx <= idx + 1;
                    st <= S_MODEW;
                    v := p(idx);
                    if priv = x"00" then
                        if v = 4 then m_irm <= setting;
                        elsif v = 20 then m_lnm <= setting;
                        end if;
                    else
                        case to_integer(v) is
                            when 1  => m_ckm <= setting;
                            when 3  =>
                                if m_allow = '1' and not FIXED_SIZE then
                                    resize_to(setting, to_unsigned(last_r + 1, 5), S_MODE);
                                end if;
                            when 5  => m_rev <= setting;
                            when 6  =>
                                m_org <= setting;
                                cx <= 0; wrap <= '0';
                                if setting = '1' then cy <= top; else cy <= 0; end if;
                            when 7  =>
                                m_awm <= setting;
                                if setting = '0' then wrap <= '0'; end if;
                            when 8  => m_arm <= setting;
                            when 12 => m_cblink <= setting;
                            when 25 => m_cshow <= setting;
                            when 38 =>
                                if not FIXED_SIZE then tek_enter <= setting and tek_ok; end if;
                            when 40 => m_allow <= setting;
                            when 66 => m_kpam <= setting;
                            when 67 => m_bkm <= not setting;
                            when 47 =>
                                if PAGES = 2 then page <= setting; end if;
                            when 1047 =>
                                if PAGES = 2 then
                                    if setting = '0' and page = '1' then
                                        erase_display(0, 0, last_r, last_c, S_LEAVE);
                                    else
                                        page <= setting;
                                    end if;
                                end if;
                            when 1048 =>
                                if setting = '1' then save_cursor; else restore_cursor(cur); end if;
                            when 1049 =>
                                if PAGES = 2 then
                                    if setting = '1' then
                                        save_cursor;
                                        page <= '1';
                                        erase_display(0, 0, last_r, last_c, S_MODEW);
                                    else
                                        page <= '0';
                                        restore_cursor(0);
                                    end if;
                                end if;
                            when others => null;
                        end case;
                    end if;
                end if;

            when S_MODEW =>
                settle;
                st <= S_MODE;

            when S_LEAVE =>                     -- the alternate page, once cleared
                page <= '0';
                st <= S_MODEW;

            -- ---- attributes (6.5), one parameter per pass -----------------------
            when S_SGR =>
                ext_n <= 0;
                if idx = np or idx = 16 then
                    st <= S_IDLE;
                else
                    v := p(idx);
                    idx <= idx + 1;
                    if colon(idx) = '1' then
                        null;                   -- belongs to something not known
                    elsif v >= 128 then
                        null;
                    else
                        case to_integer(v(6 downto 0)) is
                            when 0  => at <= ATTR_DEFAULT; at(37) <= at(37);
                            when 1  => at(28) <= '1';
                            when 2  => at(29) <= '1';
                            when 3  => at(30) <= '1';
                            when 4  =>
                                at(31) <= '1'; at(32) <= '0';
                                if idx < 15 and colon(idx + 1) = '1' then
                                    if p(idx + 1) = 0 then at(31) <= '0';
                                    elsif p(idx + 1) = 2 then at(31) <= '0'; at(32) <= '1';
                                    end if;
                                end if;
                            when 5  => at(33) <= '1';
                            when 7  => at(34) <= '1';
                            when 8  => at(35) <= '1';
                            when 9  => at(36) <= '1';
                            when 21 => at(31) <= '0'; at(32) <= '1';
                            when 22 => at(29 downto 28) <= "00";
                            when 23 => at(30) <= '0';
                            when 24 => at(32 downto 31) <= "00";
                            when 25 => at(33) <= '0';
                            when 27 => at(34) <= '0';
                            when 28 => at(35) <= '0';
                            when 29 => at(36) <= '0';
                            when 30 to 37 =>
                                at(17 downto 10) <= std_logic_vector(resize(v - 30, 8)); at(26) <= '0';
                            when 90 to 97 =>
                                at(17 downto 10) <= std_logic_vector(resize(v - 82, 8)); at(26) <= '0';
                            when 39 =>
                                at(17 downto 10) <= x"00"; at(26) <= '1';
                            when 40 to 47 =>
                                at(25 downto 18) <= std_logic_vector(resize(v - 40, 8)); at(27) <= '0';
                            when 100 to 107 =>
                                at(25 downto 18) <= std_logic_vector(resize(v - 92, 8)); at(27) <= '0';
                            when 49 =>
                                at(25 downto 18) <= x"00"; at(27) <= '1';
                            when 38 => ext_what <= "00"; ext_c <= colon(idx + 1); ext_w <= 1; st <= S_SGRX;
                            when 48 => ext_what <= "01"; ext_c <= colon(idx + 1); ext_w <= 1; st <= S_SGRX;
                            when 58 => ext_what <= "10"; ext_c <= colon(idx + 1); ext_w <= 1; st <= S_SGRX;
                            when others => null;
                        end case;
                    end if;
                end if;

            when S_SGRX =>      -- collect the arguments of 38, 48 and 58
                if idx = np or idx = 16 or (ext_c = '1' and colon(idx) = '0')
                   or (ext_c = '0' and ext_n = ext_w) then
                    st <= S_SGRC;
                else
                    if ext_n < 5 then ext(ext_n) <= p(idx); end if;
                    if ext_n = 0 then
                        if p(idx) = 5 then ext_w <= 2;
                        elsif p(idx) = 2 then ext_w <= 4;
                        end if;
                    end if;
                    ext_n <= ext_n + 1;
                    idx <= idx + 1;
                end if;

            when S_SGRC =>
                st <= S_SGR;
                okay := false;
                colour := (others => '0');
                if ext(0) = 5 and ext_n >= 2 then
                    okay := ext(1) < 256;
                    colour := ext(1)(7 downto 0);
                elsif ext(0) = 2 and ext_n >= 4 then
                    okay := true;
                    if ext_c = '1' and ext_n >= 5 then
                        colour := to_unsigned(16 + 36 * level(ext(2)) + 6 * level(ext(3))
                                              + level(ext(4)), 8);
                    else
                        colour := to_unsigned(16 + 36 * level(ext(1)) + 6 * level(ext(2))
                                              + level(ext(3)), 8);
                    end if;
                end if;
                if okay and ext_what = "00" then
                    at(17 downto 10) <= std_logic_vector(colour); at(26) <= '0';
                elsif okay and ext_what = "01" then
                    at(25 downto 18) <= std_logic_vector(colour); at(27) <= '0';
                end if;

            when S_REPLY =>
                if q_req = '0' then
                    q_req <= '1';
                    st <= S_IDLE;
                end if;
            end case;

            -- ================================================================
            -- Bytes to the host (7, 8).  A key or reply is written behind the
            -- buffer's end and becomes visible when complete, or not at all.
            -- ================================================================
            if rx_take = '1' and rx_rp /= rx_wp then
                rx_rp <= rx_rp + 1;
            end if;
            if k_valid = '1' and (k_repeat = '0' or m_arm = '1') then
                kp <= '1';
                kp_kind <= k_kind; kp_code <= k_code; kp_num <= k_num;
                kp_rep <= k_repeat;
                kp_mod <= k_ctrl & k_alt & k_shift;
                kp_click <= '0';
            elsif tek_click /= "000" and not FIXED_SIZE then
                kp <= '1';
                kp_kind <= K_CHAR; kp_code <= chr('l'); kp_mod <= "000"; kp_click <= '1';
                if tek_click(1) = '1' then kp_code <= chr('m'); end if;
                if tek_click(2) = '1' then kp_code <= chr('r'); end if;
            end if;

            case o_st is
            when O_IDLE =>
                o_pos <= 1; o_dig <= 0; rx_over <= '0';
                rx_wt <= rx_wp;
                if q_req = '1' then
                    q_req <= '0';
                    o_text <= q_text; o_a <= q_a; o_b <= q_b;
                    o_st <= O_RUN;
                elsif tek_req = '1' and not FIXED_SIZE then
                    tek_take <= '1';
                    o_bytes <= tek_reply;
                    o_left <= 5;
                    if tek_short = '1' then
                        o_bytes <= x"00" & tek_reply(47 downto 8);
                        o_left  <= 4;
                    end if;
                    o_st   <= O_TEK;
                elsif kp = '1' then
                    kp <= '0';
                    o_st <= O_RUN;
                    kk := kp_kind;
                    kc := kp_code;
                    none := false;
                    if kk = K_PAD and m_kpam = '0' then
                        kk := K_CHAR;
                        if kc = x"0D" then
                            kk := K_ENTER;
                        elsif kp_num = '0' then     -- the keypad's other legends
                            kk := K_CURSOR;
                            case kc is
                                when x"30" => kk := K_TILDE; kc := x"02";   -- 0 Insert
                                when x"31" => kc := chr('F');               -- 1 End
                                when x"32" => kc := chr('B');
                                when x"33" => kk := K_TILDE; kc := x"06";   -- 3 Page Down
                                when x"34" => kc := chr('D');
                                when x"36" => kc := chr('C');
                                when x"37" => kc := chr('H');
                                when x"38" => kc := chr('A');
                                when x"39" => kk := K_TILDE; kc := x"05";   -- 9 Page Up
                                when x"2E" => kk := K_CHAR; kc := x"7F";    -- . Delete
                                when others => kk := K_CHAR;
                            end case;
                            if kp_code = x"35" then     -- 5 has none
                                o_st <= O_IDLE;
                                none := true;
                            end if;
                        end if;
                    end if;
                    o_fin <= kc;
                    o_a <= to_integer(kp_mod) + 1;
                    o_b <= to_integer(kp_mod) + 1;
                    o_text <= O_BYTE;
                    case kk is
                        when K_ENTER =>
                            o_fin <= x"0D";
                            if m_lnm = '1' then o_text <= O_CRLF; end if;
                        when K_TAB =>
                            o_fin <= x"09";
                            if kp_mod(0) = '1' then o_fin <= chr('Z'); o_text <= O_CSI; end if;
                        when K_BS =>
                            if m_bkm = '1' then o_fin <= x"7F"; else o_fin <= x"08"; end if;
                        when K_CURSOR =>
                            if kp_mod /= 0 then o_text <= O_CSIMOD;
                            elsif m_ckm = '1' then o_text <= O_SS3;
                            else o_text <= O_CSI;
                            end if;
                        when K_PF =>
                            if kp_mod /= 0 then o_text <= O_CSIMOD; else o_text <= O_SS3; end if;
                        when K_TILDE =>
                            o_a <= to_integer(unsigned(kc));
                            if kp_mod /= 0 then o_text <= O_TILMOD; else o_text <= O_TILDE; end if;
                        when K_PAD =>
                            o_text <= O_SS3;
                            if kc = x"0D" then o_fin <= chr('M');
                            else o_fin <= std_logic_vector(unsigned(kc) + 64);  -- 0 -> p, . -> n
                            end if;
                        when others => null;
                    end case;
                    -- Alt sends ESC first, unless the sequence carries the modifiers
                    if kp_mod(1) = '1' and not none and (kk = K_CHAR or kk = K_ENTER or kk = K_BS
                                                         or kk = K_TAB) then
                        o_st <= O_ESC;
                    end if;
                    if kp_mod = "001" and tek_used = '1' and kk = K_CURSOR and kc = x"48" then
                        o_st <= O_IDLE;                 -- Shift-Home
                        tek_home <= not kp_rep;
                    elsif tek_gin = '1' and kk = K_CURSOR and kc(7 downto 3) = "01000"
                            and kc(2 downto 0) >= "001" and kc(2 downto 0) <= "100" then
                        o_st <= O_IDLE;                 -- the crosshair: A up, B down, C right, D left
                        tek_move(4) <= kp_mod(0);
                        tek_move(to_integer(unsigned(kc(2 downto 0))) - 1) <= '1';
                    -- the view: half a screen or a line, not sent; other keys end it
                    elsif kp_mod = "001" and ((kk = K_TILDE and (kc = x"05" or kc = x"06"))
                                           or (kk = K_CURSOR and (kc = x"41" or kc = x"42"))) then
                        o_st <= O_IDLE;
                        step := to_unsigned(1, HIST_BITS);
                        if kk = K_TILDE then step := to_unsigned((last_r + 1) / 2, HIST_BITS); end if;
                        if tek_shown = '1' then         -- the 4014's PAGE key, or nothing
                            if kc = x"06" then tek_page <= not kp_rep; end if;
                        elsif kc = x"05" or kc = x"41" then
                            if h_count - view < step then vw := h_count; else vw := vw + step; end if;
                        elsif vw < step then
                            vw := (others => '0');
                        else
                            vw := vw - step;
                        end if;
                    elsif kp_mod = "101" and kk = K_TILDE and (kc = x"05" or kc = x"06") then
                        o_st <= O_IDLE;                 -- Ctrl and Shift: all the way
                        if tek_shown = '0' then
                            if kc = x"05" then vw := h_count; else vw := (others => '0'); end if;
                        end if;
                    else
                        vw := (others => '0');
                        if tek_gin = '1' then           -- only keys that are one byte
                            o_st <= O_IDLE;
                            if kp_mod(1) = '0' and not none and (kk = K_CHAR or kk = K_ENTER or kk = K_BS
                                                                 or (kk = K_TAB and kp_mod(0) = '0')) then
                                o_st <= O_GIN;
                            end if;
                        elsif kp_click = '1' then       -- the crosshair has gone in the meantime
                            o_st <= O_IDLE;
                        end if;
                    end if;
                end if;

            when O_GIN =>
                o_bytes <= tek_reply(47 downto 8) & o_fin;
                o_left  <= 5;
                o_st    <= O_IDLE;
                if tek_gin = '0' then               -- the host has just ended GIN mode: the key
                    kp <= '1';                      -- comes after the reply, as any other
                elsif room = '1' then
                    o_st <= O_TEK;
                end if;

            when O_ESC =>
                send(x"1B");
                o_st <= O_RUN;

            when O_RUN =>
                ch := TEXTS(o_text)(o_pos);
                o_pos <= o_pos + 1;
                case ch is
                    when ' ' => o_st <= O_END; o_pos <= o_pos;
                    when 'C' | 'S' =>
                        if eight = '1' and utf8 = '0' then
                            if ch = 'C' then send(x"9B"); else send(x"8F"); end if;
                        else
                            send(x"1B");
                            if ch = 'C' then o_2nd <= chr('['); else o_2nd <= chr('O'); end if;
                            o_st <= O_SECOND;
                        end if;
                    when 'A' | 'B' =>
                        if ch = 'A' then num := o_a; else num := o_b; end if;
                        o_pos <= o_pos;
                        if o_dig = 0 then
                            if num >= 100 then send(x"31"); end if;
                            o_dig <= 1;
                        elsif o_dig = 1 then
                            if num >= 10 then
                                send(std_logic_vector(to_unsigned(48 + (num / 10) mod 10, 8)));
                            end if;
                            o_dig <= 2;
                        else
                            send(std_logic_vector(to_unsigned(48 + num mod 10, 8)));
                            o_dig <= 0;
                            o_pos <= o_pos + 1;
                        end if;
                    when '#' => send(o_fin);
                    when 'L' => send(x"0A");
                    when others => send(chr(ch));
                end case;

            when O_SECOND =>
                send(o_2nd);
                o_st <= O_RUN;

            when O_TEK =>
                send(o_bytes(7 downto 0));
                o_bytes <= x"00" & o_bytes(47 downto 8);
                if o_left = 0 then o_st <= O_END; else o_left <= o_left - 1; end if;

            when O_END =>
                if rx_over = '0' then rx_wp <= rx_wt; end if;
                o_st <= O_IDLE;
            end case;

            if rx_flush = '1' then
                rx_rp <= (others => '0'); rx_wp <= (others => '0');
                rx_wt <= (others => '0');
                o_st <= O_IDLE; kp <= '0'; q_req <= '0';
            end if;

            if page = '1' then vw := (others => '0'); end if;   -- no scrollback there
            view <= vw;

            if m_ready = '0' or dead = '1' then clean <= '0'; end if;

            if rst_q(1) = '0' then
                view <= (others => '0');
                st <= S_RIS; ps <= P_GROUND;
                rd_q <= '0';
                rx_rp <= (others => '0'); rx_wp <= (others => '0');
                rx_wt <= (others => '0');
                o_st <= O_IDLE; kp <= '0'; q_req <= '0';
            end if;
        end if;
    end process;
end architecture rtl;
