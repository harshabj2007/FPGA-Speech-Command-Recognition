`timescale 1ns / 1ps

// Interface-preserving extraction of the previously verified INMP441
// receiver: the CLOCKS and 24-bit BIT-CAPTURE TIMING are unchanged.
// This is a core module with two additional OUTPUT PORTS for DSP integration.
// It does not instantiate an ILA; this lets you simulate the new DSP chain
// independently and add ILA IP only when you intentionally reconfigure probes.
module i2s_mic_receiver_core (
    input  wire                clk100,
    input  wire                mic_sd,
    output wire                mic_sck,
    output wire                mic_ws,
    output wire                led,
    output reg signed [23:0]  audio_sample = 24'sd0,
    output reg                 sample_valid = 1'b0
);
    reg [10:0] phase = 11'd0;
    reg ws_q = 1'b0;
    reg [25:0] heartbeat = 26'd0;

    always @(posedge clk100) begin
        phase     <= phase + 11'd1;
        heartbeat <= heartbeat + 26'd1;
        if (phase[9:0] == 10'd3)
            ws_q <= phase[10];
    end
    assign mic_sck = phase[4];
    assign mic_ws  = ws_q;
    assign led     = heartbeat[25];

    reg [23:0] shift_reg = 24'd0;
    always @(posedge clk100) begin
        sample_valid <= 1'b0;
        if ((phase[4:0] == 5'd17) && (phase[10] == 1'b0)) begin
            if ((phase[9:5] >= 5'd1) && (phase[9:5] <= 5'd24)) begin
                shift_reg <= {shift_reg[22:0], mic_sd};
                if (phase[9:5] == 5'd24) begin
                    audio_sample <= {shift_reg[22:0], mic_sd};
                    sample_valid <= 1'b1;
                end
            end
        end
    end
endmodule
