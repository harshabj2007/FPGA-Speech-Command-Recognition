# FPGA microphone acquisition

Standalone INMP441 acquisition configuration. Raw input PCM is sent over USB UART before VAD, resampling or recognition; no speaker-derived model is needed. The separate counter configuration tests the serial link.

## Hardware

See the [physical wiring guide](../../Documentation/hardware/README.md#2-inmp441-to-fpga-pmod-a) for the PMOD A illustration and exact microphone connections.

| Parameter | Value |
|---|---|
| Clock / part | 100 MHz / xc7s50csga324-1 |
| Nominal PCM sample rate | 100 MHz / 2048 = 48,828.125 Hz |
| Format | mono signed 24-bit PCM |
| UART | 2,000,000 baud, 8N1 (50 clocks/bit) |

The package-pin mapping in `constraints/pcm_acquisition.xdc` and recognition `board.xdc` is:

| Signal | FPGA package pin | Direction |
|---|---|---|
| `clk100` | F14 | 100 MHz board clock input |
| `mic_sck` | B13 | I2S serial clock output |
| `mic_ws` | A13 | I2S word select output |
| `mic_sd` | B14 | I2S data input |
| `uart_tx` | U11 | FPGA USB-UART TX |
| `led[0..3]` | G1, G2, F1, F2 | Board indicators |

Use the matching physical board headers, 3.3 V supply and common ground, and select the INMP441 channel appropriate to the receiver (left channel). Package pins are not header pin numbers. Confirm the board revision and power/wiring before connecting or programming. Disconnect ESP32 actuators. Both constraints use LVCMOS33.

## RTL sources

| File | Role and interfaces |
|---|---|
| `rtl/pcm_acquisition_top.sv` | Board-level wiring of I2S receiver, startup reset, sample FIFO, PCM1 encoder and 2 Mbaud TX; LED bits indicate heartbeat, sample valid, UART busy and drops. |
| `rtl/pcm_fifo.sv` | 1024-entry FIFO, each 88-bit entry carries absolute index (64 bits) and PCM24. Handles simultaneous read/write, pointer wrap and overflow/drop accounting. |
| `rtl/pcm_packet_encoder.sv` | Loads 256 samples, checks contiguous indices, serializes PCM1 header/payload with sequence, drop/flag fields and CRC32. Uses UART send/busy/done handshake. |
| `rtl/uart_diagnostic_top.sv` | Generates a continuously incrementing modulo-256 byte counter over UART to test throughput. Does not capture voice. |
| `../personalized/rtl/i2s_mic_receiver_core.v` | Shared I2S clock generation and signed PCM capture. |
| `../personalized/rtl/uart_tx_8n1.v` | Shared UART serializer with configurable clocks per bit. |

## Constraints

- `constraints/pcm_acquisition.xdc`: clock, microphone, LEDs and USB UART, 3.3 V configuration.
- `constraints/uart_diagnostic.xdc`: minimal clock and USB UART only.

## Transport format (PCM1)

800-byte little-endian packets: bytes 0–3 magic PCM1, 4 version 1, 5 flags (drop and index gap), 6–7 count 256, 8–11 packet sequence, 12–19 first absolute sample index, 20–23 dropped samples, 24–27 reserved zero, 28–795 signed PCM24 samples, 796–799 IEEE CRC32 of bytes 4–795. At the nominal sample rate the payload alone is about 146.48 kB/s, packet overhead increases this to about 152.59 kB/s; 2 Mbaud 8N1 permits a theoretical 200 kB/s. Startup alignment does not count as measured steady-state continuity.

## Build and simulation files

| File | Function |
|---|---|
| `scripts/create_pcm_acquisition.tcl` | Creates Vivado project, adds shared/local RTL + XDC, synthesizes/routes, exports PCM bitstream and reports; refuses existing build/bitstream. |
| `scripts/program_pcm_acquisition.tcl` | Connects to hardware server, requires exactly one target and XC7S50 device, programs existing acquisition bitstream. |
| `scripts/create_uart_diagnostic.tcl` | Builds counter diagnostic project and exports diagnostic bitstream/reports. |
| `scripts/program_uart_diagnostic.tcl` | Programs the counter diagnostic bitstream. |
| `scripts/run_pcm_acquisition_sim.sh` | Uses XSim to test packet/serial timing and passes captured synthetic wire bytes to the Python PCM1 test. |
| `scripts/run_uart_diagnostic_sim.sh` | Uses XSim to decode and check counter bytes and throughput. |
| `verification/tb_pcm_acquisition.sv` | Generates deterministic samples and captures 3200 serial bytes for Python decoder verification. |
| `verification/tb_pcm_fifo.sv` | Stress-tests empty/full protection, simultaneous read/write, wrap, sample order and overflow index gaps. |
| `verification/tb_uart_diagnostic.sv` | Decodes 1024 UART frames, verifies data/framing and throughput. |

From project root, make Vivado CLI tools available on PATH, activate the Python acquisition environment. For systems needing compatibility libraries, supply the correct compatible library path for the installed environment rather than replacing system libraries.

```bash
bash fpga/acquisition/scripts/run_uart_diagnostic_sim.sh
bash fpga/acquisition/scripts/run_pcm_acquisition_sim.sh
vivado -mode batch -source fpga/acquisition/scripts/create_pcm_acquisition.tcl
```

Review generated `verification/pcm_acquisition/timing.rpt`, DRC, utilization and route status before programming. Unlike the gated personalized workflow, the acquisition Tcl exports after successful implementation and does not explicitly enforce positive timing slack; inspect the reports.

```bash
vivado -mode batch -source fpga/acquisition/scripts/program_pcm_acquisition.tcl
python python/acquisition/record_fpga_pcm.py data/personalization/mic_check.wav --port /dev/ttyUSB1 --duration 5
```

For UART bandwidth alone, build/program the diagnostic configuration with the corresponding Tcl files and use the Python `verify_uart_bandwidth.py` tool. Reprogram the PCM acquisition configuration afterwards.

## Verified history and artifacts

Counter simulation verified 1024 frames without data or start/stop errors. Physical 600-second steady-state test received 119,291,904 bytes at approximately 198,817 B/s with zero sequence errors, but a startup discontinuity occurred. PCM protocol and FIFO stress simulations passed. The acquisition board was routed at WNS +0.459 ns, WHS +0.057 ns with zero DRC checks reported, and private physical WAVs were captured. These are historical results, not a guarantee for every USB adapter/board.

Generated projects in `vivado_build/`, bitstreams in `bitstream/` and reports/raw captures under `verification/` are local. The source testbenches are reusable. See [host recording tools](../../python/acquisition/README.md).
