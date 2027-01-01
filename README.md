# Personalized FPGA Speech-Command Recognition

**v1.0.0 — personalized INT8 FPGA baseline**

A speaker-enrolled, 12-command speech recognizer implemented on a Real Digital Boolean Spartan-7 XC7S50-CSGA324-1 FPGA at 100 MHz. Live audio processing and INT8 CNN inference execute on the FPGA. Python is used for recording, training, exporting model memories and verification, not live recognition.

## Architecture

```mermaid
flowchart TD
    M[INMP441 I2S microphone] --> P[PCM24 at 48,828.125 Hz]
    P --> A[Acquisition configuration]
    A --> U[PCM1 USB UART]
    U --> E[Private enrollment and quality checks]
    E --> T[Python feature extraction and CNN training]
    T --> R[Generated integer model memories]
    R --> B[Build personalized diagnostic bitstream]
    P --> V[Recognition configuration: DC removal, MAD and adaptive VAD]
    V --> S[Segment history and 16 kHz rational resampler]
    S --> F[Fixed-point MFCC]
    F --> N[48 x 16 normalized INT8 features]
    N --> C[Temporal action CNN and hierarchical device CNN]
    C --> O[12-class result and TRC1 diagnostic telemetry]
    B -. model parameters .-> C
```

The FPGA runs one configuration at a time. The optional peripheral integration candidate retains TRC1 and adds diagnostic PMOD PCN2. Acquisition is independent of the trained model. Recognition requires a local enrollment and generated model ROMs. There is no actuator authorization in either configuration.

## Supported commands

| Device | ON phrase | OFF phrase |
|---|---|---|
| Light 1 | Turn on light one | Turn off light one |
| Light 2 | Turn on light two | Turn off light two |
| Light 3 | Turn on light three | Turn off light three |
| Fan 1 | Turn on fan one | Turn off fan one |
| Fan 2 | Turn on fan two | Turn off fan two |
| TV | Turn on TV | Turn off TV |

Class IDs are ordered by device in the table, ON then OFF (0–11). The recognizer is personalized keyword/phrase classification, not speaker authentication or general-purpose ASR.

## Start here

See the [physical wiring guide](Documentation/hardware/README.md) for PMOD identification, INMP441 and optional ESP32 diagnostic connections.

1. Follow [SETUP.md](SETUP.md) to install/check Linux/Python dependencies, Verilator and Vivado; identify the board and USB UART.
2. Follow [the acquisition guide](fpga/acquisition/README.md) to build/program the raw PCM configuration and check microphone integrity.
3. Follow [PERSONALIZATION.md](PERSONALIZATION.md) to record, verify, train, export, simulate, route and activate a local model.
4. Use [diagnostic tools](fpga/personalized/python/README.md) to check physical recognition with actuators disconnected.

All commands in this root guide are run from the project root. For separate Python environments, set `PYTHON` (NumPy, SciPy, Matplotlib, pyserial) and `TRAIN_PYTHON` (NumPy, CPU PyTorch) to absolute interpreter paths. Use Vivado 2026.1 or verify compatibility with another release.

```bash
bash scripts/record_enrollment.sh my_voice --blocks 6 --port /dev/ttyUSB1
bash scripts/verify_enrollment.sh my_voice
bash scripts/personalize.sh train my_voice
# Set RUN to the private run path printed above.
bash scripts/personalize.sh build "$RUN"
bash scripts/personalize.sh activate "$RUN"
bash fpga/personalized/scripts/program_board.sh
```

For a separate Vivado GUI project after training, see [GUI project creation](fpga/personalized/scripts/README.md#optional-vivado-gui-project). It does not replace the verified deployment workflow.

The activation step replaces the active local model and bitstream only after a successful build; previous artifacts are backed up. Programming is separate and explicit. Default enrollment is 72 clips (six blocks); five blocks (60 clips) is the minimum. No personal model is supplied.

## Evidence and limitations

| Experiment | Result |
|---|---|
| Historical independent integer Python test, one enrolled speaker | 106/120 (88.33%) |
| Historical live diagnostic pilot, all trials | 8/12 (66.67%) |
| Historical physical replay parity, DONE events | 22/22 exact feature CRC, count, scores and class |
| Fresh training from 60 existing development/enrollment clips, 48 train + 12 holdout | 10/12 (83.33%) enrollment holdout, not independent accuracy |
| Fresh model RTL simulation | 12/12 winners, 24/24 action logits, 72/72 device scores bit-exact |
| Fresh routed personalized design | WNS +0.380 ns, WHS +0.009 ns; no DRC errors; bitstream generated |

The fresh build used 13,812 LUTs, 11,940 registers, 52.5 BRAM tiles and 25 DSPs. It has 74 reported DRC warnings/checks (including rule-report limits and asynchronous BRAM control concerns). Timing margins are narrow. No fresh independent physical accuracy has been established for that specific build. The earlier trial had one no-event trial, three multiple-event trials and nine outside-trial events. The operator reported intermittent wiring disturbance; causation was not established. No generalized 95% accuracy, rejection qualification or actuation readiness is claimed. See [architecture](Documentation/architecture.md) for measurement context.

## Repository map

| Path | Purpose |
|---|---|
| [fpga/](fpga/README.md) | Acquisition and recognition RTL, build scripts, constraints, tests and diagnostics |
| [python/](python/README.md) | Acquisition, signal processing references and train/export pipeline |
| [Cirkit virtual demo](Documentation/cirkit_integration/README.md) | Encrypted command-only bridge and simulation setup |
| [scripts/](scripts/README.md) | User-facing orchestration and privacy audit |
| [data/](data/README.md) | Local-only data layout and artifact policy |
| [Documentation/](Documentation/README.md) | Technical explanations and verification boundaries |
| [Mathematical report](Documentation/latex-source/README.md) | LaTeX derivations, PGFPlots and measured evaluation |
| [esp32/](esp32/README.md) | Restored physical diagnostic and virtual peripheral firmware; requalification pending |
| [SETUP.md](SETUP.md) | Dependency installation and environment checks |
| [PERSONALIZATION.md](PERSONALIZATION.md) | Full user-enrollment workflow |
| [CONTRIBUTING.md](CONTRIBUTING.md), [research/](research/README.md) | Contribution workflow and future quantization investigations |
| [CHANGELOG.md](CHANGELOG.md) | Version history and release boundaries |
| [LICENSE](LICENSE), [LICENSE-SCOPE.md](LICENSE-SCOPE.md) | Licenses and attribution scope |
| `.gitignore`, `.gitattributes` | Exclude private/generated files; preserve numerical memory bytes |

## Privacy and reproducibility

Publish only approved source, generic DSP coefficients and non-personal tests/documentation. Keep recordings, trained parameters, model-specific memories, bitstreams, private replay fixtures and generated reports local. The source-only release requires each user to generate their own model. No speech-derived recording or checkpoint is needed to build the acquisition configuration. Audit the actual publication repository and its Git history, not only the development workspace.

The CNN-to-Cirkit bridge passed local protocol tests and the operator confirmed a single synthetic command and live FPGA-to-Cirkit forwarding on January 1, 2027, with frequent recognition errors. This is a functional demonstration, not a complete all-class virtual acceptance test. The separate PCN2 build routed at 100 MHz (WNS +0.326 ns, WHS +0.015 ns, 75 reported DRC warnings/checks); the physical ESP32/device path was not revalidated. Start the virtual demo using `bash scripts/launch_cirkit.sh --live`; see [the setup guide](Documentation/cirkit_integration/README.md) and [the virtual circuit](https://app.cirkitdesigner.com/project/278547bd-b46b-4d09-9ea1-d59be17c03e9). The earlier DTW demonstration is historical. The v1.0.0 release is the reproducible baseline for future research; NanoQuant-inspired investigations are planned, not implemented. See [research roadmap](research/README.md).
