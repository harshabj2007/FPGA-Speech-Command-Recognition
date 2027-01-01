module pcm_acquisition_top(input wire clk100,mic_sd,output wire mic_sck,mic_ws,uart_tx,output wire [3:0] led);
 reg [10:0] startup=0;
 always @(posedge clk100) if(!startup[10]) startup<=startup+1'b1;
 wire rst_n=startup[10];
 wire signed [23:0] sample;
 wire valid,pop,send,busy,done;
 wire [87:0] head;
 wire [10:0] count;
 wire [31:0] dropped;
 wire [7:0] data;
 wire heartbeat;
 i2s_mic_receiver_core mic(.clk100(clk100),.mic_sd(mic_sd),.mic_sck(mic_sck),.mic_ws(mic_ws),.led(heartbeat),.audio_sample(sample),.sample_valid(valid));
 pcm_fifo fifo(.clk(clk100),.rst_n(rst_n),.valid(valid),.pop(pop),.sample(sample),.head(head),.count(count),.dropped(dropped));
 pcm_packet_encoder encoder(.clk(clk100),.rst_n(rst_n),.head(head),.count(count),.dropped(dropped),.pop(pop),.send(send),.data(data),.busy(busy),.done(done));
 uart_tx_8n1 #(.CLKS_PER_BIT(50)) uart(.clk(clk100),.rst_n(rst_n),.send(send),.data(data),.tx(uart_tx),.busy(busy),.done(done));
 assign led={dropped!=0,busy,valid,heartbeat};
endmodule
