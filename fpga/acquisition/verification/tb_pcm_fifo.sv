`timescale 1ns/1ps

module tb_pcm_fifo;

    reg clk = 0;
    always #5 clk = ~clk;

    reg rst_n = 0;
    reg valid = 0;
    reg pop = 0;
    reg signed [23:0] sample = 0;

    wire [87:0] head;
    wire [10:0] count;
    wire [31:0] dropped;

    pcm_fifo dut (
        .clk(clk),
        .rst_n(rst_n),
        .valid(valid),
        .pop(pop),
        .sample(sample),
        .head(head),
        .count(count),
        .dropped(dropped)
    );

    task automatic cycle(
        input reg wr,
        input reg rd,
        input integer value
    );
        begin
            @(negedge clk);
            valid = wr;
            pop = rd;
            sample = value;

            @(posedge clk);
            #1;
        end
    endtask

    task automatic check_head(input integer index);
        begin
            if (head[87:24] !== 64'(index))
                $fatal(1, "Index mismatch: expected %0d", index);

            if ($signed(head[23:0]) !== 24'(index))
                $fatal(1, "Sample mismatch: expected %0d", index);
        end
    endtask

    integer i;

    initial begin
        repeat (5) @(negedge clk);
        rst_n = 1;

        cycle(0, 1, 0);

        if (count != 0)
            $fatal(1, "Empty FIFO underflow");

        $display("PASS: Empty FIFO protection");

        for (i = 0; i < 1024; i = i + 1)
            cycle(1, 0, i);

        if (count != 1024 || dropped != 0)
            $fatal(1, "Incorrect full FIFO state");

        check_head(0);

        $display("PASS: Full 1024-sample capacity");

        cycle(1, 1, 1024);

        if (count != 1024 || dropped != 0)
            $fatal(1, "Simultaneous read/write failed");

        check_head(1);

        $display("PASS: Simultaneous read/write at full capacity");

        cycle(1, 0, 1025);

        if (count != 1024 || dropped != 1)
            $fatal(1, "Overflow detection failed");

        $display("PASS: Overflow detected");

        cycle(0, 1, 0);
        cycle(1, 0, 1026);

        for (i = 2; i <= 1024; i = i + 1) begin
            check_head(i);
            cycle(0, 1, 0);
        end

        // Index 1025 was dropped and must not be reused.
        check_head(1026);
        cycle(0, 1, 0);

        if (count != 0 || dropped != 1)
            $fatal(1, "Incorrect final FIFO state");

        $display("PASS: Pointer wraparound and sample ordering");
        $display("PASS: Absolute sample-index gap preserved");
        $display("PASS: PCM FIFO stress qualification");

        $finish;
    end

    initial begin
        #1000000;
        $fatal(1, "Watchdog timeout");
    end

endmodule
