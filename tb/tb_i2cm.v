`timescale 1ns/1ps
module tb_i2cm;
    reg clk=0;
    always #10 clk=~clk;
    reg reset_n=0, psel=0, penable=0, pwrite=0;
    reg [7:0] paddr=0;
    reg [31:0] pwdata=0;
    wire [31:0] prdata;
    wire pready, pslverr, irq;
    tri1 scl, sda;
    reg slave_sda=0, slave_scl=0;
    assign sda=slave_sda ? 1'b0 : 1'bz;
    assign scl=slave_scl ? 1'b0 : 1'bz;
    i2cm dut(clk,reset_n,psel,penable,pwrite,paddr,pwdata,
              prdata,pready,pslverr,irq,scl,sda);
    integer checks=0;
    reg [31:0] value;
    reg [7:0] b;
    integer j;
    task check;
        input condition; input [511:0] message;
        begin
            checks=checks+1;
            if (condition!==1'b1) begin
                $display("FAIL: %0s at %0t",message,$time); $fatal(1);
            end
        end
    endtask
    task apb;
        input write_en; input [7:0] addr; input [31:0] data;
        input expect_error; output [31:0] result;
        begin
            @(negedge clk); psel=1; penable=0; pwrite=write_en;
            paddr=addr; pwdata=data;
            @(negedge clk); penable=1;
            #1; check(pready,"APB ready");
            check(pslverr==expect_error,"APB error response"); result=prdata;
            @(negedge clk); psel=0; penable=0; pwrite=0;
        end
    endtask
    task wr;
        input [7:0] addr; input [31:0] data;
        reg [31:0] unused;
        begin apb(1,addr,data,0,unused); end
    endtask
    task rd;
        input [7:0] addr; output [31:0] result;
        begin apb(0,addr,0,0,result); end
    endtask
    task reset;
        begin
            @(negedge clk); reset_n=0; slave_sda=0; slave_scl=0;
            psel=0; penable=0; repeat(5) @(negedge clk);
            reset_n=1; repeat(5) @(negedge clk);
        end
    endtask
    task setup;
        input [31:0] frame;
        begin wr(8'h14,{16'd10,16'd10}); wr(8'h1c,200);
              wr(8'h0c,7); wr(8'h18,frame); end
    endtask
    task start_seen;
        begin
            @(negedge sda);
            while(scl!==1) @(negedge sda);
        end
    endtask
    task stop_seen;
        begin
            @(posedge sda);
            while(scl!==1) @(posedge sda);
        end
    endtask
    task receive;
        input ack; output [7:0] data;
        integer k;
        begin
            for(k=7;k>=0;k=k-1) begin @(posedge scl); data[k]=sda; end
            @(negedge scl); slave_sda=ack;
            @(posedge scl); @(negedge scl); slave_sda=0;
        end
    endtask
    task transmit;
        input [7:0] data; input expected_nack;
        integer k;
        begin
            for(k=7;k>=0;k=k-1) begin
                slave_sda=!data[k]; @(posedge scl); @(negedge scl);
            end
            slave_sda=0; @(posedge scl);
            check(sda==expected_nack,"master ACK/NACK"); @(negedge scl);
        end
    endtask
    task wait_done;
        integer polls;
        begin
            value=1; polls=0;
            while(value[0] && polls<10000) begin rd(4,value); polls=polls+1; end
            check(polls<10000,"bounded completion");
            rd(8'h10,value); check(value[0],"DONE sticky");
        end
    endtask
    task clock_case;
        input [15:0] low_cycles, high_cycles;
        integer k;
        time rise_time, fall_time;
        begin
            reset; setup(1); wr(8'h14,{high_cycles,low_cycles});
            wr(8'h30,11'h3a5);
            fork
                begin start_seen; receive(1,b); check(b==8'ha5,"rate byte"); stop_seen; end
                begin
                    start_seen; @(negedge scl);
                    for(k=0;k<8;k=k+1) begin
                        @(posedge scl); rise_time=$time;
                        if(k!=0) check(rise_time-fall_time==low_cycles*20,"SCL low cycles");
                        @(negedge scl); fall_time=$time;
                        check(fall_time-rise_time==high_cycles*20,"SCL high cycles");
                    end
                end
                begin wr(8'h20,1); wait_done; end
            join
        end
    endtask
    initial begin
        $dumpfile("reports/i2cm.vcd"); $dumpvars(0,tb_i2cm);
        reset;
        rd(0,value); check(value==32'h20261010,"device ID");
        apb(0,8'h24,0,1,value); apb(1,0,0,1,value);
        apb(0,8'h31,0,1,value); apb(1,8'h20,1,1,value);
        // Write address plus payload, with genuine slave pin-level ACK.
        setup(2); wr(8'h30,11'h1a0); wr(8'h34,11'h25a);
        fork
            begin start_seen; receive(1,b); check(b==8'ha0,"address byte");
                  receive(1,b); check(b==8'h5a,"write payload"); stop_seen; end
            begin wr(8'h20,1);
                apb(0,8'h30,0,1,value); apb(1,8'h30,0,1,value);
                wr(8'h14,{16'd25,16'd25}); // active shadow must stay 10
                check(dut.scl_shadow=={16'd10,16'd10},"timing shadow");
                wr(8'h20,1); wait_done; end
        join
        rd(8,value); check(value==0,"write no error"); check(irq,"IRQ level");
        wr(8'h10,7); check(!irq,"IRQ W1C");
        $display("PASS write/APB/shadow/IRQ");
        // Combined format: repeated START, two read bytes, ACK then NACK.
        reset; setup(5);
        wr(8'h30,11'h1a0); wr(8'h34,11'h012); wr(8'h38,11'h1a1);
        wr(8'h3c,11'h400); wr(8'h40,11'h600);
        fork
            begin start_seen; receive(1,b); check(b==8'ha0,"write address");
                receive(1,b); check(b==8'h12,"register address");
                start_seen; receive(1,b); check(b==8'ha1,"read address");
                transmit(8'h96,0); transmit(8'h3c,1); stop_seen; end
            begin wr(8'h20,1); wait_done; end
        join
        rd(8'h3c,value); check(value==11'h496,"first RX writeback");
        rd(8'h40,value); check(value==11'h63c,"last RX writeback");
        $display("PASS repeated START/burst read");
        // Reverse buffer traversal and 32-byte count encoding.
        reset; setup(9'h100);
        for(j=0;j<32;j=j+1) wr(8'h30+j*4,j | (j==31 ? 256 : 0) | (j==0 ? 512 : 0));
        fork
            begin start_seen;
                for(j=31;j>=0;j=j-1) begin receive(1,b); check(b==j,"32-byte reverse order"); end
                stop_seen; end
            begin wr(8'h20,1); wait_done; end
        join
        $display("PASS 32 bytes/reverse endian");
        // NACK: error index 1, forced STOP, hardware reset required.
        reset; setup(2); wr(8'h30,11'h1a0); wr(8'h34,11'h255);
        fork
            begin start_seen; receive(1,b); receive(0,b); stop_seen; end
            begin wr(8'h20,1); wait_done; end
        join
        rd(8,value); check(value==32'h101,"NACK first error index");
        wr(8'h20,1); rd(4,value); check(value==0,"fault blocks restart");
        $display("PASS NACK/fault lock");
        // Stretch resumes normally, then permanent SCL low times out.
        reset; setup(1); wr(8'h30,11'h3a0);
        fork
            begin start_seen; @(negedge scl); slave_scl=1;
                repeat(50) @(negedge clk); slave_scl=0; end
            begin start_seen; receive(1,b); check(b==8'ha0,"stretch data"); stop_seen; end
            begin wr(8'h20,1); wait_done; end
        join
        rd(8,value); check(value==0,"stretch below threshold");
        reset; setup(1); wr(8'h1c,20); wr(8'h30,11'h3a0);
        slave_scl=1; wr(8'h20,1); wait_done;
        rd(8,value); check(value==32'h200,"stretch timeout");
        check(!dut.scl_oe && !dut.sda_oe,"timeout releases outputs");
        $display("PASS stretching/timeout");
        clock_case(250,250); clock_case(65,60); clock_case(25,25);
        clock_case(10,5); clock_case(5,5);
        $display("PASS exact bit timing: 100k/400k/1M/3.33M/5M");
        // A disabled timeout must not abort; asynchronous reset cancels busy.
        reset; setup(1); wr(8'h1c,0); wr(8'h30,11'h3a0);
        slave_scl=1; wr(8'h20,1); repeat(300) @(negedge clk);
        rd(4,value); check(value==1,"timeout zero disables watchdog");
        rd(8,value); check(value==0,"disabled timeout no error");
        reset; rd(4,value); check(value==0,"reset cancels busy");
        rd(8'h10,value); check(value==0,"reset clears IRQ status");
        // W1C colliding with a completion event: event set must win.
        setup(1); wr(8'h30,11'h3a0); wr(8'h0c,0);
        fork
            begin start_seen; receive(1,b); stop_seen; end
            begin
                wr(8'h20,1);
                wait(dut.state==8);
                @(negedge clk); psel=1; penable=0; pwrite=1;
                paddr=8'h10; pwdata=7;
                @(negedge clk); penable=1;
                @(negedge clk); psel=0; penable=0; pwrite=0;
            end
        join
        rd(8'h10,value); check(value==1,"hardware set beats W1C");
        check(!irq,"masked IRQ still records event");
        wr(8'h0c,1); check(irq,"unmask pending interrupt");
        wr(8'h10,1); check(!irq,"clear pending interrupt");
        $display("PASS reset/disabled timeout/W1C collision/masking");
        // Explicit STOP followed by START inside a single descriptor frame.
        reset; setup(2); wr(8'h30,11'h3a0); wr(8'h34,11'h3a2);
        fork
            begin
                start_seen; receive(1,b); check(b==8'ha0,"segment one"); stop_seen;
                start_seen; receive(1,b); check(b==8'ha2,"segment two"); stop_seen;
            end
            begin wr(8'h20,1); wait_done; end
        join
        // Missing final STOP deliberately holds SCL for a following command.
        reset; setup(1); wr(8'h30,11'h1a0);
        fork
            begin start_seen; receive(1,b); receive(1,b);
                check(b==8'h55,"continued payload"); stop_seen; end
            begin
                wr(8'h20,1); wait_done; check(scl===0,"no STOP holds SCL");
                wr(8'h30,11'h255); wr(8'h20,1); wait_done;
            end
        join
        $display("PASS multi-STOP/command continuation");
        reset; check(scl===1 && sda===1,"reset releases bus");
        $display("PASS ALL (%0d checks)",checks); $finish;
    end
    initial begin #20000000; $display("FAIL watchdog"); $fatal(1); end
endmodule
