# FPGA implementations

The FPGA configurations target the Real Digital Boolean Spartan-7 XC7S50-CSGA324-1 at 100 MHz. Acquisition and recognition share the same I2S microphone receiver and UART TX module, but differ in purpose and wire protocol. Program one configuration at a time.

| Directory | Top module | Purpose |
|---|---|---|
| [acquisition/](acquisition/README.md) | `pcm_acquisition_top` | Capture raw PCM24 from INMP441 before VAD or recognition |
| [acquisition/](acquisition/README.md) | `uart_diagnostic_top` | Verify 2 Mbaud USB-UART throughput with a counter |
| [personalized/](personalized/README.md) | `personalized_trace_top` | Execute DSP and integer CNN recognition and export diagnostic TRC1 |
| [peripheral_integration/](peripheral_integration/README.md) | `personalized_peripheral_top` | Optional separate board build: TRC1 plus PMOD PCN2 diagnostics |

## Hardware and tools

Vivado 2026.1 was used for synthesis, routing and physical programming; Vivado XSim for acquisition simulations, Verilator for the fresh enrolled classifier test, and Icarus Verilog for selected historical VAD simulations. The configuration is board-specific: inspect XDC files and confirm the physical header/power before programming. See the [acquisition wiring](acquisition/README.md) for package pins. The original personalized top has no PMOD output. The optional integration top adds result-only diagnostic PCN2, not actuator authorization.

## Directory conventions

- `rtl/`: Verilog/SystemVerilog source.
- `constraints/`: package-pin mapping, I/O voltage standard and clock constraint.
- `scripts/`: synthesis, implementation, simulation and programming.
- `dsp_roms/`: source-controlled generic algorithm coefficients (personalized project only).
- `rom/`: generated local model memories and staged copies of generic DSP tables (personalized only).
- `testbenches/`: reusable source-only testbench (personalized).
- `verification/`: reports and simulation evidence, mostly generated locally; the acquisition folder also holds three reusable source testbenches.
- `python/`: recognition-specific host diagnostics.
- `bitstream/`, `vivado_build/`: generated artifacts, not shipped.
- `regressions/`: retained local fixtures and historical regression inputs, not part of the default release.

Recognition is diagnostic-only. If the build is for a new speaker, follow the [enrollment pipeline](../PERSONALIZATION.md) rather than reusing an earlier bitstream. There is no reason to include voice-derived model ROMs or bitstreams in a public Git tree.
