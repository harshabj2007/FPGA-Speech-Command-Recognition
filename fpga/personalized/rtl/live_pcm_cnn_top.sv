`timescale 1ns/1ps
// Continuous PCM24 (no I2S pins yet) -> VAD -> raw history -> diagnostic CNN.
module live_pcm_cnn_top(
 input wire clk100,rst,sample_valid,
 input wire signed [23:0] sample_in,
 output wire sample_ready,error,
 output wire done,rejected,busy,
 output wire [2:0] reject_reason,
 output wire [15:0] result_segment_id,
 output wire [3:0] winner,
 output wire [63:0] action_logits,
 output wire [191:0] device_scores,
 output wire segment_valid,
 output wire [63:0] segment_begin,segment_end,
 output wire trace_xfer,trace_feature_valid,
 output wire [1:0] trace_kind,
 output wire [31:0] trace_sequence,
 output wire [9:0] trace_feature_index,
 output wire signed [7:0] trace_feature_data
);
 wire vad_err,stream_err,cnn_err,cnn_done,cnn_rejected,cnn_busy,stream_busy;
 wire segment_open,begin_valid,stream_open,stream_close_valid;
 wire [63:0] stream_close_begin,stream_close_end;
 wire [63:0] open_begin,safe_limit;
 wire [31:0] write_sequence,read_sequence,stream_sequence;
 wire [15:0] fill_count;
 wire read_req,read_valid,read_miss,stream_valid,stream_ready;
 wire signed [15:0] read_pcm,stream_pcm;
 wire [1:0] stream_kind;
 wire [15:0] stream_id;
 assign trace_xfer=stream_valid&&stream_ready;
 assign trace_kind=stream_kind;
 assign trace_sequence=stream_sequence;
 assign error=vad_err||stream_err||cnn_err;
 assign done=cnn_done&&!error;
 assign rejected=cnn_rejected;
 assign busy=cnn_busy||stream_busy||segment_open;
 personalized_vad_pcm vad(
  .clk(clk100),.rst(rst),.sample_valid(sample_valid),.sample_in(sample_in),
  .sample_ready(sample_ready),.error(vad_err),.filtered_valid(),.frame_valid(),.filtered_sample(),
  .frame_mad(),.energy(),.noise(),.frame_end(),.processed(),.active(),.start_event(),.end_event(),
  .segment_valid(segment_valid),.segment_open(segment_open),.segment_begin(segment_begin),.segment_end(segment_end),
  .state_code(),.threshold_on(),.threshold_off(),.onset_count(),.release_count(),.segment_tail_hops(),
  .begin_valid(begin_valid),.open_begin(open_begin),.safe_limit(safe_limit),
  .stream_open(stream_open),.stream_close_valid(stream_close_valid),
  .stream_close_begin(stream_close_begin),.stream_close_end(stream_close_end)
 );
 pcm_history_ring #(.ADDR_BITS(15)) history(
  .clk100(clk100),.rst(rst),.sample_valid(sample_valid&&sample_ready),.pcm_in(sample_in),
  .write_sequence(write_sequence),.fill_count(fill_count),.next_write_address(),
  .read_req(read_req),.read_sequence(read_sequence),.read_pcm(read_pcm),.read_valid(read_valid),.read_miss(read_miss)
 );
 adaptive_pcm_streamer #(.ADDR_BITS(15)) streamer(
  .clk(clk100),.rst(rst),.external_fault(vad_err||cnn_err),
  .begin_valid(begin_valid),.segment_open(stream_open),.segment_valid(stream_close_valid),
  .open_begin(open_begin),.safe_limit(safe_limit),.segment_begin(stream_close_begin),.segment_end(stream_close_end),
  .write_sequence(write_sequence),.fill_count(fill_count),.read_req(read_req),.read_sequence(read_sequence),
  .read_pcm(read_pcm),.read_valid(read_valid),.read_miss(read_miss),
  .out_valid(stream_valid),.out_ready(stream_ready),.out_kind(stream_kind),.out_pcm(stream_pcm),
  .out_sequence(stream_sequence),.out_segment_id(stream_id),.error(stream_err),.busy(stream_busy)
 );
 pcm_utterance_cnn_top cnn(
  .clk100(clk100),.rst(rst),.stream_valid(stream_valid),.stream_ready(stream_ready),
  .stream_kind(stream_kind),.stream_pcm(stream_pcm),.stream_sequence(stream_sequence),.stream_segment_id(stream_id),
  .done(cnn_done),.rejected(cnn_rejected),.reject_reason(reject_reason),.result_segment_id(result_segment_id),
  .winner(winner),.action_logits(action_logits),.device_scores(device_scores),.error(cnn_err),.busy(cnn_busy),
  .pcm_count(),.frame_count(),.cep_count(),.replay_count(),.feature_valid(trace_feature_valid),.feature_index(trace_feature_index),.feature_data(trace_feature_data)
 );
endmodule
