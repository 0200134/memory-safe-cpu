library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- 100 Mbps full-duplex RMII MAC. The byte streams do not include an FCS.
entity rmii_mac is
  generic (
    SOURCE_MAC : std_logic_vector(47 downto 0) := x"020000000001"
  );
  port (
    clk_50mhz : in std_logic;
    reset : in std_logic;

    tx_data : in std_logic_vector(7 downto 0);
    tx_valid : in std_logic;
    tx_last : in std_logic;
    tx_ready : out std_logic;
    tx_rejected : out std_logic;

    rx_data : out std_logic_vector(7 downto 0);
    rx_valid : out std_logic;
    rx_last : out std_logic;
    rx_ready : in std_logic;
    rx_dropped : out std_logic;

    rmii_txd : out std_logic_vector(1 downto 0);
    rmii_tx_en : out std_logic;
    rmii_rxd : in std_logic_vector(1 downto 0);
    rmii_crs_dv : in std_logic;
    rmii_rx_er : in std_logic
  );
end entity;

architecture rtl of rmii_mac is
  constant MAX_FRAME : natural := 1514;
  type tx_memory_t is array (0 to MAX_FRAME - 1) of std_logic_vector(7 downto 0);
  type rx_memory_t is array (0 to MAX_FRAME + 3) of std_logic_vector(7 downto 0);
  type tx_state_t is (tx_collect, tx_discard, tx_preamble, tx_frame,
                      tx_pad, tx_fcs, tx_gap);
  type rx_state_t is (rx_preamble, rx_frame, rx_ignore);

  function crc_byte(crc : unsigned(31 downto 0);
                    data : std_logic_vector(7 downto 0)) return unsigned is
    variable value : unsigned(31 downto 0) := crc;
    variable bit_in : std_logic;
  begin
    for i in 0 to 7 loop
      bit_in := value(0) xor data(i);
      value := shift_right(value, 1);
      if bit_in = '1' then
        value := value xor unsigned'(x"EDB88320");
      end if;
    end loop;
    return value;
  end function;

  signal tx_memory : tx_memory_t;
  signal tx_state : tx_state_t := tx_collect;
  signal tx_length : natural range 0 to MAX_FRAME := 0;
  signal tx_index : natural range 0 to MAX_FRAME := 0;
  signal tx_preamble_index : natural range 0 to 7 := 0;
  signal tx_pad_count : natural range 0 to 60 := 0;
  signal tx_fcs_index : natural range 0 to 3 := 0;
  signal tx_dibit : natural range 0 to 3 := 0;
  signal tx_gap_count : natural range 0 to 47 := 0;
  signal tx_crc : unsigned(31 downto 0) := (others => '1');
  signal tx_fcs_value : std_logic_vector(31 downto 0) := (others => '0');
  signal tx_current_byte : std_logic_vector(7 downto 0);

  signal rx_memory : rx_memory_t;
  signal rx_state : rx_state_t := rx_preamble;
  signal rx_shift : std_logic_vector(7 downto 0) := (others => '0');
  signal rx_dibit : natural range 0 to 3 := 0;
  signal rx_preamble_count : natural range 0 to 7 := 0;
  signal rx_length : natural range 0 to MAX_FRAME + 4 := 0;
  signal rx_crc : unsigned(31 downto 0) := (others => '1');
  signal rx_error : std_logic := '0';
  signal rx_available : std_logic := '0';
  signal rx_output_index : natural range 0 to MAX_FRAME - 1 := 0;
  signal rx_output_length : natural range 0 to MAX_FRAME := 0;
begin
  assert not is_x(SOURCE_MAC) and SOURCE_MAC(40) = '0' and SOURCE_MAC(41) = '1'
    report "SOURCE_MAC must be a known locally administered unicast address" severity failure;

  tx_ready <= '1' when tx_state = tx_collect or tx_state = tx_discard else '0';
  rmii_tx_en <= '1' when tx_state = tx_preamble or tx_state = tx_frame or
                         tx_state = tx_pad or tx_state = tx_fcs else '0';
  rmii_txd <= tx_current_byte(tx_dibit * 2 + 1 downto tx_dibit * 2)
    when rmii_tx_en = '1' else "00";

  process (all)
  begin
    tx_current_byte <= (others => '0');
    case tx_state is
      when tx_preamble =>
        if tx_preamble_index = 7 then
          tx_current_byte <= x"D5";
        else
          tx_current_byte <= x"55";
        end if;
      when tx_frame =>
        if tx_index >= 6 and tx_index <= 11 then
          tx_current_byte <= SOURCE_MAC(47 - (tx_index - 6) * 8 downto
                                        40 - (tx_index - 6) * 8);
        else
          tx_current_byte <= tx_memory(tx_index);
        end if;
      when tx_fcs =>
        tx_current_byte <= tx_fcs_value(tx_fcs_index * 8 + 7 downto tx_fcs_index * 8);
      when others =>
        null;
    end case;
  end process;

  process (clk_50mhz)
    variable next_crc : unsigned(31 downto 0);
  begin
    if rising_edge(clk_50mhz) then
      tx_rejected <= '0';
      if reset = '1' then
        tx_state <= tx_collect;
        tx_length <= 0;
        tx_index <= 0;
        tx_dibit <= 0;
        tx_rejected <= '0';
      else
        case tx_state is
          when tx_collect =>
            if tx_valid = '1' then
              tx_memory(tx_length) <= tx_data;
              if tx_last = '1' then
                if tx_length + 1 < 14 then
                  tx_length <= 0;
                  tx_rejected <= '1';
                else
                  tx_length <= tx_length + 1;
                  tx_preamble_index <= 0;
                  tx_dibit <= 0;
                  tx_crc <= (others => '1');
                  tx_state <= tx_preamble;
                end if;
              elsif tx_length = MAX_FRAME - 1 then
                tx_length <= 0;
                tx_state <= tx_discard;
              else
                tx_length <= tx_length + 1;
              end if;
            end if;
          when tx_discard =>
            if tx_valid = '1' and tx_last = '1' then
              tx_rejected <= '1';
              tx_state <= tx_collect;
            end if;
          when tx_preamble | tx_frame | tx_pad | tx_fcs =>
            if tx_dibit /= 3 then
              tx_dibit <= tx_dibit + 1;
            else
              tx_dibit <= 0;
              case tx_state is
                when tx_preamble =>
                  if tx_preamble_index = 7 then
                    tx_index <= 0;
                    tx_state <= tx_frame;
                  else
                    tx_preamble_index <= tx_preamble_index + 1;
                  end if;
                when tx_frame =>
                  next_crc := crc_byte(tx_crc, tx_current_byte);
                  tx_crc <= next_crc;
                  if tx_index + 1 = tx_length then
                    if tx_length < 60 then
                      tx_pad_count <= 60 - tx_length;
                      tx_state <= tx_pad;
                    else
                      tx_fcs_value <= std_logic_vector(not next_crc);
                      tx_fcs_index <= 0;
                      tx_state <= tx_fcs;
                    end if;
                  else
                    tx_index <= tx_index + 1;
                  end if;
                when tx_pad =>
                  next_crc := crc_byte(tx_crc, x"00");
                  tx_crc <= next_crc;
                  if tx_pad_count = 1 then
                    tx_fcs_value <= std_logic_vector(not next_crc);
                    tx_fcs_index <= 0;
                    tx_state <= tx_fcs;
                  else
                    tx_pad_count <= tx_pad_count - 1;
                  end if;
                when tx_fcs =>
                  if tx_fcs_index = 3 then
                    tx_gap_count <= 0;
                    tx_state <= tx_gap;
                  else
                    tx_fcs_index <= tx_fcs_index + 1;
                  end if;
                when others =>
                  null;
              end case;
            end if;
          when tx_gap =>
            if tx_gap_count = 47 then
              tx_length <= 0;
              tx_state <= tx_collect;
            else
              tx_gap_count <= tx_gap_count + 1;
            end if;
        end case;
      end if;
    end if;
  end process;

  rx_data <= rx_memory(rx_output_index);
  rx_valid <= rx_available;
  rx_last <= '1' when rx_available = '1' and
                       rx_output_index + 1 = rx_output_length else '0';

  process (clk_50mhz)
    variable received_byte : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk_50mhz) then
      rx_dropped <= '0';
      if reset = '1' then
        rx_state <= rx_preamble;
        rx_dibit <= 0;
        rx_preamble_count <= 0;
        rx_length <= 0;
        rx_error <= '0';
        rx_available <= '0';
        rx_output_index <= 0;
        rx_output_length <= 0;
        rx_dropped <= '0';
      else
        if rx_available = '1' and rx_ready = '1' then
          if rx_output_index + 1 = rx_output_length then
            rx_available <= '0';
            rx_output_index <= 0;
          else
            rx_output_index <= rx_output_index + 1;
          end if;
        end if;

        if rmii_crs_dv = '0' then
          if rx_state = rx_frame then
            if rx_error = '0' and rx_dibit = 0 and rx_length >= 64 and
               rx_crc = unsigned'(x"DEBB20E3") then
              rx_output_length <= rx_length - 4;
              rx_output_index <= 0;
              rx_available <= '1';
            else
              rx_dropped <= '1';
            end if;
          elsif rx_state = rx_ignore then
            rx_dropped <= '1';
          end if;
          rx_state <= rx_preamble;
          rx_dibit <= 0;
          rx_preamble_count <= 0;
          rx_length <= 0;
          rx_error <= '0';
        else
          if rmii_rx_er = '1' then
            rx_error <= '1';
          end if;
          received_byte := rx_shift;
          received_byte(rx_dibit * 2 + 1 downto rx_dibit * 2) := rmii_rxd;
          rx_shift <= received_byte;
          if rx_dibit = 3 then
            rx_dibit <= 0;
            case rx_state is
              when rx_preamble =>
                if received_byte = x"55" then
                  if rx_preamble_count < 7 then
                    rx_preamble_count <= rx_preamble_count + 1;
                  end if;
                elsif received_byte = x"D5" and rx_preamble_count >= 7 and
                      rx_available = '0' then
                  rx_state <= rx_frame;
                  rx_length <= 0;
                  rx_crc <= (others => '1');
                else
                  rx_state <= rx_ignore;
                end if;
              when rx_frame =>
                if rx_length < MAX_FRAME + 4 then
                  rx_memory(rx_length) <= received_byte;
                  rx_length <= rx_length + 1;
                  rx_crc <= crc_byte(rx_crc, received_byte);
                else
                  rx_state <= rx_ignore;
                end if;
              when rx_ignore =>
                null;
            end case;
          else
            rx_dibit <= rx_dibit + 1;
          end if;
        end if;
      end if;
    end if;
  end process;
end architecture;
