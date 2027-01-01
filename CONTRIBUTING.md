# Contributing

This project welcomes signal-processing, embedded-ML, FPGA and verification contributions. The v1.0.0 baseline is a personalized twelve-command recognizer, not unrestricted ASR or speaker authentication. We value reproducible negative results as well as improvements.

## Start here

1. Read [the system architecture](Documentation/architecture.md) and [technical report](Documentation/technical-report.pdf).
2. Follow [SETUP.md](SETUP.md) and [PERSONALIZATION.md](PERSONALIZATION.md). Do not assume that the author's checkpoints, enrollment or bitstream exist.
3. Check [research directions](research/README.md). Discuss a proposed architectural or algorithmic change in an issue before implementing it. Pick a focused task, create a branch from the current main or v1.0.0 baseline, and open a pull request mentioning the issue.
4. Run the relevant tests. Include the exact command, tool version, outcome and limiting assumptions. Do not upload private test input, a generated model, logs containing private paths, or credentials.

## Entry points

| Area | Suggested first task | Where |
|---|---|---|
| DSP and fixed point | Derive/measure filter response, rounding error, alias rejection, FFT/window and feature alternatives | [Numerical references](python/signal_processing/README.md) |
| Model design | Quantization-aware training, temporal feature ablation, compact architectures, independent evaluation | [Training and integer model](python/speech_recognition/README.md) |
| NanoQuant paper investigation | Read the paper, extract reproducible claims, propose comparable small-model experiments | [Research plan](research/nanoquant/README.md) |
| RTL | Improve BRAM scheduling, DSP pipelining, boundary checking and timing | [RTL inventory](fpga/personalized/rtl/README.md) |
| Verification | Add deterministic or independently licensed fixtures; test arithmetic, UART and stage equivalence | [Testbenches](fpga/personalized/testbenches/README.md) |
| Integration | Improve diagnostics, error reporting, portability and authenticated virtual transport | [Cirkit guide](Documentation/cirkit_integration/README.md) |
| Documentation | Correct equations, explain assumptions and provide reproducible figures | [Report source](Documentation/latex-source/README.md) |

## Verification before submitting

Use the applicable commands below. The tools indicated in SETUP.md must be installed. Keep physical actuators disconnected.

- bash scripts/setup_environment.sh --check
- python python/acquisition/test_pcm_protocol.py
- bash fpga/acquisition/scripts/run_uart_diagnostic_sim.sh
- bash fpga/acquisition/scripts/run_pcm_acquisition_sim.sh
- bash fpga/personalized/scripts/run_vad_equivalence.sh
- bash fpga/personalized/scripts/run_trace_tests.sh
- bash fpga/peripheral_integration/scripts/run_peripheral_sim.sh
- For model/RTL changes, enroll locally, train and run bash scripts/personalize.sh simulate "$RUN". If routing is applicable, run the build flow and include aggregate timing, utilization and DRC (not the generated artifact).
- For Markdown/LaTeX changes, verify relative links and compile with bash Documentation/latex-source/build_report.sh.
- Run bash scripts/audit_release.sh in the Git checkout and inspect the staged diff.

The report's historical 106/120 independent result is not a benchmark all users can reproduce from shared audio (we intentionally do not ship it). Do not tune on independent-test labels. Report all-trial accuracy, legal-segment accuracy, action/device error breakdown, rejection/false accepts, per-class counts, and the test population. Keep enrollment/model-selection and evaluation data separate. Distinguish simulated INT8 from exact integer reference, RTL parity, route closure and physical recognition.

## Implementation expectations

- Make small, reviewable changes with descriptive commit messages and matching documentation.
- Keep live inference on FPGA; do not silently substitute a host classifier.
- Preserve arithmetic semantics (scale, rounding, saturation, signed widths, accumulator bounds) and protocol compatibility, or explicitly document/version changes.
- Provide a Python reference and vector tests for any altered RTL arithmetic. Compare the actual synthesized/implemented device only at the same clock and constraints.
- Do not enable speech-only physical actuation. Diagnostic/virtual operation is the supported baseline.
- Do not publish raw voice, derived speaker features, weights, private model ROMs, generated bitstreams, enrollment manifests, private receipts or session keys. Generic DSP coefficient memories and deterministic testbenches are allowed after review.
- Only contribute material you have rights to distribute, with attribution; see [LICENSE-SCOPE.md](LICENSE-SCOPE.md). Mention AI assistance where it materially affects the contribution and verify the result independently.
- Be constructive: explain the problem, support claims with evidence, review the work rather than the person, and respect participant privacy.

## Pull request checklist

- [ ] Scope and motivation described; baseline identified.
- [ ] Reproduction instructions and tests, including limitations.
- [ ] No private data/credentials, unsupported accuracy claims or undisclosed third-party assets.
- [ ] Relevant README/report updated; no unintended changes to unrelated files.
