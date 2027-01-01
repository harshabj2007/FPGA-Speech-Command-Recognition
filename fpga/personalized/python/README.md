# Recognition board host diagnostics

Use the personalized diagnostic bitstream with actuators disconnected. These utilities monitor/replay results; no live command decision or peripheral actuation is performed by the host.

## Files

### `trace_protocol.py`

TRC1 decoder, accepts fragmented byte chunks, checks 860-byte alignment, CRC32, header/event consistency, sequence/index gaps and dropped sample counts. Yields packet metadata, signed PCM24 bytes and optional event (including begin/end indices, feature CRC/count, logits and scores). Tracks transport counters. Imported by live check, pilot and replay. Not a CLI.

### `check_live_pcm.py`

Reads TRC1 at 2 Mbaud and prints five one-second quiet windows and five speech windows (no inter-phase prompt). Checks sample count, range, AC RMS, -1 fraction and constant signal plus aggregate packet counters. Helps debug microphone wiring or no-event behavior; does not assert voice quality/recognition accuracy.

```bash
python fpga/personalized/python/check_live_pcm.py --port /dev/ttyUSB1
```

### `run_trace_pilot_manual.py`

Randomizes balanced command trials with reproducible seed, waits for Enter before each trial, settles quietly then displays SPEAK NOW. Captures raw TRC1 data and event/trial metadata locally, classifies correct/wrong/no/multiple results and counts events outside trial windows. Use one utterance per trial; do not change thresholds based on an independent test.

```bash
python fpga/personalized/python/run_trace_pilot_manual.py --port /dev/ttyUSB1 --repeats 1 --window 8 --settle 2
```

Outputs local timestamped capture under `fpga/personalized/verification/trace_pilot/`, including `wire.bin`, events/trials JSONL, metadata and summary. Raw trace contains microphone audio and is private.

### `replay_trace.py`

Reconstructs continuous signed PCM24 from the wire capture. Rejects invalid/gapped/dropped transport. For DONE events whose range is fully captured, recomputes hardware-matched integer features and CNN output using the **matching active local** parameters and generic DSP working ROMs; compares CRC/count, action/device outputs and winner. Optionally writes individual selected WAVs for listening; outputs replay comparison JSON alongside capture.

```bash
# Replace CAPTURE with the local path printed by the pilot script.
python fpga/personalized/python/replay_trace.py "$CAPTURE" --write-wav
```

Replay is not fitting and should not score historical captures with newly activated weights. It uses the hardware-selected segments, so exact agreement does not independently establish power-on VAD state or semantic correctness. Capture may begin partway through a packet or after a segment began.

### `read_diagnostic.py`

Legacy **PCN2** 44-byte result-record decoder using CRC16, at 115200 baud; defines the shared class ordering imported by TRC1 tools. Standalone CLI is for a matching PCN2 stream (including the optional separate peripheral integration build), not current TRC1. It never authorizes actuation.

```bash
# Only for a matching PCN2 binary capture:
python fpga/personalized/python/read_diagnostic.py --file old_pcn2_capture.bin
```

## Workflow

Program the correct active personalized diagnostic bitstream, confirm microphone PCM, run the manual pilot and replay against matching model. Test quiet/noise and other speech before contemplating actuation. No UART output here is a safe actuator authorization signal.
