library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

-- Same register map and cycle behavior as rtl/i2cm.v. Compile alternatives
-- in separate libraries/projects: both implementations use the name i2cm.
entity i2cm is
    port (
        clk, reset_n : in std_logic;
        psel, penable, pwrite : in std_logic;
        paddr : in std_logic_vector(7 downto 0);
        pwdata : in std_logic_vector(31 downto 0);
        prdata : out std_logic_vector(31 downto 0);
        pready, pslverr : out std_logic;
        i2c_irq : out std_logic;
        scl, sda : inout std_logic
    );
end entity;

architecture rtl of i2cm is
    signal scl_oe, sda_oe : std_logic;
    signal scl_cfg, extra_cfg : std_logic_vector(31 downto 0);
    signal frame_cfg : std_logic_vector(8 downto 0);
    signal irq_en, irq_st : std_logic_vector(2 downto 0);
    signal error_info : std_logic_vector(9 downto 0);
    type fdata_array_t is array(0 to 31) of std_logic_vector(10 downto 0);
    signal fdata : fdata_array_t;
    signal scl_shadow, timeout_shadow : std_logic_vector(31 downto 0);
    signal total, ordinal : unsigned(5 downto 0);
    signal endian_q, busy, fault : std_logic;
    signal desc : std_logic_vector(10 downto 0);
    signal index_q, current_index, next_index, apb_index : unsigned(4 downto 0);
    subtype state_t is unsigned(3 downto 0);
    constant IDLE : state_t := x"0";
    constant LOAD : state_t := x"1";
    constant START_REQ : state_t := x"2";
    constant START_WAIT : state_t := x"3";
    constant BYTE_REQ : state_t := x"4";
    constant BYTE_WAIT : state_t := x"5";
    constant STOP_REQ : state_t := x"6";
    constant STOP_WAIT : state_t := x"7";
    constant ADVANCE : state_t := x"8";
    constant FINISH : state_t := x"9";
    signal state : state_t;
    signal last, apb_access, fd_addr, ctrl_addr, ro_addr, bad_timing : boolean;
    signal wr, launch : boolean;
    signal read_nack, apb_error : std_logic;
    signal phy_done, phy_ack, phy_timeout, phy_req : std_logic;
    signal phy_rx : std_logic_vector(7 downto 0);
    signal phy_op : std_logic_vector(1 downto 0);
    signal done_event, ack_event, timeout_event : std_logic;
    signal events : std_logic_vector(2 downto 0);
begin
    scl <= '0' when scl_oe = '1' else 'Z';
    sda <= '0' when sda_oe = '1' else 'Z';
    -- Five-bit arithmetic deliberately wraps: total=32 maps first reverse index to 31.
    current_index <= total(4 downto 0) - 1 - ordinal(4 downto 0)
                     when endian_q = '1' else ordinal(4 downto 0);
    next_index <= index_q - 1 when endian_q = '1' else index_q + 1;
    last <= ordinal = total - 1;
    read_nack <= '1' when last or desc(9) = '1' or
        fdata(to_integer(next_index))(10) = '0' or
        fdata(to_integer(next_index))(8) = '1' else '0';
    apb_access <= psel = '1' and penable = '1' and reset_n = '1';
    fd_addr <= unsigned(paddr) >= 16#30# and unsigned(paddr) <= 16#AC# and paddr(1 downto 0) = "00";
    ctrl_addr <= unsigned(paddr) <= 16#20# and paddr(1 downto 0) = "00";
    ro_addr <= paddr = x"00" or paddr = x"04" or paddr = x"08";
    bad_timing <= pwrite = '1' and paddr = x"20" and pwdata(0) = '1' and
        busy = '0' and fault = '0' and
        (unsigned(scl_cfg(15 downto 0)) < 5 or unsigned(scl_cfg(31 downto 16)) < 5);
    pready <= '1' when apb_access else '0';
    apb_error <= '1' when apb_access and ((not fd_addr and not ctrl_addr) or
        (fd_addr and busy = '1') or (pwrite = '1' and ro_addr) or bad_timing) else '0';
    pslverr <= apb_error;
    wr <= apb_access and pwrite = '1' and apb_error = '0';
    launch <= wr and paddr = x"20" and pwdata(0) = '1' and busy = '0' and fault = '0';
    apb_index <= resize(shift_right(unsigned(paddr) - to_unsigned(16#30#, 8), 2), 5);
    phy_req <= '1' when state = START_REQ or state = BYTE_REQ or state = STOP_REQ else '0';
    phy_op <= "00" when state = START_REQ else "01" when state = STOP_REQ else "10";
    done_event <= '1' when state = FINISH else '0';
    ack_event <= busy and phy_done and phy_ack;
    timeout_event <= busy and phy_done and phy_timeout;
    events <= timeout_event & ack_event & done_event;
    i2c_irq <= '1' when (irq_en and irq_st) /= "000" else '0';

    u_phy : entity work.i2cm_phy(rtl)
        port map (
            clk => clk, reset_n => reset_n, req => phy_req, op => phy_op,
            rd => desc(10), nack => read_nack, tx => desc(7 downto 0),
            low_cnt => scl_shadow(15 downto 0), high_cnt => scl_shadow(31 downto 16),
            timeout_val => timeout_shadow, scl_in => scl, sda_in => sda,
            scl_oe => scl_oe, sda_oe => sda_oe, done => phy_done,
            ack_error => phy_ack, timeout_error => phy_timeout, rx => phy_rx
        );

    read_mux : process(all)
    begin
        prdata <= (others => '0');
        if psel = '1' and pwrite = '0' and apb_error = '0' and reset_n = '1' then
            if fd_addr then
                prdata(10 downto 0) <= fdata(to_integer(apb_index));
            else
                case paddr is
                    when x"00" => prdata <= x"20261010";
                    when x"04" => prdata(0) <= busy;
                    when x"08" => prdata(9 downto 0) <= error_info;
                    when x"0C" => prdata(2 downto 0) <= irq_en;
                    when x"10" => prdata(2 downto 0) <= irq_st;
                    when x"14" => prdata <= scl_cfg;
                    when x"18" => prdata(8 downto 0) <= frame_cfg;
                    when x"1C" => prdata <= extra_cfg;
                    when others => null;
                end case;
            end if;
        end if;
    end process;

    control : process(clk, reset_n)
    begin
        if reset_n = '0' then
            scl_cfg <= (others => '0'); extra_cfg <= (others => '0');
            frame_cfg <= (others => '0'); irq_en <= (others => '0'); irq_st <= (others => '0');
            error_info <= (others => '0'); scl_shadow <= (others => '0'); timeout_shadow <= (others => '0');
            total <= (others => '0'); ordinal <= (others => '0');
            endian_q <= '0'; busy <= '0'; fault <= '0';
            state <= IDLE; desc <= (others => '0'); index_q <= (others => '0');
            fdata <= (others => (others => '0'));
        elsif rising_edge(clk) then
            -- Hardware set wins over simultaneous software W1C.
            if wr and paddr = x"10" then
                irq_st <= (irq_st and not pwdata(2 downto 0)) or events;
            else irq_st <= irq_st or events; end if;
            if wr then
                case paddr is
                    when x"0C" => irq_en <= pwdata(2 downto 0);
                    when x"14" => scl_cfg <= pwdata;
                    when x"18" => frame_cfg <= pwdata(8 downto 0) and "100011111";
                    when x"1C" => extra_cfg <= pwdata;
                    when others =>
                        if fd_addr then fdata(to_integer(apb_index)) <= pwdata(10 downto 0); end if;
                end case;
            end if;
            if ack_event = '1' or timeout_event = '1' then
                if fault = '0' then
                    error_info <= timeout_event & ack_event & "000" & std_logic_vector(index_q);
                end if;
                fault <= '1';
                if timeout_event = '1' then state <= FINISH;
                else state <= STOP_REQ; end if;
            else
                case state is
                    when IDLE =>
                        if launch then
                            scl_shadow <= scl_cfg; timeout_shadow <= extra_cfg;
                            if unsigned(frame_cfg(4 downto 0)) = 0 then total <= to_unsigned(32, 6);
                            else total <= unsigned('0' & frame_cfg(4 downto 0)); end if;
                            endian_q <= frame_cfg(8); ordinal <= (others => '0');
                            busy <= '1'; state <= LOAD;
                        end if;
                    when LOAD =>
                        index_q <= current_index; desc <= fdata(to_integer(current_index));
                        if fdata(to_integer(current_index))(8) = '1' then state <= START_REQ;
                        else state <= BYTE_REQ; end if;
                    when START_REQ => state <= START_WAIT;
                    when START_WAIT => if phy_done = '1' then state <= BYTE_REQ; end if;
                    when BYTE_REQ => state <= BYTE_WAIT;
                    when BYTE_WAIT =>
                        if phy_done = '1' then
                            if desc(10) = '1' then fdata(to_integer(index_q))(7 downto 0) <= phy_rx; end if;
                            if desc(9) = '1' then state <= STOP_REQ; else state <= ADVANCE; end if;
                        end if;
                    when STOP_REQ => state <= STOP_WAIT;
                    when STOP_WAIT =>
                        if phy_done = '1' then
                            if fault = '1' then state <= FINISH; else state <= ADVANCE; end if;
                        end if;
                    when ADVANCE =>
                        if last then state <= FINISH;
                        else ordinal <= ordinal + 1; state <= LOAD; end if;
                    when FINISH => busy <= '0'; state <= IDLE;
                    when others => busy <= '0'; state <= IDLE;
                end case;
            end if;
        end if;
    end process;
end architecture;
