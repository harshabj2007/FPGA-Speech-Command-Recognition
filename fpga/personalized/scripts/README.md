# FPGA recognition build, simulation and programming

These scripts operate relative to the personalized FPGA directory (or a private staged copy of it). The root workflow controls enrollment and build provenance. Most users should use `scripts/personalize.sh` at project root rather than invoke low-level Tcl directly.

| File | Detailed role |
|---|---|
| `create_gui_project.py` | Validates complete private enrollment/run hashes, stages sources and ROMs, rewrites only ROM paths in GUI copies, invokes the project-generation Tcl. |
| `create_gui_project.tcl` | Creates Vivado project mode for the staged private sources, part and XDC; sets top and compilation order without launching synthesis or implementation. |
| `check_enrolled_roms.py` | Fail-closed local ROM gate. Checks enrollment receipt, expected ROM names/lengths and SHA-256 of model/generic DSP files. It validates evidence, not a speaker's identity; root deployment also re-verifies recordings. |
| `build_board.sh` | Calls the ROM gate, applies optional Vivado compatibility library path, refuses an old bitstream, runs Vivado batch Tcl, saves build log and SHA256SUMS. |
| `build_board.tcl` | Adds RTL/XDC, synthesizes `personalized_trace_top` on xc7s50csga324-1, reports utilization/timing/RAM, optimizes, places, routes, reports timing/I/O/DRC, writes checkpoints. Requires nonnegative max/min timing slack and no DRC errors before writing bitstream. |
| `program_board.sh` | Validates bitstream checksum and invokes the hardware programming Tcl; requires the programming success marker. |
| `program_board.tcl` | Opens hardware server, selects expected FPGA target/device, loads the local diagnostic bitstream. |
| `run_trace_tests.sh` | Standalone deterministic trace observer/packet encoder/FIFO/UART unit simulation, Python decoder test including CRC recovery and board lint; uses `testbenches/tb_trace.sv`. |
| `run_vad_equivalence.sh` | Standalone 50,000-cycle Icarus equivalence against the reference adaptive-bound RTL under `testbenches/`. |

The two source-only unit tests require no speaker data or trained model. Historical fixture-dependent live PCM and VAD regression helpers remain in the private development archive and are not shipped. Do not distribute private fixtures to reproduce those historical results.

## Normal user flow

From project root, after training, use:

```bash
bash scripts/personalize.sh build "$RUN"
bash scripts/personalize.sh activate "$RUN"
bash fpga/personalized/scripts/program_board.sh
```

The build uses Verilator for newly generated holdout vectors and Vivado for routing. Optional environment variables: `VIVADO_BIN` absolute executable path (default under `$HOME/AMDtools/2026.1/Vivado/bin/vivado`), `VIVADO_COMPAT` compatible library directory for the environment. Review the build receipts and the run-local `fpga_build/verification/implementation/` reports, including timing, DRC, I/O and critical paths, before programming. Keep actuators disconnected.

The direct low-level command `bash fpga/personalized/scripts/build_board.sh` is for a correctly staged bundle only, and refuses stale output. Do not use raw Tcl to bypass enrollment and parity checks.


## Optional Vivado GUI project

From the project root, run only after successful enrollment and model export:

```bash
"$PYTHON" fpga/personalized/scripts/create_gui_project.py "$RUN"
```

This generates `$RUN/fpga_gui/project/Personalized_GUI.xpr`, using the same part/top/XDC and a local copy of all 13 memory files. The canonical sources and previous active model stay untouched. The helper verifies the current enrollment and manifests, records SHA256 values of original and GUI RTL, and replaces the exact relative memory path strings with absolute paths in GUI-stage copies only. This avoids the change of working directory in project mode. The GUI project is non-portable because it references local files; regenerate it after moving a run. It is intentionally private.

Open the printed XPR in Vivado to inspect hierarchy, elaborate and optionally run synthesis. Generated GUI reports/bitstreams are experimental, not automatically qualified or activated. To deploy, use `bash scripts/personalize.sh build "$RUN"` and explicit activation/programming. The GUI helper refuses existing staging output; preserve or move it before retrying.


### Launch the created project in Vivado

```bash
"${VIVADO_BIN:-$HOME/AMDtools/2026.1/Vivado/bin/vivado}" "$RUN/fpga_gui/project/Personalized_GUI.xpr"
```

If direct GUI launch reports a missing `libncurses.so.5` or `libtinfo.so.5`, follow the OS-specific compatibility footnote in [SETUP.md](../../../SETUP.md#vivado-os-compatibility). The batch project generator's environment is not inherited by the shell after completion. Ubuntu 26.04.1 + Vivado 2026.1 required the documented local workaround; other systems should use their release-specific AMD installation guidance.
