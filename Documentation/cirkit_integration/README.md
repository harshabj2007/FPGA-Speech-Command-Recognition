# Physical FPGA to virtual Cirkit smart home

The earlier DTW configuration demonstrated a live encrypted ntfy relay on December 28, 2026. The replacement CNN bridge preserves the transport concept and all 12 device/action mappings. On January 1, 2027, the operator confirmed a successful synthetic LIGHT1_ON delivery and a live FPGA-to-Cirkit demonstration through the replacement CNN bridge. Live recognition was reported to be frequently inaccurate. This verifies the communication path, not all 12 live command mappings or a new accuracy measurement. The batch synthetic acceptance helper produced inconsistent results and is not part of the release workflow.

## Architecture

INMP441 → FPGA signal processing + integer CNN → TRC1 USB UART (2 Mbaud) → local Python event gate → encrypted command-only HTTPS/ntfy WebSocket → **simulated** ESP32 → three LEDs, two simulated motor channels, SH1106 OLED.

No laptop/ESP32 speech inference. No PCM or personalized features/models sent to ntfy. The separate physical PCN2 PMOD path is documented in [ESP32](../../esp32/README.md).

## Setup

1. Open the existing Cirkit circuit (ESP32, SH1106, three LEDs, DRV8833 motor channels). Use the updated [simulation sketch](../../esp32/cirkit_simulation/cirkit_simulation.ino). Do not keep the old DTW sketch.
2. Reuse the circuit wiring: LED GPIO18/19/23, motor A/B 25/26 and 32/33, sleep 13, I2C SDA21/SCL22. For the virtual DRV8833, use the existing GPIO-controlled sleep configuration. SH1106 is the simulator controller; the physical board may use SSD1306.
3. Install Adafruit GFX, Adafruit SH110X, ArduinoJson (v7 API), WebSockets by Markus Sattler in the simulation environment. ESP32 Arduino supplies WiFi and mbedTLS. Compile/run in Cirkit; no physical board upload.
4. On the laptop, from project root with the acquisition Python environment selected (each independent shell needs its own environment):

```bash
export PYTHON="$HOME/.venvs/scientific/bin/python"  # or the environment you installed
"$PYTHON" -m pip install -r python/cirkit_bridge/requirements.txt
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --self-test
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --init-key
```

## Command mapping

| Classes | Virtual effect |
|---|---|
| 0 / 1 — LIGHT1_ON / OFF | LED1 on / off (GPIO18) |
| 2 / 3 — LIGHT2_ON / OFF | LED2 on / off (GPIO19) |
| 4 / 5 — LIGHT3_ON / OFF | LED3 on / off (GPIO23) |
| 6 / 7 — FAN1_ON / OFF | Motor A run / stop (GPIO25/26) |
| 8 / 9 — FAN2_ON / OFF | Motor B run / stop (GPIO32/33) |
| 10 / 11 — TV_ON / OFF | OLED status display on / blank |

Use the enrollment vocabulary (e.g., “turn on light one”, “turn off fan two”, “turn on TV”). This table specifies the mapping implemented in firmware, not a measured success rate. The controller applies the authenticated winning class, which can differ from the spoken phrase.

## Recommended: two-window launcher (Linux desktops)

The [launcher](../../scripts/launch_cirkit.sh) opens the [project circuit](https://app.cirkitdesigner.com/project/278547bd-b46b-4d09-9ea1-d59be17c03e9), then creates two separate windows using the system's preferred terminal. It uses the original verified single-command/live bridge instead of the experimental batch runner. It does not flash the FPGA, upload the sketch, start the simulation, or automatically enter credentials.

First-time setup: open the virtual circuit, load the supplied updated firmware, program the personalized FPGA bitstream for live use, and connect the INMP441 and USB UART. A physical ESP32 is **not** required. For synthetic mode even the FPGA is unnecessary.

From project root, choose one mode:

```bash
export PYTHON="$HOME/.venvs/scientific/bin/python"  # select your own environment
bash scripts/launch_cirkit.sh --check
bash scripts/launch_cirkit.sh --test LIGHT1_ON   # optional communication smoke test
# For real voice recognition instead:
bash scripts/launch_cirkit.sh --live --port /dev/ttyUSB1
```

1. In the browser, select the prepared circuit and start or restart simulation. Wait for WiFi and the firmware prompt `Waiting for encrypted ntfy session input (KEY SESSION).`
2. In **Terminal 2**, wait for its single private credential line. Copy only that line to the Cirkit serial monitor and send it with a newline. Do not share the string, add it to code, or save it in screenshots.
3. Confirm the simulator displays `WebSocket connected; waiting for encrypted ntfy results.`
4. Return to **Terminal 1** and press Enter once. In synthetic mode this sends the selected class directly; in live mode wait for the UART listener message, then speak a command once and observe the result.
5. Stop the bridge with Ctrl+C in Terminal 1 when done. Restart the simulator and launcher together for a fresh session. Terminal 2 can be closed after the credentials are entered. Do not start competing serial readers or another launcher during a live session.

The default URL is the supplied [smart-home circuit](https://app.cirkitdesigner.com/project/278547bd-b46b-4d09-9ea1-d59be17c03e9). Use `--url` or `CIRKIT_URL` for a different Cirkit project, or `--no-browser` if already open. The browser is opened with `xdg-open`. The terminal is selected using `xdg-terminal-exec` (the configured desktop default), then `TERMINAL`, `x-terminal-emulator`, a desktop-specific fallback, or another installed terminal. Override explicitly with `--terminal ptyxis` or `CIRKIT_TERMINAL=konsole`, for example; the override must be an executable name or path, not a shell command string. On the author's current Ubuntu configuration, XDG selects Ptyxis with its new-window action. Run `--check` to see the chosen launcher without opening any windows. Linux graphical environments are supported; on other platforms or unsupported terminals, follow the manual steps below. The exact circuit-sharing permissions must still be verified before publication.

The launcher gives each invocation a new private temporary session file; Terminal 2 waits for this particular file, never for an earlier session. The long-lived dedicated relay key remains outside the repository. No session credentials are placed in the browser URL, shell command arguments, or saved reports. Terminal/clipboard history may still contain the copied string; handle it privately.

## Synthetic test (no FPGA needed)

Terminal 1:

```bash
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --test --command LIGHT1_ON
```

Terminal 2 with the same environment:

```bash
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --session-input
```

Paste that private runtime line into the simulated ESP32 serial monitor only; don't paste it into a chat, commit it or save it in the sketch. Wait for the simulator's WebSocket connected message, then press Enter in terminal 1. Expect an authenticated synthetic CMD1 LIGHT1_ON and visible simulated LED response. Restart the simulator and bridge together with a fresh session before each subsequent test; `--command` accepts all 12 canonical names.

## Manual live CNN test

Program the **existing personalized diagnostic** bitstream (or the separate integration candidate after route review). Keep any physical actuators disconnected. Close other serial readers, verify the microphone, and then:

```bash
"$PYTHON" python/cirkit_bridge/uart_cirkit_bridge.py --live --port /dev/ttyUSB1
```

Start/restart simulation; use the session-input command in a second terminal, paste the runtime line, wait for connection, press Enter in the bridge, and speak a supported command once. Confirm virtual device changes and record correct, wrong, missed, multiple and outside-trial events. This is separate from the classifier's earlier physical accuracy results. Stop with Ctrl-C; restart both endpoints with a new session to resume.

## Evidence and troubleshooting

- Observed: independent ntfy HTTPS-to-WebSocket encrypted packet delivery, single synthetic command delivered to Cirkit, and live FPGA speech result forwarding to simulated peripherals. Operator-confirmed on January 1, 2027; no complete quantitative virtual test log or 12/12 device qualification was collected.
- In synthetic mode the shown class is generated by Python, not recognition. No speaking is needed.
- HTTP 200 is publisher acceptance, not proof Cirkit received anything. Look for an authenticated CMD1 line and the actual simulated device response.
- If Terminal 2 says no fresh session, check Terminal 1 for a startup error; do not reuse the previous credentials. Restart both endpoints.
- If WebSocket is disconnected, restart the simulator and launcher; do not press Enter before the new connection. If connected but no commands arrive, check the bridge output for a transport fault; repeat the original single-command test in a fresh session. A batch acceptance script was inconsistent, so we do not claim full synthetic or live command coverage.
- Live errors may be misclassification, VAD/no-event, or transport failure. A correctly forwarded wrong prediction is not a correct recognition. This demonstration does not establish 95% accuracy.
- Physical PCN2 is a separate, routed diagnostic interface. Physical ESP32 compilation, application and device operation were not revalidated in this release.

## Security and limits

The encrypted command-only protocol uses a fresh 128-bit random session/topic, independent local runtime key (`~/.config/fpga-cirkit/cnn-relay-key` with mode 600), HMAC-derived AES-256-GCM session key and monotone counter. HTTPS publishing uses normal TLS verification; the archived Cirkit WebSockets client uses SSL without verified server certificate in the simulated environment. Application authentication helps reject forged messages without the session key, but cannot hide topic timing, prevent delivery disruption or protect against a compromised simulator/provider receiving the runtime key. Use a dedicated simulation-only key. ntfy caching and Firebase are disabled, no retries; a delivery in progress cannot be recalled. On simulator disconnect all simulated outputs are turned off. Replay counter resets with a simulator reset: always start a fresh session. No automatic physical actuation, semantic rejection guarantee, or household safety claim.
