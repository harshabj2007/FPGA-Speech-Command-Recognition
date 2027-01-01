# Boolean Board verified historical PMOD C JC1_P (J2), package pin T6.
# Result-only diagnostic TX; connect to ESP32 GPIO16 RX with common GND only.
set_property -dict {PACKAGE_PIN T6 IOSTANDARD LVCMOS33} [get_ports uart_tx_pmod_c]
