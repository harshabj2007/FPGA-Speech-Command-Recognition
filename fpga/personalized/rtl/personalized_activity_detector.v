`timescale 1ns/1ps
// Isolated corrected detector, 64 calibration frames for frozen personal frontend.
// Derived from original pipelined detector; original source retained.
module personalized_activity_detector (
    input  wire        clk100,
    input  wire        rst,
    input  wire        feature_valid,
    input  wire [24:0] frame_mad,

    output reg         vad_active        = 1'b0,
    output reg         activity_start    = 1'b0,
    output reg         activity_end      = 1'b0,
    output reg         feature_processed = 1'b0,
    output reg [1:0]   state_code        = 2'd0,
    output reg [24:0]  energy            = 25'd0,
    output reg [24:0]  noise             = 25'd1,
    output wire [26:0] threshold_on,
    output wire [26:0] threshold_off,
    output reg [15:0]  onset_count       = 16'd0,
    output reg [15:0]  release_count     = 16'd0
);
    localparam [1:0] CALIBRATING = 2'd0;
    localparam [1:0] IDLE        = 2'd1;
    localparam [1:0] ACTIVE      = 2'd2;
    localparam [24:0] MIN_NOISE  = 25'd1;

    localparam [2:0] WAIT_INPUT  = 3'd0;
    localparam [2:0] ENERGY_SUB  = 3'd1;
    localparam [2:0] ENERGY_ADD  = 3'd2;
    localparam [2:0] NOISE_SUB   = 3'd3;
    localparam [2:0] NOISE_ADD   = 3'd4;
    localparam [2:0] COMMIT      = 3'd5;

    reg [2:0] phase = WAIT_INPUT;
    reg [24:0] accepted_mad = 25'd0;
    reg signed [25:0] energy_step_q = 26'sd0;
    reg [24:0] energy_next_q = 25'd0;
    reg signed [25:0] noise_step_q = 26'sd0;
    reg [24:0] noise_next_q = MIN_NOISE;
    reg [26:0] on_threshold_q = 27'd300;
    reg [26:0] off_threshold_q = 27'd150;
    reg above_on_q = 1'b0;
    reg below_off_q = 1'b0;
    reg [31:0] calibration_sum_next_q = 32'd0;

    reg [31:0] cal_sum = 32'd0;
    reg [7:0] cal_count = 8'd0;
    reg energy_seeded = 1'b0;

    // Public thresholds are computed from CURRENT committed noise, just like
    // the original RTL. The internal decisions use the captured pre-update
    // thresholds (on_threshold_q/off_threshold_q).
    wire [26:0] on_scaled = {2'b0, noise} << 1;
    wire [26:0] off_scaled = {2'b0, noise} + ({2'b0, noise} >> 2);
    assign threshold_on  = (on_scaled  < 27'd300) ? 27'd300 : on_scaled;
    assign threshold_off = (off_scaled < 27'd150) ? 27'd150 : off_scaled;

    // Stage 1: signed subtraction; arithmetic shift MUST round negative
    // deltas toward -infinity as Python's integer >> does.
    wire signed [25:0] energy_difference =
        $signed({1'b0, accepted_mad}) - $signed({1'b0, energy});

    // Stage 2: addition and zero clamp. Use 27 signed bits to prevent
    // accidental unsigned coercion or overflow on negative increments.
    wire signed [26:0] energy_sum =
        $signed({2'b00, energy}) + $signed({energy_step_q[25], energy_step_q});
    wire [24:0] energy_calculated =
        !energy_seeded ? accepted_mad :
        ((energy_sum < 0) ? 25'd0 : energy_sum[24:0]);

    // Stage 3: next noise difference is based on NEW energy, but the
    // PREVIOUS COMMITTED noise. This is essential for Python V2 agreement.
    wire signed [25:0] noise_difference =
        $signed({1'b0, energy_next_q}) - $signed({1'b0, noise});

    // Stage 4: only one noise accumulator (and a parallel independent
    // threshold comparison) lives in this cycle.
    wire signed [26:0] noise_sum =
        $signed({2'b00, noise}) + $signed({noise_step_q[25], noise_step_q});
    wire [24:0] noise_calculated =
        (noise_sum < $signed({2'b00, MIN_NOISE})) ? MIN_NOISE : noise_sum[24:0];

    wire [24:0] cal_mean = calibration_sum_next_q[30:6];
    wire [24:0] initialized_noise = (cal_mean < MIN_NOISE) ? MIN_NOISE : cal_mean;

    always @(posedge clk100) begin
        if (rst) begin
            phase                    <= WAIT_INPUT;
            accepted_mad             <= 25'd0;
            energy_step_q            <= 26'sd0;
            energy_next_q            <= 25'd0;
            noise_step_q             <= 26'sd0;
            noise_next_q             <= MIN_NOISE;
            on_threshold_q           <= 27'd300;
            off_threshold_q          <= 27'd150;
            above_on_q               <= 1'b0;
            below_off_q              <= 1'b0;
            calibration_sum_next_q   <= 32'd0;
            cal_sum                  <= 32'd0;
            cal_count                <= 8'd0;
            energy_seeded            <= 1'b0;
            vad_active               <= 1'b0;
            activity_start           <= 1'b0;
            activity_end             <= 1'b0;
            feature_processed        <= 1'b0;
            state_code               <= CALIBRATING;
            energy                   <= 25'd0;
            noise                    <= MIN_NOISE;
            onset_count              <= 16'd0;
            release_count            <= 16'd0;
        end else begin
            activity_start    <= 1'b0;
            activity_end      <= 1'b0;
            feature_processed <= 1'b0;

            case (phase)
                WAIT_INPUT: if (feature_valid) begin
                    accepted_mad <= frame_mad;
                    phase        <= ENERGY_SUB;
                end

                ENERGY_SUB: begin
                    energy_step_q          <= energy_difference[25] ? (energy_difference >>> 1) : (energy_difference >>> 2);
                    calibration_sum_next_q <= cal_sum + {7'd0, accepted_mad};
                    phase                  <= ENERGY_ADD;
                end

                ENERGY_ADD: begin
                    energy_next_q <= energy_calculated;
                    phase         <= NOISE_SUB;
                end

                NOISE_SUB: begin
                    noise_step_q    <= noise_difference >>> 7;
                    on_threshold_q  <= threshold_on;
                    off_threshold_q <= threshold_off;
                    phase           <= NOISE_ADD;
                end

                NOISE_ADD: begin
                    noise_next_q <= noise_calculated;
                    above_on_q   <= ({2'b00, energy_next_q} >= on_threshold_q) && ({2'b00, accepted_mad} >= on_threshold_q);
                    below_off_q  <= ({2'b00, energy_next_q} < off_threshold_q);
                    phase        <= COMMIT;
                end

                COMMIT: begin
                    phase             <= WAIT_INPUT;
                    feature_processed <= 1'b1;
                    energy            <= energy_next_q;
                    energy_seeded     <= 1'b1;
                    case (state_code)
                        CALIBRATING: begin
                            cal_sum   <= calibration_sum_next_q;
                            cal_count <= cal_count + 8'd1;
                            if (cal_count == 8'd63) begin
                                noise      <= initialized_noise;
                                state_code <= IDLE;
                            end
                        end
                        IDLE: begin
                            if (above_on_q) begin
                                onset_count <= onset_count + 16'd1;
                                if (onset_count == 16'd4) begin
                                    activity_start <= 1'b1;
                                    vad_active     <= 1'b1;
                                    state_code     <= ACTIVE;
                                    onset_count    <= 16'd0;
                                    release_count  <= 16'd0;
                                end
                                // Freeze noise throughout onset confirmation.
                            end else begin
                                onset_count <= 16'd0;
                                noise       <= noise_next_q;
                            end
                        end
                        ACTIVE: begin
                            if (below_off_q) begin
                                release_count <= release_count + 16'd1;
                                if (release_count == 16'd24) begin
                                    activity_end  <= 1'b1;
                                    vad_active    <= 1'b0;
                                    state_code    <= IDLE;
                                    release_count <= 16'd0;
                                end
                            end else begin
                                release_count <= 16'd0;
                            end
                            // Freeze noise throughout ACTIVE and hangover.
                        end
                        default: begin
                            state_code    <= CALIBRATING;
                            vad_active    <= 1'b0;
                            onset_count   <= 16'd0;
                            release_count <= 16'd0;
                            noise         <= MIN_NOISE;
                            energy        <= 25'd0;
                            energy_seeded <= 1'b0;
                            cal_sum       <= 32'd0;
                            cal_count     <= 8'd0;
                        end
                    endcase
                end

                default: phase <= WAIT_INPUT;
            endcase
        end
    end
endmodule
