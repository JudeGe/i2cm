`timescale 1ns/1ps
`default_nettype none
// Single-clock open-drain transaction primitive. oe=1 means drive LOW.
module i2cm_phy (
    input wire clk, input wire reset_n,
    input wire req, input wire [1:0] op, // 0=START, 1=STOP, 2=byte
    input wire rd, input wire nack, input wire [7:0] tx,
    input wire [15:0] low_cnt, high_cnt,
    input wire [31:0] timeout_val,
    input wire scl_in, sda_in,
    output reg scl_oe, sda_oe,
    output reg done, ack_error, timeout_error,
    output reg [7:0] rx
);
    localparam IDLE=4'd0, START_LOW=4'd1, START_WAIT=4'd2,
        START_HOLD=4'd3, STOP_LOW=4'd4, STOP_WAIT=4'd5,
        STOP_HOLD=4'd6, BIT_LOW=4'd7, BIT_HIGH=4'd8,
        ACK_LOW=4'd9, ACK_HIGH=4'd10;
    reg [3:0] state;
    reg [15:0] count;
    reg [31:0] stretch;
    reg [1:0] settle;
    reg [2:0] bit_no;
    reg read_q, nack_q;
    reg [7:0] tx_q;
    (* async_reg = "true" *) reg scl_meta, scl_sync;
    (* async_reg = "true" *) reg sda_meta, sda_sync;
    wire [15:0] lo = low_cnt == 0 ? 16'd1 : low_cnt;
    wire [15:0] hi = high_cnt == 0 ? 16'd1 : high_cnt;
    // The synchronized rising edge arrives two clocks after pad release.
    // Count the remaining HIGH interval; low/high settings >=5 are required.
    wire [15:0] high_ticks = hi>2 ? hi-16'd2 : 16'd1;
    wire wait_high = state==START_WAIT || state==STOP_WAIT ||
                     state==BIT_HIGH || state==ACK_HIGH;
    wire expired = wait_high && settle==0 && !scl_sync && timeout_val!=0 &&
                   stretch >= timeout_val-1'b1;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            scl_meta<=1'b1; scl_sync<=1'b1;
            sda_meta<=1'b1; sda_sync<=1'b1;
        end else begin
            scl_meta<=scl_in; scl_sync<=scl_meta;
            sda_meta<=sda_in; sda_sync<=sda_meta;
        end
    end
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state<=IDLE; count<=0; stretch<=0; settle<=0; bit_no<=0;
            read_q<=0; nack_q<=0; tx_q<=0; rx<=0;
            scl_oe<=0; sda_oe<=0; done<=0;
            ack_error<=0; timeout_error<=0;
        end else begin
            done<=0; ack_error<=0; timeout_error<=0;
            if (wait_high && settle!=0) settle<=settle-1'b1;
            if (wait_high && settle==0 && !scl_sync) stretch<=stretch+1'b1;
            else stretch<=0;
            if (expired) begin
                state<=IDLE; scl_oe<=0; sda_oe<=0;
                done<=1; timeout_error<=1; count<=0; stretch<=0;
            end else case (state)
                IDLE: if (req) begin
                    count<=0; stretch<=0;
                    if (op==0) begin
                        // Low setup also makes repeated START safe.
                        scl_oe<=1; sda_oe<=0; state<=START_LOW;
                    end else if (op==1) begin
                        scl_oe<=1; sda_oe<=1; state<=STOP_LOW;
                    end else begin
                        read_q<=rd; nack_q<=nack; tx_q<=tx;
                        bit_no<=7; rx<=0; scl_oe<=1;
                        sda_oe<=!rd && !tx[7]; state<=BIT_LOW;
                    end
                end
                START_LOW: if (count==lo-1'b1) begin
                    count<=0; scl_oe<=0; settle<=3; state<=START_WAIT;
                end else count<=count+1'b1;
                START_WAIT: if (scl_sync) begin
                    if (count==high_ticks-1'b1) begin
                        count<=0; sda_oe<=1; state<=START_HOLD;
                    end else count<=count+1'b1;
                end else count<=0;
                START_HOLD: if (count==hi-1'b1) begin
                    scl_oe<=1; count<=0; done<=1; state<=IDLE;
                end else count<=count+1'b1;
                STOP_LOW: if (count==lo-1'b1) begin
                    count<=0; scl_oe<=0; settle<=3; state<=STOP_WAIT;
                end else count<=count+1'b1;
                STOP_WAIT: if (scl_sync) begin
                    if (count==high_ticks-1'b1) begin
                        count<=0; sda_oe<=0; state<=STOP_HOLD;
                    end else count<=count+1'b1;
                end else count<=0;
                STOP_HOLD: if (count==hi-1'b1) begin
                    count<=0; done<=1; state<=IDLE;
                end else count<=count+1'b1;
                BIT_LOW: if (count==lo-1'b1) begin
                    count<=0; scl_oe<=0; settle<=3; state<=BIT_HIGH;
                end else count<=count+1'b1;
                BIT_HIGH: if (scl_sync) begin
                    if (count==high_ticks-1'b1) begin
                        if (read_q) rx[bit_no]<=sda_sync;
                        count<=0; scl_oe<=1;
                        if (bit_no==0) begin
                            sda_oe<=read_q && !nack_q; state<=ACK_LOW;
                        end else begin
                            bit_no<=bit_no-1'b1;
                            sda_oe<=!read_q && !tx_q[bit_no-1'b1];
                            state<=BIT_LOW;
                        end
                    end else count<=count+1'b1;
                end else count<=0;
                ACK_LOW: if (count==lo-1'b1) begin
                    count<=0; scl_oe<=0; settle<=3; state<=ACK_HIGH;
                end else count<=count+1'b1;
                ACK_HIGH: if (scl_sync) begin
                    if (count==high_ticks-1'b1) begin
                        count<=0; scl_oe<=1; sda_oe<=0;
                        done<=1; ack_error<=!read_q && sda_sync;
                        state<=IDLE;
                    end else count<=count+1'b1;
                end else count<=0;
                default: begin state<=IDLE; scl_oe<=0; sda_oe<=0; end
            endcase
        end
    end
endmodule
`default_nettype wire
