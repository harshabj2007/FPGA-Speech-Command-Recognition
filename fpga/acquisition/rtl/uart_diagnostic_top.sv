`timescale 1ns / 1ps

module uart_diagnostic_top (
    input  wire clk100,
    output wire uart_tx
);

    // Startup reset: 1024 clock cycles.
    reg [10:0] startup_count = 11'd0;

    always @(posedge clk100) begin
        if (!startup_count[10])
            startup_count <= startup_count + 1'b1;
    end

    wire rst_n = startup_count[10];

    reg [7:0] tx_data;
    reg       tx_send;

    wire tx_busy;
    wire tx_done;

    localparam IDLE = 2'd0;
    localparam WAIT_DONE = 2'd1;

    reg [1:0] state;

    always @(posedge clk100) begin
        if (!rst_n) begin
            tx_data <= 8'd0;
            tx_send <= 1'b0;
            state   <= IDLE;
        end else begin
            tx_send <= 1'b0;

            case (state)
                IDLE: begin
                    if (!tx_busy) begin
                        tx_send <= 1'b1;
                        state   <= WAIT_DONE;
                    end
                end

                WAIT_DONE: begin
                    if (tx_done) begin
                        tx_data <= tx_data + 1'b1;
                        state   <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

    // Reuse the original, unmodified UART transmitter.
    uart_tx_8n1 #(
        .CLKS_PER_BIT(50)
    ) u_uart (
        .clk   (clk100),
        .rst_n (rst_n),
        .send  (tx_send),
        .data  (tx_data),
        .tx    (uart_tx),
        .busy  (tx_busy),
        .done  (tx_done)
    );

endmodule
