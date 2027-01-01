`timescale 1ns / 1ps

module tb_uart_diagnostic;

    localparam integer CLK_PERIOD_NS = 10;
    localparam integer BIT_PERIOD_NS = 500;
    localparam integer TEST_BYTES    = 1024;

    reg clk100 = 1'b0;
    wire uart_tx;

    always #(CLK_PERIOD_NS / 2)
        clk100 = ~clk100;

    uart_diagnostic_top dut (
        .clk100  (clk100),
        .uart_tx (uart_tx)
    );

    reg [7:0] received;
    reg [7:0] expected;

    integer frame;
    integer bit_index;

    realtime first_start;
    realtime last_start;
    realtime previous_start;
    realtime frame_interval;
    realtime measured_rate;

    initial begin

        $display("========================================");
        $display("UART diagnostic simulation");
        $display("Baud rate: 2000000");
        $display("Expected bit period: 500 ns");
        $display("Frames: %0d", TEST_BYTES);
        $display("========================================");

        // Allow startup reset to initialize the UART.
        #100;

        if (uart_tx !== 1'b1)
            $fatal(1, "UART is not idle-high during reset.");

        for (frame = 0; frame < TEST_BYTES;
             frame = frame + 1) begin

            // Detect the actual UART start bit.
            @(negedge uart_tx);

            last_start = $realtime;

            if (frame == 0) begin
                first_start = last_start;
            end else begin
                frame_interval =
                    last_start - previous_start;

                // Allow a small inter-frame idle gap.
                if (frame_interval < 5000.0 ||
                    frame_interval > 5100.0)
                    $fatal(1,
                        "Unexpected frame interval: %0.2f ns",
                        frame_interval);
            end

            previous_start = last_start;

            // Sample the centre of the start bit.
            #(BIT_PERIOD_NS / 2);

            if (uart_tx !== 1'b0)
                $fatal(1,
                    "Invalid start bit at frame %0d", frame);

            // Decode eight data bits, LSB first.
            for (bit_index = 0; bit_index < 8;
                 bit_index = bit_index + 1) begin

                #(BIT_PERIOD_NS);

                received[bit_index] = uart_tx;
            end

            // Sample the centre of the stop bit.
            #(BIT_PERIOD_NS);

            if (uart_tx !== 1'b1)
                $fatal(1,
                    "Invalid stop bit at frame %0d", frame);

            expected = frame % 256;

            if (received !== expected)
                $fatal(1,
                    "Frame %0d: expected %02h, received %02h",
                    frame, expected, received);

            if ((frame + 1) % 256 == 0)
                $display(
                    "PASS: %0d consecutive frames",
                    frame + 1
                );
        end

        measured_rate =
            (TEST_BYTES - 1) * 1.0e9 /
            (last_start - first_start);

        $display("");
        $display("========== SIMULATION RESULTS ==========");
        $display("Frames verified: %0d", TEST_BYTES);
        $display("Data errors: 0");
        $display("Start/stop errors: 0");
        $display("Throughput: %0.2f bytes/s", measured_rate);

        if (measured_rate < 190000.0)
            $fatal(1, "Insufficient simulated throughput.");

        $display("PASS: UART diagnostic simulation");
        $finish;
    end

    // Watchdog: detect stalled or missing transmissions.
    initial begin
        #10000000;
        $fatal(1, "Simulation watchdog timeout.");
    end

endmodule
