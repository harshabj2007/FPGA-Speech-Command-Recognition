set acquisition_dir [file normalize \
    [file join [file dirname [info script]] ..]]

set fpga_dir [file dirname $acquisition_dir]
set original_dir [file join $fpga_dir personalized]

set project_name UART_Diagnostic_2M
set build_dir [file join $acquisition_dir vivado_build $project_name]
set bit_dir [file join $acquisition_dir bitstream]
set report_dir [file join $acquisition_dir verification uart_diagnostic]

if {[file exists $build_dir]} {
    error "Build directory already exists: $build_dir"
}

file mkdir $bit_dir
file mkdir $report_dir

create_project $project_name $build_dir \
    -part xc7s50csga324-1

add_files -norecurse [list \
    [file join $original_dir rtl uart_tx_8n1.v] \
    [file join $acquisition_dir rtl uart_diagnostic_top.sv]]

add_files -fileset constrs_1 -norecurse \
    [list [file join $acquisition_dir constraints uart_diagnostic.xdc]]

set_property top uart_diagnostic_top [get_filesets sources_1]

update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 4
wait_on_run synth_1

if {[get_property PROGRESS [get_runs synth_1]] ne "100%"} {
    error "Synthesis failed."
}

launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1

if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "Implementation failed."
}

open_run impl_1

report_utilization -file \
    [file join $report_dir utilization.rpt]

report_timing_summary -file \
    [file join $report_dir timing.rpt]

report_drc -file \
    [file join $report_dir drc.rpt]

set bit_source [file join \
    [get_property DIRECTORY [get_runs impl_1]] \
    uart_diagnostic_top.bit]

set bit_destination [file join \
    $bit_dir uart_diagnostic_2m.bit]

file copy $bit_source $bit_destination

puts "Bitstream generated: $bit_destination"
puts [exec sha256sum $bit_destination]

close_project
