-- sdram_checker.vhd - SIMULATION ONLY. Compares every byte the Z-80 reads from
-- SDRAM, at the clk edge at which the T80 takes it, with what was last written
-- to that address by the CPU or by anything else (seen at the SDRAM request).
-- Same 1 MB model and same start contents as sdram_cdc_fake.vhd.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdram_checker is
    port (
        clk     : in std_logic;
        -- the CPU's cycle: its clock enable, WAIT, "memory cycle to SDRAM" and strobes
        cen, wait_n, busak_n, in_sdram, rd_n, wr_n : in std_logic;
        phys    : in std_logic_vector(27 downto 0);
        din     : in std_logic_vector(7 downto 0);      -- read by the CPU
        dout    : in std_logic_vector(7 downto 0);
        -- the request to the controller, whoever makes it
        we      : in std_logic;
        addr    : in std_logic_vector(26 downto 0);
        wdata   : in std_logic_vector(7 downto 0);
        -- totals
        reads, errors, hits : out natural;
        hit     : in std_logic                          -- this read came from the cache
    );
end entity;

architecture sim of sdram_checker is
begin
    process (clk)
        type mem_t is array (0 to 2**20-1) of std_logic_vector(7 downto 0);
        impure function ramp return mem_t is
            variable m : mem_t;
        begin
            for i in m'range loop m(i) := std_logic_vector(to_unsigned(i mod 256, 8)); end loop;
            return m;
        end function;
        variable mem : mem_t := ramp;
        variable nr, ne, nh : natural := 0;
        variable a : natural;
    begin
        if rising_edge(clk) then
            if we = '1' then
                mem(to_integer(unsigned(addr(19 downto 0)))) := wdata;
            end if;
            if in_sdram = '1' and (rd_n = '0' or wr_n = '0') then
                a := to_integer(unsigned(phys(19 downto 0)));
                if wr_n = '0' then
                    mem(a) := dout;             -- may still be on its way to the SDRAM
                elsif cen = '1' and wait_n = '1' and busak_n = '1' then
                    nr := nr + 1;
                    if hit = '1' then nh := nh + 1; end if;
                    if din /= mem(a) then
                        ne := ne + 1;
                        if ne <= 5 then
                            report "SDRAM CHECK: the CPU read " & to_hstring(din) & " at " & to_hstring(phys)
                                 & ", not " & to_hstring(mem(a)) severity error;
                        end if;
                    end if;
                end if;
            end if;
            reads <= nr;  errors <= ne;  hits <= nh;
        end if;
    end process;
end architecture;
