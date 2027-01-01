`timescale 1ns/1ps
module tb_peripheral_result;
reg clk=0;always #5 clk=~clk;
reg rst=1,take=0,fault=0;
reg [511:0] payload=0;
wire tx,overflow;
localparam CPB=50;
peripheral_result_uart #(.CLKS_PER_BIT(CPB)) dut(clk,rst,take,fault,payload,tx,overflow);
integer fd,received=0,j;
reg [7:0] b;
task emit_event(input [7:0] k,input [7:0] w,input [15:0] id,input [15:0] cnt,input bad);
begin
 @(negedge clk);payload=0;
 payload[7:0]=k;payload[15:8]=(k==1)?0:1;
 payload[23:16]=w;payload[24]=bad;payload[47:32]=id;
 payload[95:64]=100;payload[127:96]=300;payload[191:128]=400;
 payload[495:480]=cnt;
 take=1;@(negedge clk);take=0;
 repeat(25000) @(negedge clk);
end
endtask
initial begin
 fd=$fopen("peripheral_wire.bin","wb");
 forever begin
  @(negedge tx);
  repeat(CPB+CPB/2) @(posedge clk);
  for(j=0;j<8;j=j+1)begin b[j]=tx;repeat(CPB)@(posedge clk);end
  if(tx!==1) $fatal(1,"Bad stop bit");
  $fwrite(fd,"%c",b);received=received+1;
 end
end
integer i;
initial begin
 repeat(10)@(negedge clk);rst=0;
 for(i=0;i<12;i=i+1)emit_event(1,i,i,768,0);
 emit_event(1,1,20,767,0);emit_event(1,2,21,768,1);
 fault=1;emit_event(1,3,22,768,0);
 emit_event(3,255,65535,0,0);fault=0;
 emit_event(2,255,24,0,0);
 if(overflow || received!=14*44)$fatal(1,"Wrong bytes %d",received);
 $fclose(fd);$display("PASS: PCN2 UART %0d bytes, invalid DONE suppressed",received);
 $finish;
end
initial begin #5000000;$fatal(1,"Timeout");end
endmodule
