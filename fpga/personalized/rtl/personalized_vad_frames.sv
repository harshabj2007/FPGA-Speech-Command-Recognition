`timescale 1ns/1ps
// Frame-domain detector + completed segment range calculator.
module personalized_vad_frames(
 input wire clk,rst,frame_valid,
 input wire [24:0] mad,
 input wire [63:0] frame_end,
 output reg ready=1,
 output reg error=0,
 output wire processed,active,start_event,end_event,
 output wire [1:0] state_code,
 output wire [24:0] energy,noise,
 output wire [26:0] threshold_on,threshold_off,
 output wire [15:0] onset_count,release_count,
 output wire segment_valid,segment_open,
 output wire [63:0] segment_begin,segment_end,
 output wire [3:0] segment_tail_hops,
 output wire begin_valid,
 output wire [63:0] open_begin,safe_limit,
 output wire stream_open,stream_close_valid,
 output wire [63:0] stream_close_begin,stream_close_end
);
 reg [24:0] mad_q;
 reg [63:0] end_q;
 wire accept=frame_valid&&ready&&!error;
 personalized_activity_detector detector(
  .clk100(clk),.rst(rst),.feature_valid(accept),.frame_mad(mad),
  .vad_active(active),.activity_start(start_event),.activity_end(end_event),
  .feature_processed(processed),.state_code(state_code),.energy(energy),.noise(noise),
  .threshold_on(threshold_on),.threshold_off(threshold_off),.onset_count(onset_count),.release_count(release_count)
 );
 adaptive_segment_bounds bounds(
  .clk(clk),.rst(rst),.frame_valid(processed&&!error),
  .frame_end(end_q),.mad(mad_q),.noise(noise),.threshold_off(threshold_off),
  .activity_start(start_event),.activity_end(end_event),.active(active),
  .segment_valid(segment_valid),.segment_open(segment_open),.segment_begin(segment_begin),.segment_end(segment_end),.segment_tail_hops(segment_tail_hops),.begin_valid(begin_valid),.open_begin(open_begin),.safe_limit(safe_limit),
  .stream_open(stream_open),.stream_close_valid(stream_close_valid),
  .stream_close_begin(stream_close_begin),.stream_close_end(stream_close_end)
 );
 always @(posedge clk) begin
  if(rst)begin ready<=1;error<=0;mad_q<=0;end_q<=0;end
  else begin
   if(accept)begin ready<=0;mad_q<=mad;end_q<=frame_end;end
   if(processed)ready<=1;
   if(frame_valid&&!ready)error<=1;
  end
 end
endmodule
