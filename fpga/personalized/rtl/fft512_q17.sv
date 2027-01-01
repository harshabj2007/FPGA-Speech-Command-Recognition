`timescale 1ns/1ps
// Stage 7D v0.2: pipelined arithmetic, in-place fixed-point 512-point FFT for signed PCM24.
//
// Input contract: Stage 7C fft_sample, frame_valid, frame_start/last,
// frame_idx, bin_idx. Samples arrive in time order 0..511.
// Output: bins 0..256 in natural frequency order, 24-bit signed real
// and imaginary components, each normalized by 1/512 (Q1.23).
//
// Radix-2 decimation in time; bit-reversed writes make output natural order.
// Nine scaled stages: each butterfly (A +/- W*B) >>> 1 (arithmetic floor).
// W = signed Q1.17 two's complement; 18-bit twiddles in a ROM.
// Multiply sums: nearest integer, half ties away from zero, >>>17.
// Each butterfly output saturates to signed 24 bits.
// One time-shared 24x18 signed multiplier; 4 products per butterfly.
//
// This is a frame-at-a-time FFT with one in-place RAM. It does not accept
// the next frame while processing the current frame. At 100 MHz, operation
// takes <0.3 ms, comfortably below a normal 10-ms framing hop, but this
// must be checked again after complete pipeline integration.
// Reset control only; memories are not reset (BRAM-inference friendly).
module fft512_q17 #(
    parameter TWIDDLE_FILE = "rom/twiddle_q17_512.mem"
)(
    input  wire              clk,
    input  wire              rst_n,
    input  wire              frame_valid,
    input  wire              frame_start,
    input  wire              frame_last,
    input  wire [15:0]       frame_idx,
    input  wire [8:0]        bin_idx,
    input  wire signed [23:0] fft_sample,
    output reg               spectrum_valid,
    output reg               spectrum_start,
    output reg               spectrum_last,
    output reg [15:0]        spectrum_frame_idx,
    output reg [8:0]         spectrum_bin,
    output reg signed [23:0] spectrum_real,
    output reg signed [23:0] spectrum_imag,
    output wire              busy,
    output reg               overrun
);
    localparam [3:0]
      ST_CAPTURE=4'd0, ST_READ_A=4'd1, ST_CAP_A=4'd2,
      ST_CAP_B=4'd3, ST_M0=4'd4, ST_M1=4'd5,
      ST_M2=4'd6, ST_M3=4'd7, ST_CAP_PIR=4'd8,
      ST_CALC=4'd9, ST_WR_A=4'd10, ST_WR_B=4'd11,
      ST_OUT_READ=4'd12, ST_OUT_EMIT=4'd13,
      ST_SUM_PRODUCTS=4'd14, ST_ROUND_PRODUCTS=4'd15;
    reg [3:0] state;
    reg [9:0] expected_bin;
    reg [15:0] current_frame_idx;
    reg [3:0] stage;
    reg [8:0] pair_idx;
    reg [8:0] out_idx;

    function automatic [8:0] bit_reverse9(input [8:0] v);
        integer n;
        begin
            for(n=0; n<9; n=n+1)
                bit_reverse9[n]=v[8-n];
        end
    endfunction

    function automatic signed [23:0] sat24(input signed [26:0] v);
        begin
            if (v > 27'sd8388607)
                sat24=24'sh7fffff;
            else if (v < -27'sd8388608)
                sat24=24'sh800000;
            else
                sat24=v[23:0];
        end
    endfunction

    // For stage=1...9, each stage processes 256 butterflies.
    wire [8:0] half_span = 9'd1 << (stage-4'd1);
    wire [8:0] offset = pair_idx & (half_span-9'd1);
    wire [8:0] idx_a = ((pair_idx >> (stage-4'd1)) << stage) | offset;
    wire [8:0] idx_b = idx_a + half_span;
    wire [8:0] tw_idx = offset << (4'd9-stage);

    // Frame working memory (512 x 48: real[47:24], imag[23:0]).
    // No memory reset; reads and writes are synchronous for BRAM inference.
    (* ram_style = "block" *) reg [47:0] work_mem [0:511];
    reg [47:0] mem_q;
    reg [8:0] mem_rd_addr, mem_wr_addr;
    reg [47:0] mem_wr_data;
    reg mem_rd, mem_wr;

    (* rom_style = "block" *) reg [35:0] tw_rom [0:255];
    initial $readmemh(TWIDDLE_FILE,tw_rom);
    reg [35:0] twiddle_q;

    assign busy = (state != ST_CAPTURE) || (expected_bin != 10'd0);

    wire legal_input = (bin_idx == expected_bin[8:0]) &&
                       (frame_start == (expected_bin == 10'd0)) &&
                       (frame_last == (expected_bin == 10'd511)) &&
                       ((expected_bin == 10'd0) ||
                        (frame_idx == current_frame_idx));

    always @(*) begin
        mem_rd=1'b0;
        mem_rd_addr=9'd0;
        mem_wr=1'b0;
        mem_wr_addr=9'd0;
        mem_wr_data=48'd0;
        case(state)
            ST_CAPTURE: if (frame_valid && legal_input) begin
                mem_wr=1'b1;
                mem_wr_addr=bit_reverse9(bin_idx);
                mem_wr_data={fft_sample,24'd0};
            end
            ST_READ_A: begin
                mem_rd=1'b1;
                mem_rd_addr=idx_a;
            end
            ST_CAP_A: begin
                mem_rd=1'b1;
                mem_rd_addr=idx_b;
            end
            ST_WR_A: begin
                mem_wr=1'b1;
                mem_wr_addr=idx_a;
                mem_wr_data={out_a_re,out_a_im};
            end
            ST_WR_B: begin
                mem_wr=1'b1;
                mem_wr_addr=idx_b;
                mem_wr_data={out_b_re,out_b_im};
            end
            ST_OUT_READ: begin
                mem_rd=1'b1;
                mem_rd_addr=out_idx;
            end
            default: begin end
        endcase
    end

    always @(posedge clk) begin
        if (mem_wr)
            work_mem[mem_wr_addr] <= mem_wr_data;
        if (mem_rd)
            mem_q <= work_mem[mem_rd_addr];
        if (state == ST_READ_A)
            twiddle_q <= tw_rom[tw_idx[7:0]];
    end

    reg signed [23:0] a_re,a_im,b_re,b_im;
    reg signed [17:0] w_re,w_im;
    reg signed [23:0] mul_lhs;
    reg signed [17:0] mul_rhs;
    reg signed [41:0] mul_q, p_rr, p_ii, p_ri, p_ir;
    reg signed [23:0] out_a_re,out_a_im,out_b_re,out_b_im;

    // Single shared multiplier, with operand muxed across four cycles.
    always @(*) begin
        mul_lhs=24'sd0;
        mul_rhs=18'sd0;
        case(state)
            ST_M0: begin mul_lhs=b_re; mul_rhs=w_re; end
            ST_M1: begin mul_lhs=b_im; mul_rhs=w_im; end
            ST_M2: begin mul_lhs=b_re; mul_rhs=w_im; end
            ST_M3: begin mul_lhs=b_im; mul_rhs=w_re; end
            default: begin end
        endcase
    end

    wire signed [42:0] prod_re = $signed({p_rr[41],p_rr}) -
                                 $signed({p_ii[41],p_ii});
    wire signed [42:0] prod_im = $signed({p_ri[41],p_ri}) +
                                 $signed({p_ir[41],p_ir});
    // Split the former ST_CALC combinational path into three sequential steps:
    // (1) complex-product addition/subtraction (43 bits),
    // (2) half-away-from-zero rounding, and (3) butterfly +/- and saturation.
    // Registers preserve exactly the old arithmetic and bit-slicing behavior.
    reg signed [42:0] prod_re_q, prod_im_q;
    reg signed [26:0] tw_re_q, tw_im_q;
    wire signed [42:0] rounded_re = (prod_re_q +
            (prod_re_q[42] ? 43'sd65535 : 43'sd65536)) >>> 17;
    wire signed [42:0] rounded_im = (prod_im_q +
            (prod_im_q[42] ? 43'sd65535 : 43'sd65536)) >>> 17;
    wire signed [26:0] sum_ar = $signed(a_re) + tw_re_q;
    wire signed [26:0] sum_ai = $signed(a_im) + tw_im_q;
    wire signed [26:0] sum_br = $signed(a_re) - tw_re_q;
    wire signed [26:0] sum_bi = $signed(a_im) - tw_im_q;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= ST_CAPTURE;
            expected_bin <= 10'd0;
            current_frame_idx <= 16'd0;
            stage <= 4'd1;
            pair_idx <= 9'd0;
            out_idx <= 9'd0;
            a_re <= 24'sd0; a_im <= 24'sd0;
            b_re <= 24'sd0; b_im <= 24'sd0;
            w_re <= 18'sd0; w_im <= 18'sd0;
            mul_q <= 42'sd0;
            p_rr <= 42'sd0; p_ii <= 42'sd0;
            p_ri <= 42'sd0; p_ir <= 42'sd0;
            prod_re_q <= 43'sd0; prod_im_q <= 43'sd0;
            tw_re_q <= 27'sd0; tw_im_q <= 27'sd0;
            out_a_re <= 24'sd0; out_a_im <= 24'sd0;
            out_b_re <= 24'sd0; out_b_im <= 24'sd0;
            spectrum_valid <= 1'b0;
            spectrum_start <= 1'b0;
            spectrum_last <= 1'b0;
            spectrum_frame_idx <= 16'd0;
            spectrum_bin <= 9'd0;
            spectrum_real <= 24'sd0;
            spectrum_imag <= 24'sd0;
            overrun <= 1'b0;
        end else begin
            spectrum_valid <= 1'b0;
            spectrum_start <= 1'b0;
            spectrum_last <= 1'b0;
            if (frame_valid && state != ST_CAPTURE)
                overrun <= 1'b1;
            case(state)
                ST_CAPTURE: if (frame_valid) begin
                    if (!legal_input) begin
                        overrun <= 1'b1;
                        expected_bin <= 10'd0;
                    end else begin
                        if (expected_bin == 10'd0)
                            current_frame_idx <= frame_idx;
                        if (expected_bin == 10'd511) begin
                            expected_bin <= 10'd0;
                            stage <= 4'd1;
                            pair_idx <= 9'd0;
                            state <= ST_READ_A;
                        end else
                            expected_bin <= expected_bin + 10'd1;
                    end
                end
                ST_READ_A: state <= ST_CAP_A;
                ST_CAP_A: begin
                    a_re <= $signed(mem_q[47:24]);
                    a_im <= $signed(mem_q[23:0]);
                    state <= ST_CAP_B;
                end
                ST_CAP_B: begin
                    b_re <= $signed(mem_q[47:24]);
                    b_im <= $signed(mem_q[23:0]);
                    w_re <= $signed(twiddle_q[35:18]);
                    w_im <= $signed(twiddle_q[17:0]);
                    state <= ST_M0;
                end
                ST_M0: begin
                    mul_q <= $signed(mul_lhs)*$signed(mul_rhs);
                    state <= ST_M1;
                end
                ST_M1: begin
                    p_rr <= mul_q;
                    mul_q <= $signed(mul_lhs)*$signed(mul_rhs);
                    state <= ST_M2;
                end
                ST_M2: begin
                    p_ii <= mul_q;
                    mul_q <= $signed(mul_lhs)*$signed(mul_rhs);
                    state <= ST_M3;
                end
                ST_M3: begin
                    p_ri <= mul_q;
                    mul_q <= $signed(mul_lhs)*$signed(mul_rhs);
                    state <= ST_CAP_PIR;
                end
                ST_CAP_PIR: begin
                    p_ir <= mul_q;
                    state <= ST_SUM_PRODUCTS;
                end
                ST_SUM_PRODUCTS: begin
                    prod_re_q <= prod_re;
                    prod_im_q <= prod_im;
                    state <= ST_ROUND_PRODUCTS;
                end
                ST_ROUND_PRODUCTS: begin
                    tw_re_q <= rounded_re[26:0];
                    tw_im_q <= rounded_im[26:0];
                    state <= ST_CALC;
                end
                ST_CALC: begin
                    out_a_re <= sat24(sum_ar >>> 1);
                    out_a_im <= sat24(sum_ai >>> 1);
                    out_b_re <= sat24(sum_br >>> 1);
                    out_b_im <= sat24(sum_bi >>> 1);
                    state <= ST_WR_A;
                end
                ST_WR_A: state <= ST_WR_B;
                ST_WR_B: begin
                    if (pair_idx == 9'd255) begin
                        pair_idx <= 9'd0;
                        if (stage == 4'd9) begin
                            out_idx <= 9'd0;
                            state <= ST_OUT_READ;
                        end else begin
                            stage <= stage + 4'd1;
                            state <= ST_READ_A;
                        end
                    end else begin
                        pair_idx <= pair_idx + 9'd1;
                        state <= ST_READ_A;
                    end
                end
                ST_OUT_READ: state <= ST_OUT_EMIT;
                ST_OUT_EMIT: begin
                    spectrum_valid <= 1'b1;
                    spectrum_start <= (out_idx == 9'd0);
                    spectrum_last <= (out_idx == 9'd256);
                    spectrum_frame_idx <= current_frame_idx;
                    spectrum_bin <= out_idx;
                    spectrum_real <= $signed(mem_q[47:24]);
                    spectrum_imag <= $signed(mem_q[23:0]);
                    if (out_idx == 9'd256)
                        state <= ST_CAPTURE;
                    else begin
                        out_idx <= out_idx + 9'd1;
                        state <= ST_OUT_READ;
                    end
                end
                default: state <= ST_CAPTURE;
            endcase
        end
    end
endmodule
