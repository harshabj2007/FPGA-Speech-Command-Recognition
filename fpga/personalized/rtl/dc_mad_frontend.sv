`timescale 1ns/1ps
// Raw signed PCM24 -> frozen DC blocker -> 1024-sample window MAD, hop 512.
// Running sum + one BRAM scan per frame. Ready returns within one 2048-clock
// microphone sample period; error latches if physical ingress overruns.
module dc_mad_frontend(
 input wire clk,rst,sample_valid,
 input wire signed [23:0] sample_in,
 output wire sample_ready,
 output reg filtered_valid,
 output reg signed [25:0] filtered_sample,
 output reg frame_valid,
 output reg [24:0] frame_mad,
 output reg [63:0] frame_end,
 output reg error
);
 localparam IDLE=0,A=1,B=2,SUM1=3,SUM2=4,WRITE=5,SCAN=6;
 reg [2:0] state;
 (* ram_style="block" *) reg signed [25:0] ring[0:1023];
 reg signed [25:0] rd_q;
 reg [9:0] wr_ptr;
 reg [10:0] fill;
 reg [8:0] hop;
 reg [63:0] samples;
 reg signed [23:0] x_prev,x_q;
 reg signed [25:0] y_prev,y_q;
 reg signed [26:0] delta,feedback;
 reg signed [39:0] running_sum,sum_plus;
 reg signed [25:0] mean_q;
 reg [10:0] scan_issue;
 reg rd_valid,diff_valid,abs_valid;
 reg signed [26:0] diff_q;
 reg [26:0] abs_q;
 reg [39:0] mad_sum;
 reg [10:0] mad_count;
 wire signed [25:0] y_floor=y_prev>>>6;
 wire signed [26:0] ceil64=$signed({y_floor[25],y_floor})+$signed({26'd0,(|y_prev[5:0])});
 wire signed [26:0] y_next=delta+feedback;
 wire signed [39:0] old_ext=fill==1024?{{14{rd_q[25]}},rd_q}:40'sd0;
 wire signed [39:0] new_sum=sum_plus-old_ext;
 wire trigger=(fill==1023)||(fill==1024&&hop==511);
 wire scan_read=state==SCAN&&scan_issue<1024;
 wire [9:0] ram_read_address=state==A?wr_ptr:scan_issue[9:0];
 assign sample_ready=state==IDLE&&!error;
 always @(posedge clk)begin
  if(state==A||scan_read)rd_q<=ring[ram_read_address];
  if(state==WRITE)ring[wr_ptr]<=y_q;
 end
 always @(posedge clk)begin
  if(rst)begin
   state<=IDLE;wr_ptr<=0;fill<=0;hop<=0;samples<=0;x_prev<=0;x_q<=0;y_prev<=0;y_q<=0;
   delta<=0;feedback<=0;running_sum<=0;sum_plus<=0;mean_q<=0;scan_issue<=0;
   rd_valid<=0;diff_valid<=0;abs_valid<=0;diff_q<=0;abs_q<=0;mad_sum<=0;mad_count<=0;
   filtered_valid<=0;filtered_sample<=0;frame_valid<=0;frame_mad<=0;frame_end<=0;error<=0;
  end else begin
   filtered_valid<=0;frame_valid<=0;
   if(sample_valid&&!sample_ready)error<=1;
   case(state)
    IDLE:if(sample_valid&&sample_ready)begin x_q<=sample_in;state<=A;end
    A:begin
     delta<=$signed({{3{x_q[23]}},x_q})-$signed({{3{x_prev[23]}},x_prev});
     feedback<=$signed({y_prev[25],y_prev})-ceil64;
     state<=B;
    end
    B:begin y_q<=y_next[25:0];x_prev<=x_q;y_prev<=y_next[25:0];
      if(y_next[26]!=y_next[25])error<=1;
      filtered_sample<=y_next[25:0];filtered_valid<=1;state<=SUM1;end
    SUM1:begin sum_plus<=running_sum+{{14{y_q[25]}},y_q};state<=SUM2;end
    SUM2:begin running_sum<=new_sum;state<=WRITE;end
    WRITE:begin
     wr_ptr<=wr_ptr+10'd1;samples<=samples+64'd1;
     if(fill<1024)fill<=fill+11'd1;
     if(trigger)begin
      hop<=0;mean_q<=26'($signed(running_sum)>>>10);frame_end<=samples+64'd1;
      scan_issue<=0;rd_valid<=0;diff_valid<=0;abs_valid<=0;mad_sum<=0;mad_count<=0;state<=SCAN;
     end else begin if(fill==1024)hop<=hop+9'd1;state<=IDLE;end
    end
    SCAN:begin
     rd_valid<=scan_read;diff_valid<=rd_valid;abs_valid<=diff_valid;
     if(scan_read)scan_issue<=scan_issue+11'd1;
     if(rd_valid)diff_q<=$signed({rd_q[25],rd_q})-$signed({mean_q[25],mean_q});
     if(diff_valid)abs_q<=diff_q[26]?$unsigned(-diff_q):$unsigned(diff_q);
     if(abs_valid)begin
      mad_sum<=mad_sum+{13'd0,abs_q};mad_count<=mad_count+11'd1;
      if(mad_count==1023)begin
       frame_mad<=25'((mad_sum+{13'd0,abs_q})>>10);
       if((mad_sum+{13'd0,abs_q})>=40'd34359738368)error<=1;
       frame_valid<=1;state<=IDLE;
      end
     end
    end
    default:begin state<=IDLE;error<=1;end
   endcase
  end
 end
endmodule
