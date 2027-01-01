module pcm_fifo(input wire clk, rst_n, valid, pop,
 input wire signed [23:0] sample,
 output wire [87:0] head, output reg [10:0] count,
 output reg [31:0] dropped);
 reg [87:0] mem [0:1023];
 reg [9:0] wr, rd;
 reg [63:0] index;
 wire take = pop && count != 0;
 wire put = valid && (count != 1024 || take);
 assign head = mem[rd];
 always @(posedge clk) begin
  if (!rst_n) begin wr<=0; rd<=0; count<=0; index<=0; dropped<=0; end
  else begin
   if (valid) begin
    index<=index+1;
    if (!put && dropped != 32'hffffffff) dropped<=dropped+1;
   end
   if (put) begin mem[wr]<={index,sample}; wr<=wr+1'b1; end
   if (take) rd<=rd+1'b1;
   case ({put,take})
    2'b10: count<=count+1'b1;
    2'b01: count<=count-1'b1;
    default: count<=count;
   endcase
  end
 end
endmodule
