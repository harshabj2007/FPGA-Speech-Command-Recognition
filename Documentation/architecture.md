# Personalized FPGA architecture

## 1. System boundaries

Acquisition and recognition configurations share the PCM capture and clocking logic. Acquisition streams raw microphone samples for offline training; personalized recognition runs the entire live DSP and inference pipeline on the FPGA. Python supplies speaker-specific model parameters offline and can diagnose hardware outputs, but is not a host classifier in the live control path.

## 2. Signal processing

| Stage | Implementation |
|---|---|
| Microphone | INMP441 I2S signed PCM24, nominal 100 MHz / 2048 = 48,828.125 Hz |
| Activity | Integer DC blocker, 1024-sample MAD window, hop 512, adaptive noise/energy and segment descriptors |
| History | Absolute sample-index ring, PCM24 truncated to PCM16, safe streaming of exclusive ranges |
| Resampling | PCM16 expanded back to PCM24; rational 1024/3125 to 16 kHz, finite 128-phase Q16 FIR bank, 62 active taps |
| Framing | 25 ms/400 samples with 10 ms/160-sample hop; periodic Hann Q17; zero-pad to 512 |
| Spectral features | Fixed-point radix-2 FFT512, power spectrum, 40 sparse Mel filters, log LUT and DCT-II C1–C16 in Q17 |
| Normalization | Per-utterance per-channel mean and variance, sigma floor, 48-frame linear interpolation, INT8 scaled by 30 and clipped to ±126 |

The ratio 16,000 / 48,828.125 equals 1024/3125 exactly. The practical bank approximates centered FIR interpolation/decimation with future-sample look-ahead and flush behavior. The software reference uses the same integer arithmetic and generic coefficient tables. See [DSP verification](../python/signal_processing/README.md) and [RTL inventory](../fpga/personalized/rtl/README.md).

## 3. Temporal and hierarchical recognition

A normalized utterance is a matrix of 48 time positions by 16 cepstral coefficients. The two training branches use temporal Conv1d stages (16→16→24→24 channels, kernels 5/3/3), ReLU and max pooling after each convolution. Each stage halves time length; the final feature map has 6 temporal positions × 24 channels.

The action branch emphasizes the prefix using the first four pooled positions. The hierarchical device branch uses appliance/type and number heads from separate temporal windows; the allowed combinations are three lights, two fans and TV without a number. The integer log-add LUT supports conditional score fusion. Choosing the action and device maxima gives class ID = 2 × device index + action index (ON=0, OFF=1). It is not speaker verification: any suitable input can be assigned one of the supported commands. The system lacks a calibrated semantic rejection mechanism.

The default training recipe initializes new weights and uses balanced speaker enrollment; only the last block is for model selection. Small temporal/feature augmentation and quantization calibration support the offline model creation. Inference reads 8,944 weight bytes, 136 bias words, 12 multiplier words and 4,097 logadd table entries. Fixed generic DSP ROMs and the user-specific generated model bundle are distinct.

## 4. Diagnostics and protocol boundaries

| Wire format | Configuration | Purpose |
|---|---|---|
| Counter bytes | UART diagnostic, 2 Mbaud | Modulo-256 link stress |
| PCM1, 800 bytes | Raw acquisition, 2 Mbaud | 256 PCM24 samples with CRC and sample continuity information |
| TRC1, 860 bytes | Current recognition, 2 Mbaud | 256 PCM24 samples and optional event snapshot including exact CRC/logits |
| PCN2, 44 bytes | Optional separate peripheral integration candidate, 115200 baud | Diagnostic results on PMOD C; local ESP32 parser |
| CMD1, 12 bytes | Host encrypted ntfy relay | Class/segment/source only; virtual simulator |

See [acquisition format](../fpga/acquisition/README.md) and [TRC1 format](../fpga/personalized/README.md). Physical replay recomputes features and scores using hardware-selected segments; transport integrity and numerical agreement are distinct from correct spoken labels.

## 5. Verification history

All accuracy figures below are single-speaker results with different purposes. They must not be pooled or interpreted as a generalized accuracy guarantee.

| Metric | Earlier retained model (historical) | Fresh automated enrollment build |
|---|---:|---:|
| Independent Python integer test | 106/120 (88.33%) | Not performed |
| Live FPGA development pilot | 8/12 (66.67%) | Not performed |
| Live trace Python/FPGA exact DONE events | 22/22 | Not performed |
| Enrollment holdout integer classification | Not compared here | 10/12 (83.33%) |
| Classifier RTL vs integer Python | Earlier regressions | 12/12 winners; 24/24 action logits; 72/72 device scores |
| Slice LUTs | 13,819 | 13,812 |
| Slice registers | 11,952 | 11,940 |
| BRAM tiles | 52.5 / 75 | 52.5 / 75 |
| DSP | 25 / 120 | 25 / 120 |
| Routed WNS / WHS at 100 MHz | +0.032 / +0.004 ns | +0.380 / +0.009 ns |
| TNS / THS | 0 / 0 ns | 0 / 0 ns |
| DRC checks/warnings | 75 reported, no errors | 74 reported, no errors |

Fresh model verification completed January 1, 2027 (Vivado 2026.1). It reused 60 development/enrollment clips (48 fitting and 12 model-selection holdout), validated all 60 PCM/WAV hashes, legal VAD and uniqueness, generated a new ROM bundle and bitstream. Its CNN simulation took 708481 clocks per vector (~7.085 ms at 100 MHz); acquisition, VAD, DSP and packet timing are excluded. No independent data used during fitting or model selection.

Earlier physical trace: 36,984 valid TRC1 packets, zero invalid/gap packets or dropped samples, 22 exact DONE events and two non-DONE events not scored. Its pilot included one no-event trial, three multiple-event trials and nine events outside trial windows. The operator reported intermittent microphone wiring disturbance, without established attribution. Different prior candidate pilots must not be substituted for this result.

Fresh route DRC includes CHECK-3 rule limits, DPIP-1 (31), RBOR-1 (1), REQP-1839 (20 reported) and REQP-1840 (20 reported). The last two concern asynchronous reset/control on RAM inputs, and reported counts are capped. The design meets reported clock timing, but remaining warnings and narrow hold margin deserve further engineering work. XDC does not establish verified external microphone input/output delays. No claims of safe actuation, generalization, power measurement or fresh physical accuracy.

## 6. Reproduction and evidence

Use [PERSONALIZATION.md](../PERSONALIZATION.md). The per-user build writes its own reports under private run-local verification, including classifier simulation, build log, synthesis/implementation timing/utilization, DRC and bitstream checksum. The active model is changed only by explicit activation; board programming is separate. The old physical reports and recordings remain private historical evidence; they do not verify the new model. Publication must include source and approved generic DSP constants only.

## 7. Restored peripheral paths

The original DTW virtual integration was demonstrated historically. The new [TRC1-to-Cirkit bridge](cirkit_integration/README.md) and [separate PCN2 diagnostic output](../fpga/peripheral_integration/README.md) preserve the device mapping without rerunning inference on host/ESP32. Local protocol tests and RTL lint passed. The optional PCN2 build routed at 100 MHz on January 1, 2027: WNS +0.326 ns, WHS +0.015 ns, 14,211 LUTs, 12,343 registers, 52.5 BRAM tiles, 25 DSPs, and 75 reported DRC warnings/checks (including rule limits). The bitstream checksum and routed T6/LVCMOS33 output were checked. Physical ESP32 firmware compilation and physical device actuation were not revalidated. The operator confirmed a single synthetic command and live FPGA-to-Cirkit forwarding, reporting frequent recognition errors; no complete all-class virtual acceptance data or fresh accuracy is claimed. The classifier and optional board design are separate from the transport demonstration.
