`timescale 1ns/1ps
// Stage 7F v0.2: pipelined log interpolation and 16-coefficient DCT-II.
// Source: Stage7E output, unsigned Q18.30 (48-bit), bands 0..39.
// Log: signed 25-bit Q8.17. DCT: signed 32-bit Q14.17.
// Python mathematical contract: ln(max(mel,1e-7)); scipy.fft.dct(type=2,
// norm="ortho")[:,1:17]. Coefficient 0 deliberately discarded.
// 257-entry ln(1+i/256) table, linear interpolation, exponent ln(2).
// One shared signed 25x18 multiplication for DCT, interleaved across coefficients.
// 10 ms between input frames easily accommodates a serialized implementation.
// This is a standalone experiment; final integration requires input handshake/CDC
// review and a bit-exact end-to-end MFCC comparison.
module log_dct16_q17 #(
    parameter LOG_ROM_FILE="rom/log_mantissa_q17_257.mem",
    parameter DCT_ROM_FILE="rom/dct_16x40_q17.mem"
)(
    input wire clk,
    input wire rst_n,
    input wire mel_valid,
    input wire mel_start,
    input wire mel_last,
    input wire [15:0] mel_frame_idx,
    input wire [5:0] mel_band,
    input wire [47:0] mel_energy,
    output reg log_valid,
    output reg [15:0] log_frame_idx,
    output reg [5:0] log_band,
    output reg signed [24:0] log_value_q17,
    output reg cep_valid,
    output reg cep_start,
    output reg cep_last,
    output reg [15:0] cep_frame_idx,
    output reg [4:0] cep_index, // 0..15 correspond to DCT coefficients 1..16
    output reg signed [31:0] cep_value_q17,
    output wire busy,
    output reg overrun
);
    localparam [3:0] ST_CAPTURE=4'd0,
        ST_LOG_READ=4'd1, ST_LOG_NORM=4'd2,
        ST_LOG_LUT=4'd3, ST_LOG_SAVE=4'd4,
        ST_DCT_WEIGHT=4'd5, ST_DCT_LOG=4'd6,
        ST_DCT_MUL=4'd7, ST_DCT_ACCUM=4'd8,
        ST_DCT_OUTPUT=4'd9,
        ST_LOG_DELTA=4'd10, ST_LOG_MUL=4'd11,
        ST_LOG_INTERP=4'd12, ST_LOG_ADD1=4'd13,
        ST_LOG_ADD2=4'd14;
    localparam signed [24:0] FLOOR_LOG_Q17 = -25'sd2112631;
    localparam signed [31:0] LN2_Q17 = 32'sd90852;

    reg [3:0] state;
    reg [5:0] expected_band;
    reg [15:0] active_frame;
    reg [5:0] log_idx;
    reg [4:0] coef_idx;
    reg [5:0] dct_band;
    reg [47:0] energy_q;
    reg [15:0] mant_frac_q;
    reg signed [6:0] exponent_delta_q;
    reg floor_flag_q;

    (* ram_style="distributed" *) reg [47:0] mel_mem [0:39];
    (* ram_style="distributed" *) reg signed [24:0] log_mem [0:39];
    (* rom_style="block" *) reg signed [24:0] log_rom [0:256];
    (* rom_style="block" *) reg signed [17:0] dct_rom [0:639];
    initial begin
        $readmemh(LOG_ROM_FILE,log_rom);
        $readmemh(DCT_ROM_FILE,dct_rom);
    end

    reg signed [24:0] tab0_q,tab1_q;
    reg signed [17:0] dct_weight_q;
    reg signed [24:0] dct_log_q;
    reg signed [42:0] dct_product_q;
    reg signed [55:0] dct_accum_q;
    // Explicit pipeline between synchronous log-ROM output, interpolation,
    // exponent correction and final result. Preserve v0.1 integer semantics.
    reg signed [25:0] tab_delta_q;
    reg signed [34:0] delta_product_q;
    reg signed [34:0] interp_step_q;
    reg signed [31:0] exponent_term_q;
    reg signed [34:0] log_sum_q;
    reg signed [31:0] log_result_q;

    // Highest-set-bit / mantissa fraction. Registered before ROM lookup.
    integer j;
    reg [5:0] msb_comb;
    reg [15:0] mantissa_comb;
    always @* begin
        msb_comb=0;
        for(j=0;j<48;j=j+1)
            if (energy_q[j]) msb_comb=j;
        if(msb_comb>=6'd16)
            mantissa_comb=energy_q>>(msb_comb-6'd16);
        else
            mantissa_comb=energy_q<<(6'd16-msb_comb);
    end
    wire [8:0] lut_idx={1'b0,mant_frac_q[15:8]};
    wire [9:0] weight_addr=({coef_idx,5'b0}+{coef_idx,3'b0})+{4'b0,dct_band};
    wire accept_mel=(state==ST_CAPTURE) && mel_valid &&
        (mel_band==expected_band) &&
        (mel_start==(expected_band==6'd0)) &&
        (mel_last==(expected_band==6'd39)) &&
        ((expected_band==6'd0)||(mel_frame_idx==active_frame));
    assign busy=(state!=ST_CAPTURE)||(expected_band!=6'd0);

    // Synchronous memories. No asynchronous memory-array resets.
    always @(posedge clk) begin
        if(accept_mel)
            mel_mem[mel_band]<=mel_energy;
        if(state==ST_LOG_READ)
            energy_q<=mel_mem[log_idx];
        if(state==ST_LOG_LUT) begin
            tab0_q<=log_rom[lut_idx];
            tab1_q<=log_rom[lut_idx+9'd1];
        end
        if(state==ST_DCT_WEIGHT)
            dct_weight_q<=dct_rom[weight_addr];
        if(state==ST_DCT_LOG)
            dct_log_q<=log_mem[dct_band];
    end

    wire signed [24:0] log_result_sat = floor_flag_q ?
        FLOOR_LOG_Q17 : log_result_q[24:0];

    wire signed [55:0] dct_next=dct_accum_q+
        {{13{dct_product_q[42]}},dct_product_q};
    wire signed [55:0] dct_abs=-dct_accum_q;
    wire signed [55:0] dct_rounded = (dct_accum_q>=0) ?
            ((dct_accum_q+56'sd65536)>>>17) :
            -((dct_abs+56'sd65536)>>>17);

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=ST_CAPTURE;
            expected_band<=0;
            active_frame<=0;
            log_idx<=0;
            coef_idx<=0;
            dct_band<=0;
            mant_frac_q<=0;
            exponent_delta_q<=0;
            floor_flag_q<=0;
            dct_product_q<=0;
            dct_accum_q<=0;
            tab_delta_q<=0;
            delta_product_q<=0;
            interp_step_q<=0;
            exponent_term_q<=0;
            log_sum_q<=0;
            log_result_q<=0;
            log_valid<=0;
            log_frame_idx<=0;
            log_band<=0;
            log_value_q17<=0;
            cep_valid<=0;
            cep_start<=0;
            cep_last<=0;
            cep_frame_idx<=0;
            cep_index<=0;
            cep_value_q17<=0;
            overrun<=0;
        end else begin
            log_valid<=0;
            cep_valid<=0;
            cep_start<=0;
            cep_last<=0;
            if(mel_valid && state!=ST_CAPTURE) overrun<=1;
            case(state)
              ST_CAPTURE: if(mel_valid) begin
                  if(!accept_mel) begin
                      overrun<=1;
                      expected_band<=0;
                  end else if(expected_band==6'd39) begin
                      expected_band<=0;
                      log_idx<=0;
                      state<=ST_LOG_READ;
                  end else begin
                      if(expected_band==0) active_frame<=mel_frame_idx;
                      expected_band<=expected_band+1'b1;
                  end
              end
              ST_LOG_READ: state<=ST_LOG_NORM;
              ST_LOG_NORM: begin
                  floor_flag_q<=(energy_q<48'd108);
                  exponent_delta_q<=$signed({1'b0,msb_comb})-7'sd30;
                  mant_frac_q<=mantissa_comb;
                  state<=ST_LOG_LUT;
              end
              ST_LOG_LUT: state<=ST_LOG_DELTA;
              ST_LOG_DELTA: begin
                  // Outputs of the synchronous log-ROM are already registered.
                  tab_delta_q <= $signed({tab1_q[24],tab1_q}) -
                                 $signed({tab0_q[24],tab0_q});
                  exponent_term_q <= $signed(exponent_delta_q)*LN2_Q17;
                  state<=ST_LOG_MUL;
              end
              ST_LOG_MUL: begin
                  delta_product_q <= tab_delta_q *
                                     $signed({1'b0,mant_frac_q[7:0]});
                  state<=ST_LOG_INTERP;
              end
              ST_LOG_INTERP: begin
                  interp_step_q <= (delta_product_q+35'sd128)>>>8;
                  state<=ST_LOG_ADD1;
              end
              ST_LOG_ADD1: begin
                  log_sum_q <= $signed(tab0_q)+$signed(interp_step_q);
                  state<=ST_LOG_ADD2;
              end
              ST_LOG_ADD2: begin
                  log_result_q <= $signed(log_sum_q)+$signed(exponent_term_q);
                  state<=ST_LOG_SAVE;
              end
              ST_LOG_SAVE: begin
                  log_mem[log_idx]<=log_result_sat;
                  log_valid<=1;
                  log_frame_idx<=active_frame;
                  log_band<=log_idx;
                  log_value_q17<=log_result_sat;
                  if(log_idx==6'd39) begin
                      coef_idx<=0;
                      dct_band<=0;
                      dct_accum_q<=0;
                      state<=ST_DCT_WEIGHT;
                  end else begin
                      log_idx<=log_idx+1'b1;
                      state<=ST_LOG_READ;
                  end
              end
              ST_DCT_WEIGHT: state<=ST_DCT_LOG;
              ST_DCT_LOG: state<=ST_DCT_MUL;
              ST_DCT_MUL: begin
                  dct_product_q<=dct_log_q*dct_weight_q;
                  state<=ST_DCT_ACCUM;
              end
              ST_DCT_ACCUM: begin
                  dct_accum_q<=dct_next;
                  if(dct_band==6'd39)
                      state<=ST_DCT_OUTPUT;
                  else begin
                      dct_band<=dct_band+1'b1;
                      state<=ST_DCT_WEIGHT;
                  end
              end
              ST_DCT_OUTPUT: begin
                  cep_valid<=1;
                  cep_start<=(coef_idx==0);
                  cep_last<=(coef_idx==5'd15);
                  cep_frame_idx<=active_frame;
                  cep_index<=coef_idx;
                  cep_value_q17<=dct_rounded[31:0];
                  dct_accum_q<=0;
                  dct_band<=0;
                  if(coef_idx==5'd15)
                      state<=ST_CAPTURE;
                  else begin
                      coef_idx<=coef_idx+1'b1;
                      state<=ST_DCT_WEIGHT;
                  end
              end
              default: begin
                  overrun<=1;
                  state<=ST_CAPTURE;
              end
            endcase
        end
    end
endmodule
