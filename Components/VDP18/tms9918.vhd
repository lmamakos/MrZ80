-- SPDX-License-Identifier: GPL-3.0-or-later
--
-- tms9918.vhd -- a TMS9918A video display processor on the core's raster, with its 16 KB
-- of video memory in the on-chip RAM (doc/TMS9918_DESIGN.md).
--
-- The picture is made by vdp18 (vdp18_*.vhd, see PROVENANCE.md): vdp18_ctrl, _addr_mux,
-- _pattern and _sprite.  This file takes the place of its other parts:
--   * the CPU interface.  Reads and writes of the video memory are done at once, between
--     the reads for the picture, and not in the chip's own time slots, 6 us apart.
--   * the counters.  A line of the VDP takes 2 lines of the raster, 2500 clocks: 342
--     pixels of 7 clocks, then a pause.  There are no lines besides the ones that matter,
--     -3 to 192.
--   * the colors, and a buffer of two lines, one written while the other is shown.
--
-- Picture: 256x192 at twice the size, x 224-735, y 78-461; the backdrop color around it.
--
-- Ports ("mode"): 0 data, 1 control and status, as in TI's data manual.
-- n_rd and n_wr are low for several clocks and qualified by the address decode.
-- The video memory: while v_req is high the device wants the RAM's port, and v_gnt says that
-- it has it in this clock; v_q follows by one clock.  v_gnt may be low in every other clock.
-- hpos and vpos are the raster position (vt_timing).  The colors follow it by 9 clocks,
-- like those of every other source.
-- With enable low the device is held in reset.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.vdp18_pack.all;

entity tms9918 is
    port (
        clk     : in  std_logic;
        n_reset : in  std_logic;
        enable  : in  std_logic;
        hpos    : in  unsigned(10 downto 0);
        vpos    : in  unsigned(9 downto 0);
        -- Z-80
        mode    : in  std_logic;
        n_rd    : in  std_logic;
        n_wr    : in  std_logic;
        wdata   : in  std_logic_vector(7 downto 0);
        rdata   : out std_logic_vector(7 downto 0);
        n_int   : out std_logic;
        -- video memory
        v_req   : out std_logic;
        v_gnt   : in  std_logic;
        v_addr  : out std_logic_vector(13 downto 0);
        v_data  : out std_logic_vector(7 downto 0);
        v_we    : out std_logic;
        v_q     : in  std_logic_vector(7 downto 0);
        -- to vt_display
        show    : out std_logic;                -- the display is on (register 1, 40h)
        r, g, b : out std_logic_vector(7 downto 0)
    );
end entity tms9918;

architecture rtl of tms9918 is
    attribute ramstyle : string;

    constant X0         : natural := 224;       -- the picture's place on the raster
    constant Y0         : natural := 78;
    constant LINE_FIRST : integer := -3;
    constant V_FIRST    : natural := Y0 - 2 + 2 * LINE_FIRST;   -- raster line where it begins
    constant V_LAST     : natural := Y0 - 2 + 2 * 192;

    signal rst    : boolean := true;

    -- ---- Z-80 ---------------------------------------------------------------------
    type regs_t is array (0 to 7) of std_logic_vector(0 to 7);
    signal regs   : regs_t := (others => (others => '0'));
    signal rd_q, wr_q, mode_q : std_logic := '0';               -- the access, 1 clock ago
    signal wdata_q : std_logic_vector(7 downto 0) := (others => '0');
    signal first  : std_logic_vector(7 downto 0) := (others => '0');    -- of two control bytes
    signal second : std_logic := '0';                           -- the other one is next
    signal addr   : unsigned(13 downto 0) := (others => '0');
    signal ahead  : std_logic_vector(7 downto 0) := (others => '0');    -- what a data read returns
    signal want_wr, want_rd : std_logic := '0';
    signal status_now, status_rd : std_logic_vector(7 downto 0) := (others => '0');
    signal f_int, f_5th, f_coll  : std_logic := '0';
    signal num_5th : std_logic_vector(0 to 4) := (others => '0');

    -- ---- video memory ----------------------------------------------------------------
    type op_t is (OP_NONE, OP_WRITE, OP_READ, OP_VDP);
    signal op     : op_t := OP_NONE;                            -- waits for the port
    signal op_q   : op_t := OP_NONE;                            -- had it in the last clock
    signal vdp_due : std_logic := '0';                          -- the picture needs a byte
    signal vdp_q  : std_logic_vector(0 to 7) := (others => '0');

    -- ---- registers, decoded ---------------------------------------------------------
    signal opmode : opmode_t;
    signal blank, size1, mag1 : boolean;
    signal text   : std_logic;
    signal backdrop : std_logic_vector(0 to 3);

    -- ---- counters ------------------------------------------------------------------
    signal run    : std_logic := '0';
    signal div    : natural range 0 to 6 := 0;
    signal pix    : hv_t := (others => '0');
    signal line   : hv_t := (others => '0');
    signal en_pix, en_acc, vert_inc : boolean;
    signal new_line, new_addr : boolean;        -- the next clock begins a line, has another vdp_a
    signal n_vsync : std_logic := '1';

    -- ---- vdp18 -----------------------------------------------------------------------
    signal acc         : access_t;
    signal vert_active, hor_active, stop_sprite, irq : boolean;
    signal vdp_a       : std_logic_vector(0 to 13);
    signal pat_table   : std_logic_vector(0 to 9);
    signal pat_name    : std_logic_vector(0 to 7);
    signal pat_col     : std_logic_vector(0 to 3);
    signal spr_num     : std_logic_vector(0 to 4);
    signal spr_line    : std_logic_vector(0 to 3);
    signal spr_name    : std_logic_vector(0 to 7);
    signal s0, s1, s2, s3 : std_logic_vector(0 to 3);
    signal spr_5th, spr_coll : boolean;
    signal spr_5th_num : std_logic_vector(0 to 4);

    -- ---- picture --------------------------------------------------------------------
    signal color    : std_logic_vector(0 to 3);
    type buf_t is array (0 to 511) of std_logic_vector(0 to 3);     -- odd line, column
    signal buf      : buf_t := (others => (others => '0'));
    attribute ramstyle of buf : signal is "M10K, no_rw_check";
    signal buf_we   : std_logic := '0';
    signal buf_wa, buf_ra : unsigned(8 downto 0) := (others => '0');
    signal buf_d, buf_q   : std_logic_vector(0 to 3) := (others => '0');
    signal text_line : std_logic_vector(0 to 1) := "00";            -- the line is in text mode
    signal vis6, vis7, vis8, pic6, pic7 : std_logic := '0';
    signal idx      : std_logic_vector(0 to 3) := (others => '0');

    type palette_t is array (0 to 15) of std_logic_vector(23 downto 0);
    constant PALETTE : palette_t := (
        x"000000", x"000000", x"21C842", x"5EDC78", x"5455ED", x"7D76FC", x"D4524D", x"42EBF5",
        x"FC5554", x"FF7978", x"D4C154", x"E6CE80", x"21B03B", x"C95BBA", x"CCCCCC", x"FFFFFF");
begin
    process (clk)
    begin
        if rising_edge(clk) then
            rst <= n_reset = '0' or enable = '0';
        end if;
    end process;

    -- ---- registers -------------------------------------------------------------------
    process (regs)
        variable m : std_logic_vector(0 to 2);
    begin
        m := regs(1)(3) & regs(1)(4) & regs(0)(6);              -- M1 M2 M3
        case m is
            when "000"  => opmode <= OPMODE_GRAPH1;
            when "001"  => opmode <= OPMODE_GRAPH2;
            when "010"  => opmode <= OPMODE_MULTIC;
            when others => opmode <= OPMODE_TEXTM;
        end case;
    end process;
    text     <= '1' when opmode = OPMODE_TEXTM else '0';
    blank    <= regs(1)(1) = '0';
    size1    <= regs(1)(6) = '1';
    mag1     <= regs(1)(7) = '1';
    backdrop <= regs(7)(4 to 7);
    show     <= regs(1)(1);
    n_int    <= not (f_int and regs(1)(2));

    -- ---- the Z-80's accesses ------------------------------------------------------------
    -- Writes, and what follows a read, are done at the end of the access.  The status is
    -- taken and its flags are cleared at the beginning, so that none is lost.
    status_now <= f_int & f_5th & f_coll & num_5th;
    rdata      <= status_rd when mode = '1' else ahead;
    v_req      <= '0' when op = OP_NONE else '1';
    v_we       <= '1' when op = OP_WRITE else '0';

    process (clk)
        variable wr_end, rd_end, clear : boolean;
        variable next_addr : unsigned(13 downto 0);
    begin
        if rising_edge(clk) then
            wr_q    <= not n_wr;
            rd_q    <= not n_rd;
            if n_wr = '0' or n_rd = '0' then
                mode_q  <= mode;
                wdata_q <= wdata;
            end if;
            wr_end := wr_q = '1' and n_wr = '1';
            rd_end := rd_q = '1' and n_rd = '1';
            clear  := n_rd = '0' and rd_q = '0' and mode = '1';

            -- one access at a time, the picture's first.  Its byte is used 7 clocks after
            -- vdp_due at the earliest (vert_inc), and is there in time even if an access of
            -- the Z-80 has just begun and v_gnt makes both of them wait
            next_addr := addr;
            op_q      <= OP_NONE;
            if op = OP_NONE then
                if vdp_due = '1' then
                    op        <= OP_VDP;
                    v_addr    <= vdp_a;
                elsif want_wr = '1' then
                    want_wr   <= '0';
                    op        <= OP_WRITE;
                    v_addr    <= std_logic_vector(addr);
                    v_data    <= ahead;         -- a write goes through it too
                    next_addr := addr + 1;
                elsif want_rd = '1' then
                    want_rd   <= '0';
                    op        <= OP_READ;
                    v_addr    <= std_logic_vector(addr);
                    next_addr := addr + 1;
                end if;
            elsif v_gnt = '1' then
                op   <= OP_NONE;
                op_q <= op;
            end if;
            if op_q = OP_READ then ahead <= v_q; end if;
            if op_q = OP_VDP  then vdp_q <= v_q; end if;
            if new_addr then
                vdp_due <= '1';
            elsif op = OP_NONE then
                vdp_due <= '0';
            end if;

            if wr_end and mode_q = '0' then
                ahead   <= wdata_q;
                want_wr <= '1';
                second  <= '0';
            elsif rd_end then
                want_rd <= not mode_q;
                second  <= '0';
            elsif wr_end and second = '0' then
                first   <= wdata_q;
                second  <= '1';
            elsif wr_end then
                second  <= '0';
                if wdata_q(7) = '1' then
                    regs(to_integer(unsigned(wdata_q(2 downto 0)))) <= first;
                else
                    next_addr := unsigned(wdata_q(5 downto 0)) & unsigned(first);
                    want_rd   <= not wdata_q(6);
                end if;
            end if;
            addr <= next_addr;

            if clear then
                status_rd <= status_now;
                f_int <= '0'; f_5th <= '0'; f_coll <= '0';
            end if;
            if irq then f_int <= '1'; end if;
            if spr_coll then f_coll <= '1'; end if;
            if spr_5th and (f_5th = '0' or clear) then
                f_5th   <= '1';
                num_5th <= spr_5th_num;
            end if;

            if rst then
                regs    <= (others => (others => '0'));
                second  <= '0';
                want_wr <= '0'; want_rd <= '0';
                op      <= OP_NONE;
                f_int   <= '0'; f_5th <= '0'; f_coll <= '0';
                num_5th <= (others => '0');
            end if;
        end if;
    end process;

    -- ---- counters --------------------------------------------------------------------
    en_pix   <= run = '1' and div = 6;
    en_acc   <= en_pix and pix(8) = '1';
    vert_inc <= en_pix and pix = hv_vertical_inc_c;
    new_line <= hpos = 0 and vpos(0) = '0' and vpos >= V_FIRST and vpos <= V_LAST;
    new_addr <= new_line or en_acc or vert_inc; -- vert_inc: the first sprite, in mid-access

    process (clk)
    begin
        if rising_edge(clk) then
            n_vsync <= '1';
            if vpos = V_FIRST - 1 then          -- between two pictures
                n_vsync <= '0';
                line    <= to_signed(LINE_FIRST - 1, 9);
            end if;
            if run = '1' then
                if div = 6 then
                    div <= 0;
                    pix <= pix + 1;
                    if pix = hv_last_pix_graph_c or (text = '1' and pix = hv_last_pix_text_c) then
                        run <= '0';
                    end if;
                    if pix = hv_vertical_inc_c then line <= line + 1; end if;
                else
                    div <= div + 1;
                end if;
            end if;
            if new_line then
                run <= '1';
                div <= 0;
                if text = '1' then pix <= hv_first_pix_text_c; else pix <= hv_first_pix_graph_c; end if;
            end if;
        end if;
    end process;

    -- ---- vdp18 -------------------------------------------------------------------------
    ctrl : entity work.vdp18_ctrl
        port map (
            clk_i => clk, clk_en_5m37_i => en_pix, reset_i => rst, opmode_i => opmode,
            num_pix_i => pix, num_line_i => line, vert_inc_i => vert_inc,
            reg_blank_i => blank, reg_size1_i => size1, stop_sprite_i => stop_sprite,
            clk_en_acc_o => open, access_type_o => acc,
            vert_active_o => vert_active, hor_active_o => hor_active, irq_o => irq);

    addr_mux : entity work.vdp18_addr_mux
        port map (
            access_type_i => acc, opmode_i => opmode, num_line_i => line,
            reg_ntb_i => regs(2)(4 to 7), reg_ctb_i => regs(3), reg_pgb_i => regs(4)(5 to 7),
            reg_satb_i => regs(5)(1 to 7), reg_spgb_i => regs(6)(5 to 7), reg_size1_i => size1,
            cpu_vram_a_i => (others => '0'), pat_table_i => pat_table, pat_name_i => pat_name,
            spr_num_i => spr_num, spr_line_i => spr_line, spr_name_i => spr_name,
            vram_a_o => vdp_a);

    pattern : entity work.vdp18_pattern
        port map (
            clk_i => clk, clk_en_5m37_i => en_pix, clk_en_acc_i => en_acc, reset_i => rst,
            opmode_i => opmode, access_type_i => acc, num_line_i => line, vram_d_i => vdp_q,
            vert_inc_i => vert_inc, vsync_n_i => n_vsync,
            reg_col1_i => regs(7)(0 to 3), reg_col0_i => backdrop,
            pat_table_o => pat_table, pat_name_o => pat_name, pat_col_o => pat_col);

    sprite : entity work.vdp18_sprite
        port map (
            clk_i => clk, clk_en_5m37_i => en_pix, clk_en_acc_i => en_acc, reset_i => rst,
            access_type_i => acc, num_pix_i => pix, num_line_i => line, vram_d_i => vdp_q,
            vert_inc_i => vert_inc, reg_size1_i => size1, reg_mag1_i => mag1,
            spr_5th_o => spr_5th, spr_5th_num_o => spr_5th_num, stop_sprite_o => stop_sprite,
            spr_coll_o => spr_coll, spr_num_o => spr_num, spr_line_o => spr_line,
            spr_name_o => spr_name,
            spr0_col_o => s0, spr1_col_o => s1, spr2_col_o => s2, spr3_col_o => s3);

    -- ---- the line buffers ------------------------------------------------------------------
    color <= backdrop when not (hor_active and vert_active) else
             s0 when s0 /= "0000" else s1 when s1 /= "0000" else
             s2 when s2 /= "0000" else s3 when s3 /= "0000" else
             pat_col when pat_col /= "0000" else backdrop;

    process (clk)
    begin
        if rising_edge(clk) then
            buf_we <= '0';
            if en_pix and pix >= 0 then
                buf_we <= '1';
                text_line(to_integer(unsigned'("" & line(8)))) <= text;
            end if;
            if text = '1' then                  -- 240 pixels, in the middle
                buf_wa <= line(8) & (unsigned(pix(1 to 8)) + 8);
            else
                buf_wa <= line(8) & unsigned(pix(1 to 8));
            end if;
            buf_d  <= color;
            if buf_we = '1' then buf(to_integer(buf_wa)) <= buf_d; end if;
            buf_q <= buf(to_integer(buf_ra));                                   -- 7
        end if;
    end process;

    -- ---- the picture --------------------------------------------------------------------------
    process (clk)
        variable x, y : integer range -512 to 2047;
        variable col  : signed(11 downto 0);
        variable odd  : natural range 0 to 1;
    begin
        if rising_edge(clk) then
            if regs(1)(1) = '1' then            -- at rest while it is not shown
                -- 6
                x := to_integer(hpos) - 5;
                y := to_integer(vpos) - Y0;
                vis6 <= '0';
                if x >= 0 and x < 960 and vpos < 540 then vis6 <= '1'; end if;
                col := to_signed(x - X0, 12);
                odd := (y / 2) mod 2;
                buf_ra <= to_unsigned(odd, 1) & unsigned(col(8 downto 1));
                pic6 <= '0';
                if y >= 0 and y < 384 then
                    if text_line(odd) = '1' then
                        if x >= X0 + 16 and x < X0 + 496 then pic6 <= '1'; end if;
                    elsif x >= X0 and x < X0 + 512 then
                        pic6 <= '1';
                    end if;
                end if;
                -- 7
                vis7 <= vis6;
                pic7 <= pic6;
                -- 8
                vis8 <= vis7;
                if pic7 = '1' then idx <= buf_q; else idx <= backdrop; end if;
                -- 9
                if vis8 = '1' then
                    r <= PALETTE(to_integer(unsigned(idx)))(23 downto 16);
                    g <= PALETTE(to_integer(unsigned(idx)))(15 downto 8);
                    b <= PALETTE(to_integer(unsigned(idx)))(7 downto 0);
                else
                    r <= x"00"; g <= x"00"; b <= x"00";
                end if;
            end if;
        end if;
    end process;
end architecture rtl;
