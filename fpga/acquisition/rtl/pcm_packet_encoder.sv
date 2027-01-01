module pcm_packet_encoder(input wire clk,rst_n,
 input wire [87:0] head,input wire [10:0] count,input wire [31:0] dropped,
 output wire pop, output reg send, output reg [7:0] data,
 input wire busy,done);
 localparam IDLE=0, LOAD=1, ISSUE=2, WAIT_DONE=3;
 reg [1:0] state;
 reg [23:0] payload[0:255];
 reg [7:0] load_idx;
 reg [9:0] pos;
 reg [31:0] seq, drop_snapshot, crc;
 reg [63:0] first_index;
 reg gap;
 reg [7:0] byte_value;
 integer offset;
 function automatic [31:0] crc_byte(input [31:0] old,input [7:0] b);
  integer i; reg [31:0] c;
  begin c=old^{24'b0,b}; for(i=0;i<8;i=i+1) c=(c>>1)^((c[0])?32'hedb88320:32'b0); crc_byte=c; end
 endfunction
 assign pop=(state==LOAD && count!=0);
 always @* begin
  byte_value=0; offset=0;
  case(pos)
   0: byte_value=8'h50; 1: byte_value=8'h43; 2: byte_value=8'h4d; 3: byte_value=8'h31;
   4: byte_value=1; 5: byte_value={6'b0,gap,(drop_snapshot!=0)};
   6: byte_value=0; 7: byte_value=1;
   default: begin
    if(pos>=8 && pos<12) byte_value=seq >> (8*(pos-8));
    else if(pos>=12 && pos<20) byte_value=first_index >> (8*(pos-12));
    else if(pos>=20 && pos<24) byte_value=drop_snapshot >> (8*(pos-20));
    else if(pos>=28 && pos<796) begin offset=pos-28; byte_value=payload[offset/3] >> (8*(offset%3)); end
    else if(pos>=796) byte_value=(~crc) >> (8*(pos-796));
   end
  endcase
 end
 always @(posedge clk) begin
  if(!rst_n) begin state<=IDLE; load_idx<=0; pos<=0; seq<=0; drop_snapshot<=0; crc<=32'hffffffff; first_index<=0; gap<=0; send<=0; data<=0; end
  else begin
   send<=0;
   case(state)
    IDLE: if(count>=256) begin load_idx<=0; gap<=0; state<=LOAD; end
    LOAD: if(pop) begin
     payload[load_idx]<=head[23:0];
     if(load_idx==0) first_index<=head[87:24];
     else if(head[87:24] != first_index+{56'b0,load_idx}) gap<=1;
     if(load_idx==255) begin drop_snapshot<=dropped; pos<=0; crc<=32'hffffffff; state<=ISSUE; end
     else load_idx<=load_idx+1'b1;
    end
    ISSUE: if(!busy) begin data<=byte_value; send<=1; if(pos>=4 && pos<796) crc<=crc_byte(crc,byte_value); state<=WAIT_DONE; end
    WAIT_DONE: if(done) begin if(pos==799) begin seq<=seq+1'b1; state<=IDLE; end else begin pos<=pos+1'b1; state<=ISSUE; end end
   endcase
  end
 end
endmodule
