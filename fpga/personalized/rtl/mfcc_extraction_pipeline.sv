`timescale 1ns/1ps
// Stage 7I-B v0.1: pure interconnect for frozen Stage 7C/D/E/F.
// All signals synchronous to clk. Streaming at 16 kHz; no internal FIFO.
// Testbench accesses named inter-stage wires hierarchically (not FPGA pins).
// Do not send samples at a rate that forces frame overrun.
module stage7i_cdef_top (
    input wire clk,
    input wire rst_n,
    input wire sample_valid,
    input wire signed [23:0] sample_in,
    output wire cep_valid,
    output wire cep_start,
    output wire cep_last,
    output wire [15:0] cep_frame_idx,
    output wire [4:0] cep_index,
    output wire signed [31:0] cep_value_q17,
    output wire busy,
    output wire overrun
);
    wire c_frame_valid,c_frame_start,c_frame_last,c_overrun;
    wire [15:0] c_frame_idx;
    wire [8:0] c_bin_idx;
    wire signed [23:0] c_fft_sample;
    frame_hann_q17 u_stage7c (
        .clk(clk),.rst_n(rst_n),.sample_valid(sample_valid),.sample_in(sample_in),
        .frame_valid(c_frame_valid),.frame_start(c_frame_start),.frame_last(c_frame_last),
        .frame_idx(c_frame_idx),.bin_idx(c_bin_idx),.fft_sample(c_fft_sample),
        .overrun(c_overrun)
    );
    wire d_spectrum_valid,d_spectrum_start,d_spectrum_last,d_busy,d_overrun;
    wire [15:0] d_frame_idx;
    wire [8:0] d_bin_idx;
    wire signed [23:0] d_real,d_imag;
    fft512_q17 u_stage7d (
        .clk(clk),.rst_n(rst_n),.frame_valid(c_frame_valid),
        .frame_start(c_frame_start),.frame_last(c_frame_last),
        .frame_idx(c_frame_idx),.bin_idx(c_bin_idx),.fft_sample(c_fft_sample),
        .spectrum_valid(d_spectrum_valid),.spectrum_start(d_spectrum_start),
        .spectrum_last(d_spectrum_last),.spectrum_frame_idx(d_frame_idx),
        .spectrum_bin(d_bin_idx),.spectrum_real(d_real),.spectrum_imag(d_imag),
        .busy(d_busy),.overrun(d_overrun)
    );
    wire e_mel_valid,e_mel_start,e_mel_last,e_busy,e_overrun;
    wire [15:0] e_frame_idx;
    wire [5:0] e_band;
    wire [47:0] e_energy;
    power_mel40_q30 u_stage7e (
        .clk(clk),.rst_n(rst_n),.fft_valid(d_spectrum_valid),
        .fft_start(d_spectrum_start),.fft_last(d_spectrum_last),
        .fft_frame_idx(d_frame_idx),.fft_bin(d_bin_idx),
        .fft_re(d_real),.fft_im(d_imag),
        .mel_valid(e_mel_valid),.mel_start(e_mel_start),.mel_last(e_mel_last),
        .mel_frame_idx(e_frame_idx),.mel_band(e_band),.mel_energy(e_energy),
        .busy(e_busy),.overrun(e_overrun)
    );
    wire f_log_valid,f_overrun,f_busy;
    wire [15:0] f_log_frame_idx;
    wire [5:0] f_log_band;
    wire signed [24:0] f_log_q17;
    log_dct16_q17 u_stage7f (
        .clk(clk),.rst_n(rst_n),.mel_valid(e_mel_valid),
        .mel_start(e_mel_start),.mel_last(e_mel_last),
        .mel_frame_idx(e_frame_idx),.mel_band(e_band),.mel_energy(e_energy),
        .log_valid(f_log_valid),.log_frame_idx(f_log_frame_idx),
        .log_band(f_log_band),.log_value_q17(f_log_q17),
        .cep_valid(cep_valid),.cep_start(cep_start),.cep_last(cep_last),
        .cep_frame_idx(cep_frame_idx),.cep_index(cep_index),
        .cep_value_q17(cep_value_q17),.busy(f_busy),.overrun(f_overrun)
    );
    assign busy=d_busy|e_busy|f_busy;
    assign overrun=c_overrun|d_overrun|e_overrun|f_overrun;
endmodule
