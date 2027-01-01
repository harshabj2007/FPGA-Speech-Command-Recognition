# Personalized recognition RTL

All modules belong to the current recognition source tree. Some stage names/comments originated in earlier design investigations; the module names in source, not filenames or historical stage labels, control elaboration. The live chain is integrated by `personalized_trace_top`; `cnn_diagnostic_uart.sv` is reused by the optional separate PCN2 diagnostic peripheral top, not the active USB trace output.

## Audio capture, VAD and segment management

| File | Detailed role |
|---|---|
| `i2s_mic_receiver_core.v` | Produces microphone serial clock and word select from 100 MHz and captures signed PCM24 plus one-clock sample-valid pulse. Shared with acquisition configuration. Nominal sample interval 2048 clocks. |
| `dc_mad_frontend.sv` | Removes baseline DC with the fixed integer filter, forms 1024-sample MAD windows at 512-sample hop using a running sum and memory scan, outputs signed filtered audio, MAD and absolute frame-end index. Checks physical ingress overrun. |
| `personalized_activity_detector.v` | Frame-domain integer energy/noise tracking and hysteresis, uses 64-frame calibration and onset/release counters. Produces start/end/active flags and threshold state. |
| `adaptive_segment_bounds.sv` | Converts VAD transitions into exclusive segment descriptors, handles adaptive tail (reachable lengths 0, 4, 12 hops) and merge/anchor rules, and exposes conservative read limits. Pipelined comparison/control preserves the frozen policy. |
| `personalized_vad_frames.sv` | Connects frame-level detector and adaptive bounds; exposes processed/active status and segment/stream events. |
| `personalized_vad_pcm.sv` | Wraps DC/MAD frontend and frame-domain VAD for continuous PCM24 ingress. Outputs descriptors and error state. |
| `pcm_history_ring.v` | BRAM-oriented circular sample history; truncates PCM24 to signed PCM16, stores by absolute sequence with wraparound, checks requested read age and stale/missing data. |
| `adaptive_pcm_streamer.sv` | Streams chronological PCM16 from history using START/PCM/END/ABORT transactions, ready/valid handshake and absolute indices; supports pending plus active descriptor and safe watermark without reading an undecided tail. |
| `live_pcm_cnn_top.sv` | Integrates VAD, raw history, streamer and utterance CNN pipeline. Propagates result/error/busy and exposes exact accepted segment/feature trace signals to the board observer. |

## Resampling and fixed-point feature extraction

| File | Detailed role |
|---|---|
| `pcm_segment_resampler_bridge.sv` | Accepts segment START/PCM/END/ABORT stream; converts PCM16 back to PCM24 by left shift, schedules resampler input, handles flush/end and transaction state. |
| `rational_resampler_q16.sv` | Nominal 48,828.125 Hz → 16 kHz (1024/3125); centered 62-tap FIR approximation using 128 phases × 64 stored Q16 taps, sample ring and shared MAC. Requires future samples/flush; not zero-latency. |
| `frame_hann_q17.sv` | Frames 16 kHz PCM with 400-sample periodic Hann, 160-sample hop, Q17 coefficients and 112 zeros to make 512 FFT inputs. Drops incomplete trailing frames. |
| `fft512_q17.sv` | Radix-2 DIT FFT, bit-reversed input addressing, nine stages scaled by two, natural-order bins 0–256. Q17 twiddles, signed 24-bit real/imaginary output, rounding/saturation in butterflies. |
| `power_mel40_q30.sv` | Forms power from FFT complex bins, weights spectrum with 40 Mel filters using generic Q17 taps, produces unsigned 48-bit Q18.30 energies. |
| `log_dct16_q17.sv` | Approximate natural log using mantissa LUT and exponent contribution, then DCT-II for C1–C16. Outputs signed 32-bit Q17 cepstral stream. |
| `mfcc_extraction_pipeline.sv` | Interconnect module `stage7i_cdef_top` joining Hann, FFT, power/Mel and log/DCT. Streams frame/coefficient indices and valid/error signals. |
| `utterance_norm_interp_q17.sv` | Computes per-channel mean/variance, sigma floor, time interpolation to 48 frames, scaled normalized INT8 (±126) and divider/rounding pipeline. |

## CNN inference and integration

| File | Detailed role |
|---|---|
| `utterance_norm_cnn_top.sv` | Receives complete Q17 cepstral stream, checks ordering and length, normalizes and writes 768 feature values to integer CNN, exposes result and faults. |
| `personalized_fusion_int8.sv` | Sequential/timing-pipelined synchronous-memory integer CNN; reads local 8-bit weights, biases, multipliers and logadd LUT, performs conv/pool/linear stages, action logits and hierarchical device score fusion. Returns winner 0–11, two action logits and six device scores. |
| `pcm_utterance_cnn_top.sv` | Segment transaction controller; connects PCM bridge/resampler, MFCC, cepstral storage/replay, normalization and CNN. Limits frames and rejects invalid-length/malformed segments. |
| `personalized_trace_top.sv` | Board top: startup reset, microphone, live PCM recognizer, trace observer, FIFO, packetizer and USB UART; LED indicators, no actuator output. |

## Diagnostic telemetry

| File | Detailed role |
|---|---|
| `pcm_fifo.sv` | 1024 PCM24 samples with absolute 64-bit indices; FIFO load/pop, simultaneous transactions and persistent drop count. Feeds packet encoder. |
| `trace_observer.sv` | Nonintrusively observes accepted segment START/END indices and exact feature bytes, computes CRC32/count and snapshots DONE/REJECT/FAULT fields including scores. |
| `trace_packet_encoder.sv` | Packs TRC1 860-byte frames containing PCM, sequence/gap/drop fields, optional event snapshot and CRC32. |
| `uart_tx_8n1.v` | Generic 8N1 serializer; `CLKS_PER_BIT=50` in active 2 Mbaud board configurations. One-cycle send/done, busy handshake. |
| `cnn_diagnostic_uart.sv` | Earlier PCN2 44-byte result encoder with CRC16 and default 115200 baud. Not compatible with TRC1; retained source helper. |

## How to use RTL

Do not synthesize a single source file as a full system. Use [the FPGA build scripts](../scripts/README.md) for the board, which elaborate the declared top and use the required generic and enrollment-specific memories. The [enrolled-model testbench](../testbenches/README.md) drives the classifier with exported vectors. Acquisition shares the I2S and UART sources directly. The numerical DSP references live in [python/signal_processing](../../../python/signal_processing/README.md).

When editing a module, verify its handshake, indices, rounding/saturation, RAM inference and cycle behavior, run unit/RTL equivalence tests, synthesize/route at 100 MHz and inspect DRC and physical trace. Do not relax timing or alter frozen arithmetic without updating the reference pipeline and qualification.
