`timescale 1ns/1ps
module tb_vad_equivalence;
 reg clk=0;always #5 clk=~clk;
 reg rst=1,frame_valid=0;
 reg [63:0] frame_end=0;
 reg [24:0] mad=0,noise=0;
 reg [26:0] threshold_off=0;
 reg activity_start=0,activity_end=0,active=0;
 wire [0:0] segment_valid,ref_segment_valid;
 wire [63:0] segment_begin,ref_segment_begin;
 wire [63:0] segment_end,ref_segment_end;
 wire [3:0] segment_tail_hops,ref_segment_tail_hops;
 wire [0:0] segment_open,ref_segment_open;
 wire [0:0] begin_valid,ref_begin_valid;
 wire [63:0] open_begin,ref_open_begin;
 wire [63:0] safe_limit,ref_safe_limit;
 wire [0:0] stream_open,ref_stream_open;
 wire [0:0] stream_close_valid,ref_stream_close_valid;
 wire [63:0] stream_close_begin,ref_stream_close_begin;
 wire [63:0] stream_close_end,ref_stream_close_end;
 adaptive_segment_bounds dut(.*);
 adaptive_segment_bounds_reference ref_dut(.clk(clk),.rst(rst),.frame_valid(frame_valid),.frame_end(frame_end),.mad(mad),.noise(noise),.threshold_off(threshold_off),.activity_start(activity_start),.activity_end(activity_end),.active(active),.segment_valid(ref_segment_valid),.segment_begin(ref_segment_begin),.segment_end(ref_segment_end),.segment_tail_hops(ref_segment_tail_hops),.segment_open(ref_segment_open),.begin_valid(ref_begin_valid),.open_begin(ref_open_begin),.safe_limit(ref_safe_limit),.stream_open(ref_stream_open),.stream_close_valid(ref_stream_close_valid),.stream_close_begin(ref_stream_close_begin),.stream_close_end(ref_stream_close_end));
 integer seed=16064,frames=0;
 initial begin
  repeat(3)@(negedge clk);rst=0;
  for(integer i=0;i<50000;i=i+1)begin
   @(negedge clk);
   rst=(i%5000==4999);
   frame_valid=($random(seed)&3)!=0;
   if(i%5000==0)frame_end=64'hffffffffffffd000;
   else if(frame_valid)frame_end=frame_end+64'd512;
   mad=25'($random(seed));noise=25'($random(seed));
   case(i%8)
    0:noise=0;
    1:noise=1;
    2:begin noise=25'd10000;mad=25'd159999;end
    3:begin noise=25'd10000;mad=25'd160000;end
    4:begin noise=25'd10000;mad=25'd639999;end
    5:begin noise=25'd10000;mad=25'd640000;end
    default:;
   endcase
   threshold_off=27'($random(seed));active=($random(seed)&1)!=0;
   activity_start=($random(seed)&15)==0;activity_end=($random(seed)&7)==0;
   #1;
   if(dut.chosen!==ref_dut.chosen||dut.tail_bound!==ref_dut.tail_bound)
     $fatal(1,"Internal arithmetic mismatch at cycle %0d",i);
   @(posedge clk);#1;
   if(segment_valid!==ref_segment_valid)$fatal(1,"segment_valid mismatch at cycle %0d",i);
   if(segment_begin!==ref_segment_begin)$fatal(1,"segment_begin mismatch at cycle %0d",i);
   if(segment_end!==ref_segment_end)$fatal(1,"segment_end mismatch at cycle %0d",i);
   if(segment_tail_hops!==ref_segment_tail_hops)$fatal(1,"segment_tail_hops mismatch at cycle %0d",i);
   if(segment_open!==ref_segment_open)$fatal(1,"segment_open mismatch at cycle %0d",i);
   if(begin_valid!==ref_begin_valid)$fatal(1,"begin_valid mismatch at cycle %0d",i);
   if(open_begin!==ref_open_begin)$fatal(1,"open_begin mismatch at cycle %0d",i);
   if(safe_limit!==ref_safe_limit)$fatal(1,"safe_limit mismatch at cycle %0d",i);
   if(stream_open!==ref_stream_open)$fatal(1,"stream_open mismatch at cycle %0d",i);
   if(stream_close_valid!==ref_stream_close_valid)$fatal(1,"stream_close_valid mismatch at cycle %0d",i);
   if(stream_close_begin!==ref_stream_close_begin)$fatal(1,"stream_close_begin mismatch at cycle %0d",i);
   if(stream_close_end!==ref_stream_close_end)$fatal(1,"stream_close_end mismatch at cycle %0d",i);
   if(frame_valid&&!rst)frames=frames+1;
  end
  $display("PASS: 50000 randomized cycles, %0d frame commits, old/new cycle-exact, including index wrap and threshold edges.",frames);
  $finish;
 end
endmodule
