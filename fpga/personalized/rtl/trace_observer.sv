// Non-intrusive snapshots of the exact stream consumed by the CNN.
module trace_observer(
 input wire clk,rst,sample_valid,
 input wire xfer,input wire [1:0] kind,input wire [31:0] seq_index,
 input wire feature_valid,input wire [9:0] feature_index,input wire [7:0] feature_data,
 input wire done,rejected,input wire [2:0] reject_reason,input wire [15:0] id,
 input wire [3:0] winner,input wire [63:0] action,input wire [191:0] scores,
 input wire [7:0] fault_reason,input wire event_take,
 output reg event_valid,output reg [511:0] event_payload,output reg overflow
);
 reg [63:0] sample_index;
 reg [31:0] begin_index,end_index,feature_crc;
 reg [15:0] feature_count;
 reg feature_bad,reported;
 wire fault=fault_reason!=0;
 wire emit_fault=fault&&!reported;
 wire emit_result=(done||rejected)&&!fault;
 function automatic [31:0] crc_byte(input [31:0] old,input [7:0] b);
  reg [31:0] c;integer i;
  begin c=old^{24'b0,b};for(i=0;i<8;i=i+1)c=(c>>1)^((c[0])?32'hedb88320:32'b0);crc_byte=c;end
 endfunction
 always @(posedge clk)begin
  if(rst)begin sample_index<=0;begin_index<=0;end_index<=0;feature_crc<=32'hffffffff;feature_count<=0;feature_bad<=0;reported<=0;event_valid<=0;event_payload<=0;overflow<=0;end
  else begin
   if(sample_valid)sample_index<=sample_index+1'b1;
   if(xfer&&kind==1)begin begin_index<=seq_index;end_index<=0;feature_crc<=32'hffffffff;feature_count<=0;feature_bad<=0;end
   if(xfer&&(kind==2||kind==3))end_index<=seq_index;
   if(feature_valid)begin
    feature_crc<=crc_byte(feature_crc,feature_data);
    feature_count<=feature_count+1'b1;
    if({6'd0,feature_index}!=feature_count)feature_bad<=1;
   end
   if(event_take)event_valid<=0;
   if(emit_fault||emit_result)begin
    if(event_valid&&!event_take)overflow<=1;
    else begin
     // Event offsets within 64 bytes: type/reason/winner/flags, id,
     // reserved, begin/end, sample index, action, scores, CRC, count.
     event_payload<={16'd0,feature_count,~feature_crc,
        emit_result&&done?scores:192'd0,emit_result&&done?action:64'd0,
        sample_index,end_index,begin_index,16'd0,emit_fault?16'hffff:id,
        {7'd0,feature_bad},emit_result&&done?{4'd0,winner}:8'hff,
        emit_fault?fault_reason:rejected?{5'd0,reject_reason}:8'd0,
        emit_fault?8'd3:rejected?8'd2:8'd1};
     event_valid<=1;
     if(emit_fault)reported<=1;
    end
   end
  end
 end
endmodule
