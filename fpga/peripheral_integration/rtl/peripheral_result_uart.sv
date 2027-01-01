// PCN2 result-only diagnostic output from the same snapshot consumed by TRC1.
// Never forwards a DONE with malformed feature metadata or an active board fault.
module peripheral_result_uart #(
 parameter integer CLKS_PER_BIT=868
)(
 input wire clk,rst,event_take,fault,
 input wire [511:0] event_payload,
 output wire tx,overflow
);
 wire [7:0] kind=event_payload[7:0];
 wire [7:0] reason=event_payload[15:8];
 wire [7:0] winner=event_payload[23:16];
 wire [15:0] id=event_payload[47:32];
 wire [31:0] begin_index=event_payload[95:64], end_index=event_payload[127:96];
 wire [15:0] count=event_payload[495:480];
 wire valid_done=(kind==1 && reason==0 && winner<12 && event_payload[31:24]==0 &&
                  count==768 && end_index>begin_index && {32'd0,end_index}<=event_payload[191:128] && !fault);
 wire valid_diag=(kind==2 || kind==3) && winner==8'hff;
 cnn_diagnostic_uart #(.CLKS_PER_BIT(CLKS_PER_BIT)) uart(
  .clk(clk),.rst(rst),.event_valid(event_take&&(valid_done||valid_diag)),
  .event_type(kind),.reason(reason),.winner(winner),.segment_id(id),
  .action_logits(event_payload[255:192]),.device_scores(event_payload[447:256]),
  .tx(tx),.overflow(overflow),.active()
 );
endmodule
