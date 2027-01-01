`timescale 1ns/1ps
// Stage 7E v0.2: power spectrum and frozen 40-band Mel filterbank.
// From Stage 7D: 257 bins in natural order, signed PCM24 normalized /2^23,
// and FFT scaled by 1/512. Thus Q30 power is round((re^2+im^2)/128).
// Output unsigned Q18.30 Mel energy (48 bits). No log calculation here.
// A frame is fully captured, then processed with time-multiplexed arithmetic.
// Expected I/O: fft_valid/start/last, bin 0..256, frame_idx.
// Coefficients: 40 bands x 32 slots, 9-bit FFT bin + unsigned Q1.17 weight.
// No BRAM array reset, enabling inference in Vivado.
module power_mel40_q30 #(
    parameter MEL_ROM_FILE = "rom/mel_taps_q17_40x32.mem"
)(
    input wire clk,
    input wire rst_n,
    input wire fft_valid,
    input wire fft_start,
    input wire fft_last,
    input wire [15:0] fft_frame_idx,
    input wire [8:0] fft_bin,
    input wire signed [23:0] fft_re,
    input wire signed [23:0] fft_im,
    output reg mel_valid,
    output reg mel_start,
    output reg mel_last,
    output reg [15:0] mel_frame_idx,
    output reg [5:0] mel_band,
    output reg [47:0] mel_energy,
    output wire busy,
    output reg overrun
);
    localparam [3:0]
      ST_CAPTURE=4'd0,
      ST_SPEC_RD=4'd1,
      ST_SPEC_LATCH=4'd2,
      ST_SQ_RE=4'd3,
      ST_SQ_IM=4'd4,
      ST_PWR_WR=4'd5,
      ST_COEFF_RD=4'd6,
      ST_COEFF_WAIT=4'd7,
      ST_PWR_RD=4'd8,
      ST_PWR_LATCH=4'd9,
      ST_MUL=4'd10,
      ST_ACCUM=4'd11,
      ST_PREP_SQ_RE=4'd12,
      ST_PREP_SQ_IM=4'd13;

    reg [3:0] state;
    reg [8:0] expected_bin;
    reg [8:0] process_bin;
    reg [15:0] current_frame_idx;
    reg [5:0] current_band;
    reg [4:0] current_tap;

    (* ram_style = "block" *) reg [47:0] spectrum_mem [0:256];
    (* ram_style = "block" *) reg [39:0] power_mem [0:256];
    (* rom_style = "block" *) reg [26:0] mel_rom [0:1279];
    initial $readmemh(MEL_ROM_FILE,mel_rom);

    reg [47:0] spectrum_q;
    reg [39:0] power_q;
    reg [26:0] coeff_q;

    wire accept_fft = (state == ST_CAPTURE) && fft_valid &&
      (fft_bin == expected_bin) &&
      (fft_start == (expected_bin == 9'd0)) &&
      (fft_last == (expected_bin == 9'd256)) &&
      ((expected_bin == 9'd0) || (fft_frame_idx == current_frame_idx));

    assign busy = (state != ST_CAPTURE) || (expected_bin != 9'd0);

    always @(posedge clk) begin
        if (accept_fft)
            spectrum_mem[fft_bin] <= {fft_re, fft_im};
        if (state == ST_SPEC_RD)
            spectrum_q <= spectrum_mem[process_bin];
        if (state == ST_PWR_WR)
            power_mem[process_bin] <= power_rounded;
        if (state == ST_PWR_RD)
            power_q <= power_mem[coeff_q[26:18]];
        if (state == ST_COEFF_RD)
            coeff_q <= mel_rom[{current_band,current_tap}];
    end

    reg signed [47:0] sq_real, sq_imag;
    // Register the selected real/imaginary operand before multiplication.
    // This separates spectrum BRAM output timing from the DSP square path.
    // A dedicated no-reset register allows Vivado to infer a DSP input register.
    reg signed [23:0] square_operand_q;
    always @(posedge clk) begin
        if (state == ST_PREP_SQ_RE)
            square_operand_q <= $signed(spectrum_q[47:24]);
        else if (state == ST_PREP_SQ_IM)
            square_operand_q <= $signed(spectrum_q[23:0]);
    end
    // One shared signed square multiplier, time-multiplexed over real/imaginary.
    wire signed [47:0] square_product = square_operand_q * square_operand_q;
    wire [48:0] square_sum = {1'b0,sq_real} + {1'b0,sq_imag};
    wire [49:0] square_rounded = ({1'b0,square_sum} + 50'd64) >> 7;
    wire [39:0] power_rounded = (square_rounded > 50'h00ffffffffff) ?
                                40'hffffffffff : square_rounded[39:0];

    reg [57:0] weighted_product;
    reg [63:0] mel_accum;
    wire [63:0] next_accum = mel_accum + {6'd0,weighted_product};
    wire [63:0] rounded_mel = (next_accum + 64'd65536) >> 17;
    wire [47:0] mel_saturated = (rounded_mel > 64'h0000ffffffffffff) ?
                                48'hffffffffffff : rounded_mel[47:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state<=ST_CAPTURE;
            expected_bin<=0;
            process_bin<=0;
            current_frame_idx<=0;
            current_band<=0;
            current_tap<=0;
            sq_real<=0;
            sq_imag<=0;
            weighted_product<=0;
            mel_accum<=0;
            mel_valid<=0;
            mel_start<=0;
            mel_last<=0;
            mel_frame_idx<=0;
            mel_band<=0;
            mel_energy<=0;
            overrun<=0;
        end else begin
            mel_valid<=0;
            mel_start<=0;
            mel_last<=0;
            if (fft_valid && state != ST_CAPTURE)
                overrun<=1;
            case (state)
              ST_CAPTURE: if (fft_valid) begin
                  if (!accept_fft) begin
                      overrun<=1;
                      expected_bin<=0;
                  end else if (expected_bin==9'd256) begin
                      expected_bin<=0;
                      current_band<=0;
                      current_tap<=0;
                      process_bin<=0;
                      state<=ST_SPEC_RD;
                  end else begin
                      if (expected_bin==0)
                          current_frame_idx<=fft_frame_idx;
                      expected_bin<=expected_bin+1'b1;
                  end
              end
              ST_SPEC_RD: state<=ST_SPEC_LATCH;
              ST_SPEC_LATCH: state<=ST_PREP_SQ_RE;
              ST_PREP_SQ_RE: state<=ST_SQ_RE;
              ST_SQ_RE: begin
                  sq_real<=square_product;
                  state<=ST_PREP_SQ_IM;
              end
              ST_PREP_SQ_IM: state<=ST_SQ_IM;
              ST_SQ_IM: begin
                  sq_imag<=square_product;
                  state<=ST_PWR_WR;
              end
              ST_PWR_WR: begin
                  if (process_bin==9'd256) begin
                      current_band<=0;
                      current_tap<=0;
                      mel_accum<=0;
                      state<=ST_COEFF_RD;
                  end else begin
                      process_bin<=process_bin+1'b1;
                      state<=ST_SPEC_RD;
                  end
              end
              ST_COEFF_RD: state<=ST_COEFF_WAIT;
              ST_COEFF_WAIT: state<=ST_PWR_RD;
              ST_PWR_RD: state<=ST_PWR_LATCH;
              ST_PWR_LATCH: state<=ST_MUL;
              ST_MUL: begin
                  weighted_product <= power_q * coeff_q[17:0];
                  state<=ST_ACCUM;
              end
              ST_ACCUM: begin
                  if (current_tap==5'd31) begin
                      mel_valid<=1;
                      mel_start <= (current_band==6'd0);
                      mel_last <= (current_band==6'd39);
                      mel_frame_idx<=current_frame_idx;
                      mel_band<=current_band;
                      mel_energy<=mel_saturated;
                      mel_accum<=0;
                      current_tap<=0;
                      if (current_band==6'd39) begin
                          state<=ST_CAPTURE;
                      end else begin
                          current_band<=current_band+1'b1;
                          state<=ST_COEFF_RD;
                      end
                  end else begin
                      mel_accum<=next_accum;
                      current_tap<=current_tap+1'b1;
                      state<=ST_COEFF_RD;
                  end
              end
              default: begin
                  state<=ST_CAPTURE;
                  overrun<=1;
              end
            endcase
        end
    end
endmodule
