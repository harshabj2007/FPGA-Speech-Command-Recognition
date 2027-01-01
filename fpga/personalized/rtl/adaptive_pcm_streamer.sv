`timescale 1ns/1ps
// Two in-flight descriptors (one being streamed + one pending). The exclusive
// safe watermark NEVER advances past the latest permissible adaptive sample.
module adaptive_pcm_streamer #(
 parameter integer ADDR_BITS=15
)(
 input wire clk,rst,external_fault,
 input wire begin_valid,segment_open,segment_valid,
 input wire [63:0] open_begin,safe_limit,segment_begin,segment_end,
 input wire [31:0] write_sequence,
 input wire [ADDR_BITS:0] fill_count,
 output wire read_req,
 output wire [31:0] read_sequence,
 input wire signed [15:0] read_pcm,
 input wire read_valid,read_miss,
 output reg out_valid,
 input wire out_ready,
 output reg [1:0] out_kind,
 output reg signed [15:0] out_pcm,
 output reg [31:0] out_sequence,
 output reg [15:0] out_segment_id,
 output reg error,
 output wire busy
);
 localparam IDLE=0,SSTART=1,FETCH=2,WAIT_RD=3,SPCM=4,SEND=5,SABORT=6;
 reg [2:0] state;
 reg [63:0] begins[0:1],limits[0:1],cursor;
 reg closed[0:1],used[0:1];
 reg [15:0] ids[0:1],next_id;
 reg head,tail;
 reg [1:0] count;
 wire past_limit=cursor>limits[head];
 wire need_pcm=cursor<limits[head];
 wire [31:0] age=write_sequence-cursor[31:0];
 wire [31:0] fill32={{(31-ADDR_BITS){1'b0}},fill_count};
 wire available=(age!=0)&&(age<=fill32);
 wire fault=error||external_fault;
 wire push=begin_valid&&!fault&&count<2;
 wire pop=(state==SEND||state==SABORT)&&out_valid&&out_ready;
 wire close_match=(used[0]&&begins[0]==segment_begin)||(used[1]&&begins[1]==segment_begin);
 assign read_sequence=cursor[31:0];
 assign read_req=state==FETCH&&!fault&&need_pcm&&available;
 assign busy=count!=0||state!=IDLE;
 integer i;
 task automatic offer_abort;
 begin out_kind<=3;out_sequence<=cursor[31:0];out_pcm<=0;out_valid<=1;state<=SABORT;end
 endtask
 always @(posedge clk)begin
  if(rst)begin
   state<=IDLE;count<=0;head<=0;tail<=0;next_id<=0;cursor<=0;out_valid<=0;out_kind<=0;
   out_pcm<=0;out_sequence<=0;out_segment_id<=0;error<=0;
   for(i=0;i<2;i=i+1)begin begins[i]<=0;limits[i]<=0;closed[i]<=0;used[i]<=0;ids[i]<=0;end
  end else begin
   if(external_fault||begin_valid&&count==2||segment_valid&&!close_match)error<=1;
   for(i=0;i<2;i=i+1)begin
    if(used[i]&&!closed[i]&&segment_open&&begins[i]==open_begin)begin
     if(safe_limit<limits[i])error<=1;else limits[i]<=safe_limit;
    end
    if(used[i]&&segment_valid&&begins[i]==segment_begin)begin
     if(segment_end<limits[i])error<=1;else begin limits[i]<=segment_end;closed[i]<=1;end
    end
   end
   if(pop)begin used[head]<=0;head<=~head;end
   if(push)begin
    used[tail]<=1;begins[tail]<=open_begin;limits[tail]<=safe_limit;closed[tail]<=0;
    ids[tail]<=next_id;next_id<=next_id+16'd1;tail<=~tail;
   end
   case({push,pop})
    2'b10:count<=count+2'd1;
    2'b01:count<=count-2'd1;
    default:;
   endcase
   case(state)
    IDLE:begin out_valid<=0;
     if(count!=0&&!fault)begin
      cursor<=begins[head];out_sequence<=begins[head][31:0];out_segment_id<=ids[head];
      out_kind<=1;out_pcm<=0;out_valid<=1;state<=SSTART;
     end
    end
    SSTART:if(out_valid&&out_ready)begin out_valid<=0;state<=FETCH;end
    FETCH:begin
     if(fault||past_limit||(need_pcm&&age>fill32))begin error<=1;offer_abort();end
     else if(closed[head]&&cursor==limits[head])begin
      out_kind<=2;out_sequence<=cursor[31:0];out_pcm<=0;out_valid<=1;state<=SEND;
     end else if(read_req)state<=WAIT_RD;
    end
    WAIT_RD:begin
     if(fault||read_miss)begin error<=1;offer_abort();end
     else if(read_valid)begin
      out_kind<=0;out_sequence<=cursor[31:0];out_pcm<=read_pcm;out_valid<=1;state<=SPCM;
     end
    end
    SPCM:if(out_valid&&out_ready)begin cursor<=cursor+64'd1;out_valid<=0;state<=FETCH;end
    SEND,SABORT:if(out_valid&&out_ready)begin out_valid<=0;state<=IDLE;end
    default:begin error<=1;state<=IDLE;end
   endcase
  end
 end
endmodule
