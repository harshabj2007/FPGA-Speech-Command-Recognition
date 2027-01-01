# Personalized FPGA recognition

The active source architecture runs the entire speaker-enrolled recognition chain on Spartan-7 at 100 MHz. The board-level top is `personalized_trace_top`. The output is diagnostic TRC1 telemetry over USB UART; no actuator command is authorized.

## Directories

| Path | Contents |
|---|---|
| [rtl/](rtl/README.md) | Detailed module-by-module signal processing, segmentation, CNN inference and trace architecture |
| [scripts/](scripts/README.md) | Board build/program scripts, receipt validation and regression helpers |
| [dsp_roms/](dsp_roms/README.md) | Generic coefficient memories |
| [python/](python/README.md) | Physical microphone checks, trial capture and integer replay |
| [testbenches/](testbenches/README.md) | Current enrolled-model RTL test |
| `constraints/board.xdc` | 100 MHz clock and board pinout; no PMOD actuator output |
| `rom/` | Generated local weights/biases/multipliers/logadd table, layout, receipt and generic DSP working copies |
| `bitstream/` | Generated local diagnostic .bit + SHA256SUMS |
| `verification/`, `regressions/` | Generated reports, historical private fixtures and regression evidence |
| `ACTIVE_RUN.txt`, `SHA256SUMS`, `SOURCE_SHA256SUMS`, `MIC_CHECK_SHA256SUMS` | Local provenance pointers/manifests (some are historical); not release inputs |

## Build and program

Use the [per-speaker workflow](../../PERSONALIZATION.md); no personal model ROM is checked in.

```bash
# From project root after valid enrollment:
bash scripts/personalize.sh train my_voice
# RUN is the path printed by train.
bash scripts/personalize.sh build "$RUN"
bash scripts/personalize.sh activate "$RUN"
bash fpga/personalized/scripts/program_board.sh
```

Each new build uses the new model and working copies of generic DSP tables, repeats classifier simulation, then Vivado synthesis, place and route. Build gates require recorded enrollment/ROM evidence, nonnegative setup and hold slack and no DRC errors. Review warnings, I/O and unconstrained paths manually before programming. The direct low-level board build script assumes the model bundle is already staged and validates its hashes; it is not a replacement for the full enrollment gate. Activation preserves the previous artifacts outside the project and does not program hardware.

Keep ESP32 actuators disconnected. Verify microphone input, then do a paced physical pilot; use the diagnostic tools linked above. The new model is not automatically entitled to physical accuracy claims.

## TRC1 packet

2 Mbaud 8N1, 860 bytes: bytes 0–3 magic, 4–7 packet sequence, 8–15 first sample index (absolute), 16–19 drop count, 20 flags/discontinuity, 21–23 reserved; 24–87 64-byte event snapshot (zero if absent); 88–855 256 signed PCM24 samples; 856–859 IEEE CRC32 over all preceding bytes. All multibyte fields are little endian. The snapshot contains event type/reason, winner/feature-index error, segment ID, exclusive begin/end indices, result sample index, two signed action logits, six signed device scores, feature CRC32 and feature count. Fault flags include ingress, core error, event overflow and raw FIFO overflow. Opening midpacket can leave leading/trailing partial bytes. Wire throughput about 164.03 kB/s at nominal sample rate = 82.02% of ideal 8N1 capacity.

Legacy PCN2 is not the active TRC1 format. PCM1 is the acquisition configuration. Never decode one protocol with the other decoder.

## Timing and evidence

Fresh enrollment-to-bitstream verification: 10/12 holdout labels correct; 12/12 winners, 24/24 action logits, 72/72 device scores matched integer Python exactly, 708481 clocks per CNN inference (about 7.085 ms, excluding frontend and acquisition). Routed WNS +0.380 ns, WHS +0.009 ns, no failing setup/hold endpoints; generated bitstream checksum matched. Resources: 13,812 LUTs / 32,600, 11,940 registers / 65,200, 52.5 BRAM tiles / 75, 25 DSPs / 120. 74 reported DRC checks/warnings, including limit notices, DSP input pipelining, BRAM output registers and asynchronous RAM control risks. Static timing cannot demonstrate reset robustness; hold margin is narrow.

Earlier private model: independent software 106/120; live development pilot 8/12; 22/22 DONE events exact in trace replay, despite wrong classifications and outside-trial events. These are distinct model/test results. No fresh physical qualification of the new enrollment model, generalized accuracy or unknown-speech rejection is claimed.


## Optional Vivado GUI project

The verified deployment flow is non-project mode and writes checkpoints and reports inside the private training run. Users who want a Vivado project for interactive source inspection can create it after training:

```bash
"$PYTHON" fpga/personalized/scripts/create_gui_project.py "$RUN"
```

The project is in the private run's `fpga_gui/project/Personalized_GUI.xpr`. Open that file in Vivado. The generated RTL copies use absolute ROM paths; the canonical source is unchanged. Do not move the project directory or publish its contents. No synthesis/implementation/programming runs automatically. The GUI project is not an enrollment deployment receipt; use the original gated CLI workflow for an active bitstream. See [GUI script details](scripts/README.md#optional-vivado-gui-project).
