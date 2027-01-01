`timescale 1ns / 1ps
// Stage 4C-3 BRAM inference repair: drop-in replacement for the previously
// verified Stage 4C-1 pcm_history_ring. Its public ports and cycle-level
// read protocol are intentionally unchanged.
//
// Audio: signed 24-bit PCM -> signed 16-bit PCM, truncating low eight bits.
// Ring: 2**ADDR_BITS words, write sequence counts next sample index.
//
// CRITICAL INFERENCE RULE:
//   The physical RAM write and synchronous RAM read are coded in simple,
//   independent clocked processes, with NO RAM array reset and NO complex
//   validity/bypass tests inside the RAM read process. The bypass/age guards
//   act on registered metadata *outside* the memory inference template.
//
// Read transaction at a rising edge:
//   (a) read_req=1, matching the sample being written on this same edge:
//       return that sample (bypass), read_valid=1;
//   (b) read_req=1, old sample is resident and not overwritten this edge:
//       return the synchronous RAM read, read_valid=1;
//   (c) read_req=1, sample not resident: read_miss=1;
//   (d) read_req=0: read_valid=read_miss=0.
// Valid response and PCM are available immediately after the request edge and
// are sampled on the next rising edge by the unchanged Stage 4C-2 streamer.
// Read data is 0 if read_valid=0 (including reset).
module pcm_history_ring #(
    parameter integer ADDR_BITS = 15
) (
    input  wire                 clk100,
    input  wire                 rst,
    input  wire                 sample_valid,
    input  wire signed [23:0]   pcm_in,
    output reg  [31:0]          write_sequence = 32'd0,
    output reg  [ADDR_BITS:0]   fill_count = {(ADDR_BITS+1){1'b0}},
    output wire [ADDR_BITS-1:0] next_write_address,
    input  wire                 read_req,
    input  wire [31:0]          read_sequence,
    output wire signed [15:0]   read_pcm,
    output reg                  read_valid = 1'b0,
    output reg                  read_miss = 1'b0
);
    localparam [31:0] DEPTH32 = 32'd1 << ADDR_BITS;
    wire signed [15:0] pcm16 = pcm_in[23:8];

    // ---------------------- physical BRAM port ----------------------------
    // At ADDR_BITS=15, a 32768x16 true dual-port (one write/one read) memory.
    // The ram_style attribute is a hint; the independent synchronous read
    // process below provides the important structural inference pattern.
    (* ram_style = "block" *) reg signed [15:0] mem [0:(1<<ADDR_BITS)-1];
    reg signed [15:0] ram_read_data;

    always @(posedge clk100) begin
        if (sample_valid && !rst)
            mem[write_sequence[ADDR_BITS-1:0]] <= pcm16;
    end

    always @(posedge clk100) begin
        if (read_req && !rst)
            ram_read_data <= mem[read_sequence[ADDR_BITS-1:0]];
    end

    // ---------------------- metadata / bypass ----------------------------
    wire [31:0] age = write_sequence - read_sequence;
    wire [31:0] fill_extended = {{(31-ADDR_BITS){1'b0}}, fill_count};
    wire same_cycle_write = sample_valid && (age == 32'd0);
    wire old_sample_present = (age != 32'd0) &&
                              (age <= fill_extended) &&
                              !(sample_valid && (age == DEPTH32));

    reg                 bypass_select = 1'b0;
    reg signed [15:0]   bypass_data = 16'sd0;

    assign next_write_address = write_sequence[ADDR_BITS-1:0];
    assign read_pcm = !read_valid ? 16'sd0 :
                      (bypass_select ? bypass_data : ram_read_data);

    always @(posedge clk100) begin
        if (rst) begin
            write_sequence <= 32'd0;
            fill_count <= {(ADDR_BITS+1){1'b0}};
            read_valid <= 1'b0;
            read_miss <= 1'b0;
            bypass_select <= 1'b0;
            bypass_data <= 16'sd0;
        end else begin
            read_valid <= 1'b0;
            read_miss <= 1'b0;
            if (sample_valid) begin
                write_sequence <= write_sequence + 32'd1;
                if (fill_count != (1 << ADDR_BITS))
                    fill_count <= fill_count + {{ADDR_BITS{1'b0}}, 1'b1};
            end
            if (read_req) begin
                if (same_cycle_write) begin
                    bypass_select <= 1'b1;
                    bypass_data <= pcm16;
                    read_valid <= 1'b1;
                end else if (old_sample_present) begin
                    bypass_select <= 1'b0;
                    read_valid <= 1'b1;
                end else begin
                    bypass_select <= 1'b0;
                    read_miss <= 1'b1;
                end
            end
        end
    end
endmodule
