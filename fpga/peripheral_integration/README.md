# Optional separate FPGA integration build (diagnostic only)

Preserves the previously verified `fpga/personalized` source and active bitstream. Adds a result-only PCN2 UART on PMOD C (T6, 3.3 V, 115200 8N1) alongside the existing USB TRC1 stream at 2 Mbaud. It is not required for Cirkit, which uses the original TRC1 USB stream.

See the [physical wiring guide](../../Documentation/hardware/README.md#3-fpga-to-esp32-optional-physical-diagnostics-pmod-c) for PMOD C identification, T6 to GPIO16 and common ground.

| File | Role |
|---|---|
| `rtl/personalized_peripheral_top.sv` | Board top derived from personalized trace integration, adds PMOD result serializer and overflow fault indication. |
| `rtl/peripheral_result_uart.sv` | Extracts validated event snapshot when consumed by TRC1 packetizer; suppresses DONE with feature/count/descriptor faults and shares the existing PCN2 encoder. |
| `constraints/pmod_c.xdc` | T6 result-only TX package pin and 3.3 V standard, combines with existing board constraints in isolated stage. |
| `testbenches/tb_peripheral_result.sv` | Drives all 12 winners, invalid DONE variants, reject/fault; decodes real UART frames at accelerated test baud. |
| `scripts/run_peripheral_sim.sh` | Icarus test and Python CRC16/PCN2 validation. No private data required. |
| `scripts/build_integration.py` | Validates enrollment and ROMs, creates a separate private stage, repeats classifier simulation, then builds new top with normal Vivado timing/DRC gates. No active replacement or deployment receipt. |

From project root:

```bash
bash fpga/peripheral_integration/scripts/run_peripheral_sim.sh
"$PYTHON" fpga/peripheral_integration/scripts/build_integration.py "$RUN"
```

`RUN` is an existing verified private training run. Output: `$RUN/fpga_integration/` containing the separate RTL, XDC, ROMs, reports and diagnostic bitstream. After reviewing timing/DRC and I/O, program the separate bitstream with:

```bash
bash "$RUN/fpga_integration/scripts/program_board.sh"
```

This uses the staged bitstream/checksum and does not replace the original active bitstream. Disconnect all physical actuators. Use the physical ESP32 sketch only to log PCN2 records; it defaults to disabling physical application of recognition results.

PCN2 record: 44 bytes, ASCII PCN2 (4), type/reason/winner/reserved (4), segment ID (2), two signed action logits and six signed device scores (32), CRC16-CCITT-FALSE little endian (2). A valid DONE is still not authorization. PCN2 contains no raw audio; virtual relay additionally removes scores when encoding CMD1. Locally verified 12 DONE, one FAULT, one REJECT, CRC and invalid-DONE suppression; separate integration route completed January 1, 2027 (WNS +0.326 ns, WHS +0.015 ns, 75 reported DRC warnings/checks, no DRC errors; 14,211 LUTs, 12,343 registers, 52.5 BRAM tiles and 25 DSPs). Physical ESP32 validation remains pending. The virtual CNN path was demonstrated independently via USB TRC1 with reported recognition errors; no all-class acceptance data.
