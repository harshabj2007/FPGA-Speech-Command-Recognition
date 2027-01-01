`timescale 1ns/1ps
module tb_pcm_acquisition;
 reg clk=0,rst_n=0,valid=0; always #5 clk=~clk;
 reg signed [23:0] sample=0;
 wire [87:0] head; wire [10:0] count; wire [31:0] dropped;
 wire pop,send,busy,done,tx; wire [7:0] data;
 pcm_fifo f(clk,rst_n,valid,pop,sample,head,count,dropped);
 pcm_packet_encoder e(clk,rst_n,head,count,dropped,pop,send,data,busy,done);
 uart_tx_8n1 #(.CLKS_PER_BIT(50)) u(clk,rst_n,send,data,tx,busy,done);
 integer i,j,k,fd; reg [7:0] b;
 initial begin
  repeat(10) @(negedge clk); rst_n=1;
  for(i=0;i<1024;i=i+1) begin
   repeat(2047) @(negedge clk); sample=i-512; valid=1;
   @(negedge clk); valid=0;
  end
 end
 initial begin
  fd=$fopen("pcm_wire.bin","wb"); if(!fd) $fatal(1,"file open");
  for(j=0;j<3200;j=j+1) begin
   @(negedge tx); #250; if(tx!==0) $fatal(1,"start");
   for(k=0;k<8;k=k+1) begin #500; b[k]=tx; end
   #500; if(tx!==1) $fatal(1,"stop"); $fwrite(fd,"%c",b);
  end
  $fclose(fd); if(dropped!=0 || count!=0) $fatal(1,"FIFO state");
  $display("PASS: 3200 UART bytes captured"); $finish;
 end
 initial begin #40000000; $fatal(1,"timeout"); end
endmodule
