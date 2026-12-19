library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cpu is
  generic (
    PROGRAM_BYTES : positive;
    DATA_BASE     : std_logic_vector(63 downto 0);
    DATA_BYTES    : positive
  );
  port (
    clk                 : in  std_logic;
    reset               : in  std_logic;
    instruction_address : out natural range 0 to PROGRAM_BYTES;
    instruction_byte    : in  std_logic_vector(7 downto 0);
    rax_out             : out std_logic_vector(63 downto 0);
    rbx_out             : out std_logic_vector(63 downto 0);
    halted              : out std_logic;
    fault               : out std_logic
  );
end entity;

architecture simulation of cpu is
  type memory_t is array (0 to DATA_BYTES - 1) of std_logic_vector(7 downto 0);
  type state_t is (fetch, opcode, immediate, modrm, stopped);
  signal memory : memory_t := (others => (others => '0'));
  signal state : state_t := fetch;
  signal pc : natural range 0 to PROGRAM_BYTES := 0;
  signal rax, rbx, immediate_value : std_logic_vector(63 downto 0) := (others => '0');
  signal immediate_index : natural range 0 to 7 := 0;
  signal target_rbx, is_load : boolean := false;
  signal halted_reg, fault_reg : std_logic := '0';
begin
  assert DATA_BYTES >= 8 report "DATA_BYTES must be at least eight" severity failure;
  assert not is_x(DATA_BASE) report "DATA_BASE must be known" severity failure;

  instruction_address <= pc;
  rax_out <= rax;
  rbx_out <= rbx;
  halted <= halted_reg;
  fault <= fault_reg;

  process (clk)
    variable assembled : std_logic_vector(63 downto 0);
    variable offset : unsigned(63 downto 0);
    variable index : natural;
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state <= fetch;
        pc <= 0;
        rax <= (others => '0');
        rbx <= (others => '0');
        immediate_value <= (others => '0');
        immediate_index <= 0;
        target_rbx <= false;
        is_load <= false;
        halted_reg <= '0';
        fault_reg <= '0';
        memory <= (others => (others => '0'));
      elsif state /= stopped then
        if pc = PROGRAM_BYTES or is_x(instruction_byte) then
          fault_reg <= '1';
          state <= stopped;
        else
          pc <= pc + 1;
          case state is
            when fetch =>
              case instruction_byte is
                when x"48" => state <= opcode;
                when x"F4" =>
                  halted_reg <= '1';
                  state <= stopped;
                when others =>
                  fault_reg <= '1';
                  state <= stopped;
              end case;
            when opcode =>
              case instruction_byte is
                when x"B8" | x"BB" =>
                  target_rbx <= instruction_byte = x"BB";
                  immediate_index <= 0;
                  immediate_value <= (others => '0');
                  state <= immediate;
                when x"89" | x"8B" =>
                  is_load <= instruction_byte = x"8B";
                  state <= modrm;
                when others =>
                  fault_reg <= '1';
                  state <= stopped;
              end case;
            when immediate =>
              assembled := immediate_value;
              assembled(immediate_index * 8 + 7 downto immediate_index * 8) := instruction_byte;
              immediate_value <= assembled;
              if immediate_index = 7 then
                if target_rbx then
                  rbx <= assembled;
                else
                  rax <= assembled;
                end if;
                state <= fetch;
              else
                immediate_index <= immediate_index + 1;
              end if;
            when modrm =>
              if instruction_byte /= x"03" or
                 unsigned(rbx) < unsigned(DATA_BASE) or
                 unsigned(rbx) > unsigned'(x"FFFFFFFFFFFFFFF8") then
                fault_reg <= '1';
                state <= stopped;
              else
                offset := unsigned(rbx) - unsigned(DATA_BASE);
                if offset > to_unsigned(DATA_BYTES - 8, 64) then
                  fault_reg <= '1';
                  state <= stopped;
                else
                  index := to_integer(offset);
                  if is_load then
                    for i in 0 to 7 loop
                      assembled(i * 8 + 7 downto i * 8) := memory(index + i);
                    end loop;
                    rax <= assembled;
                  else
                    for i in 0 to 7 loop
                      memory(index + i) <= rax(i * 8 + 7 downto i * 8);
                    end loop;
                  end if;
                  state <= fetch;
                end if;
              end if;
            when stopped =>
              null;
          end case;
        end if;
      end if;
    end if;
  end process;
end architecture;
