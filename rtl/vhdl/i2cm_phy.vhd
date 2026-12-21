library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- VHDL-2008. All logic uses clk; output enable '1' drives the pad LOW.
entity i2cm_phy is
    port (
        clk, reset_n : in std_logic;
        req : in std_logic;
        op : in std_logic_vector(1 downto 0); -- 00 START, 01 STOP, others byte
        rd, nack : in std_logic;
        tx : in std_logic_vector(7 downto 0);
        low_cnt, high_cnt : in std_logic_vector(15 downto 0);
        timeout_val : in std_logic_vector(31 downto 0);
        scl_in, sda_in : in std_logic;
        scl_oe, sda_oe : out std_logic;
        done, ack_error, timeout_error : out std_logic;
        rx : out std_logic_vector(7 downto 0)
    );
end entity;

architecture rtl of i2cm_phy is
    subtype state_t is unsigned(3 downto 0);
    constant IDLE : state_t := x"0";
    constant START_LOW : state_t := x"1";
    constant START_WAIT : state_t := x"2";
    constant START_HOLD : state_t := x"3";
    constant STOP_LOW : state_t := x"4";
    constant STOP_WAIT : state_t := x"5";
    constant STOP_HOLD : state_t := x"6";
    constant BIT_LOW : state_t := x"7";
    constant BIT_HIGH : state_t := x"8";
    constant ACK_LOW : state_t := x"9";
    constant ACK_HIGH : state_t := x"A";
    signal state : state_t;
    signal count : unsigned(15 downto 0);
    signal stretch : unsigned(31 downto 0);
    signal settle : unsigned(1 downto 0);
    signal bit_no : unsigned(2 downto 0);
    signal read_q, nack_q : std_logic;
    signal tx_q : std_logic_vector(7 downto 0);
    signal scl_meta, scl_sync, sda_meta, sda_sync : std_logic;
    signal lo, hi, high_ticks : unsigned(15 downto 0);
    signal wait_high, expired : boolean;
    attribute async_reg : string;
    attribute async_reg of scl_meta, scl_sync, sda_meta, sda_sync : signal is "true";
begin
    lo <= to_unsigned(1, 16) when unsigned(low_cnt) = 0 else unsigned(low_cnt);
    hi <= to_unsigned(1, 16) when unsigned(high_cnt) = 0 else unsigned(high_cnt);
    -- Compensate two system clocks of input synchronization latency.
    high_ticks <= hi - 2 when hi > 2 else to_unsigned(1, 16);
    wait_high <= state = START_WAIT or state = STOP_WAIT or
                 state = BIT_HIGH or state = ACK_HIGH;
    expired <= wait_high and settle = 0 and scl_sync = '0' and
               unsigned(timeout_val) /= 0 and stretch >= unsigned(timeout_val) - 1;

    sync_inputs : process(clk, reset_n)
    begin
        if reset_n = '0' then
            scl_meta <= '1'; scl_sync <= '1';
            sda_meta <= '1'; sda_sync <= '1';
        elsif rising_edge(clk) then
            -- Normalize weak pull-ups ('H') in resolved VHDL bus simulations.
            scl_meta <= to_x01(scl_in); scl_sync <= scl_meta;
            sda_meta <= to_x01(sda_in); sda_sync <= sda_meta;
        end if;
    end process;

    control : process(clk, reset_n)
    begin
        if reset_n = '0' then
            state <= IDLE; count <= (others => '0'); stretch <= (others => '0');
            settle <= (others => '0'); bit_no <= (others => '0');
            read_q <= '0'; nack_q <= '0'; tx_q <= (others => '0');
            rx <= (others => '0'); scl_oe <= '0'; sda_oe <= '0';
            done <= '0'; ack_error <= '0'; timeout_error <= '0';
        elsif rising_edge(clk) then
            done <= '0'; ack_error <= '0'; timeout_error <= '0';
            if wait_high and settle /= 0 then settle <= settle - 1; end if;
            if wait_high and settle = 0 and scl_sync = '0' then
                stretch <= stretch + 1;
            else
                stretch <= (others => '0');
            end if;
            if expired then
                state <= IDLE; scl_oe <= '0'; sda_oe <= '0';
                done <= '1'; timeout_error <= '1';
                count <= (others => '0'); stretch <= (others => '0');
            else
                case state is
                    when IDLE =>
                        if req = '1' then
                            count <= (others => '0'); stretch <= (others => '0');
                            if op = "00" then
                                scl_oe <= '1'; sda_oe <= '0'; state <= START_LOW;
                            elsif op = "01" then
                                scl_oe <= '1'; sda_oe <= '1'; state <= STOP_LOW;
                            else
                                read_q <= rd; nack_q <= nack; tx_q <= tx;
                                bit_no <= to_unsigned(7, 3); rx <= (others => '0');
                                scl_oe <= '1'; sda_oe <= (not rd) and (not tx(7));
                                state <= BIT_LOW;
                            end if;
                        end if;
                    when START_LOW =>
                        if count = lo - 1 then
                            count <= (others => '0'); scl_oe <= '0';
                            settle <= to_unsigned(3, 2); state <= START_WAIT;
                        else count <= count + 1; end if;
                    when START_WAIT =>
                        if scl_sync = '1' then
                            if count = high_ticks - 1 then
                                count <= (others => '0'); sda_oe <= '1'; state <= START_HOLD;
                            else count <= count + 1; end if;
                        else count <= (others => '0'); end if;
                    when START_HOLD =>
                        if count = hi - 1 then
                            scl_oe <= '1'; count <= (others => '0'); done <= '1'; state <= IDLE;
                        else count <= count + 1; end if;
                    when STOP_LOW =>
                        if count = lo - 1 then
                            count <= (others => '0'); scl_oe <= '0';
                            settle <= to_unsigned(3, 2); state <= STOP_WAIT;
                        else count <= count + 1; end if;
                    when STOP_WAIT =>
                        if scl_sync = '1' then
                            if count = high_ticks - 1 then
                                count <= (others => '0'); sda_oe <= '0'; state <= STOP_HOLD;
                            else count <= count + 1; end if;
                        else count <= (others => '0'); end if;
                    when STOP_HOLD =>
                        if count = hi - 1 then
                            count <= (others => '0'); done <= '1'; state <= IDLE;
                        else count <= count + 1; end if;
                    when BIT_LOW =>
                        if count = lo - 1 then
                            count <= (others => '0'); scl_oe <= '0';
                            settle <= to_unsigned(3, 2); state <= BIT_HIGH;
                        else count <= count + 1; end if;
                    when BIT_HIGH =>
                        if scl_sync = '1' then
                            if count = high_ticks - 1 then
                                if read_q = '1' then rx(to_integer(bit_no)) <= sda_sync; end if;
                                count <= (others => '0'); scl_oe <= '1';
                                if bit_no = 0 then
                                    sda_oe <= read_q and (not nack_q); state <= ACK_LOW;
                                else
                                    bit_no <= bit_no - 1;
                                    sda_oe <= (not read_q) and (not tx_q(to_integer(bit_no - 1)));
                                    state <= BIT_LOW;
                                end if;
                            else count <= count + 1; end if;
                        else count <= (others => '0'); end if;
                    when ACK_LOW =>
                        if count = lo - 1 then
                            count <= (others => '0'); scl_oe <= '0';
                            settle <= to_unsigned(3, 2); state <= ACK_HIGH;
                        else count <= count + 1; end if;
                    when ACK_HIGH =>
                        if scl_sync = '1' then
                            if count = high_ticks - 1 then
                                count <= (others => '0'); scl_oe <= '1'; sda_oe <= '0';
                                done <= '1'; ack_error <= (not read_q) and sda_sync; state <= IDLE;
                            else count <= count + 1; end if;
                        else count <= (others => '0'); end if;
                    when others =>
                        state <= IDLE; scl_oe <= '0'; sda_oe <= '0';
                end case;
            end if;
        end if;
    end process;
end architecture;
