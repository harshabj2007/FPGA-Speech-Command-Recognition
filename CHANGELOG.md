# Changelog

## v1.0.0 — personalized FPGA recognition baseline

- Source-only INMP441 PCM acquisition and 2 Mbaud transport, with packet CRC and continuity checks.
- Matched fixed-point DSP reference and FPGA activity/segmentation, 16 kHz rational resampling, MFCC, temporal normalization and hierarchical INT8 CNN.
- Automated per-speaker enrollment, validation, training, export, integer simulation, isolated Vivado build and explicit activation/programming. No personal weights shipped.
- Optional physical diagnostic PCN2 UART and authenticated virtual Cirkit bridge with launcher.
- Mathematical technical report, setup/wiring guides, per-file documentation, reusable source-only tests and research contribution roadmap.
- Historical independent one-speaker result: 106/120 (88.33%), not 95%; new automated enrollment model: 10/12 model-selection holdout, not an independent test. No generalized or unattended physical actuation readiness claimed.

The former DTW recognizer is superseded. Historical investigations are described in the report; the v1.0.0 snapshot excludes old templates, bitstreams and private or historical capture archives. NanoQuant investigations are future work.
