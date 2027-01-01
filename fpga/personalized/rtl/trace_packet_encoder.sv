// 860-byte TRC1 record: 88-byte header, 256 PCM24 samples, CRC32.
module trace_packet_encoder(
 input wire clk,rst_n,
 input wire [87:0] head,input wire [10:0] count,input wire [31:0] dropped,
 input wire event_valid,input wire [511:0] event_payload,
 output wire pop, output reg send,output reg [7:0] data,
 input wire busy,done,output wire event_take
);
 localparam IDLE=0,LOAD=1,ISSUE=2,WAIT_DONE=3;
 reg [1:0] state;
 reg [23:0] payload[0:255];
 reg [7:0] load_idx;
 reg [9:0] pos;
 reg [31:0] seq,drop_snapshot,crc;
 reg [63:0] first_index;
 reg gap;
 reg [511:0] event_snapshot;
 reg [7:0] byte_value;
 integer offset;
 function automatic [31:0] crc_byte(input [31:0] old,input [7:0] b);
  reg [31:0] c;integer i;
  begin c=old^{24'b0,b};for(i=0;i<8;i=i+1)c=(c>>1)^((c[0])?32'hedb88320:32'b0);crc_byte=c;end
 endfunction
 assign pop=(state==LOAD&&count!=0);
 assign event_take=state==IDLE&&count>=256&&event_valid;
 always @* begin
  byte_value=0;offset=0;
  case(pos)
   0:byte_value=8'h54;1:byte_value=8'h52;2:byte_value=8'h43;3:byte_value=8'h31;
   20:byte_value={7'b0,gap};
   default:begin
    if(pos>=4&&pos<8)byte_value=seq>>(8*(pos-4));
    else if(pos>=8&&pos<16)byte_value=first_index>>(8*(pos-8));
    else if(pos>=16&&pos<20)byte_value=drop_snapshot>>(8*(pos-16));
    else if(pos>=24&&pos<88)byte_value=event_snapshot>>(8*(pos-24));
    else if(pos>=88&&pos<856)begin offset=pos-88;byte_value=payload[offset/3]>>(8*(offset%3));end
    else if(pos>=856)byte_value=(~crc)>>(8*(pos-856));
   end
  endcase
 end
 always @(posedge clk)begin
  if(!rst_n)begin state<=IDLE;load_idx<=0;pos<=0;seq<=0;drop_snapshot<=0;crc<=32'hffffffff;first_index<=0;gap<=0;event_snapshot<=0;send<=0;data<=0;end
  else begin
   send<=0;
   case(state)
    IDLE:if(count>=256)begin load_idx<=0;gap<=0;event_snapshot<=event_valid?event_payload:512'd0;state<=LOAD;end
    LOAD:if(pop)begin
      payload[load_idx]<=head[23:0];
      if(load_idx==0)first_index<=head[87:24];
      else if(head[87:24]!=first_index+{56'd0,load_idx})gap<=1;
      if(load_idx==255)begin drop_snapshot<=dropped;pos<=0;crc<=32'hffffffff;state<=ISSUE;end
      else load_idx<=load_idx+1'b1;
    end
    ISSUE:if(!busy)begin data<=byte_value;send<=1;if(pos<856)crc<=crc_byte(crc,byte_value);state<=WAIT_DONE;end
    WAIT_DONE:if(done)begin if(pos==859)begin seq<=seq+1;state<=IDLE;end else begin pos<=pos+1'b1;state<=ISSUE;end end
   endcase
  end
 end
endmodule
