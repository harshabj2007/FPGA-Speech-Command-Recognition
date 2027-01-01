# Technical documentation

This directory explains the current source-only personalized FPGA architecture and measured verification scope.

| File | Purpose |
|---|---|
| [technical-report.pdf](technical-report.pdf) | Compiled section-based mathematical technical report |
| [latex-source/](latex-source/README.md) | Mathematical technical report, source and PGFPlots data |
| [hardware/](hardware/README.md) | Physical wiring, PMOD diagram, microphone and ESP32 pin assignments |
| [cirkit_integration/](cirkit_integration/README.md) | Virtual ESP32 setup, encrypted CNN result relay and test procedures |
| [architecture.md](architecture.md) | Signal chain, numerical design, model architecture, protocol differences and evaluation results |
| [ai_assistance.txt](ai_assistance.txt) | Historical consolidated AI assistance disclosure; not an exhaustive verbatim transcript |

## Implementation references

- [FPGA overview](../fpga/README.md), [acquisition](../fpga/acquisition/README.md), [recognition RTL](../fpga/personalized/rtl/README.md), [build and programming](../fpga/personalized/scripts/README.md).
- [Python overview](../python/README.md), [DSP numerical investigations](../python/signal_processing/README.md), [enrollment and integer model](../python/speech_recognition/README.md).
- [Per-speaker reproduction guide](../PERSONALIZATION.md), [data policy](../data/README.md), [licensing and attribution](../LICENSE-SCOPE.md).

The earlier DTW-based technical report/PDF, LaTeX and earlier DTW Cirkit documentation are historical, not specifications of the replacement architecture. The [current mathematical report source](latex-source/main.tex) includes derivations, numerical investigations, and aggregate evidence. Build and review the PDF using the [report guide](latex-source/README.md). Keep raw recordings, personal model provenance and individual traces private; only aggregated evidence is summarized here.
