// Diagnostic-only USB UART, 44-byte fixed records. CRC-16/CCITT-FALSE.
module cnn_diagnostic_uart #(parameter integer CLKS_PER_BIT=868)(
 input wire clk,rst,event_valid,
 input wire [7:0] event_type,reason,winner,
 input wire [15:0] segment_id,
 input wire [63:0] action_logits,
 input wire [191:0] device_scores,
 output wire tx,
 output reg overflow,
 output wire active
);
 reg [335:0] payload;
 reg [5:0] index;
 reg [15:0] crc;
 wire uart_busy,uart_done;
 reg sending;
 assign active=sending||uart_busy;
 wire send=sending&&!uart_busy;
 wire [7:0] data=index<42?payload[7:0]:index==42?crc[7:0]:crc[15:8];
 function automatic [15:0] crc_step(input [15:0] c,input [7:0] b);
   reg [15:0] t;
   integer i;
   begin
     t=c^{b,8'b0};
     for(i=0;i<8;i=i+1) t=t[15]?(t<<1)^16'h1021:t<<1;
     crc_step=t;
   end
 endfunction
 uart_tx_8n1 #(.CLKS_PER_BIT(CLKS_PER_BIT)) uart(
 .clk(clk),.rst_n(!rst),.send(send),.data(data),.tx(tx),.busy(uart_busy),.done(uart_done));
 always @(posedge clk) begin
   if(rst) begin sending<=0;overflow<=0;payload<=0;index<=0;crc<=16'hffff;end
   else begin
     if(event_valid) begin
       if(active||uart_busy) overflow<=1;
       else begin
         // Byte order: ASCII PCN2, type, reason, winner, reserved, ID,
         // two signed action logits, six signed device scores, CRC.
         payload<={device_scores,action_logits,segment_id,8'd0,winner,reason,event_type,32'h324e4350};
         sending<=1;index<=0;crc<=16'hffff;
       end
     end
     if(send) begin
       if(index<42) begin payload<=payload>>8;crc<=crc_step(crc,data);end
       if(index==43) sending<=0;
       else index<=index+1'b1;
     end
   end
 end
endmodule
