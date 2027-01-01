# Stage7I-E4 PHYSICAL pins, Real Digital Boolean, Spartan-7 XC7S50CSGA324-1.
# F14, B13, A13, B14, G1 are from the original verified Stage4A board XDC.
# G2/F1/F2 and USB-UART U11 are from previously used DTW v0.5 Boolean XDC.
# Confirm board revision/power and microphone wiring BEFORE programming.
set_property -dict {PACKAGE_PIN F14 IOSTANDARD LVCMOS33} [get_ports clk100]
create_clock -name sys_clk -period 10.000 [get_ports clk100]
set_property -dict {PACKAGE_PIN B13 IOSTANDARD LVCMOS33} [get_ports mic_sck]
set_property -dict {PACKAGE_PIN A13 IOSTANDARD LVCMOS33} [get_ports mic_ws]
set_property -dict {PACKAGE_PIN B14 IOSTANDARD LVCMOS33} [get_ports mic_sd]
set_property -dict {PACKAGE_PIN U11 IOSTANDARD LVCMOS33} [get_ports uart_tx]
set_property -dict {PACKAGE_PIN G1 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN G2 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN F1 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN F2 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
# I2S timing is source-synchronous at board outputs. We are not inventing
# microphone input / FPGA output delays or false-path exceptions.
# After physical routing, review report_timing_summary -report_unconstrained,
# report_io, and actual microphone capture behavior on physical hardware.
