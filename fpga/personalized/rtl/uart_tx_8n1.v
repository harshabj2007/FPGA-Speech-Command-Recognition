`timescale 1ns / 1ps
// UART 8N1 TX, one-cycle send pulse when !busy. data must be valid at send.
// done pulses for one clk after the stop bit has fully elapsed.
module uart_tx_8n1 #(
    parameter integer CLKS_PER_BIT = 868
)(
    input wire clk,
    input wire rst_n,
    input wire send,
    input wire [7:0] data,
    output reg tx,
    output reg busy,
    output reg done
);
    reg [9:0] frame;
    reg [3:0] bit_index;
    reg [15:0] bit_count;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx <= 1'b1;
            busy <= 1'b0;
            done <= 1'b0;
            frame <= 10'h3ff;
            bit_index <= 4'd0;
            bit_count <= 16'd0;
        end else begin
            done <= 1'b0;
            if (!busy) begin
                if (send) begin
                    frame <= {1'b1, data, 1'b0}; // stop, data7..data0, start
                    tx <= 1'b0;
                    bit_index <= 4'd0;
                    bit_count <= 16'd0;
                    busy <= 1'b1;
                end
            end else if (bit_count == CLKS_PER_BIT-1) begin
                bit_count <= 16'd0;
                if (bit_index == 4'd9) begin
                    tx <= 1'b1;
                    busy <= 1'b0;
                    done <= 1'b1;
                end else begin
                    bit_index <= bit_index + 4'd1;
                    tx <= frame[bit_index+4'd1];
                end
            end else begin
                bit_count <= bit_count + 16'd1;
            end
        end
    end
endmodule
