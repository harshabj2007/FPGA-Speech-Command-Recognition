# Boolean Board - UART diagnostic configuration

set_property PACKAGE_PIN F14 [get_ports clk100]
set_property IOSTANDARD LVCMOS33 [get_ports clk100]

create_clock -name clk100 -period 10.000 [get_ports clk100]

set_property PACKAGE_PIN U11 [get_ports uart_tx]
set_property IOSTANDARD LVCMOS33 [get_ports uart_tx]

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
