# ESP32 physical and virtual peripheral interfaces

The FPGA owns recognition. ESP32 only decodes results and maintains peripheral state. Both sketches preserve the 12 command IDs and original LED/fan/OLED mapping. Neither path is qualified for unattended use or mains control.

| Directory | Purpose |
|---|---|
| `cirkit_simulation/cirkit_simulation.ino` | Simulated ESP32, SH1106 OLED, AES-GCM authenticated CMD1 messages from the ntfy WebSocket relay |
| `smart_home_controller/smart_home_controller.ino` | Physical ESP32 PCN2 receive at 115200 8N1 on UART2 GPIO16; SSD1306 OLED, GPIO/motor functions retained, **no automatic application of recognition results** |

## Virtual

Use [Cirkit setup](../Documentation/cirkit_integration/README.md). The old DTW parser is not compatible with the new encrypted CMD1 format. Upload only to the simulator, not physical actuators.

## Physical

See the [physical wiring guide](../Documentation/hardware/README.md) for the PMOD diagram, UART connection and retained peripheral GPIO table.

Use the separately built [peripheral integration FPGA](../fpga/peripheral_integration/README.md). It adds PCN2 result-only diagnostic TX on Boolean Board PMOD C JC1_P/J2 (package T6, confirm board revision) to ESP32 GPIO16 RX2 with shared ground, 3.3 V UART levels. Do not connect ESP32 TX to the FPGA. TRC1 USB UART remains unchanged at 2 Mbaud. There is no PCN2 output on the original recognition bitstream.

Open the physical sketch in Arduino IDE with ESP32 Dev Module board support and Adafruit GFX/SSD1306 libraries. The PCN2 receiver checks CRC16, class, type, reason, invalid/stale segments, partial-record timeout and fault lockout. With the supplied `ENABLE_BENCH_OUTPUTS=false`, it only logs diagnostic candidates and does not apply recognized commands. Physical GPIO defaults remain off. Keep motor power and actuators disconnected for all current validation.

The original device mapping is retained in source (GPIO18/19/23 lights; motor inputs 25/26/32/33; sleep 13; I2C 21/22). Manual-confirmation bench logic is disabled by default, requires separately qualified firmware and operator confirmation of the specific segment, expires candidates after 5 seconds, and stops low-voltage motors after a 5-second timeout. This deliberately differs from the earlier persistent physical motor ON behavior. No speech-only actuation authorization is issued. `STOP` clears pending result and turns bench outputs off.

Current tests: local PCN2 UART and Python protocol validation, separate RTL top lint; the optional integration FPGA routed with timing met; physical Arduino compilation and physical UART/device validation remain pending. The operator confirmed the migrated CNN single synthetic and live Cirkit demonstration on January 1, 2027, with frequent recognition errors and no complete all-class virtual acceptance data. See the [two-terminal launcher](../scripts/launch_cirkit.sh).
