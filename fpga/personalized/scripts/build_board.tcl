cd [file normalize [file join [file dirname [info script]] ..]]
file mkdir verification/synthesis verification/implementation bitstream
read_verilog [glob rtl/*.v]
read_verilog -sv [glob rtl/*.sv]
read_xdc constraints/board.xdc
synth_design -top personalized_trace_top -part xc7s50csga324-1
report_utilization -file verification/synthesis/utilization.rpt
report_timing_summary -report_unconstrained -file verification/synthesis/timing.rpt
report_timing -max_paths 20 -file verification/synthesis/critical_paths.rpt
report_ram_utilization -file verification/synthesis/ram_utilization.rpt
write_checkpoint -force verification/synthesis/board_synth.dcp
opt_design
place_design
phys_opt_design
route_design
report_utilization -file verification/implementation/utilization.rpt
report_timing_summary -report_unconstrained -file verification/implementation/timing.rpt
report_timing -max_paths 20 -file verification/implementation/critical_paths.rpt
report_io -file verification/implementation/io.rpt
report_drc -file verification/implementation/drc.rpt
write_checkpoint -force verification/implementation/board_routed.dcp
foreach type {max min} {
 set p [get_timing_paths -delay_type $type -max_paths 1]
 if {[llength $p] != 1 || [get_property SLACK $p] < 0} {error "Timing failed ($type): no bitstream generated"}
}
if {[llength [get_drc_violations -filter {SEVERITY == Error}]] > 0} {error "DRC errors: no bitstream generated"}
write_bitstream -force bitstream/personalized_trace_diagnostic.bit
puts "PASS: diagnostic board bitstream generated"
