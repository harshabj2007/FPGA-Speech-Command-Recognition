# Physical hardware and wiring

This guide covers the Real Digital Boolean Board (Spartan-7 XC7S50-CSGA324-1), INMP441 microphone, and optional physical ESP32 diagnostic receiver. The FPGA completes audio DSP and recognition; the ESP32 is only a peripheral controller. The [virtual Cirkit path](../cirkit_integration/README.md) does not require a physical ESP32, motor driver or actuators.

## 1. Locate the FPGA PMOD signals

The microphone uses PMOD A and the result UART uses PMOD C. Verify the board revision, orientation and connector markings against the manufacturer’s board documentation.

The letters and numbers (for example B13 and T6) are **FPGA package-pin labels**, not ordinary header pin numbers. The active XDC files, together with the board documentation, specify the logic signals.

## 2. INMP441 to FPGA (PMOD A)

Use this connection for both the raw recording/acquisition configuration and the personalized recognition configuration. Switch off/unplug the boards before moving wires.

| INMP441 label | Boolean Board connection | Direction / purpose |
|---|---|---|
| VDD | PMOD A 3V3 | Microphone supply |
| GND | PMOD A GND | Common signal ground |
| SCK / BCLK | PMOD A B13 | FPGA output, I2S bit clock |
| WS / LRCLK | PMOD A A13 | FPGA output, word select |
| SD / DOUT | PMOD A B14 | FPGA input, signed PCM data |
| L/R | GND | Select left I2S channel |

Use the package-pin labels and board documentation, not an assumed left/right orientation on a rotated board. The receiver expects the left channel; do not leave L/R floating. Use 3.3 V logic; do not connect a 5 V supply or signal to the microphone or FPGA PMOD.

### FPGA clock and on-board connections

| Signal | Package pin | Connection |
|---|---|---|
| clk100 | F14 | Existing 100 MHz board clock; no external jumper |
| uart_tx | U11 | Existing on-board USB-UART TX; no external jumper |
| led[0..3] | G1, G2, F1, F2 | Existing board indicators |

The I2S core generates 3.125 MHz SCK and 48,828.125 Hz word-select/sample rate. The nominal PCM width is 24 signed bits. For recording, connect the FPGA's USB/JTAG-serial interface to the host and follow the [acquisition guide](../../fpga/acquisition/README.md). Confirm the serial device with `ls -l /dev/serial/by-id/`; the development machine used `/dev/ttyUSB1`, but the name is not universal.

## 3. FPGA to ESP32 (optional physical diagnostics, PMOD C)

Keep the microphone wiring above. The **separate PCN2 peripheral integration bitstream** adds the following UART transmitter. The ordinary personalized TRC1 bitstream does not drive this PMOD UART.

| FPGA PMOD C | ESP32-WROOM-32 / Dev Module | Purpose |
|---|---|---|
| T6 (JC1_P, J2; confirm board revision) | GPIO16 (UART2 RX) | FPGA result TX to ESP32 RX |
| GND | GND | Common signal reference |

Confirm the header labels/orientation before connecting T6.

- PCN2 is 115200 baud, 8 data bits, no parity, one stop bit (8N1), 3.3 V UART.
- Power the two boards separately through their normal supported power inputs; connect only the common ground and result TX/RX signal. Do not connect their power rails together.
- Leave ESP32 GPIO17 (UART2 TX) disconnected from the FPGA. No return UART is required.
- USB TRC1 remains independent at 2 Mbaud for host diagnostics and Cirkit.

Follow the [peripheral integration build guide](../../fpga/peripheral_integration/README.md) to generate and program the isolated PCN2 bitstream. Upload the [physical diagnostic sketch](../../esp32/smart_home_controller/smart_home_controller.ino), not the Cirkit simulation sketch, using the ESP32 Arduino environment described in the [ESP32 guide](../../esp32/README.md).

Open the ESP32 serial monitor at 115200 baud. Expect the READY PCN2 PERSONALIZED DIAGNOSTICS message and then valid diagnostic result lines such as `DIAGNOSTIC LIGHT1_ON segment=...; no output applied`. Silence, rejected segments and invalid records need not yield a DONE result. A valid record demonstrates reception, not necessarily correct classification.

## 4. Retained physical ESP32 peripheral assignments

The following are the actual GPIO constants and intended peripheral mapping in the physical sketch. They are documented for the low-voltage bench design, **not instructions to energize an actuator during the present diagnostic-only workflow**.

| ESP32 GPIO | Intended peripheral signal |
|---|---|
| 18 | Light 1 LED output |
| 19 | Light 2 LED output |
| 23 | Light 3 LED output |
| 25 / 26 | DRV8833 motor A inputs (Fan 1) |
| 32 / 33 | DRV8833 motor B inputs (Fan 2) |
| 13 | Motor driver sleep/enable control |
| 21 | SSD1306 OLED I2C SDA |
| 22 | SSD1306 OLED I2C SCL |
| 16 | FPGA result UART RX |
| 17 | UART2 TX, unused externally |

The light outputs and motor PWM are retained from the original bench implementation. The physical OLED is an SSD1306 128x64 display, probed at I2C addresses 0x3C or 0x3D; TV_ON/TV_OFF control the display content, **not a mains-powered television**. The virtual Cirkit sketch uses SH1106 instead. The DRV8833 driver and motor power connections depend on the exact module and its ratings; this GPIO map does not specify the VM supply or authorize a module pinout by assumption.

The supplied firmware has `ENABLE_BENCH_OUTPUTS=false`. Keep LEDs/actuators and motor power disconnected for current validation. A recognized command is logged, not automatically applied. Physical PCN2 UART/device validation and fresh firmware compilation remain pending; the existing successful virtual transport test does not establish physical actuation.

## 5. Troubleshooting

- No changing samples: verify microphone VDD, GND, L/R, SCK, WS and SD; check that the appropriate FPGA bitstream is programmed.
- Excessive clipping or visible discontinuities: recheck jumper contacts, ground and microphone stability. Record and listen to a short raw PCM clip before enrolling a speaker.
- No PCN2 reception: confirm the **peripheral** bitstream, PMOD C T6 to GPIO16, common ground and 115200 8N1.
- No Cirkit event: see the [virtual integration guide](../cirkit_integration/README.md); no PMOD C connection is needed for this path.
- A correct packet with an incorrect class is a recognition issue, not necessarily a wiring issue.

## 6. Source of truth

| File | Specifies |
|---|---|
| [Acquisition constraints](../../fpga/acquisition/constraints/pcm_acquisition.xdc) | Raw microphone acquisition, UART and board indicators |
| [Recognition constraints](../../fpga/personalized/constraints/board.xdc) | Active recognition board pin mapping |
| [Peripheral constraints](../../fpga/peripheral_integration/constraints/pmod_c.xdc) | Optional PMOD C T6 result-only UART |
| [I2S receiver](../../fpga/personalized/rtl/i2s_mic_receiver_core.v) | Clock generation and microphone sample format |
| [Physical ESP32 sketch](../../esp32/smart_home_controller/smart_home_controller.ino) | UART RX, peripheral GPIO, diagnostics and disabled bench output gate |

The development-only PMOD reference illustration is omitted until its original source and redistribution permission are verified.
