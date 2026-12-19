library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity cpu_tb is
end entity;

architecture test of cpu_tb is
  type program_t is array (0 to 63) of std_logic_vector(7 downto 0);
  type programs_t is array (0 to 9) of program_t;

  function make_programs return programs_t is
    variable p : programs_t := (others => (others => x"00"));
    variable normal : program_t := (others => x"00");
  begin
    normal(0) := x"48"; normal(1) := x"BB"; normal(2) := x"10";
    normal(10) := x"48"; normal(11) := x"B8";
    normal(12) := x"88"; normal(13) := x"77"; normal(14) := x"66"; normal(15) := x"55";
    normal(16) := x"44"; normal(17) := x"33"; normal(18) := x"22"; normal(19) := x"11";
    normal(20) := x"48"; normal(21) := x"89"; normal(22) := x"03";
    normal(23) := x"48"; normal(24) := x"B8";
    normal(33) := x"48"; normal(34) := x"8B"; normal(35) := x"03";
    normal(36) := x"F4";
    for i in 0 to 4 loop
      p(i) := normal;
    end loop;
    p(1)(2) := x"18"; -- Last valid start address.
    p(2)(2) := x"19"; -- Extends beyond the region.
    p(3)(2) := x"0F"; -- Below the region.
    for i in 2 to 9 loop
      p(4)(i) := x"FF"; -- Wraps the 64-bit address space.
    end loop;
    p(5)(0) := x"90"; -- Unsupported instruction.
    for i in 0 to 5 loop
      p(6)(i * 10) := x"48";
      p(6)(i * 10 + 1) := x"B8";
    end loop;
    p(6)(60) := x"48"; p(6)(61) := x"B8";
    p(7) := normal;
    p(7)(22) := x"00"; -- Unsupported addressing mode.
    p(8) := normal;
    p(8)(2) := x"XX"; -- Unknown instruction-stream bits must fail closed.
    p(9) := normal;
    p(9)(2) := x"19";
    p(9)(21) := x"8B"; -- Out-of-bounds load.
    return p;
  end function;

  constant programs : programs_t := make_programs;
  signal clk : std_logic := '0';
  signal reset : std_logic := '1';
  signal scenario : natural range 0 to 9 := 0;
  signal address : natural range 0 to 64;
  signal instruction : std_logic_vector(7 downto 0);
  signal rax, rbx : std_logic_vector(63 downto 0);
  signal halted, fault : std_logic;
begin
  clk <= not clk after 5 ns;
  instruction <= programs(scenario)(address) when address < 64 else x"00";

  dut : entity work.cpu
    generic map (PROGRAM_BYTES => 64, DATA_BASE => x"0000000000000010", DATA_BYTES => 16)
    port map (clk, reset, address, instruction, rax, rbx, halted, fault);

  process
  begin
    for test_case in 0 to 9 loop
      scenario <= test_case;
      reset <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
      assert halted = '0' and fault = '0' and rax = x"0000000000000000"
        report "reset failed" severity failure;
      reset <= '0';
      for cycle in 0 to 100 loop
        wait until rising_edge(clk);
        wait for 1 ns;
        exit when halted = '1' or fault = '1';
      end loop;
      if test_case <= 1 then
        assert halted = '1' and fault = '0' and rax = x"1122334455667788"
          report "valid program failed" severity failure;
      else
        assert fault = '1' and halted = '0'
          report "invalid program did not fault" severity failure;
      end if;
      wait until rising_edge(clk);
      wait for 1 ns;
      if test_case <= 1 then
        assert halted = '1' and fault = '0' report "halt was not sticky" severity failure;
      else
        assert fault = '1' and halted = '0' report "fault was not sticky" severity failure;
      end if;
    end loop;
    report "CPU simulation tests passed" severity note;
    finish;
  end process;
end architecture;
