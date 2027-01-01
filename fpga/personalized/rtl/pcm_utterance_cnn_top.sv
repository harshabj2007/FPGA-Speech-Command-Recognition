`timescale 1ns/1ps
// Derived from the original variable-utterance controller; only backend is changed.
// Diagnostic PCM16 START/PCM/END/ABORT input, no VAD or actuation.
module pcm_utterance_cnn_top #(
    // STAGE7IE2_320_FRAME_CANDIDATE_20261109: extended E2 utterance capacity.
    parameter integer MAX_FRAMES=320,
    parameter integer INPUT_GAP_CYCLES=200,
    parameter integer FLUSH_SAMPLES=64,
    parameter integer DRAIN_CYCLES=512
)(
    input wire clk100, input wire rst,
    input wire stream_valid, output wire stream_ready,
    input wire [1:0] stream_kind,
    input wire signed [15:0] stream_pcm,
    input wire [31:0] stream_sequence,
    input wire [15:0] stream_segment_id,
    output reg done,
    output reg rejected,
    output reg [2:0] reject_reason,
    output reg [15:0] result_segment_id,
    output reg [3:0] winner,
    output reg [63:0] action_logits,
    output reg [191:0] device_scores,
    output reg error,
    output wire busy,
    output reg [15:0] pcm_count,
    output reg [8:0] frame_count,
    output reg [12:0] cep_count,
    output reg [12:0] replay_count,
    // Debug observability, not UART or actuation.
    output wire feature_valid,
    output wire [9:0] feature_index,
    output wire signed [7:0] feature_data
);
    localparam integer MAX_INPUT=400+160*(MAX_FRAMES-1);
    localparam integer MAX_CEPS=MAX_FRAMES*16;
    localparam [2:0] ST_IDLE=0, ST_ACQUIRE=1, ST_DRAIN_CEPS=2,
                     ST_READ=3, ST_SEND=4, ST_CNN_WAIT=5, ST_FAULT=6;
    localparam [2:0] REJ_NONE=0, REJ_SHORT=1, REJ_ABORT=2,
                     REJ_LONG=3, REJ_PROTOCOL=4, REJ_INTERNAL=5;
    localparam [1:0] K_PCM=2'b00, K_START=2'b01;
    reg [2:0] state;
    reg [7:0] hop_count;
    reg [12:0] target_ceps;
    reg too_long;
    reg input_closed; // END/ABORT transferred: block the next START until completion
    reg [15:0] active_id;
    reg processing_rst_n;
    wire e1_ready, e1_out_valid, e1_started, e1_finished, e1_aborted;
    wire e1_protocol_error, e1_active;
    wire signed [23:0] e1_out_pcm;
    wire [15:0] e1_last_id;
    wire [31:0] e1_nraw, e1_nout;
    wire allow_input = (state==ST_IDLE || (state==ST_ACQUIRE && !input_closed));
    assign stream_ready = allow_input && e1_ready;
    wire e1_in_valid = allow_input && stream_valid;
    wire accepted_start = stream_valid && stream_ready &&
                          stream_kind==K_START && state==ST_IDLE;

    stage7ie_stage4c_segment_to_resampler #(
       .INPUT_GAP_CYCLES(INPUT_GAP_CYCLES),
       .FLUSH_SAMPLES(FLUSH_SAMPLES),.DRAIN_CYCLES(DRAIN_CYCLES)
    ) u_segment (
       .clk100(clk100),.rst(rst),
       .stream_valid(e1_in_valid),.stream_ready(e1_ready),
       .stream_kind(stream_kind),.stream_pcm(stream_pcm),
       .stream_sequence(stream_sequence),.stream_segment_id(stream_segment_id),
       .resampled_valid(e1_out_valid),.resampled_pcm(e1_out_pcm),
       .segment_started(e1_started),.segment_finished(e1_finished),
       .segment_aborted(e1_aborted),.protocol_error(e1_protocol_error),
       .last_segment_id(e1_last_id),.accepted_pcm_count(e1_nraw),
       .output_pcm_count(e1_nout),.active(e1_active)
    );

    // A synchronous, registered per-utterance reset. Every core receives a
    // reset in IDLE. Its release precedes the first resampler output by many
    // cycles, even if a new START is transferred at the first IDLE edge.
    always @(posedge clk100 or posedge rst) begin
        if(rst) processing_rst_n<=1'b0;
        else processing_rst_n <= (state!=ST_IDLE && state!=ST_FAULT);
    end
    wire feed_pcm = state==ST_ACQUIRE && e1_out_valid && !too_long &&
                    (pcm_count < MAX_INPUT);
    wire cep_valid,cep_start,cep_last,cdef_busy,cdef_overrun;
    wire [15:0] cep_frame_idx;
    wire [4:0] cep_idx;
    wire signed [31:0] cep_value;
    stage7i_cdef_top u_cdef (
        .clk(clk100),.rst_n(processing_rst_n),
        .sample_valid(feed_pcm),.sample_in(e1_out_pcm),
        .cep_valid(cep_valid),.cep_start(cep_start),.cep_last(cep_last),
        .cep_frame_idx(cep_frame_idx),.cep_index(cep_idx),
        .cep_value_q17(cep_value),.busy(cdef_busy),.overrun(cdef_overrun)
    );

    // MAX_FRAMES*16*32 bits (320 frames = 163840 bits); synchronous-read RAM.
    (* ram_style="block" *) reg signed [31:0] cep_mem [0:MAX_CEPS-1];
    reg signed [31:0] replay_q;
    wire capture_cep = (state==ST_ACQUIRE || state==ST_DRAIN_CEPS) &&
                       cep_valid && !too_long && cep_count<MAX_CEPS;
    always @(posedge clk100) begin
        if(capture_cep) cep_mem[cep_count] <= cep_value;
        if(state==ST_READ) replay_q <= cep_mem[replay_count];
    end

    wire recog_ready,recog_busy,recog_done,recog_error;
    wire [3:0] recog_winner;
    wire [63:0] raction;
    wire [191:0] rdevice;
    wire replay_valid = state==ST_SEND;
    utterance_norm_cnn_top #(.MAX_FRAMES(MAX_FRAMES)) u_recog (
        .clk(clk100),.rst_n(processing_rst_n),
        .in_valid(replay_valid),
        .in_start(replay_count[3:0]==4'd0),
        .in_last(replay_count[3:0]==4'd15),
        .utterance_end(replay_count==target_ceps-1'b1),
        .in_frame_idx(replay_count[12:4]),
        .in_coeff_idx(replay_count[3:0]),
        .in_cep_q17(replay_q),
        .input_ready(recog_ready),.busy(recog_busy),.done(recog_done),
        .error(recog_error),.winner(recog_winner),
        .action_logits(raction),.device_scores(rdevice),
        .feature_valid(feature_valid),.feature_index(feature_index),.feature_data(feature_data)
    );
    assign busy = (state!=ST_IDLE) || e1_active;

    wire invalid_cep = capture_cep && (
          cep_frame_idx!={7'd0,cep_count[12:4]} ||
          cep_idx!={1'b0,cep_count[3:0]} ||
          cep_start!=(cep_count[3:0]==4'd0) ||
          cep_last!=(cep_count[3:0]==4'd15));
    wire fatal_processing = invalid_cep ||
          ((cdef_overrun || recog_error) &&
           state!=ST_IDLE && state!=ST_FAULT);

    // Maximum supported utterance: MAX_FRAMES frames, last full sample
    // index 400+160*(MAX_FRAMES-1)-1. Longer input is rejected, not truncated
    // and silently misclassified. Incomplete trailing samples are ignored.
    always @(posedge clk100 or posedge rst) begin
        if(rst) begin
            state<=ST_IDLE;
            hop_count<=0;target_ceps<=0;too_long<=0;input_closed<=0;
            pcm_count<=0;frame_count<=0;cep_count<=0;replay_count<=0;
            active_id<=0;
            done<=0;rejected<=0;reject_reason<=REJ_NONE;
            result_segment_id<=0;winner<=0;
            action_logits<=0;device_scores<=0;
            error<=0;
        end else begin
            done<=0;
            rejected<=0;
            // Fatal faults have priority over all FSM transitions.
            if(fatal_processing) begin
                error<=1;
                state<=ST_FAULT;
            end else begin
                if(capture_cep) cep_count<=cep_count+13'd1;
            case(state)
                ST_IDLE: begin
                    if(accepted_start) begin
                        state<=ST_ACQUIRE;
                        active_id<=stream_segment_id;
                        pcm_count<=0;frame_count<=0;cep_count<=0;
                        replay_count<=0;target_ceps<=0;hop_count<=0;
                        too_long<=0;input_closed<=0;reject_reason<=REJ_NONE;
                    end else if(stream_valid && stream_ready &&
                                stream_kind!=K_START) begin
                        error<=1;
                        state<=ST_FAULT;
                    end
                end
                ST_ACQUIRE: begin
                    if(stream_valid && stream_ready &&
                       (stream_kind==2'b10 || stream_kind==2'b11))
                        input_closed<=1'b1;
                    if(e1_out_valid) begin
                        if(pcm_count >= MAX_INPUT) begin
                            too_long<=1;
                            // STAGE7IE4_LENGTH_PROBE_20261109:
                            // Keep counting the actual resampled output beyond
                            // MAX_INPUT, saturating at 65535 instead of wrapping.
                            // This changes diagnostics only for REJ_LONG; no
                            // additional samples are admitted to MFCC/DTW.
                            if (pcm_count != 16'hFFFF)
                                pcm_count <= pcm_count + 16'd1;
                        end else begin
                            pcm_count<=pcm_count+16'd1;
                            if(pcm_count==16'd399) begin
                                frame_count<=9'd1;
                                hop_count<=0;
                            end else if(pcm_count>=16'd400) begin
                                if(hop_count==8'd159) begin
                                    frame_count<=frame_count+9'd1;
                                    hop_count<=0;
                                end else hop_count<=hop_count+8'd1;
                            end
                        end
                    end
                    if(e1_aborted) begin
                        rejected<=1;
                        reject_reason<=e1_protocol_error ? REJ_PROTOCOL : REJ_ABORT;
                        result_segment_id<=active_id;
                        state<=ST_IDLE;
                    end else if(e1_finished) begin
                        if(too_long || e1_out_valid && pcm_count>=MAX_INPUT) begin
                            rejected<=1; reject_reason<=REJ_LONG;
                            result_segment_id<=active_id;
                            state<=ST_IDLE;
                        end else if(frame_count<2) begin
                            rejected<=1;reject_reason<=REJ_SHORT;
                            result_segment_id<=active_id;
                            state<=ST_IDLE;
                        end else begin
                            target_ceps <= {frame_count,4'b0};
                            state<=ST_DRAIN_CEPS;
                        end
                    end
                end
                ST_DRAIN_CEPS: begin
                    if(cep_count==target_ceps && !cep_valid) begin
                        replay_count<=0;
                        state<=ST_READ;
                    end else if(cep_count>target_ceps) begin
                        error<=1;state<=ST_FAULT;
                    end
                end
                ST_READ: state<=ST_SEND;
                ST_SEND: begin
                    if(!recog_ready) begin
                        error<=1;state<=ST_FAULT;
                    end else if(replay_count==target_ceps-1'b1) begin
                        replay_count<=replay_count+13'd1;
                        state<=ST_CNN_WAIT;
                    end else begin
                        replay_count<=replay_count+13'd1;
                        state<=ST_READ;
                    end
                end
                ST_CNN_WAIT: begin
                    if(recog_done) begin
                        winner<=recog_winner;
                        action_logits<=raction;device_scores<=rdevice;
                        result_segment_id<=active_id;
                        done<=1;
                        state<=ST_IDLE;
                    end
                end
                ST_FAULT: state<=ST_FAULT;
                default: begin error<=1;state<=ST_FAULT;end
            endcase
            end
        end
    end
endmodule
