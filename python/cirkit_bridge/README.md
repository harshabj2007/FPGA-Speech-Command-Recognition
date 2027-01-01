# CNN-to-Cirkit bridge (virtual simulation only)

The FPGA performs live speech recognition. This bridge decodes the current TRC1 USB UART stream at 2 Mbaud using the existing local trace decoder, validates event/transport integrity and forwards only a compact command record. Raw PCM, MFCC features, scores and speaker-specific model parameters never enter the relay.

| File | Role |
|---|---|
| `uart_cirkit_bridge.py` | TRC1 gate, CMD1 framing, per-session authenticated encryption, HTTPS ntfy forwarding and self-test |
| `requirements.txt` | Python pyserial and cryptography dependencies |

CMD1 is 12 bytes, little-endian: magic `CMD1` (4), version 1 (1), winning class (1), segment ID (2), source flag (1; 0 live/1 synthetic), reserved zero (1), CRC16-CCITT-FALSE (2, covers first ten bytes). The relay uses AES-256-GCM, AAD `fpga-cmd-v2`, HMAC-SHA256-derived session keys, monotonically increasing sequence and a new random session/topic. This is incompatible with the archived DTW 20-byte relay and old simulation sketch.

The bridge ignores rejected/duplicate/stale events and stops forwarding on post-alignment CRC/continuity errors, dropped samples, FAULT or malformed DONE metadata. A bounded background network queue avoids blocking continuous serial reads; HTTP failure/queue overflow stops the session with no retry. A sent/in-flight message cannot be recalled. No calibrated unknown-speech rejection or actuation authorization is implied.

From project root:

```bash
"$PYTHON" -m pip install -r python/cirkit_bridge/requirements.txt
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --self-test
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --init-key
```

The operator confirmed a single synthetic command and a live FPGA-to-Cirkit demonstration on January 1, 2027; frequent recognition errors were reported and a completed all-class virtual acceptance test was not obtained. The new [launcher](../../scripts/launch_cirkit.sh) wraps the same bridge and sets `FPGA_CIRKIT_SESSION_FILE` to a private per-launch session path; direct CLI use retains the original session location.

Follow [the Cirkit setup guide](../../Documentation/cirkit_integration/README.md) for virtual circuit, session input and synthetic/live tests. Do not upload the simulation sketch to physical actuators, publish keys, or send raw audio to any topic.
