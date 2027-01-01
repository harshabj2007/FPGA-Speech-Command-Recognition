`timescale 1ns/1ps
module tb_trace;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,sample_valid=0;
 reg signed [23:0] sample;
 reg xfer=0;reg [1:0] kind=0;reg [31:0] seq_index=0;
 reg feature_valid=0;reg [9:0] feature_index=0;reg [7:0] feature_data=0;
 reg done=0,rejected=0;
 reg [2:0] reject_reason=0;reg [15:0] id=5;reg [3:0] winner=4;
 reg [63:0] action=64'hfffffffe00000001;
 reg [191:0] scores={32'd6,32'd5,32'd4,32'd3,32'd2,32'hfffffffd};
 reg [7:0] fault_reason=0;
 wire event_take,event_valid,overflow;
 wire [511:0] event_payload;
 wire [87:0] head;wire [10:0] count;wire [31:0] dropped;
 wire pop,send,busy,uart_done,tx;wire [7:0] data;
 trace_observer obs(.*);
 pcm_fifo fifo(.clk(clk),.rst_n(!rst),.valid(sample_valid),.pop(pop),.sample(sample),.head(head),.count(count),.dropped(dropped));
 trace_packet_encoder enc(.clk(clk),.rst_n(!rst),.head(head),.count(count),.dropped(dropped),.event_valid(event_valid),.event_payload(event_payload),.pop(pop),.send(send),.data(data),.busy(busy),.done(uart_done),.event_take(event_take));
 uart_tx_8n1 #(.CLKS_PER_BIT(50)) uart(.clk(clk),.rst_n(!rst),.send(send),.data(data),.tx(tx),.busy(busy),.done(uart_done));
 integer i,j,fd;reg [7:0] b;
 initial begin
   fd=$fopen("verification/trace_test.bin","wb");
   for(i=0;i<860*6;i=i+1)begin
     @(negedge tx);#250;if(tx!==0)$fatal(1,"start");
     for(j=0;j<8;j=j+1)begin #500;b[j]=tx;end
     #500;if(tx!==1)$fatal(1,"stop");
     $fwrite(fd,"%c",b);
   end
   $fclose(fd);
   if(dropped||overflow)$fatal(1,"loss");
   $display("PASS: six full trace packets at nominal sample and UART cadence.");$finish;
 end
 initial begin
   repeat(5)@(negedge clk);rst=0;
   for(int n=0;n<1536;n=n+1)begin
      @(negedge clk);sample=24'(n-768);sample_valid=1;
      @(negedge clk);sample_valid=0;
      repeat(2046)@(negedge clk);
   end
 end
 initial begin
   wait(!rst);
   repeat(30)@(negedge clk);xfer=1;kind=1;seq_index=12;
   @(negedge clk);xfer=0;
   repeat(700000)@(negedge clk);xfer=1;kind=2;seq_index=300;
   @(negedge clk);xfer=0;
   for(int n=0;n<768;n=n+1)begin
      @(negedge clk);feature_valid=1;feature_index=10'(n);feature_data=8'(n);
   end
   @(negedge clk);feature_valid=0;done=1;
   @(negedge clk);done=0;
 end
 initial begin #40000000;$fatal(1,"timeout");end
endmodule
