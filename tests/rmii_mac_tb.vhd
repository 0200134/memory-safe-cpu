library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity rmii_mac_tb is
end entity;

architecture test of rmii_mac_tb is
  signal clk : std_logic := '0';
  signal reset : std_logic := '1';
  signal tx_data : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_valid, tx_last, tx_ready, tx_rejected : std_logic := '0';
  signal rx_data : std_logic_vector(7 downto 0);
  signal rx_valid, rx_last, rx_ready, rx_dropped : std_logic := '0';
  signal txd : std_logic_vector(1 downto 0);
  signal tx_en : std_logic;
  signal rxd : std_logic_vector(1 downto 0);
  signal corrupt : std_logic := '0';
  signal frames_checked : natural := 0;
  signal received_frames : natural := 0;
  signal drops : natural := 0;
  signal rejects : natural := 0;

  function expected_frame(index : natural) return std_logic_vector is
  begin
    case index is
      when 0 to 5 => return x"FF";
      when 6 => return x"02";
      when 7 to 10 => return x"00";
      when 11 => return x"01";
      when 12 => return x"08";
      when 13 => return x"00";
      when others => return x"00";
    end case;
  end function;
begin
  clk <= not clk after 10 ns;
  rxd <= txd xor "01" when corrupt = '1' else txd;

  dut : entity work.rmii_mac
    port map (
      clk_50mhz => clk, reset => reset,
      tx_data => tx_data, tx_valid => tx_valid, tx_last => tx_last,
      tx_ready => tx_ready, tx_rejected => tx_rejected,
      rx_data => rx_data, rx_valid => rx_valid, rx_last => rx_last,
      rx_ready => rx_ready, rx_dropped => rx_dropped,
      rmii_txd => txd, rmii_tx_en => tx_en, rmii_rxd => rxd,
      rmii_crs_dv => tx_en, rmii_rx_er => '0'
    );

  process (clk)
    variable dibit : natural range 0 to 3 := 0;
    variable byte_index : natural range 0 to 72 := 0;
    variable byte_value : std_logic_vector(7 downto 0) := (others => '0');
    variable expected : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      if tx_en = '1' then
        byte_value(dibit * 2 + 1 downto dibit * 2) := txd;
        if dibit = 3 then
          if byte_index < 7 then
            expected := x"55";
          elsif byte_index = 7 then
            expected := x"D5";
          elsif byte_index < 68 then
            expected := expected_frame(byte_index - 8);
          else
            case byte_index is
              when 68 => expected := x"C1";
              when 69 => expected := x"88";
              when 70 => expected := x"2D";
              when others => expected := x"F8";
            end case;
          end if;
          assert byte_value = expected
            report "unexpected byte in RMII transmission at " & integer'image(byte_index)
            severity failure;
          byte_index := byte_index + 1;
          dibit := 0;
        else
          dibit := dibit + 1;
        end if;
      elsif byte_index > 0 then
        assert byte_index = 72 and dibit = 0
          report "wrong transmitted frame size" severity failure;
        frames_checked <= frames_checked + 1;
        byte_index := 0;
      end if;

      if tx_rejected = '1' then
        rejects <= rejects + 1;
      end if;
      if rx_dropped = '1' then
        drops <= drops + 1;
      end if;
    end if;
  end process;

  process (clk)
    variable index : natural range 0 to 59 := 0;
  begin
    if rising_edge(clk) then
      if rx_valid = '1' and rx_ready = '1' then
        assert rx_data = expected_frame(index)
          report "unexpected received data" severity failure;
        if index = 59 then
          assert rx_last = '1' report "missing rx_last" severity failure;
          index := 0;
          received_frames <= received_frames + 1;
        else
          assert rx_last = '0' report "premature rx_last" severity failure;
          index := index + 1;
        end if;
      end if;
    end if;
  end process;

  process
    procedure send_frame(constant length : positive) is
    begin
      for i in 0 to length - 1 loop
        wait until falling_edge(clk);
        while tx_ready /= '1' loop
          wait until falling_edge(clk);
        end loop;
        tx_valid <= '1';
        if i < 6 then
          tx_data <= x"FF";
        elsif i < 12 then
          tx_data <= x"AA";
        elsif i = 12 then
          tx_data <= x"08";
        else
          tx_data <= x"00";
        end if;
        if i = length - 1 then
          tx_last <= '1';
        else
          tx_last <= '0';
        end if;
        wait until rising_edge(clk);
      end loop;
      wait until falling_edge(clk);
      tx_valid <= '0';
      tx_last <= '0';
    end procedure;
  begin
    wait for 60 ns;
    wait until falling_edge(clk);
    reset <= '0';

    send_frame(14);
    wait until rx_valid = '1';
    for i in 1 to 10 loop
      wait until rising_edge(clk);
      assert rx_valid = '1' and rx_data = x"FF"
        report "receive data was not held during backpressure" severity failure;
    end loop;
    wait until falling_edge(clk);
    rx_ready <= '1';
    wait until received_frames = 1;
    assert frames_checked = 1 report "transmit was not checked" severity failure;

    send_frame(14);
    for i in 1 to 40 loop
      wait until rising_edge(clk);
    end loop;
    wait until falling_edge(clk);
    corrupt <= '1';
    wait until drops = 1;
    if frames_checked /= 2 then
      wait until frames_checked = 2;
    end if;
    assert received_frames = 1 report "corrupted frame accepted" severity failure;

    send_frame(13);
    wait until rejects = 1;
    send_frame(1515);
    wait until rejects = 2;
    assert frames_checked = 2 report "invalid frame transmitted" severity failure;

    report "RMII MAC tests passed" severity note;
    finish;
  end process;

  process
  begin
    wait for 200 us;
    assert false report "RMII MAC test timed out" severity failure;
  end process;
end architecture;
