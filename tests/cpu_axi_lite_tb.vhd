library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity cpu_axi_lite_tb is
end entity;

architecture test of cpu_axi_lite_tb is
  signal clk : std_logic := '0';
  signal resetn : std_logic := '0';
  signal awaddr, araddr : std_logic_vector(11 downto 0) := (others => '0');
  signal awvalid, awready, wvalid, wready : std_logic := '0';
  signal wdata : std_logic_vector(31 downto 0) := (others => '0');
  signal wstrb : std_logic_vector(3 downto 0) := (others => '0');
  signal bresp, rresp : std_logic_vector(1 downto 0);
  signal bvalid, bready, arvalid, arready, rvalid, rready : std_logic := '0';
  signal rdata : std_logic_vector(31 downto 0);
begin
  clk <= not clk after 5 ns;

  dut : entity work.cpu_axi_lite
    port map (
      aclk => clk,
      aresetn => resetn,
      s_axi_awaddr => awaddr,
      s_axi_awvalid => awvalid,
      s_axi_awready => awready,
      s_axi_wdata => wdata,
      s_axi_wstrb => wstrb,
      s_axi_wvalid => wvalid,
      s_axi_wready => wready,
      s_axi_bresp => bresp,
      s_axi_bvalid => bvalid,
      s_axi_bready => bready,
      s_axi_araddr => araddr,
      s_axi_arvalid => arvalid,
      s_axi_arready => arready,
      s_axi_rdata => rdata,
      s_axi_rresp => rresp,
      s_axi_rvalid => rvalid,
      s_axi_rready => rready
    );

  process
    procedure write_word(
      constant address : std_logic_vector(11 downto 0);
      constant data : std_logic_vector(31 downto 0);
      constant strobe : std_logic_vector(3 downto 0)
    ) is
    begin
      wait until falling_edge(clk);
      awaddr <= address;
      awvalid <= '1';
      wdata <= data;
      wstrb <= strobe;
      wvalid <= '1';
      loop
        wait until rising_edge(clk);
        exit when awready = '1' and wready = '1';
      end loop;
      wait for 1 ns;
      wait until falling_edge(clk);
      awvalid <= '0';
      wvalid <= '0';
      bready <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
      wait until falling_edge(clk);
      bready <= '0';
    end procedure;

    procedure read_word(
      constant address : std_logic_vector(11 downto 0);
      variable data : out std_logic_vector(31 downto 0)
    ) is
    begin
      wait until falling_edge(clk);
      araddr <= address;
      arvalid <= '1';
      loop
        wait until rising_edge(clk);
        exit when arready = '1';
      end loop;
      wait for 1 ns;
      wait until falling_edge(clk);
      arvalid <= '0';
      loop
        exit when rvalid = '1';
        wait until rising_edge(clk);
        wait for 1 ns;
      end loop;
      data := rdata;
      rready <= '1';
      wait until rising_edge(clk);
      wait for 1 ns;
      wait until falling_edge(clk);
      rready <= '0';
    end procedure;

    variable result : std_logic_vector(31 downto 0);
  begin
    wait for 20 ns;
    wait until falling_edge(clk);
    resetn <= '1';

    write_word(x"101", x"0000A500", "0010");
    read_word(x"100", result);
    assert result = x"0000A500"
      report "AXI-Lite byte-lane write failed" severity failure;
    write_word(x"100", x"000000F4", "0001");
    read_word(x"100", result);
    assert result = x"0000A5F4"
      report "AXI-Lite program memory read/write failed" severity failure;

    write_word(x"000", x"00000001", "0001");
    read_word(x"004", result);
    assert result(1) = '1' and result(2) = '0'
      report "AXI-Lite start and halt status failed" severity failure;
    read_word(x"008", result);
    assert result = x"00000001"
      report "AXI-Lite program counter read failed" severity failure;

    report "AXI-Lite wrapper tests passed" severity note;
    finish;
  end process;
end architecture;
