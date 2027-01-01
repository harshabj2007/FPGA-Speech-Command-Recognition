`timescale 1ns/1ps
// Stage 7C v0.1: frame and periodic Hann window for the frozen MFCC frontend.
//
// Input: signed PCM24 samples, in 16 kHz sample order (normally one every
// 6250 clocks at 100 MHz). PCM24 is treated as Q1.23 relative to full scale.
// Output: 512 successive signed PCM24 FFT inputs for each full 400-sample
// window (400 Hann-weighted samples, then 112 exact zeros).
// Windows start at input indices 0, 160, 320, ...; incomplete trailing
// windows are discarded. Output starts once 400 input samples are received.
//
// Hann ROM is np.hanning(401)[:-1].astype(float32), quantized by
// np.rint(clip(hann * 131071, 0, 131071)).astype(int32).
// For signed sample x and Q17 coefficient h:
// round_half_away_from_zero(x*h / 2**17), no overflow possible because h<=131071.
// Original float32 Python window is not bit-exact to Q17 approximation.
//
// The design assumes at least 1400 system clocks between frame triggers;
// 10-ms frames at 100 MHz provide one million clocks. On excess input rate,
// pending frame is dropped and overrun is sticky until reset.
module frame_hann_q17 #(
    parameter WINDOW_FILE = "rom/hann_periodic_400_q17.mem"
)(
    input  wire               clk,
    input  wire               rst_n,
    input  wire               sample_valid,
    input  wire signed [23:0] sample_in,
    output reg                frame_valid,
    output reg                frame_start,
    output reg                frame_last,
    output reg [15:0]         frame_idx,
    output reg [8:0]          bin_idx,
    output reg signed [23:0]  fft_sample,
    output reg                overrun
);
    localparam ST_IDLE = 3'd0;
    localparam ST_READ = 3'd1;
    localparam ST_MULT = 3'd2;
    localparam ST_EMIT = 3'd3;
    localparam ST_ZERO = 3'd4;

    reg [2:0] state;
    reg [8:0] write_ptr;
    reg [8:0] fill_count; // 0 ... 400
    reg [7:0] hop_count; // 0 ... 159 after first frame
    reg [8:0] read_ptr;
    reg [8:0] cursor; // 0 ... 511
    reg [15:0] next_frame_idx, active_frame_idx;
    reg pending;
    reg [8:0] pending_read_ptr;

    (* ram_style = "block" *) reg signed [23:0] pcm_ring [0:399];
    (* rom_style = "block" *) reg signed [17:0] hann_rom [0:399];
    initial $readmemh(WINDOW_FILE, hann_rom);

    reg signed [23:0] pcm_read_q;
    reg signed [17:0] hann_read_q;
    reg signed [41:0] product_q;

    // Signed nearest rounding, ties AWAY from zero; arithmetic shift floors.
    wire signed [41:0] rounded_bias = product_q +
                                     (product_q[41] ? 42'sd65535 : 42'sd65536);
    wire signed [41:0] rounded_pcm = rounded_bias >>> 17;

    // Sample ring and ROM are synchronous-read, allowing BRAM inference.
    always @(posedge clk) begin
        if (sample_valid)
            pcm_ring[write_ptr] <= sample_in;
        if (state == ST_READ) begin
            pcm_read_q  <= pcm_ring[read_ptr];
            hann_read_q <= hann_rom[cursor];
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_IDLE;
            write_ptr <= 9'd0;
            fill_count <= 9'd0;
            hop_count <= 8'd0;
            read_ptr <= 9'd0;
            cursor <= 9'd0;
            pending <= 1'b0;
            pending_read_ptr <= 9'd0;
            next_frame_idx <= 16'd0;
            active_frame_idx <= 16'd0;
            product_q <= 42'sd0;
            frame_valid <= 1'b0;
            frame_start <= 1'b0;
            frame_last <= 1'b0;
            frame_idx <= 16'd0;
            bin_idx <= 9'd0;
            fft_sample <= 24'sd0;
            overrun <= 1'b0;
        end else begin
            frame_valid <= 1'b0;
            frame_start <= 1'b0;
            frame_last <= 1'b0;

            if (sample_valid) begin
                write_ptr <= (write_ptr == 9'd399) ? 9'd0 : write_ptr + 9'd1;
                if (fill_count < 9'd400) begin
                    fill_count <= fill_count + 9'd1;
                    if (fill_count == 9'd399) begin
                        // Input [0,399] has just been received.
                        if (state == ST_IDLE && !pending) begin
                            pending <= 1'b1;
                            pending_read_ptr <= (write_ptr == 9'd399) ?
                                                   9'd0 : write_ptr + 9'd1;
                        end else
                            overrun <= 1'b1;
                        hop_count <= 8'd0;
                    end
                end else if (hop_count == 8'd159) begin
                    hop_count <= 8'd0;
                    if (state == ST_IDLE && !pending) begin
                        pending <= 1'b1;
                        pending_read_ptr <= (write_ptr == 9'd399) ?
                                               9'd0 : write_ptr + 9'd1;
                    end else
                        overrun <= 1'b1;
                end else
                    hop_count <= hop_count + 8'd1;
            end

            case (state)
                ST_IDLE: if (pending) begin
                    pending <= 1'b0;
                    read_ptr <= pending_read_ptr;
                    cursor <= 9'd0;
                    active_frame_idx <= next_frame_idx;
                    next_frame_idx <= next_frame_idx + 16'd1;
                    state <= ST_READ;
                end
                ST_READ: begin
                    state <= ST_MULT;
                end
                ST_MULT: begin
                    product_q <= $signed(pcm_read_q) * $signed(hann_read_q);
                    state <= ST_EMIT;
                end
                ST_EMIT: begin
                    frame_valid <= 1'b1;
                    frame_start <= (cursor == 9'd0);
                    frame_last <= 1'b0;
                    frame_idx <= active_frame_idx;
                    bin_idx <= cursor;
                    fft_sample <= rounded_pcm[23:0];
                    cursor <= cursor + 9'd1;
                    if (cursor == 9'd399)
                        state <= ST_ZERO;
                    else begin
                        read_ptr <= (read_ptr == 9'd399) ? 9'd0 : read_ptr + 9'd1;
                        state <= ST_READ;
                    end
                end
                ST_ZERO: begin
                    frame_valid <= 1'b1;
                    frame_start <= 1'b0;
                    frame_last <= (cursor == 9'd511);
                    frame_idx <= active_frame_idx;
                    bin_idx <= cursor;
                    fft_sample <= 24'sd0;
                    if (cursor == 9'd511)
                        state <= ST_IDLE;
                    else
                        cursor <= cursor + 9'd1;
                end
                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
