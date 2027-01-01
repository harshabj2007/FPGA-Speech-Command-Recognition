`timescale 1ns/1ps
// Stage 7B prototype: exact nominal rate 100MHz/2048 -> 16kHz (1024/3125).
// Reuses one 24x16 signed MAC, 128x24 sample ring, 128-phase x64 Q16 ROM.
// The ROM is an APPROXIMATION of scipy.signal.resample_poly, not bit-exact.
//
// Contract:
// - sample_valid is a single-cycle pulse when a signed 24-bit PCM sample arrives.
// - input samples correspond to nominally one per 2048 cycles; no handshake.
// - output pulse occurs when enough FUTURE samples are available to implement
//   a centered 62-tap anti-alias FIR. Startup latency ~31 input samples.
// - stream must keep supplying samples (can supply zero tail) to flush ending.
// - y[m] approximates x at time m*3125/1024 input-sample intervals.
// - one output uses ~126 processing clocks; input never needs to stall.
// - does not include VAD, reset-per-utterance, or subsequent feature stages.
module rational_resampler_q16 #(
    parameter BANK0_FILE = "rom/resample_coeffs_q16_bank0.mem",
    parameter BANK1_FILE = "rom/resample_coeffs_q16_bank1.mem",
    parameter BANK2_FILE = "rom/resample_coeffs_q16_bank2.mem",
    parameter BANK3_FILE = "rom/resample_coeffs_q16_bank3.mem"
)(
    input  wire                clk,
    input  wire                rst_n,
    input  wire                sample_valid,
    input  wire signed [23:0]  sample_in,
    output reg                 output_valid,
    output reg signed [23:0]   sample_out
);
    localparam ST_WAIT = 2'd0;
    localparam ST_READ = 2'd1;
    localparam ST_MAC  = 2'd2;
    localparam ST_OUT  = 2'd3;

    // 128 samples cover the centered [-30,31] FIR support comfortably.
    reg signed [23:0] pcm_ring [0:127];
    reg [39:0] sample_count;
    always @(posedge clk) begin
        if (sample_valid)
            pcm_ring[sample_count[6:0]] <= sample_in;
    end

    reg [1:0]  state;
    reg [5:0]  tap_idx;
    reg [47:0] time_units; // m*3125 in units of 1/1024 input samples
    reg signed [47:0] accumulator;
    reg signed [23:0] pcm_read_q;


    wire [39:0] base_index = {2'b00, time_units[47:10]};
    wire [12:0] coeff_addr = {time_units[9:3], tap_idx};

    // 128 phases * 64 entries = 8192 words. Split into four 2048x16
    // read-only memories so Vivado can map each to a RAMB36 instead of
    // implementing a large combinational 8192-to-1 LUT lookup.
    wire signed [15:0] coef_from_banks;
    resample_coeff_rom_banked #(
        .BANK0_FILE(BANK0_FILE), .BANK1_FILE(BANK1_FILE),
        .BANK2_FILE(BANK2_FILE), .BANK3_FILE(BANK3_FILE)
    ) coeff_store (
        .clk(clk), .en(state == ST_READ), .addr(coeff_addr),
        .data(coef_from_banks)
    );


    wire signed [41:0] sample_index =
        $signed({2'b00, base_index}) + $signed({36'b0, tap_idx}) - 42'sd30;
    wire read_valid = (sample_index >= 0) &&
                      (sample_index < $signed({2'b00, sample_count}));
    wire signed [39:0] product = pcm_read_q * coef_from_banks;
    wire signed [47:0] product_extended = {{8{product[39]}},product};

    // Identical rounding policy to tools/resampler_reference.py.
    // Rounding is nearest, half-away-from-zero, with signed PCM24 saturation.
    wire signed [47:0] abs_accumulator = accumulator[47] ? -accumulator : accumulator;
    wire [47:0] rounded_magnitude = ($unsigned(abs_accumulator) + 48'd32768) >> 16;
    wire signed [47:0] rounded_signed = accumulator[47] ?
                                       -$signed(rounded_magnitude) :
                                       $signed(rounded_magnitude);

    always @(posedge clk) begin
        if (state == ST_READ) begin
            if (read_valid)
                pcm_read_q <= pcm_ring[sample_index[6:0]];
            else
                pcm_read_q <= 24'sd0;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sample_count <= 40'd0;
            time_units   <= 48'd0;
            state        <= ST_WAIT;
            tap_idx      <= 6'd0;
            accumulator  <= 48'sd0;
            sample_out   <= 24'sd0;
            output_valid <= 1'b0;
        end else begin
            output_valid <= 1'b0;
            if (sample_valid)
                sample_count <= sample_count + 40'd1;
            case (state)
                ST_WAIT: begin
                    // Need samples through base+31, with earlier samples
                    // naturally treated as zeros near stream startup.
                    if (sample_count >= base_index + 40'd32) begin
                        tap_idx     <= 6'd0;
                        accumulator <= 48'sd0;
                        state       <= ST_READ;
                    end
                end
                ST_READ: begin
                    state <= ST_MAC; // sync ring and coeff ROM output ready next cycle
                end
                ST_MAC: begin
                    accumulator <= accumulator + product_extended;
                    if (tap_idx == 6'd61)
                        state <= ST_OUT;
                    else begin
                        tap_idx <= tap_idx + 6'd1;
                        state   <= ST_READ;
                    end
                end
                ST_OUT: begin
                    if (rounded_signed > 48'sd8388607)
                        sample_out <= 24'sh7FFFFF;
                    else if (rounded_signed < -48'sd8388608)
                        sample_out <= 24'sh800000;
                    else
                        sample_out <= rounded_signed[23:0];
                    output_valid <= 1'b1;
                    time_units <= time_units + 48'd3125;
                    state <= ST_WAIT;
                end
                default: state <= ST_WAIT;
            endcase
        end
    end
endmodule

// Four independent single-port synchronous ROM banks.
// On an ST_READ edge, exactly one bank updates its registered output
// and bank_sel_q selects that registered output during the next ST_MAC.
// No behavioral latency is added to the original two-state read/MAC loop.
(* keep_hierarchy = "yes" *) module resample_coeff_rom_banked #(
    parameter BANK0_FILE = "rom/resample_coeffs_q16_bank0.mem",
    parameter BANK1_FILE = "rom/resample_coeffs_q16_bank1.mem",
    parameter BANK2_FILE = "rom/resample_coeffs_q16_bank2.mem",
    parameter BANK3_FILE = "rom/resample_coeffs_q16_bank3.mem"
)(
    input wire clk,
    input wire en,
    input wire [12:0] addr,
    output wire signed [15:0] data
);
    (* rom_style = "block" *) reg signed [15:0] bank0 [0:2047];
    (* rom_style = "block" *) reg signed [15:0] bank1 [0:2047];
    (* rom_style = "block" *) reg signed [15:0] bank2 [0:2047];
    (* rom_style = "block" *) reg signed [15:0] bank3 [0:2047];
    initial begin
        $readmemh(BANK0_FILE, bank0);
        $readmemh(BANK1_FILE, bank1);
        $readmemh(BANK2_FILE, bank2);
        $readmemh(BANK3_FILE, bank3);
    end
    reg signed [15:0] bank0_q, bank1_q, bank2_q, bank3_q;
    reg [1:0] bank_sel_q;
    always @(posedge clk) begin
        if (en) begin
            bank_sel_q <= addr[12:11];
            case (addr[12:11])
                2'd0: bank0_q <= bank0[addr[10:0]];
                2'd1: bank1_q <= bank1[addr[10:0]];
                2'd2: bank2_q <= bank2[addr[10:0]];
                2'd3: bank3_q <= bank3[addr[10:0]];
            endcase
        end
    end
    assign data = bank_sel_q == 2'd0 ? bank0_q :
                  bank_sel_q == 2'd1 ? bank1_q :
                  bank_sel_q == 2'd2 ? bank2_q : bank3_q;
endmodule
