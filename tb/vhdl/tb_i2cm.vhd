library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;

entity tb_i2cm is end entity;
architecture sim of tb_i2cm is
    signal clk : std_logic := '0';
    signal reset_n, psel, penable, pwrite : std_logic := '0';
    signal paddr : std_logic_vector(7 downto 0) := (others => '0');
    signal pwdata : std_logic_vector(31 downto 0) := (others => '0');
    signal prdata : std_logic_vector(31 downto 0);
    signal pready, pslverr, irq : std_logic;
    signal scl, sda : std_logic;
    signal slave_scl, slave_sda : std_logic := '0';
    signal go, slave_done : boolean := false;
    signal mode : natural := 0;
    procedure start_seen(signal s : in std_logic; signal d : in std_logic) is
    begin
        loop
            wait until falling_edge(d);
            exit when to_x01(s) = '1';
        end loop;
    end procedure;
    procedure stop_seen(signal s : in std_logic; signal d : in std_logic) is
    begin
        loop
            wait until rising_edge(d);
            exit when to_x01(s) = '1';
        end loop;
    end procedure;
    procedure receive_byte(signal s, d : in std_logic; signal drive : out std_logic;
                           constant ack : boolean; variable data : out std_logic_vector(7 downto 0)) is
    begin
        for k in 7 downto 0 loop wait until rising_edge(s); data(k) := to_x01(d); end loop;
        wait until falling_edge(s);
        if ack then drive <= '1'; else drive <= '0'; end if;
        wait until rising_edge(s); wait until falling_edge(s); drive <= '0';
    end procedure;
    procedure transmit_byte(signal s, d : in std_logic; signal drive : out std_logic;
                            constant data : std_logic_vector(7 downto 0); constant nack : std_logic) is
    begin
        for k in 7 downto 0 loop
            drive <= not data(k); wait until rising_edge(s); wait until falling_edge(s);
        end loop;
        drive <= '0'; wait until rising_edge(s);
        assert to_x01(d) = nack report "master ACK/NACK mismatch" severity failure;
        wait until falling_edge(s);
    end procedure;
begin
    clk <= not clk after 10 ns;
    scl <= 'H'; sda <= 'H'; -- External pull-up model, not part of RTL.
    scl <= '0' when slave_scl = '1' else 'Z';
    sda <= '0' when slave_sda = '1' else 'Z';
    dut : entity work.i2cm(rtl) port map(
        clk, reset_n, psel, penable, pwrite, paddr, pwdata,
        prdata, pready, pslverr, irq, scl, sda);

    slave : process
        variable data : std_logic_vector(7 downto 0);
    begin
        wait until go;
        slave_done <= false;
        start_seen(scl, sda);
        case mode is
            when 1 =>
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"A0" report "address mismatch" severity failure;
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"5A" report "write data mismatch" severity failure;
                stop_seen(scl,sda);
            when 2 =>
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"A0" severity failure;
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"12" severity failure;
                start_seen(scl,sda);
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"A1" severity failure;
                transmit_byte(scl,sda,slave_sda,x"96",'0');
                transmit_byte(scl,sda,slave_sda,x"3C",'1');
                stop_seen(scl,sda);
            when 3 =>
                for n in 31 downto 0 loop
                    receive_byte(scl,sda,slave_sda,true,data);
                    assert unsigned(data) = n report "reverse 32-byte data mismatch" severity failure;
                end loop;
                stop_seen(scl,sda);
            when 4 =>
                receive_byte(scl,sda,slave_sda,true,data);
                receive_byte(scl,sda,slave_sda,false,data);
                stop_seen(scl,sda);
            when others =>
                receive_byte(scl,sda,slave_sda,true,data);
                assert data = x"A5" report "clock test byte mismatch" severity failure;
                stop_seen(scl,sda);
        end case;
        slave_done <= true;
        wait until not go;
    end process;

    master : process
        variable value : std_logic_vector(31 downto 0);
        variable checks : natural := 0;
        procedure check(constant condition : boolean; constant message_text : string) is
        begin
            checks := checks + 1;
            assert condition report message_text severity failure;
        end procedure;
        procedure apb(constant write_en : std_logic; constant addr : natural;
                      constant data : std_logic_vector(31 downto 0);
                      constant expect_error : std_logic; variable result : out std_logic_vector(31 downto 0)) is
        begin
            wait until falling_edge(clk);
            psel <= '1'; penable <= '0'; pwrite <= write_en;
            paddr <= std_logic_vector(to_unsigned(addr,8)); pwdata <= data;
            wait until falling_edge(clk); penable <= '1';
            wait for 1 ns;
            check(pready = '1', "APB ready missing");
            check(pslverr = expect_error, "APB error mismatch"); result := prdata;
            wait until falling_edge(clk); psel <= '0'; penable <= '0'; pwrite <= '0';
        end procedure;
        procedure wr(constant addr, data : natural) is
            variable unused : std_logic_vector(31 downto 0);
        begin apb('1',addr,std_logic_vector(to_unsigned(data,32)),'0',unused); end procedure;
        procedure rd(constant addr : natural; variable data : out std_logic_vector(31 downto 0)) is
        begin apb('0',addr,x"00000000",'0',data); end procedure;
        procedure reset is
        begin
            wait until falling_edge(clk); reset_n <= '0'; slave_scl <= '0'; go <= false;
            psel <= '0'; penable <= '0';
            for n in 1 to 5 loop wait until falling_edge(clk); end loop;
            reset_n <= '1';
            for n in 1 to 5 loop wait until falling_edge(clk); end loop;
        end procedure;
        procedure setup(constant frame : natural) is
        begin wr(16#14#,16#000A000A#); wr(16#1C#,200); wr(16#0C#,7); wr(16#18#,frame); end procedure;
        procedure wait_done is
            variable status : std_logic_vector(31 downto 0);
            variable completed : boolean := false;
        begin
            for n in 1 to 10000 loop
                rd(4,status);
                if status(0) = '0' then completed := true; exit; end if;
            end loop;
            check(completed,"transaction did not complete");
            rd(16#10#,status); check(status(0) = '1',"DONE missing");
        end procedure;
        procedure run_slave(constant selected_mode : natural) is
        begin mode <= selected_mode; go <= true; wr(16#20#,1); end procedure;
        procedure finish_slave is
        begin
            wait_done;
            check(slave_done,"slave did not observe complete transaction");
            go <= false; wait for 1 ns;
        end procedure;
        variable flags : natural;
    begin
        reset;
        rd(0,value); check(value = x"20261010","device ID");
        apb('0',16#24#,x"00000000",'1',value);
        apb('0',16#31#,x"00000000",'1',value);
        apb('1',0,x"00000000",'1',value);
        apb('1',16#20#,x"00000001",'1',value);
        setup(2); wr(16#30#,16#1A0#); wr(16#34#,16#25A#);
        run_slave(1);
        apb('0',16#30#,x"00000000",'1',value);
        apb('1',16#30#,x"00000000",'1',value);
        wr(16#14#,16#00190019#); -- Applies to next command only.
        wr(16#20#,1); finish_slave;
        rd(8,value); check(value = x"00000000","write error");
        check(irq = '1',"IRQ missing"); wr(16#10#,7); wait for 1 ns;
        check(irq = '0',"IRQ W1C"); report "PASS native write/APB/IRQ";

        reset; setup(5);
        wr(16#30#,16#1A0#); wr(16#34#,16#012#); wr(16#38#,16#1A1#);
        wr(16#3C#,16#400#); wr(16#40#,16#600#);
        run_slave(2); finish_slave;
        rd(16#3C#,value); check(value = x"00000496","first RX writeback");
        rd(16#40#,value); check(value = x"0000063C","last RX writeback");
        report "PASS native repeated START/burst read";

        reset; setup(16#100#);
        for n in 0 to 31 loop
            flags := n;
            if n = 31 then flags := flags + 256; end if;
            if n = 0 then flags := flags + 512; end if;
            wr(16#30#+4*n,flags);
        end loop;
        run_slave(3); finish_slave; report "PASS native 32-byte reverse";

        reset; setup(2); wr(16#30#,16#1A0#); wr(16#34#,16#255#);
        run_slave(4); finish_slave;
        rd(8,value); check(value = x"00000101","NACK error index");
        wr(16#20#,1); rd(4,value); check(value = x"00000000","fault lock");
        report "PASS native NACK/fault lock";

        reset; setup(1); wr(16#1C#,20); wr(16#30#,16#3A0#);
        slave_scl <= '1'; wr(16#20#,1); wait_done;
        rd(8,value); check(value = x"00000200","stretch timeout");
        check(to_x01(sda) = '1',"timeout releases SDA");
        slave_scl <= '0'; wait for 1 ns;
        check(to_x01(scl) = '1',"timeout releases SCL");
        report "PASS native timeout";

        for rate in 0 to 4 loop
            reset; setup(1);
            case rate is
                when 0 => wr(16#14#,16#00FA00FA#);
                when 1 => wr(16#14#,16#003C0041#);
                when 2 => wr(16#14#,16#00190019#);
                when 3 => wr(16#14#,16#0005000A#);
                when others => wr(16#14#,16#00050005#);
            end case;
            wr(16#30#,16#3A5#); run_slave(5); finish_slave;
        end loop;
        report "PASS native transfer at five clock settings";
        reset; setup(1); wr(16#1C#,0); wr(16#30#,16#3A0#);
        slave_scl <= '1'; wr(16#20#,1);
        for n in 1 to 300 loop wait until falling_edge(clk); end loop;
        rd(4,value); check(value(0) = '1',"disabled timeout should keep BUSY");
        reset; rd(4,value); check(value(0) = '0',"reset cancels BUSY");
        check(to_x01(scl) = '1' and to_x01(sda) = '1',"reset releases pads");
        report "PASS VHDL NATIVE ALL (" & integer'image(checks) & " checks)";
        finish;
    end process;
    watchdog : process
    begin wait for 20 ms; assert false report "native watchdog" severity failure; end process;
end architecture;
