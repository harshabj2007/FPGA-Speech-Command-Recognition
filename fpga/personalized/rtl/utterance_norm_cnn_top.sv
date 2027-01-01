`timescale 1ns/1ps
// Q17 cepstral stream -> original normalizer -> frozen personalized CNN.
// Diagnostic only. A malformed/overrun stream latches fault until reset.
module utterance_norm_cnn_top #(
 parameter integer MAX_FRAMES=320
)(
 input wire clk,rst_n,in_valid,in_start,in_last,utterance_end,
 input wire [8:0] in_frame_idx,
 input wire [3:0] in_coeff_idx,
 input wire signed [31:0] in_cep_q17,
 output wire input_ready,busy,
 output reg done,error,
 output reg [3:0] winner,
 output reg [63:0] action_logits,
 output reg [191:0] device_scores,
 output wire feature_valid,
 output wire [9:0] feature_index,
 output wire signed [7:0] feature_data
);
 localparam IDLE=0,CAPTURE=1,NORM=2,START_CNN=3,WAIT_CNN=4,FAULT=5;
 reg [2:0] state;
 reg [9:0] count;
 wire g_valid,g_start,g_end,g_done,g_busy,g_error,g_overrun;
 wire [5:0] g_frame;
 wire [3:0] g_coeff;
 wire signed [7:0] g_data;
 wire cnn_busy,cnn_done;
 wire [3:0] cnn_winner;
 wire [63:0] cnn_action;
 wire [191:0] cnn_device;
 assign input_ready=rst_n&&!error&&(state==IDLE||state==CAPTURE);
 assign busy=state!=IDLE;
 wire accept=in_valid&&input_ready;
 wire g_order_ok=({g_frame,g_coeff}==count)&&(g_start==(count[3:0]==0))&&
                  (g_end==(count==767))&&(g_done==(count==767));
 assign feature_valid=state==NORM&&g_valid&&g_order_ok&&!g_error&&!g_overrun&&!cnn_busy;
 assign feature_index={g_frame,g_coeff};
 assign feature_data=g_data;
 utterance_norm_interp_q17 #(.MAX_FRAMES(MAX_FRAMES)) norm(
  .clk(clk),.rst_n(rst_n),.in_valid(accept),.in_start(in_start),.in_last(in_last),
  .utterance_end(utterance_end),.in_frame_idx(in_frame_idx),.in_coeff_idx(in_coeff_idx),.in_cep_q17(in_cep_q17),
  .feat_valid(g_valid),.feat_start(g_start),.feat_end(g_end),.feat_frame_idx(g_frame),
  .feat_coeff_idx(g_coeff),.feat_int8(g_data),.done(g_done),.busy(g_busy),
  .input_error(g_error),.overrun(g_overrun)
 );
 personalized_fusion_int8 cnn(
  .clk(clk),.rst_n(rst_n),.start(state==START_CNN&&!error&&!in_valid),
  .feature_we(feature_valid),.feature_addr(feature_index),.feature_data(feature_data),
  .busy(cnn_busy),.done(cnn_done),.winner(cnn_winner),.action_logits(cnn_action),.device_scores(cnn_device)
 );
 always @(posedge clk) begin
  if(!rst_n)begin state<=IDLE;count<=0;done<=0;error<=0;winner<=0;action_logits<=0;device_scores<=0;end
  else begin
   done<=0;
   if(g_error||g_overrun||(in_valid&&!input_ready)||
      (g_valid&&(state!=NORM||!g_order_ok||cnn_busy))||(g_done&&!g_valid))begin
    error<=1;state<=FAULT;
   end else case(state)
    IDLE:if(accept)begin count<=0;state<=utterance_end?NORM:CAPTURE;end
    CAPTURE:if(accept&&utterance_end)state<=NORM;
    NORM:if(feature_valid)begin
     count<=count+10'd1;
     if(count==767)state<=START_CNN;
    end
    START_CNN:if(!cnn_busy&&!g_busy&&count==768)state<=WAIT_CNN;
              else begin error<=1;state<=FAULT;end
    WAIT_CNN:if(cnn_done)begin
     winner<=cnn_winner;action_logits<=cnn_action;device_scores<=cnn_device;
     done<=1;state<=IDLE;
    end
    FAULT:state<=FAULT;
    default:begin error<=1;state<=FAULT;end
   endcase
  end
 end
endmodule
