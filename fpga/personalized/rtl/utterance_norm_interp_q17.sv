`timescale 1ns/1ps
// Stage 7G v0.5: v0.4 datapaths plus three-stage shared division rounding.
// Input: Stage7F signed 32-bit Q17, 16 coefficients per frame.
// Output: 48 frames x 16 signed int8 features.
// Default MAX_FRAMES=256. STAGE7G_13BIT_ADDRESS_20261109: 13-bit addresses support 320.
// No memory-array reset. Single synchronous BRAM read port.
// Integer contract: see tools/generate_vectors.py.
// Standalone candidate: v0.4 RTL/timing NOT YET verified.
module serial_udiv80 (
    input wire clk, input wire rst_n, input wire start,
    input wire [79:0] numerator, input wire [79:0] denominator,
    output reg busy, output reg done,
    output reg [79:0] quotient, output reg [79:0] remainder,
    output reg [79:0] divisor_q
);
    reg [79:0] shift_q;
    reg [6:0] remaining;
    wire [80:0] partial={remainder[79:0],shift_q[79]};
    wire ge=(partial >= {1'b0,divisor_q});
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            busy<=0;done<=0;quotient<=0;remainder<=0;divisor_q<=1;
            shift_q<=0;remaining<=0;
        end else begin
            done<=0;
            if(start && !busy) begin
                busy<=1;
                remaining<=7'd80;
                quotient<=0;
                remainder<=0;
                shift_q<=numerator;
                divisor_q <= (denominator==0) ? 80'd1 : denominator;
            end else if(busy) begin
                shift_q<={shift_q[78:0],1'b0};
                quotient<={quotient[78:0],ge};
                remainder<= ge ? partial-{1'b0,divisor_q} : partial;
                remaining<=remaining-7'd1;
                if(remaining==7'd1) begin
                    busy<=0;
                    done<=1;
                end
            end
        end
    end
endmodule

module serial_isqrt80 (
    input wire clk, input wire rst_n, input wire start,
    input wire [79:0] radicand,
    output reg busy, output reg done, output reg [39:0] root
);
    reg [79:0] shift_q;
    reg [81:0] remainder;
    reg [5:0] remaining;
    wire [81:0] partial={remainder[79:0],shift_q[79:78]};
    wire [81:0] trial={{40{1'b0}},root,2'b01};
    wire ge=partial>=trial;
    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            busy<=0;done<=0;root<=0;shift_q<=0;remainder<=0;remaining<=0;
        end else begin
            done<=0;
            if(start && !busy) begin
                busy<=1;remaining<=6'd40;root<=0;remainder<=0;shift_q<=radicand;
            end else if(busy) begin
                shift_q<={shift_q[77:0],2'b00};
                remainder<= ge ? partial-trial : partial;
                root<={root[38:0],ge};
                remaining<=remaining-6'd1;
                if(remaining==6'd1) begin
                    busy<=0;done<=1;
                end
            end
        end
    end
endmodule

module utterance_norm_interp_q17 #(
    parameter integer MAX_FRAMES=256
)(
    input wire clk, input wire rst_n,
    input wire in_valid,
    input wire in_start, input wire in_last, input wire utterance_end,
    input wire [8:0] in_frame_idx, input wire [3:0] in_coeff_idx,
    input wire signed [31:0] in_cep_q17,
    output reg feat_valid, output reg feat_start, output reg feat_end,
    output reg [5:0] feat_frame_idx, output reg [3:0] feat_coeff_idx,
    output reg signed [7:0] feat_int8,
    output reg done, output wire busy,
    output reg input_error, output reg overrun
);
    localparam [5:0]
        ST_CAPTURE=0, ST_MEAN_START=1, ST_MEAN_WAIT=2,
        ST_VAR_INIT=3, ST_VAR_READ=4, ST_VAR_ACC=5,
        ST_VAR_DIV_START=6, ST_VAR_DIV_WAIT=7,
        ST_SQRT_START=8, ST_SQRT_WAIT=9,
        ST_OUT_PREP=10,ST_OUT_READ_A=11,ST_OUT_READ_B=12,
        ST_OUT_BUILD=13,ST_OUT_NUM=14,ST_OUT_DIV_START=15,
        ST_OUT_DIV_WAIT=16,ST_OUT_EMIT=17,ST_CLEAR=18,
        ST_OUT_STEP_DIV=19, ST_VAR_DIFF=20, ST_VAR_SQ=21,
        ST_OUT_ADD=22, ST_OUT_CENTER=23, ST_OUT_SCALE=24,
        ST_DIV_ROUND_CMP=25, ST_DIV_ROUND_ADD=26, ST_DIV_ROUND_FINISH=27;
    reg [5:0] state;
    reg [8:0] frame_count;
    reg [3:0] expect_coeff,stat_coeff,out_coeff;
    reg [8:0] var_frame;
    reg [5:0] out_frame;
    reg [8:0] interp_base;
    reg [5:0] interp_frac;
    // Frame-position generator: step=(frame_count-1)/47, decomposed once
    // into step_quot and step_rem. No per-output combinational division.
    reg [8:0] step_quot, step_rem;
    wire [6:0] frac_add={1'b0,interp_frac}+{1'b0,step_rem[5:0]};
    wire frac_carry=(frac_add>=7'd47);
    reg [79:0] var_acc;
    reg signed [32:0] diff_q;
    reg [65:0] diff_sq_q;
    reg signed [63:0] sum [0:15];
    reg signed [31:0] means [0:15];
    reg [31:0] sigmas [0:15];
    reg signed [31:0] a_q,b_q;
    // Additional interpolation pipeline registers. Preserve the existing
    // 42-bit signed intermediate range and exact integer operation order.
    reg signed [41:0] interp_prod_a_q, interp_prod_b_q;
    reg signed [41:0] interp_add_q, interp_center_q;
    reg signed [63:0] out_numer;
    reg [63:0] out_denom;
    // Shared post-divider rounding pipeline; round_kind 0=mean,1=variance,2=output.
    reg [1:0] round_kind;
    reg round_up_q;
    reg [79:0] div_rounded_q;
    integer i;

    (* ram_style="block" *) reg signed [31:0] cep_mem [0:MAX_FRAMES*16-1];
    reg signed [31:0] mem_q;
    reg [12:0] read_addr;
    wire [8:0] upper_index = (interp_base == frame_count - 9'd1) ?
                        interp_base : (interp_base + 9'd1);
    wire [12:0] write_addr={frame_count[8:0],in_coeff_idx};
    always @* begin
        read_addr=0;
        if(state==ST_VAR_READ) read_addr={var_frame[8:0],stat_coeff};
        if(state==ST_OUT_READ_A) read_addr={interp_base[8:0],out_coeff};
        if(state==ST_OUT_READ_B)
            read_addr={upper_index,out_coeff};
    end
    always @(posedge clk) begin
        if(state==ST_CAPTURE && in_valid && frame_count < MAX_FRAMES)
            cep_mem[write_addr] <= in_cep_q17;
        if(state==ST_VAR_READ || state==ST_OUT_READ_A || state==ST_OUT_READ_B)
            mem_q<=cep_mem[read_addr];
    end
    assign busy=(state!=ST_CAPTURE) || (frame_count!=0) || (expect_coeff!=0);

    wire signed [32:0] diff=$signed({mem_q[31],mem_q}) -
                             $signed({means[stat_coeff][31],means[stat_coeff]});
    wire signed [65:0] diff_sq=diff_q*diff_q;
    // Pipeline stages: independent weighted multiplications -> sum ->
    // subtract the mean term -> scale by 30. All intermediates are exact;
    // their signed 42-bit range is sufficient for any signed 32-bit input.
    wire signed [41:0] interp_prod_a_now =
        $signed(a_q)*$signed(7'd47-{1'b0,interp_frac});
    wire signed [41:0] interp_prod_b_now =
        $signed(b_q)*$signed({1'b0,interp_frac});
    wire signed [41:0] interp_mean_term =
        $signed(means[out_coeff])*42'sd47;
    wire signed [63:0] scaled_numer=$signed(interp_center_q)*64'sd30;

    wire mean_negative=sum[stat_coeff][63];
    reg [79:0] div_numer,div_denom;
    always @* begin
        div_numer=80'd0;div_denom=80'd1;
        case(state)
            ST_MEAN_START: begin
                div_numer=mean_negative ? -$signed({{16{sum[stat_coeff][63]}},sum[stat_coeff]}) :
                                            $signed({{16{sum[stat_coeff][63]}},sum[stat_coeff]});
                div_denom={71'd0,frame_count};
            end
            ST_VAR_DIV_START: begin
                div_numer=var_acc;
                div_denom={71'd0,frame_count};
            end
            ST_OUT_DIV_START: begin
                div_numer=(out_numer<0) ? -$signed({{16{out_numer[63]}},out_numer}) :
                                            $signed({{16{out_numer[63]}},out_numer});
                div_denom={16'd0,out_denom};
            end
            default: begin end
        endcase
    end
    wire div_start=(state==ST_MEAN_START)||(state==ST_VAR_DIV_START)||(state==ST_OUT_DIV_START);
    wire div_busy,div_done;
    wire [79:0] div_quot,div_rem,divisor_q;
    serial_udiv80 u_div(.clk(clk),.rst_n(rst_n),.start(div_start),
        .numerator(div_numer),.denominator(div_denom),.busy(div_busy),.done(div_done),
        .quotient(div_quot),.remainder(div_rem),.divisor_q(divisor_q));
    // Round-to-nearest, ties-to-even. Compare 2*remainder against
    // denominator using 81-bit unsigned values; no subtract-through-adder.
    // Register comparator, 80-bit increment, and destination write separately.
    wire [80:0] twice_rem = {div_rem, 1'b0};
    wire [80:0] wide_divisor = {1'b0, divisor_q};
    wire round_inc_now = (twice_rem > wide_divisor) ||
        ((twice_rem == wide_divisor) && div_quot[0]);
    wire sqrt_start=(state==ST_SQRT_START);
    wire sqrt_busy,sqrt_done;
    wire [39:0] sqrt_root;
    reg [79:0] variance_q34;
    serial_isqrt80 u_sqrt(.clk(clk),.rst_n(rst_n),.start(sqrt_start),
        .radicand(variance_q34),.busy(sqrt_busy),.done(sqrt_done),.root(sqrt_root));
    wire [79:0] abs_feat_rounded=div_rounded_q;

    always @(posedge clk or negedge rst_n) begin
        if(!rst_n) begin
            state<=ST_CAPTURE;frame_count<=0;expect_coeff<=0;stat_coeff<=0;
            var_frame<=0;out_frame<=0;out_coeff<=0;interp_base<=0;interp_frac<=0;
            step_quot<=0;step_rem<=0;
            var_acc<=0;diff_q<=0;diff_sq_q<=0;variance_q34<=0;a_q<=0;b_q<=0;
            interp_prod_a_q<=0;interp_prod_b_q<=0;interp_add_q<=0;interp_center_q<=0;
            out_numer<=0;out_denom<=1;
            round_kind<=0;round_up_q<=0;div_rounded_q<=0;
            feat_valid<=0;feat_start<=0;feat_end<=0;feat_frame_idx<=0;
            feat_coeff_idx<=0;feat_int8<=0;done<=0;input_error<=0;overrun<=0;
            for(i=0;i<16;i=i+1) begin sum[i]<=0;means[i]<=0;sigmas[i]<=0;end
        end else begin
            feat_valid<=0;feat_start<=0;feat_end<=0;done<=0;
            if(in_valid && state!=ST_CAPTURE) overrun<=1;
            case(state)
                ST_CAPTURE: if(in_valid) begin
                    if(frame_count>=MAX_FRAMES ||
                       in_frame_idx!=frame_count ||
                       in_coeff_idx!=expect_coeff ||
                       in_start!=(expect_coeff==0) ||
                       in_last!=(expect_coeff==15) ||
                       (utterance_end && expect_coeff!=15)) begin
                        input_error<=1;state<=ST_CLEAR;
                    end else begin
                        sum[expect_coeff]<=sum[expect_coeff]+$signed(in_cep_q17);
                        if(expect_coeff==15) begin
                            frame_count<=frame_count+1'b1;
                            expect_coeff<=0;
                            if(utterance_end) begin
                                if(frame_count==0) begin
                                    input_error<=1;state<=ST_CLEAR;
                                end else begin stat_coeff<=0;state<=ST_MEAN_START;end
                            end
                        end else expect_coeff<=expect_coeff+1'b1;
                    end
                end
                ST_MEAN_START: state<=ST_MEAN_WAIT;
                ST_MEAN_WAIT: if(div_done) begin
                    round_kind<=2'd0;state<=ST_DIV_ROUND_CMP;
                end
                ST_VAR_INIT: begin var_acc<=0;var_frame<=0;state<=ST_VAR_READ;end
                // BRAM read completes at the ST_VAR_READ clock edge.
                ST_VAR_READ: state<=ST_VAR_DIFF;
                // Pipeline 1: mean subtraction after BRAM read.
                ST_VAR_DIFF: begin diff_q<=diff;state<=ST_VAR_SQ;end
                // Pipeline 2: square the registered signed deviation.
                ST_VAR_SQ: begin diff_sq_q<=diff_sq;state<=ST_VAR_ACC;end
                // Pipeline 3: accumulate the registered unsigned square.
                ST_VAR_ACC: begin
                    var_acc<=var_acc+{{14{1'b0}},diff_sq_q};
                    if(var_frame==frame_count-1'b1) state<=ST_VAR_DIV_START;
                    else begin var_frame<=var_frame+1'b1;state<=ST_VAR_READ;end
                end
                ST_VAR_DIV_START: state<=ST_VAR_DIV_WAIT;
                ST_VAR_DIV_WAIT: if(div_done) begin
                    round_kind<=2'd1;state<=ST_DIV_ROUND_CMP;
                end
                ST_SQRT_START: state<=ST_SQRT_WAIT;
                ST_SQRT_WAIT: if(sqrt_done) begin
                    sigmas[stat_coeff] <= (sqrt_root<40'd65536)? 32'd65536 : sqrt_root[31:0];
                    if(stat_coeff==15) begin
                        out_frame<=0;out_coeff<=0;
                        interp_base<=0;interp_frac<=0;
                        step_quot<=0;step_rem<=frame_count-9'd1;
                        state<=ST_OUT_STEP_DIV;
                    end else begin stat_coeff<=stat_coeff+1'b1;state<=ST_VAR_INIT;end
                end
                // At most (MAX_FRAMES-1)/47 subtracts (6 at 320). This is
                // performed once for each utterance, not per FFT frame.
                ST_OUT_STEP_DIV: begin
                    if(step_rem>=9'd47) begin
                        step_rem<=step_rem-9'd47;
                        step_quot<=step_quot+1'b1;
                    end else state<=ST_OUT_PREP;
                end
                ST_OUT_PREP: state<=ST_OUT_READ_A;
                ST_OUT_READ_A: state<=ST_OUT_READ_B;
                ST_OUT_READ_B: begin a_q<=mem_q;state<=ST_OUT_BUILD;end
                ST_OUT_BUILD: begin b_q<=mem_q;state<=ST_OUT_NUM;end
                // Pipeline stage 1: two independent signed 32x7 products.
                ST_OUT_NUM: begin
                    interp_prod_a_q<=interp_prod_a_now;
                    interp_prod_b_q<=interp_prod_b_now;
                    state<=ST_OUT_ADD;
                end
                // Pipeline stage 2: add the weighted products.
                ST_OUT_ADD: begin
                    interp_add_q<=interp_prod_a_q+interp_prod_b_q;
                    state<=ST_OUT_CENTER;
                end
                // Pipeline stage 3: subtract the utterance mean correction.
                ST_OUT_CENTER: begin
                    interp_center_q<=interp_add_q-interp_mean_term;
                    state<=ST_OUT_SCALE;
                end
                // Pipeline stage 4: apply fixed x30 scale and set denominator.
                ST_OUT_SCALE: begin
                    out_numer<=scaled_numer;
                    out_denom<=sigmas[out_coeff]*64'd47;
                    state<=ST_OUT_DIV_START;
                end
                ST_OUT_DIV_START: state<=ST_OUT_DIV_WAIT;
                ST_OUT_DIV_WAIT: if(div_done) begin
                    round_kind<=2'd2;state<=ST_DIV_ROUND_CMP;
                end
                // Divider outputs remain stable after done until next start.
                ST_DIV_ROUND_CMP: begin
                    round_up_q<=round_inc_now;
                    state<=ST_DIV_ROUND_ADD;
                end
                ST_DIV_ROUND_ADD: begin
                    div_rounded_q<=div_quot+{{79{1'b0}},round_up_q};
                    state<=ST_DIV_ROUND_FINISH;
                end
                ST_DIV_ROUND_FINISH: begin
                    case(round_kind)
                      2'd0: begin
                        means[stat_coeff]<=mean_negative ?
                            -$signed(div_rounded_q[31:0]) : $signed(div_rounded_q[31:0]);
                        if(stat_coeff==15) begin
                            stat_coeff<=0;state<=ST_VAR_INIT;
                        end else begin
                            stat_coeff<=stat_coeff+1'b1;state<=ST_MEAN_START;
                        end
                      end
                      2'd1: begin
                        variance_q34<=div_rounded_q;
                        state<=ST_SQRT_START;
                      end
                      default: state<=ST_OUT_EMIT;
                    endcase
                end
                ST_OUT_EMIT: begin
                    feat_valid<=1;
                    feat_frame_idx<=out_frame;
                    feat_coeff_idx<=out_coeff;
                    feat_start<=(out_coeff==0);
                    feat_end<=(out_frame==47 && out_coeff==15);
                    if(abs_feat_rounded>80'd126)
                        feat_int8 <= out_numer<0 ? -8'sd126 : 8'sd126;
                    else if(out_numer<0)
                        feat_int8<=-$signed(abs_feat_rounded[7:0]);
                    else feat_int8<=$signed(abs_feat_rounded[7:0]);
                    if(out_coeff==15) begin
                        out_coeff<=0;
                        if(out_frame==47) begin done<=1;state<=ST_CLEAR;end
                        else begin
                            out_frame<=out_frame+1'b1;
                            interp_base<=interp_base+step_quot+frac_carry;
                            interp_frac<=frac_carry ?
                                (frac_add-7'd47) : frac_add[5:0];
                            state<=ST_OUT_PREP;
                        end
                    end else begin out_coeff<=out_coeff+1'b1;state<=ST_OUT_READ_A;end
                end
                ST_CLEAR: begin
                    frame_count<=0;expect_coeff<=0;
                    for(i=0;i<16;i=i+1) sum[i]<=0;
                    state<=ST_CAPTURE;
                end
                default: state<=ST_CLEAR;
            endcase
        end
    end
endmodule
