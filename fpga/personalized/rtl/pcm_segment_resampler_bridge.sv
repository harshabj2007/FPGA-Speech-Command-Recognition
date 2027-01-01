`timescale 1ns/1ps
// Stage 7I-E1 v0.1 -- FIRST INTEGRATION OF THE VERIFIED STAGE4C STREAM
// WITH THE FROZEN STAGE7B BRAM RESAMPLER. ONLY the bridge is new RTL.
//
// Stage4C2/4C3 stream_kind: 00=PCM, 01=START, 10=END, 11=ABORT.
// stream_sequence is absolute 48,828.125-Hz PCM sequence (32-bit).
// stream_segment_id labels a single START/PCM/END/ABORT transaction.
// stream_valid/ready is a normal, held-until-accepted ready/valid handshake.
//
// PCM16 is shifted LEFT BY 8 to PCM24 before Stage7B. The source's
// amplitude convention must be checked against the original Stage4 code.
// Never modify the frozen Stage7B coefficient files or arithmetic.
//
// IMPORTANT: this is the complete *stream-ingress / resampling* milestone,
// NOT a finished command recognizer. The earlier Stage7I-C frontend only
// accepts a fixed number of frames. Variable-length VAD termination and
// speech-centric trimming/normalization must be integrated separately.
//
// The resampler gets an independent internal reset during IDLE, so two
// consecutive segments cannot contaminate each other's filter state.
// END injects 64 zero samples for the centered Stage7B FIR lookahead,
// followed by a fixed drain guard. During flush/drain, upstream is stalled.
// START/PCM/END/ABORT ordering, ID, and sample sequencing are checked.
module stage7ie_stage4c_segment_to_resampler #(
    parameter integer INPUT_GAP_CYCLES = 200,
    parameter integer FLUSH_SAMPLES = 64,
    parameter integer DRAIN_CYCLES = 512
)(
    input wire clk100,
    input wire rst,
    input wire stream_valid,
    output wire stream_ready,
    input wire [1:0] stream_kind,
    input wire signed [15:0] stream_pcm,
    input wire [31:0] stream_sequence,
    input wire [15:0] stream_segment_id,

    output wire resampled_valid,
    output wire signed [23:0] resampled_pcm,
    output reg segment_started,
    output reg segment_finished,
    output reg segment_aborted,
    output reg protocol_error,
    output reg [15:0] last_segment_id,
    output reg [31:0] accepted_pcm_count,
    output reg [31:0] output_pcm_count,
    output wire active
);
    localparam [1:0] K_PCM=2'b00, K_START=2'b01,
                     K_END=2'b10, K_ABORT=2'b11;
    localparam [2:0] S_IDLE=3'd0, S_DATA=3'd1,
                     S_FLUSH=3'd2, S_DRAIN=3'd3,
                     S_ABORT=3'd4;
    localparam integer GAPW = (INPUT_GAP_CYCLES <= 2) ? 2 : $clog2(INPUT_GAP_CYCLES+1);
    localparam integer FLUSHW = (FLUSH_SAMPLES <= 2) ? 2 : $clog2(FLUSH_SAMPLES+1);
    localparam integer DRAINW = (DRAIN_CYCLES <= 2) ? 2 : $clog2(DRAIN_CYCLES+1);

    reg [2:0] state;
    reg [GAPW-1:0] gap;
    reg [FLUSHW-1:0] flush_count;
    reg [DRAINW-1:0] drain_count;
    reg [31:0] expected_sequence;
    reg [15:0] active_segment_id;

    // Never accept a new segment before the previous FIR is fully drained.
    // Do not drop a Stage4C PCM beat: the source must hold it if !ready.
    // Keep READY independent of VALID/KIND to avoid a combinational loop
    // against a Stage4C producer that might derive VALID from READY.
    assign stream_ready = (state == S_IDLE) ||
                          ((state == S_DATA) && (gap == 0));
    wire transfer = stream_valid && stream_ready;
    wire valid_pcm_beat = transfer && state == S_DATA && stream_kind == K_PCM &&
        stream_segment_id == active_segment_id &&
        stream_sequence == expected_sequence;
    wire zero_feed = state == S_FLUSH && gap == 0 && flush_count < FLUSH_SAMPLES;

    // The SOURCE itself supplies independent full-band 16-bit PCM samples.
    // Extending PCM16 to PCM24 with 8 LSB zeros preserves normalized amplitude.
    wire signed [23:0] resampler_input = valid_pcm_beat ? {stream_pcm,8'h00} : 24'sd0;
    wire resampler_rst_n = !rst && (state != S_IDLE) && (state != S_ABORT);
    wire b_valid;
    wire signed [23:0] b_pcm;
    rational_resampler_q16 u_resampler (
        .clk(clk100), .rst_n(resampler_rst_n),
        .sample_valid(valid_pcm_beat || zero_feed),
        .sample_in(resampler_input),
        .output_valid(b_valid), .sample_out(b_pcm)
    );
    assign resampled_valid = b_valid &&
        ((state == S_DATA) || (state == S_FLUSH) || (state == S_DRAIN));
    assign resampled_pcm = b_pcm;
    assign active = state != S_IDLE;

    always @(posedge clk100 or posedge rst) begin
        if (rst) begin
            state <= S_IDLE;
            gap <= 0;
            flush_count <= 0;
            drain_count <= 0;
            expected_sequence <= 0;
            active_segment_id <= 0;
            segment_started <= 0;
            segment_finished <= 0;
            segment_aborted <= 0;
            protocol_error <= 0;
            last_segment_id <= 0;
            accepted_pcm_count <= 0;
            output_pcm_count <= 0;
        end else begin
            segment_started <= 1'b0;
            segment_finished <= 1'b0;
            segment_aborted <= 1'b0;
            if (gap != 0)
                gap <= gap - 1'b1;
            if (resampled_valid)
                output_pcm_count <= output_pcm_count + 1'b1;
            case (state)
                S_IDLE: begin
                    if (transfer) begin
                        if (stream_kind == K_START) begin
                            state <= S_DATA;
                            active_segment_id <= stream_segment_id;
                            last_segment_id <= stream_segment_id;
                            expected_sequence <= stream_sequence;
                            accepted_pcm_count <= 0;
                            output_pcm_count <= 0;
                            flush_count <= 0;
                            drain_count <= 0;
                            gap <= 0;
                            segment_started <= 1'b1;
                        end else begin
                            // Bad record outside a segment. Wait for START.
                            protocol_error <= 1'b1;
                        end
                    end
                end
                S_DATA: begin
                    if (transfer) begin
                        case (stream_kind)
                            K_PCM: begin
                                if (stream_segment_id != active_segment_id ||
                                    stream_sequence != expected_sequence) begin
                                    protocol_error <= 1'b1;
                                    state <= S_ABORT;
                                    segment_aborted <= 1'b1;
                                end else begin
                                    accepted_pcm_count <= accepted_pcm_count + 1'b1;
                                    expected_sequence <= expected_sequence + 1'b1;
                                    gap <= INPUT_GAP_CYCLES-1;
                                end
                            end
                            K_END: begin
                                if (stream_segment_id != active_segment_id ||
                                    stream_sequence != expected_sequence) begin
                                    protocol_error <= 1'b1;
                                    segment_aborted <= 1'b1;
                                    state <= S_ABORT;
                                end else begin
                                    state <= S_FLUSH;
                                    flush_count <= 0;
                                end
                            end
                            K_ABORT: begin
                                if (stream_segment_id != active_segment_id)
                                    protocol_error <= 1'b1;
                                segment_aborted <= 1'b1;
                                state <= S_ABORT;
                            end
                            default: begin
                                // START inside another segment is malformed.
                                protocol_error <= 1'b1;
                                segment_aborted <= 1'b1;
                                state <= S_ABORT;
                            end
                        endcase
                    end
                end
                S_FLUSH: begin
                    if (zero_feed) begin
                        gap <= INPUT_GAP_CYCLES-1;
                        flush_count <= flush_count + 1'b1;
                        if (flush_count == FLUSH_SAMPLES-1) begin
                            state <= S_DRAIN;
                            drain_count <= 0;
                        end
                    end
                end
                S_DRAIN: begin
                    if (drain_count == DRAIN_CYCLES-1) begin
                        state <= S_IDLE;
                        segment_finished <= 1'b1;
                    end else
                        drain_count <= drain_count + 1'b1;
                end
                S_ABORT: begin
                    // Internal filter resets in this state; next START is safe.
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase
        end
    end
endmodule
