`timescale 1ns/1ps
// Frame-domain frozen policy 16/64 T4 F1. Output complete exclusive ranges.
// No early END: merge until legacy end+2048 samples. Tail=0 denotes legacy.
module adaptive_segment_bounds(
 input wire clk,rst,
 input wire frame_valid,
 input wire [63:0] frame_end,
 input wire [24:0] mad,noise,
 input wire [26:0] threshold_off,
 input wire activity_start,activity_end,active,
 output reg segment_valid,
 output reg [63:0] segment_begin,segment_end,
 output reg [3:0] segment_tail_hops,
 output reg segment_open,
 output reg begin_valid,
 output reg [63:0] open_begin,safe_limit,
 output reg stream_open,stream_close_valid,
 output reg [63:0] stream_close_begin,stream_close_end
);
 reg [24:0] h0,h1,h2,h3;
 reg [63:0] begin_q,anchor_q,deadline_q;
 reg pending;
 reg [63:0] last_frame_q;
 reg [3:0] tail_q;
 // Equivalent comparison without the serial maximum tree:
 // max(values)<N*2^k iff every value>>k is <N.
 wire [24:0] nfloor=noise==0?25'd1:noise;
 wire below16=({4'd0,mad[24:4]}<nfloor)&&({4'd0,h0[24:4]}<nfloor)&&
              ({4'd0,h1[24:4]}<nfloor)&&({4'd0,h2[24:4]}<nfloor)&&
              ({4'd0,h3[24:4]}<nfloor);
 wire below64=({6'd0,mad[24:6]}<nfloor)&&({6'd0,h0[24:6]}<nfloor)&&
              ({6'd0,h1[24:6]}<nfloor)&&({6'd0,h2[24:6]}<nfloor)&&
              ({6'd0,h3[24:6]}<nfloor);
 wire [3:0] chosen=below16?4'd0:below64?4'd12:4'd4;
 wire close_now=segment_open&&pending&&frame_end>=deadline_q;
 // Precompute the only two nonzero tail offsets whenever the anchor changes.
 // Fixed-width 64-bit additions retain the original wrap behavior.
 reg [63:0] anchor4_q,anchor12_q;
 wire [63:0] tail_bound=tail_q==4?anchor4_q:tail_q==12?anchor12_q:anchor_q;
 wire [63:0] available_limit=pending&&last_frame_q>deadline_q?deadline_q:last_frame_q;
 // Two-stage descriptor pipeline. Every control and index refers to the
 // same snapshot; the raw completed range remains available for diagnostics.
 reg begin_pulse;
 reg [63:0] limit1,tail1,begin1,close_begin1,close_end1;
 reg legacy1,open1,start1,close1;
 always @(posedge clk) begin
  if(rst)begin
   limit1<=0;tail1<=0;begin1<=0;close_begin1<=0;close_end1<=0;
   legacy1<=0;open1<=0;start1<=0;close1<=0;
   open_begin<=0;safe_limit<=0;begin_valid<=0;
   stream_open<=0;stream_close_valid<=0;stream_close_begin<=0;stream_close_end<=0;
  end else begin
   limit1<=available_limit;tail1<=tail_bound;legacy1<=tail_q==0;
   begin1<=begin_q;open1<=segment_open;start1<=begin_pulse;
   close1<=segment_valid;close_begin1<=segment_begin;close_end1<=segment_end;
   safe_limit<=legacy1||limit1<tail1?limit1:tail1;
   open_begin<=begin1;stream_open<=open1;begin_valid<=start1;
   stream_close_valid<=close1;stream_close_begin<=close_begin1;stream_close_end<=close_end1;
  end
 end
 always @(posedge clk) begin
  if(rst)begin
   h0<=0;h1<=0;h2<=0;h3<=0;begin_q<=0;anchor_q<=0;anchor4_q<=64'd2048;anchor12_q<=64'd6144;deadline_q<=0;pending<=0;tail_q<=0;
   segment_valid<=0;segment_begin<=0;segment_end<=0;segment_tail_hops<=0;segment_open<=0;begin_pulse<=0;last_frame_q<=0;
  end else begin
   segment_valid<=0;begin_pulse<=0;
   if(frame_valid)begin
    last_frame_q<=frame_end;
    h3<=h2;h2<=h1;h1<=h0;h0<=mad;
    if(close_now)begin
     segment_valid<=1;segment_begin<=begin_q;segment_tail_hops<=tail_q;
     segment_end<=tail_q==0||tail_bound>=deadline_q?deadline_q:tail_bound;
     segment_open<=0;pending<=0;
    end
    if(activity_start)begin
     if(!segment_open||close_now)begin
      segment_open<=1;begin_pulse<=1;begin_q<=frame_end>=8192?frame_end-64'd8192:0;
      anchor_q<=frame_end;anchor4_q<=frame_end+64'd2048;anchor12_q<=frame_end+64'd6144;tail_q<=chosen;
     end else begin
      // Another START before the old close deadline: use full legacy range.
      tail_q<=0;
     end
     pending<=0;
    end
    if(active&&{2'd0,mad}>=threshold_off&&(segment_open||activity_start))begin
     anchor_q<=frame_end;anchor4_q<=frame_end+64'd2048;anchor12_q<=frame_end+64'd6144;
    end
    if(activity_end&&segment_open)begin
     pending<=1;deadline_q<=frame_end+64'd2048;
    end
   end
  end
 end
endmodule
