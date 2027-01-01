`timescale 1ns/1ps
// Separate integration candidate: TRC1 USB plus PCN2 result-only diagnostic PMOD C.
module personalized_peripheral_top(input wire clk100,mic_sd,output wire mic_sck,mic_ws,uart_tx,uart_tx_pmod_c,output wire [3:0] led);
 reg [4:0] reset_shift=5'b11111;
 always @(posedge clk100)reset_shift<={reset_shift[3:0],1'b0};
 wire rst=|reset_shift;
 wire heartbeat,valid,ready,core_error,done,rejected,busy;
 wire signed [23:0] pcm;
 wire [2:0] reject_reason;
 wire [15:0] result_id;
 wire [3:0] winner;
 wire [63:0] action;
 wire [191:0] scores;
 wire xfer,feature_valid;
 wire [1:0] kind;
 wire [31:0] seq_index;
 wire [9:0] feature_index;
 wire signed [7:0] feature_data;
 wire [87:0] head;
 wire [10:0] count;
 wire [31:0] dropped;
 wire pop,send,uart_busy,uart_done,event_valid,event_take,overflow;
 wire [7:0] data;
 wire [511:0] event_payload;
 reg ingress_fault,completed_latch,reject_latch;
 wire pmod_overflow;
 wire [7:0] fault_reason={3'd0,pmod_overflow,(dropped!=0),overflow,core_error,ingress_fault};
 wire fault=fault_reason!=0;
 always @(posedge clk100)begin
  if(rst)begin ingress_fault<=0;completed_latch<=0;reject_latch<=0;end
  else begin
   if(valid&&!ready)ingress_fault<=1;
   if((done||rejected)&&!fault)begin completed_latch<=done;reject_latch<=rejected;end
  end
 end
 i2s_mic_receiver_core mic(.clk100(clk100),.mic_sd(mic_sd),.mic_sck(mic_sck),.mic_ws(mic_ws),.led(heartbeat),.audio_sample(pcm),.sample_valid(valid));
 live_pcm_cnn_top core(.clk100(clk100),.rst(rst),.sample_valid(valid&&!fault&&ready),.sample_in(pcm),.sample_ready(ready),.error(core_error),.done(done),.rejected(rejected),.busy(busy),.reject_reason(reject_reason),.result_segment_id(result_id),.winner(winner),.action_logits(action),.device_scores(scores),.segment_valid(),.segment_begin(),.segment_end(),.trace_xfer(xfer),.trace_kind(kind),.trace_sequence(seq_index),.trace_feature_valid(feature_valid),.trace_feature_index(feature_index),.trace_feature_data(feature_data));
 trace_observer observe(.clk(clk100),.rst(rst),.sample_valid(valid),.xfer(xfer),.kind(kind),.seq_index(seq_index),.feature_valid(feature_valid),.feature_index(feature_index),.feature_data(feature_data),.done(done),.rejected(rejected),.reject_reason(reject_reason),.id(result_id),.winner(winner),.action(action),.scores(scores),.fault_reason(fault_reason),.event_take(event_take),.event_valid(event_valid),.event_payload(event_payload),.overflow(overflow));
 pcm_fifo capture(.clk(clk100),.rst_n(!rst),.valid(valid),.pop(pop),.sample(pcm),.head(head),.count(count),.dropped(dropped));
 trace_packet_encoder encoder(.clk(clk100),.rst_n(!rst),.head(head),.count(count),.dropped(dropped),.event_valid(event_valid),.event_payload(event_payload),.pop(pop),.send(send),.data(data),.busy(uart_busy),.done(uart_done),.event_take(event_take));
 uart_tx_8n1 #(.CLKS_PER_BIT(50)) uart(.clk(clk100),.rst_n(!rst),.send(send),.data(data),.tx(uart_tx),.busy(uart_busy),.done(uart_done));
 peripheral_result_uart pmod(.clk(clk100),.rst(rst),.event_take(event_take),.event_payload(event_payload),.fault(fault),.tx(uart_tx_pmod_c),.overflow(pmod_overflow));
 assign led={fault,reject_latch&&!fault,completed_latch&&!fault,heartbeat};
endmodule
