`timescale 1ns/1ps
// Timing-pipelined synchronous-memory implementation of the frozen V2 model.
// The classifier is diagnostic-only; no command actuation output.
module personalized_fusion_int8(
 input wire clk,rst_n,start,feature_we,
 input wire [9:0] feature_addr,
 input wire signed [7:0] feature_data,
 output reg busy,done,output reg [3:0] winner,
 output reg [63:0] action_logits,output reg [191:0] device_scores
);
 (* ram_style="block" *) reg signed [7:0] features[0:767];
 (* rom_style="block" *) reg signed [7:0] weights[0:8943];
 (* ram_style="block" *) reg signed [31:0] ma[0:767],mb[0:767];
 (* rom_style="block" *) reg signed [15:0] lut[0:4096];
 reg signed [31:0] biases[0:135],mult[0:11];
 initial begin
  $readmemh("rom/weights.mem",weights);
  $readmemh("rom/bias.mem",biases);
  $readmemh("rom/multipliers.mem",mult);
  $readmemh("rom/logadd_lut.mem",lut);
 end

 localparam IDLE=0,PREP_RD=1,PREP_MUL=2,PREP_WR=3,
 CINIT=4,CRD=5,CMAC=6,CSTORE=7,CWR=8,
 HINIT=9,HRD=10,HMUL=11,HMAC=12,HSTORE=13,HSAVE=14,
 LSET=15,LRD=16,LADD=17,SCORE=18,DECIDE=19,
 CMUL=20,HMPY=21,QPART=22,QSUM=23,QLOW=24,QHIGH=25,QROUND=26,QSAT=27,
 LDELTA=28,LADDR=29,LINTERP=30,LISUM=31,LICORR=32,SCORE_SUB=33,
 BEST_INIT=34,BEST_SCAN=35;
 reg [5:0] state,q_return;
 reg branch;
 reg [1:0] stage,head;
 reg [9:0] prep,prep_dst;
 reg [3:0] prep_c;
 reg [5:0] prep_t,nt,t;
 reg [4:0] oc,ic,ci,co,hchan;
 reg [2:0] k,ks,htime;
 reg [1:0] hout,ho;
 reg [6:0] hi,hn;
 reg [13:0] wb,hwb,wptr;
 reg [7:0] bb,hbb;
 reg [3:0] mi,hmi,hli;
 reg [9:0] row_offset, pool_addr,head_addr;
 reg signed [6:0] loc;
 reg [9:0] act_addr;
 reg [13:0] weight_addr;
 reg a_read,b_read, a_write,b_write,feature_read,weight_read;
 reg [9:0] a_addr,b_addr;
 reg signed [31:0] a_data,b_data,ar,br;
 reg signed [7:0] fr,wr;
 reg valid_mac;
 reg signed [31:0] acc,pool_hold,relu,pooled;
 reg signed [31:0] a[0:1],typ[0:2],num[0:2];
 reg signed [31:0] l2,l3,lbase,log_a,log_b,log_small;
 reg log_second;
 reg [31:0] log_delta;
 reg [12:0] lut_addr;
 reg [3:0] frac;
 reg lut_far;
 reg signed [15:0] lr0,lr1;
 reg signed [31:0] q_input,q_mult;
 reg signed [31:0] q_operand,m_operand;
 reg [31:0] p00;
 reg signed [32:0] p01,p10;
 reg signed [31:0] p11;
 reg signed [33:0] cross_sum;
 reg [32:0] mid_sum;
 reg signed [63:0] product;
 reg signed [31:0] quantized;
 reg signed [7:0] quantized8;
 reg signed [7:0] xmac;
 reg signed [15:0] mac_product;
 reg signed [31:0] interp,correction,term0,term1;
 reg [2:0] bestd;
 reg signed [31:0] bestscore;
 reg [2:0] best_i;
 function automatic signed [31:0] round24(input signed [63:0] x);
  reg signed [31:0] q;
  begin
   // Arithmetic floor plus fractional remainder; RNE also for negative values.
   q=x[55:24];
   round24=q+((x[23:0]>24'h800000 ||
     (x[23:0]==24'h800000 && q[0]))?32'sd1:32'sd0);
  end
 endfunction
 function automatic signed [7:0] sat8(input signed [31:0] v);
  begin sat8=v>127?8'sd127:v< -127?-8'sd127:v[7:0];end
 endfunction
 function automatic signed [31:0] sx8(input signed [7:0] v);
  begin sx8={{24{v[7]}},v};end
 endfunction
 // Constant-coefficient address calculations; no runtime division/modulus.
 always @* begin
  case(stage)
   0: begin ci=16;co=16;ks=5;nt=48;wb=0;bb=0;mi=branch?4:2;
      row_offset=10'(ic*48);pool_addr=10'(oc*24)+{5'd0,t[5:1]};end
   1: begin ci=16;co=24;ks=3;nt=24;wb=1280;bb=16;mi=branch?5:3;
      row_offset=10'(ic*24);pool_addr=10'(oc*12)+{5'd0,t[5:1]};end
   default: begin ci=24;co=24;ks=3;nt=12;wb=2432;bb=40;mi=0;
      row_offset=10'(ic*12);pool_addr=10'(oc*6)+{5'd0,t[5:1]};end
  endcase
  if(branch) begin wb=wb+14'd4160;bb=bb+8'd64;end
  case(head)
   0:begin hwb=8320;hbb=128;hn=96;ho=2;hmi=6;hli=7;end
   1:begin hwb=8512;hbb=130;hn=72;ho=3;hmi=8;hli=9;end
   default:begin hwb=8728;hbb=133;hn=72;ho=3;hmi=10;hli=11;end
  endcase
  prep_dst=10'(prep_c*48)+{4'd0,prep_t};
  head_addr=10'(hchan*6)+{7'd0,htime};
  loc=$signed({1'b0,t})+$signed({4'd0,k})-(ks==5?7'sd2:7'sd1);
  act_addr=row_offset+10'($unsigned(loc));
  weight_addr=wptr;
  relu=acc<0?0:acc;pooled=relu>pool_hold?relu:pool_hold;
  xmac=0;
  if(state==CMUL && valid_mac) xmac=stage==1?br[7:0]:ar[7:0];
  else if(state==HMPY) xmac=quantized8;

  a_read=0;b_read=0;a_write=0;b_write=0;feature_read=0;weight_read=0;
  a_addr=0;b_addr=0;a_data=0;b_data=0;
  q_input=0;q_mult=0;
  case(state)
   PREP_RD:feature_read=1;
   PREP_MUL:begin q_input=sx8(fr);q_mult=mult[{3'd0,branch}];end
   PREP_WR:begin a_write=1;a_addr=prep_dst;a_data=sx8(quantized8);end
   CRD:begin weight_read=1;
    if(loc>=0 && loc<$signed({1'b0,nt})) begin
     if(stage==1)begin b_read=1;b_addr=act_addr;end
     else begin a_read=1;a_addr=act_addr;end
    end
   end
   CSTORE:begin q_input=pooled;q_mult=mult[mi];end
   CWR:if(t[0])begin
    if(stage==1)begin a_write=1;a_addr=pool_addr;a_data=sx8(quantized8);end
    else begin b_write=1;b_addr=pool_addr;b_data=stage==2?pooled:sx8(quantized8);end
   end
   HRD:begin b_read=1;b_addr=head_addr;weight_read=1;end
   HMUL:begin q_input=br;q_mult=mult[hmi];end
   HSTORE:begin q_input=acc;q_mult=mult[hli];end
   default:;
  endcase
  if(log_second)begin log_a=l2;log_b=num[2];end
  else begin log_a=num[0];log_b=num[1];end

 end

 // Explicit synchronous RAM/ROM ports. No reset on data arrays.
 always @(posedge clk) begin
  if(rst_n && !busy && feature_we && feature_addr<768)features[feature_addr]<=feature_data;
  if(feature_read)fr<=features[prep];
  if(weight_read)wr<=weights[weight_addr];
  if(a_write)ma[a_addr]<=a_data;
  else if(a_read)ar<=ma[a_addr];
  if(b_write)mb[b_addr]<=b_data;
  else if(b_read)br<=mb[b_addr];
  if(state==LRD)begin lr0<=lut[lut_addr];lr1<=lut[lut_addr+13'd1];end
  if(state==PREP_MUL || state==CSTORE || state==HMUL || state==HSTORE) begin
   q_operand<=q_input;m_operand<=q_mult;
  end
  // Exact signed 32x32 product using registered 16-bit partial products.
  if(state==QPART) begin
   p00<=q_operand[15:0]*m_operand[15:0];
   p01<=$signed({1'b0,q_operand[15:0]})*$signed(m_operand[31:16]);
   p10<=$signed(q_operand[31:16])*$signed({1'b0,m_operand[15:0]});
   p11<=$signed(q_operand[31:16])*$signed(m_operand[31:16]);
  end
  if(state==QSUM)cross_sum<={{1{p01[32]}},p01}+{{1{p10[32]}},p10};
  if(state==QLOW)mid_sum<={1'b0,p11[15:0],p00[31:16]}+{1'b0,cross_sum[31:0]};
  if(state==QHIGH)begin
   product[15:0]<=p00[15:0];
   product[47:16]<=mid_sum[31:0];
   product[63:48]<=p11[31:16]+{{14{cross_sum[33]}},cross_sum[33:32]}+{15'd0,mid_sum[32]};
  end
  if(state==QROUND)quantized<=round24(product);
  if(state==QSAT)quantized8<=sat8(quantized);
  if(state==CMUL || state==HMPY)mac_product<=xmac*wr;
 end

 always @(posedge clk) begin
  if(!rst_n)begin
   state<=IDLE;busy<=0;done<=0;winner<=0;action_logits<=0;device_scores<=0;
   branch<=0;stage<=0;head<=0;prep<=0;prep_c<=0;prep_t<=0;oc<=0;t<=0;ic<=0;k<=0;
   hout<=0;hi<=0;hchan<=0;htime<=0;wptr<=0;acc<=0;pool_hold<=0;valid_mac<=0;
   log_second<=0;lut_addr<=0;frac<=0;lut_far<=0;lbase<=0;l2<=0;l3<=0;
  end else begin
   done<=0;
   case(state)
    IDLE:if(start && !feature_we)begin busy<=1;branch<=0;stage<=0;prep<=0;prep_c<=0;prep_t<=0;state<=PREP_RD;end
    PREP_RD:state<=PREP_MUL;
    PREP_MUL:begin q_return<=PREP_WR;state<=QPART;end
    PREP_WR:if(prep==767)begin oc<=0;t<=0;state<=CINIT;end
    else begin prep<=prep+10'd1;if(prep_c==15)begin prep_c<=0;prep_t<=prep_t+6'd1;end
     else prep_c<=prep_c+4'd1;state<=PREP_RD;end
    CINIT:begin
     acc<=biases[bb+{3'd0,oc}];ic<=0;k<=0;
     case(stage)
      0:wptr<=wb+14'(oc*80);
      1:wptr<=wb+14'(oc*48);
      default:wptr<=wb+14'(oc*72);
     endcase
     state<=CRD;
    end
    CRD:begin valid_mac<=loc>=0 && loc<$signed({1'b0,nt});state<=CMUL;end
    CMUL:state<=CMAC;
    CMAC:begin
     acc<=acc+{{16{mac_product[15]}},mac_product};wptr<=wptr+14'd1;
     if(k==ks-1)begin k<=0;if(ic==ci-1)state<=CSTORE;else begin ic<=ic+5'd1;state<=CRD;end end
     else begin k<=k+3'd1;state<=CRD;end
    end
    CSTORE:begin if(!t[0])pool_hold<=relu;q_return<=CWR;state<=QPART;end
    CWR:if(t==nt-1)begin
     t<=0;if(oc==co-1)begin oc<=0;
      if(stage==2)begin head<=branch?2'd1:2'd0;hout<=0;state<=HINIT;end
      else begin stage<=stage+2'd1;state<=CINIT;end
     end else begin oc<=oc+5'd1;state<=CINIT;end
    end else begin t<=t+6'd1;state<=CINIT;end
    HINIT:begin
     acc<=biases[hbb+{6'd0,hout}];hi<=0;hchan<=0;htime<=head==0?3'd0:head==1?3'd2:3'd3;
     wptr<=hwb+(head==0?14'(hout*96):14'(hout*72));state<=HRD;
    end
    HRD:state<=HMUL;
    HMUL:begin q_return<=HMPY;state<=QPART;end
    HMPY:state<=HMAC;
    HMAC:begin
     acc<=acc+{{16{mac_product[15]}},mac_product};wptr<=wptr+14'd1;
     if(hi==hn-1)state<=HSTORE;
     else begin hi<=hi+7'd1;
      if(htime==(head==0?3'd3:head==1?3'd4:3'd5))begin
       htime<=head==0?3'd0:head==1?3'd2:3'd3;hchan<=hchan+5'd1;end
      else htime<=htime+3'd1;state<=HRD;
     end
    end
    HSTORE:begin q_return<=HSAVE;state<=QPART;end
    QPART:state<=QSUM;
    QSUM:state<=QLOW;
    QLOW:state<=QHIGH;
    QHIGH:state<=QROUND;
    QROUND:state<=QSAT;
    QSAT:state<=q_return;
    HSAVE:begin
     case(head)
      0:a[hout[0]]<=quantized;
      1:typ[hout]<=quantized;
      default:num[hout]<=quantized;
     endcase
     if(hout==ho-1)begin
      if(head==0)begin branch<=1;stage<=0;prep<=0;prep_c<=0;prep_t<=0;state<=PREP_RD;end
      else if(head==1)begin head<=2;hout<=0;state<=HINIT;end
      else begin log_second<=0;state<=LSET;end
     end else begin hout<=hout+2'd1;state<=HINIT;end
    end
    LSET:begin
     lbase<=log_a>=log_b?log_a:log_b;
     log_small<=log_a>=log_b?log_b:log_a;state<=LDELTA;
    end
    LDELTA:begin log_delta<=$unsigned(lbase-log_small);state<=LADDR;end
    LADDR:begin
     lut_far<=log_delta>=65536;
     lut_addr<=log_delta>=65536?13'd0:{1'b0,log_delta[15:4]};frac<=log_delta[3:0];state<=LRD;
    end
    LRD:state<=LINTERP;
    LINTERP:begin
     term0<=32'($signed(lr0))*(32'sd16-$signed({28'd0,frac}));
     term1<=32'($signed(lr1))*$signed({28'd0,frac});
     state<=LISUM;
    end
    LISUM:begin interp<=term0+term1;state<=LICORR;end
    LICORR:begin
     correction<=(interp>>>4)+((interp[3:0]>4'd8 || (interp[3:0]==4'd8 && interp[4]))?32'sd1:32'sd0);
     state<=LADD;
    end
    LADD:if(!log_second)begin l2<=lbase+(lut_far?0:correction);log_second<=1;state<=LSET;end
    else begin l3<=lbase+(lut_far?0:correction);state<=SCORE;end
    SCORE:begin
     action_logits<={a[1],a[0]};
     device_scores[0+:32]<=typ[0]+num[0];device_scores[32+:32]<=typ[0]+num[1];
     device_scores[64+:32]<=typ[0]+num[2];device_scores[96+:32]<=typ[1]+num[0];
     device_scores[128+:32]<=typ[1]+num[1];device_scores[160+:32]<=typ[2];state<=SCORE_SUB;
    end
    SCORE_SUB:begin
     device_scores[0+:32]<=device_scores[0+:32]-l3;
     device_scores[32+:32]<=device_scores[32+:32]-l3;
     device_scores[64+:32]<=device_scores[64+:32]-l3;
     device_scores[96+:32]<=device_scores[96+:32]-l2;
     device_scores[128+:32]<=device_scores[128+:32]-l2;
     state<=BEST_INIT;
    end
    BEST_INIT:begin bestscore<=$signed(device_scores[31:0]);bestd<=0;best_i<=1;state<=BEST_SCAN;end
    BEST_SCAN:begin
     if($signed(device_scores[best_i*32+:32])>bestscore) begin
      bestscore<=$signed(device_scores[best_i*32+:32]);bestd<=best_i;
     end
     if(best_i==5)state<=DECIDE;else best_i<=best_i+3'd1;
    end
    DECIDE:begin winner<={bestd,1'b0}+{3'd0,(a[1]>a[0])};busy<=0;done<=1;state<=IDLE;end
    default:begin state<=IDLE;busy<=0;end
   endcase
  end
 end
endmodule
