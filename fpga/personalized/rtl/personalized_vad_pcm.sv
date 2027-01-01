`timescale 1ns/1ps
module personalized_vad_pcm(
 input wire clk,rst,sample_valid,
 input wire signed [23:0] sample_in,
 output wire sample_ready,error,filtered_valid,frame_valid,
 output wire signed [25:0] filtered_sample,
 output wire [24:0] frame_mad,energy,noise,
 output wire [63:0] frame_end,segment_begin,segment_end,
 output wire processed,active,start_event,end_event,segment_valid,segment_open,
 output wire [1:0] state_code,
 output wire [26:0] threshold_on,threshold_off,
 output wire [15:0] onset_count,release_count,
 output wire [3:0] segment_tail_hops,
 output wire begin_valid,
 output wire [63:0] open_begin,safe_limit,
 output wire stream_open,stream_close_valid,
 output wire [63:0] stream_close_begin,stream_close_end
);
 wire front_error,det_error,frame_ready;
 assign error=front_error|det_error;
 dc_mad_frontend front(.clk(clk),.rst(rst),.sample_valid(sample_valid),.sample_in(sample_in),
  .sample_ready(sample_ready),.filtered_valid(filtered_valid),.filtered_sample(filtered_sample),
  .frame_valid(frame_valid),.frame_mad(frame_mad),.frame_end(frame_end),.error(front_error));
 personalized_vad_frames vad(.clk(clk),.rst(rst),.frame_valid(frame_valid),.mad(frame_mad),
  .frame_end(frame_end),.ready(frame_ready),.error(det_error),.processed(processed),
  .active(active),.start_event(start_event),.end_event(end_event),.state_code(state_code),
  .energy(energy),.noise(noise),.threshold_on(threshold_on),.threshold_off(threshold_off),
  .onset_count(onset_count),.release_count(release_count),.segment_valid(segment_valid),
  .segment_open(segment_open),.segment_begin(segment_begin),.segment_end(segment_end),.segment_tail_hops(segment_tail_hops),.begin_valid(begin_valid),.open_begin(open_begin),.safe_limit(safe_limit),
  .stream_open(stream_open),.stream_close_valid(stream_close_valid),
  .stream_close_begin(stream_close_begin),.stream_close_end(stream_close_end));
endmodule
