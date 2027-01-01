`timescale 1ns/1ps
module tb_personalized_fusion #(parameter integer N=24);
 reg clk=0;always #5 clk=~clk;
 reg rst_n=0,start=0,feature_we=0;
 reg [9:0] feature_addr=0;
 reg signed [7:0] feature_data=0;
 wire busy,done;wire [3:0] winner;
 wire [63:0] action_logits;wire [191:0] device_scores;
 personalized_fusion_int8 dut(.*);
 reg [7:0] features[0:N*768-1];
 reg [3:0] expected[0:N-1];
 reg [31:0] expected_a[0:N*2-1],expected_d[0:N*6-1];
 integer v,i,cycles;
 initial begin
  $readmemh("verification/features.mem",features);
  $readmemh("verification/expected.mem",expected);
  $readmemh("verification/action_logits.mem",expected_a);
  $readmemh("verification/device_scores.mem",expected_d);
  repeat(4) @(negedge clk);rst_n=1;
  for(v=0;v<N;v=v+1) begin
   for(i=0;i<768;i=i+1) begin
    @(negedge clk);feature_we=1;feature_addr=10'(i);feature_data=features[v*768+i];
   end
   @(negedge clk);feature_we=0;start=1;
   @(negedge clk);start=0;cycles=0;
   while(!done && cycles<1500000) begin @(negedge clk);cycles=cycles+1;end
   if(!done) $fatal(1,"Timeout on vector %0d",v);
   for(i=0;i<2;i=i+1) if(action_logits[i*32+:32]!==expected_a[v*2+i])
    $fatal(1,"Vector %0d action %0d: got %h expected %h",v,i,action_logits[i*32+:32],expected_a[v*2+i]);
   for(i=0;i<6;i=i+1) if(device_scores[i*32+:32]!==expected_d[v*6+i])
    $fatal(1,"Vector %0d device %0d: got %h expected %h",v,i,device_scores[i*32+:32],expected_d[v*6+i]);
   if(winner!==expected[v]) $fatal(1,"Vector %0d winner: got %d expected %d",v,winner,expected[v]);
   $display("PASS vector %0d winner=%0d cycles=%0d",v,winner,cycles);
  end
  $display("PASS: %0d/%0d winners, %0d/%0d action logits, %0d/%0d device scores bit-exact.",N,N,2*N,2*N,6*N,6*N);
  $finish;
 end
endmodule
