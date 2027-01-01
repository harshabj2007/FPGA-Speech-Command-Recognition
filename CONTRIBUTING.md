
# Contributing

Contributions from students, researchers, engineers and FPGA enthusiasts are welcome.

This project provides a personalized, FPGA-based speech recognition system for smart-home demonstrations. Our objective is to explore resource-efficient signal processing, hardware-accelerated machine learning and embedded system design.

Both successful improvements and well-documented negative experimental results are valuable.

## Getting Started

1. Read the [technical report](Documentation/technical-report.pdf).
2. Understand the [system architecture](Documentation/architecture.md).
3. Follow the [environment setup](SETUP.md) and [personalization guide](PERSONALIZATION.md).
4. Explore the source directories and their respective README files.
5. Open an issue describing your proposed contribution before making substantial architectural changes.


## Areas of Contribution

| Research Area | Potential Investigations |
|---|---|
| Signal Processing | Polyphase FIR optimization, window functions, FFT architectures, Mel filter banks and cepstral feature selection |
| Speech Recognition | Alternative classifiers, temporal modeling, speaker adaptation and recognition accuracy |
| Acoustic Robustness | Noise tolerance, microphone positioning, voice activity detection and utterance segmentation |
| Unknown-Speech Rejection | Confidence estimation, unsupported command rejection and false acceptance analysis |
| Model Optimization | Quantization, pruning, knowledge distillation and memory-efficient neural networks |
| FPGA Architecture | Parallel processing, pipelining, BRAM optimization, DSP utilization, timing closure and DRC resolution |
| FPGA-Only Control | Migration from the hybrid FPGA–ESP32 architecture to FPGA-native peripheral control |
| Performance Analysis | End-to-end latency, power consumption, computational efficiency and hardware resource trade-offs |
| Experimental Validation | Independent evaluation across speakers, recording sessions and acoustic environments |
| Verification | Numerical equivalence, RTL testbenches, physical hardware validation and fault detection |
| Integration | Improved virtual demonstrations, portability and diagnostic interfaces |
| Documentation | Mathematical derivations, literature reviews and reproducible experimental methodologies |

### Open Research Problems

The v1.0.0 implementation establishes a reproducible baseline rather
than a final solution to every research problem.

The historical independent recognition accuracy of 88.33% applies
to one enrolled speaker. Recognition performance may vary with
speaker characteristics, enrollment quality and recording conditions.

Contributors are encouraged to investigate these limitations through
controlled experiments, mathematical analysis and reproducible
hardware verification.

Both successful improvements and well-documented negative results
are considered valuable contributions.

## FPGA-Only Control Architecture

The current implementation separates recognition and peripheral control:

    Microphone → FPGA → ESP32 → Peripherals

A potential research direction is to eliminate the ESP32 from the physical control path:

    Microphone → FPGA → Peripheral Interfaces → Peripherals

This would involve investigating:

- FPGA-based command decoding and control state machines.
- GPIO-based LED control.
- Hardware PWM generation for motor controllers.
- I2C master architecture for OLED displays.
- Peripheral scheduling and resource sharing.
- Reset behavior, fault handling and safe default output states.
- Resource utilization and timing comparisons against the hybrid implementation.

The proposed architecture should retain suitable external electrical interfaces and motor drivers. FPGA GPIO must not directly drive motors or household electrical loads.

This is a proposed research direction, not an implemented or validated capability of v1.0.0. Physical actuator validation must be conducted separately from speech recognition.

## Experimental Methodology

Contributors proposing algorithmic improvements should:

1. Establish a reproducible baseline.
2. Explain the mathematical motivation for the proposed method.
3. Evaluate the method using controlled experiments.
4. Separate training, validation and independent test datasets.
5. Compare numerical accuracy, memory requirements and computational complexity.
6. Verify fixed-point arithmetic before implementing FPGA hardware.
7. Document limitations and unsuccessful experiments.

The historical independent recognition accuracy of 88.33% applies to one enrolled speaker and must not be interpreted as a generalized performance guarantee.

## Verification

Run the relevant tests before submitting changes:

```bash
bash scripts/setup_environment.sh --check

python python/acquisition/test_pcm_protocol.py

bash fpga/personalized/scripts/run_vad_equivalence.sh

bash fpga/personalized/scripts/run_trace_tests.sh

bash fpga/peripheral_integration/scripts/run_peripheral_sim.sh

bash scripts/audit_release.sh
```

Additional RTL, synthesis, implementation and physical tests should be performed when applicable.

Clearly distinguish Python evaluation, RTL simulation, routed timing results and physical hardware measurements.

## Privacy and Licensing

Do not publish:

- Personal voice recordings.
- Speaker-derived feature captures.
- Personalized model parameters or generated ROMs.
- Generated bitstreams.
- Private enrollment manifests or credentials.

Only contribute material you have permission to distribute.

Refer to [LICENSE-SCOPE.md](LICENSE-SCOPE.md) for licensing and attribution requirements.

## Pull Request Guidelines

- Create a separate branch for your contribution.
- Explain the problem and proposed solution.
- Include mathematical justification where applicable.
- Provide reproducible test results.
- Update relevant documentation.
- Disclose material AI assistance.
- Avoid introducing unrelated changes.

All contributions should preserve the reproducible v1.0.0 baseline unless an architectural change is explicitly proposed and reviewed.
