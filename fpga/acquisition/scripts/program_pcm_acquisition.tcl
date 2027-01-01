set acquisition_dir [file normalize \
    [file join [file dirname [info script]] ..]]

set bit_file [file join \
    $acquisition_dir bitstream pcm_acquisition_2m.bit]

if {![file isfile $bit_file]} {
    error "Diagnostic bitstream not found: $bit_file"
}

open_hw_manager
connect_hw_server -allow_non_jtag

set targets [get_hw_targets]

if {[llength $targets] != 1} {
    error "Expected exactly one hardware target. Found: $targets"
}

current_hw_target [lindex $targets 0]
open_hw_target

set devices [get_hw_devices -filter {PART =~ xc7s50*}]

if {[llength $devices] != 1} {
    error "Expected exactly one XC7S50 device. Found: $devices"
}

set device [lindex $devices 0]

current_hw_device $device

refresh_hw_device -update_hw_probes false $device

puts "Programming device: $device"
puts "Bitstream: $bit_file"

set_property PROGRAM.FILE $bit_file $device

program_hw_devices $device

refresh_hw_device -update_hw_probes false $device

puts "PASS: FPGA acquisition programming completed."

close_hw_target
disconnect_hw_server
close_hw_manager
