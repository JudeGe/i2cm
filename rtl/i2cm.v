`timescale 1ns/1ps
`default_nettype none
module i2cm (
    input wire clk, reset_n,
    input wire psel, penable, pwrite,
    input wire [7:0] paddr,
    input wire [31:0] pwdata,
    output reg [31:0] prdata,
    output wire pready, pslverr,
    output wire i2c_irq,
    inout wire scl, sda
);
    wire scl_oe, sda_oe;
    assign scl = scl_oe ? 1'b0 : 1'bz;
    assign sda = sda_oe ? 1'b0 : 1'bz;
    reg [31:0] scl_cfg, extra_cfg;
    reg [8:0] frame_cfg;
    reg [2:0] irq_en, irq_st;
    reg [9:0] error_info;
    reg [10:0] fdata [0:31];
    reg [31:0] scl_shadow, timeout_shadow;
    reg [5:0] total, ordinal;
    reg endian_q, busy, fault;
    reg [10:0] desc;
    reg [4:0] index_q;
    localparam IDLE=4'd0, LOAD=4'd1, START_REQ=4'd2,
        START_WAIT=4'd3, BYTE_REQ=4'd4, BYTE_WAIT=4'd5,
        STOP_REQ=4'd6, STOP_WAIT=4'd7, ADVANCE=4'd8,
        FINISH=4'd9;
    reg [3:0] state;
    wire [4:0] current_index = endian_q ? total[4:0]-1'b1-ordinal[4:0] : ordinal[4:0];
    wire [4:0] next_index = endian_q ? index_q-1'b1 : index_q+1'b1;
    wire last = ordinal==total-1'b1;
    wire read_nack = last || desc[9] || !fdata[next_index][10] || fdata[next_index][8];
    wire access = psel && penable && reset_n;
    wire fd_addr = paddr>=8'h30 && paddr<=8'hac && paddr[1:0]==0;
    wire ctrl_addr = paddr<=8'h20 && paddr[1:0]==0;
    wire ro_addr = paddr==0 || paddr==4 || paddr==8;
    wire bad_timing = pwrite && paddr==8'h20 && pwdata[0] && !busy && !fault &&
                      (scl_cfg[15:0]<5 || scl_cfg[31:16]<5);
    assign pready = access;
    assign pslverr = access && ((!fd_addr && !ctrl_addr) ||
        (fd_addr && busy) || (pwrite && ro_addr) || bad_timing);
    wire wr = access && pwrite && !pslverr;
    wire launch = wr && paddr==8'h20 && pwdata[0] && !busy && !fault;
    wire [4:0] apb_index = (paddr-8'h30)>>2;
    wire phy_done, phy_ack, phy_timeout;
    wire [7:0] phy_rx;
    wire phy_req = state==START_REQ || state==BYTE_REQ || state==STOP_REQ;
    wire [1:0] phy_op = state==START_REQ ? 2'd0 : state==STOP_REQ ? 2'd1 : 2'd2;
    wire done_event = state==FINISH;
    wire ack_event = busy && phy_done && phy_ack;
    wire timeout_event = busy && phy_done && phy_timeout;
    wire [2:0] events = {timeout_event,ack_event,done_event};
    assign i2c_irq = |(irq_en & irq_st);
    i2cm_phy u_phy (
        .clk(clk), .reset_n(reset_n), .req(phy_req), .op(phy_op),
        .rd(desc[10]), .nack(read_nack), .tx(desc[7:0]),
        .low_cnt(scl_shadow[15:0]), .high_cnt(scl_shadow[31:16]),
        .timeout_val(timeout_shadow), .scl_in(scl), .sda_in(sda),
        .scl_oe(scl_oe), .sda_oe(sda_oe), .done(phy_done),
        .ack_error(phy_ack), .timeout_error(phy_timeout), .rx(phy_rx)
    );
    always @* begin
        prdata=0;
        if (psel && !pwrite && !pslverr && reset_n) begin
            if (fd_addr) prdata={21'd0,fdata[apb_index]};
            else case (paddr)
                8'h00: prdata=32'h20261010;
                8'h04: prdata={31'd0,busy};
                8'h08: prdata={22'd0,error_info};
                8'h0c: prdata={29'd0,irq_en};
                8'h10: prdata={29'd0,irq_st};
                8'h14: prdata=scl_cfg;
                8'h18: prdata={23'd0,frame_cfg};
                8'h1c: prdata=extra_cfg;
                default: prdata=0;
            endcase
        end
    end
    integer i;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            scl_cfg<=0; frame_cfg<=0; extra_cfg<=0; irq_en<=0;
            irq_st<=0; error_info<=0; scl_shadow<=0; timeout_shadow<=0;
            total<=0; ordinal<=0; endian_q<=0; busy<=0; fault<=0;
            state<=IDLE; desc<=0; index_q<=0;
            for (i=0;i<32;i=i+1) fdata[i]<=0;
        end else begin
            // Hardware set wins over simultaneous software W1C.
            if (wr && paddr==8'h10) irq_st<=(irq_st & ~pwdata[2:0]) | events;
            else irq_st<=irq_st | events;
            if (wr) begin
                case (paddr)
                    8'h0c: irq_en<=pwdata[2:0];
                    8'h14: scl_cfg<=pwdata;
                    8'h18: frame_cfg<=pwdata[8:0] & 9'h11f;
                    8'h1c: extra_cfg<=pwdata;
                    default: if (fd_addr) fdata[apb_index]<=pwdata[10:0];
                endcase
            end
            if (ack_event || timeout_event) begin
                if (!fault) error_info<={timeout_event,ack_event,3'd0,index_q};
                fault<=1;
                if (timeout_event) state<=FINISH; // SCL may be stuck: release, do not hang on STOP.
                else state<=STOP_REQ;
            end else case (state)
                IDLE: if (launch) begin
                    scl_shadow<=scl_cfg; timeout_shadow<=extra_cfg;
                    total<=frame_cfg[4:0]==0 ? 6'd32 : {1'b0,frame_cfg[4:0]};
                    endian_q<=frame_cfg[8]; ordinal<=0;
                    busy<=1; state<=LOAD;
                end
                LOAD: begin
                    index_q<=current_index; desc<=fdata[current_index];
                    state<=fdata[current_index][8] ? START_REQ : BYTE_REQ;
                end
                START_REQ: state<=START_WAIT;
                START_WAIT: if (phy_done) state<=BYTE_REQ;
                BYTE_REQ: state<=BYTE_WAIT;
                BYTE_WAIT: if (phy_done) begin
                    if (desc[10]) fdata[index_q][7:0]<=phy_rx;
                    state<=desc[9] ? STOP_REQ : ADVANCE;
                end
                STOP_REQ: state<=STOP_WAIT;
                STOP_WAIT: if (phy_done) state<=fault ? FINISH : ADVANCE;
                ADVANCE: if (last) state<=FINISH;
                         else begin ordinal<=ordinal+1'b1; state<=LOAD; end
                FINISH: begin busy<=0; state<=IDLE; end
                default: begin busy<=0; state<=IDLE; end
            endcase
        end
    end
endmodule
`default_nettype wire
