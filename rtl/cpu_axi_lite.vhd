library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cpu_axi_lite is
  port (
    aclk           : in  std_logic;
    aresetn        : in  std_logic;
    s_axi_awaddr   : in  std_logic_vector(11 downto 0);
    s_axi_awvalid  : in  std_logic;
    s_axi_awready  : out std_logic;
    s_axi_wdata    : in  std_logic_vector(31 downto 0);
    s_axi_wstrb    : in  std_logic_vector(3 downto 0);
    s_axi_wvalid   : in  std_logic;
    s_axi_wready   : out std_logic;
    s_axi_bresp    : out std_logic_vector(1 downto 0);
    s_axi_bvalid   : out std_logic;
    s_axi_bready   : in  std_logic;
    s_axi_araddr   : in  std_logic_vector(11 downto 0);
    s_axi_arvalid  : in  std_logic;
    s_axi_arready  : out std_logic;
    s_axi_rdata    : out std_logic_vector(31 downto 0);
    s_axi_rresp    : out std_logic_vector(1 downto 0);
    s_axi_rvalid   : out std_logic;
    s_axi_rready   : in  std_logic
  );
end entity;

architecture rtl of cpu_axi_lite is
  type program_t is array (0 to 255) of std_logic_vector(7 downto 0);
  signal program_memory : program_t := (others => x"00");
  signal awaddr_reg : std_logic_vector(11 downto 0) := (others => '0');
  signal wdata_reg : std_logic_vector(31 downto 0) := (others => '0');
  signal wstrb_reg : std_logic_vector(3 downto 0) := (others => '0');
  signal aw_pending, w_pending : std_logic := '0';
  signal bvalid_reg, rvalid_reg : std_logic := '0';
  signal rdata_reg : std_logic_vector(31 downto 0) := (others => '0');
  signal core_reset : std_logic := '1';
  signal run_enable : std_logic := '0';
  signal instruction_address : natural range 0 to 256;
  signal instruction_byte : std_logic_vector(7 downto 0);
  signal rax, rbx : std_logic_vector(63 downto 0);
  signal halted, fault : std_logic;
begin
  s_axi_awready <= not aw_pending and not bvalid_reg;
  s_axi_wready <= not w_pending and not bvalid_reg;
  s_axi_bvalid <= bvalid_reg;
  s_axi_bresp <= "00";
  s_axi_arready <= not rvalid_reg;
  s_axi_rvalid <= rvalid_reg;
  s_axi_rdata <= rdata_reg;
  s_axi_rresp <= "00";

  instruction_byte <= program_memory(instruction_address)
    when instruction_address < program_memory'length else x"00";

  core : entity work.cpu
    generic map (
      PROGRAM_BYTES => 256,
      DATA_BASE => x"0000000000000010",
      DATA_BYTES => 16
    )
    port map (
      clk => aclk,
      reset => core_reset,
      instruction_address => instruction_address,
      instruction_byte => instruction_byte,
      rax_out => rax,
      rbx_out => rbx,
      halted => halted,
      fault => fault
    );

  write_channel : process (aclk)
    variable have_aw, have_w : boolean;
    variable write_address : std_logic_vector(11 downto 0);
    variable write_data : std_logic_vector(31 downto 0);
    variable write_strobe : std_logic_vector(3 downto 0);
    variable byte_index : natural;
  begin
    if rising_edge(aclk) then
      if aresetn = '0' then
        aw_pending <= '0';
        w_pending <= '0';
        bvalid_reg <= '0';
        core_reset <= '1';
        run_enable <= '0';
      else
        if bvalid_reg = '1' and s_axi_bready = '1' then
          bvalid_reg <= '0';
        end if;

        have_aw := aw_pending = '1';
        have_w := w_pending = '1';
        write_address := awaddr_reg;
        write_data := wdata_reg;
        write_strobe := wstrb_reg;

        if aw_pending = '0' and s_axi_awvalid = '1' and s_axi_awready = '1' then
          awaddr_reg <= s_axi_awaddr;
          write_address := s_axi_awaddr;
          have_aw := true;
        end if;
        if w_pending = '0' and s_axi_wvalid = '1' and s_axi_wready = '1' then
          wdata_reg <= s_axi_wdata;
          wstrb_reg <= s_axi_wstrb;
          write_data := s_axi_wdata;
          write_strobe := s_axi_wstrb;
          have_w := true;
        end if;

        if have_aw and have_w and bvalid_reg = '0' then
          aw_pending <= '0';
          w_pending <= '0';
          bvalid_reg <= '1';

          if write_address = x"000" and write_strobe(0) = '1' then
            if write_data(1) = '1' then
              core_reset <= '1';
              run_enable <= '0';
            elsif write_data(0) = '1' then
              core_reset <= '0';
              run_enable <= '1';
            end if;
          elsif unsigned(write_address) >= x"100" and
                unsigned(write_address) < x"200" then
            if run_enable = '0' or halted = '1' or fault = '1' then
              for i in 0 to 3 loop
                byte_index := to_integer(unsigned(write_address(7 downto 2))) * 4 + i;
                if write_strobe(i) = '1' and byte_index < program_memory'length then
                  program_memory(byte_index) <= write_data(i * 8 + 7 downto i * 8);
                end if;
              end loop;
            end if;
          end if;
        else
          if have_aw then
            aw_pending <= '1';
          end if;
          if have_w then
            w_pending <= '1';
          end if;
        end if;
      end if;
    end if;
  end process;

  read_channel : process (aclk)
    variable read_data : std_logic_vector(31 downto 0);
    variable byte_index : natural;
    variable status : std_logic_vector(31 downto 0);
  begin
    if rising_edge(aclk) then
      if aresetn = '0' then
        rvalid_reg <= '0';
        rdata_reg <= (others => '0');
      elsif rvalid_reg = '1' and s_axi_rready = '1' then
        rvalid_reg <= '0';
      elsif s_axi_arvalid = '1' and s_axi_arready = '1' then
        read_data := (others => '0');
        case s_axi_araddr is
          when x"004" =>
            status := (others => '0');
            if run_enable = '1' and halted = '0' and fault = '0' then
              status(0) := '1';
            end if;
            status(1) := halted;
            status(2) := fault;
            read_data := status;
          when x"008" =>
            read_data := std_logic_vector(to_unsigned(instruction_address, 32));
          when x"00C" =>
            read_data := rax(31 downto 0);
          when x"010" =>
            read_data := rax(63 downto 32);
          when x"014" =>
            read_data := rbx(31 downto 0);
          when x"018" =>
            read_data := rbx(63 downto 32);
          when others =>
            if unsigned(s_axi_araddr) >= x"100" and
               unsigned(s_axi_araddr) < x"200" then
              byte_index := (to_integer(unsigned(s_axi_araddr(7 downto 2))) * 4);
              for i in 0 to 3 loop
                if byte_index + i < program_memory'length then
                  read_data(i * 8 + 7 downto i * 8) := program_memory(byte_index + i);
                end if;
              end loop;
            end if;
        end case;
        rdata_reg <= read_data;
        rvalid_reg <= '1';
      end if;
    end if;
  end process;
end architecture;
