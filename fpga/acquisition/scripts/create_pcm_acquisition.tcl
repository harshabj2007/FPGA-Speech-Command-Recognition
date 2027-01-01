set acquisition_dir [file normalize \
    [file join [file dirname [info script]] ..]]

set original_dir [file join \
    [file dirname $acquisition_dir] personalized]

set project_name PCM_Acquisition_2M
set build_dir [file join $acquisition_dir vivado_build $project_name]
set report_dir [file join $acquisition_dir verification pcm_acquisition]
set bit_dir [file join $acquisition_dir bitstream]
set bit_destination [file join $bit_dir pcm_acquisition_2m.bit]

if {[file exists $build_dir] || [file exists $bit_destination]} {
    error "Refusing to overwrite an existing build or bitstream."
}

file mkdir $report_dir
file mkdir $bit_dir

create_project $project_name $build_dir \
    -part xc7s50csga324-1

set sources [list \
    [file join $original_dir rtl i2s_mic_receiver_core.v] \
    [file join $original_dir rtl uart_tx_8n1.v] \
    [file join $acquisition_dir rtl pcm_fifo.sv] \
    [file join $acquisition_dir rtl pcm_packet_encoder.sv] \
    [file join $acquisition_dir rtl pcm_acquisition_top.sv]]

add_files -fileset sources_1 -norecurse $sources

add_files -fileset constrs_1 -norecurse \
    [list [file join $acquisition_dir constraints pcm_acquisition.xdc]]

set_property top pcm_acquisition_top [get_filesets sources_1]

update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 4
wait_on_run synth_1

if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "Synthesis failed."
}

open_run synth_1

report_utilization -file \
    [file join $report_dir synthesis_utilization.rpt]

close_design

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation failed."
}

open_run impl_1

report_utilization -file \
    [file join $report_dir implementation_utilization.rpt]

report_utilization -hierarchical -file \
    [file join $report_dir hierarchical_utilization.rpt]

report_timing_summary -report_unconstrained -file \
    [file join $report_dir timing.rpt]

report_drc -file \
    [file join $report_dir drc.rpt]

report_io -file \
    [file join $report_dir io.rpt]

report_route_status -file \
    [file join $report_dir route_status.rpt]

set bit_source [file join \
    [get_property DIRECTORY [get_runs impl_1]] \
    pcm_acquisition_top.bit]

file copy $bit_source $bit_destination

puts "PCM_ACQUISITION_BUILD_COMPLETE"
puts [exec sha256sum $bit_destination]

close_project
