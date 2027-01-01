# User-facing Bash workflows

Run from the project root. Scripts resolve their project root automatically; use a Linux shell and the correct Python environment(s).

| File | Function | Invocation |
|---|---|---|
| `setup_environment.sh` | Check existing Python/tool dependencies, or create/install the local virtual environment with explicit --install | `bash scripts/setup_environment.sh --check` or `--install` |
| `record_enrollment.sh` | Delegates to the current enrollment recorder; takes speaker alias and options, uses `PYTHON` | `bash scripts/record_enrollment.sh my_voice --blocks 6 --port /dev/ttyUSB1` |
| `verify_enrollment.sh` | Recomputes checksums, manifest completeness, uniqueness, VAD and features; nonzero if incomplete/invalid | `bash scripts/verify_enrollment.sh my_voice` |
| `personalize.sh` | Orchestrates training or whole pipeline; separates DSP/recording interpreter from training interpreter; supports run-local sim/build/activation | See below |
| `launch_cirkit.sh` | Opens Cirkit and two default-terminal windows for a fresh isolated bridge session; manual simulation connection | `bash scripts/launch_cirkit.sh --live` or `--test LIGHT1_ON` |
| `audit_release.sh` | Inspects tracked and Git-addable paths for known private/generated files; fails if detected | `bash scripts/audit_release.sh` |

```bash
export PYTHON="$(command -v python)"
export TRAIN_PYTHON="$PYTHON"
bash scripts/personalize.sh train my_voice
# Set RUN to the printed path.
bash scripts/personalize.sh simulate "$RUN"
bash scripts/personalize.sh build "$RUN"
bash scripts/personalize.sh activate "$RUN"
```

`all` is a convenience mode that also records/resumes and activates successful output. It does not automatically program hardware. Set `BLOCKS` or `PORT` to override recording defaults for `all`. The acquisition configuration must be programmed before recording. After activation, program the diagnostic board separately.

```bash
bash scripts/personalize.sh all my_voice
```

The audit requires a Git repository; run it in the actual public Git worktree after transferring approved files, not merely in a separate local development workspace. It is not a license review, secret scanner or Git-history inspection. Do not use `git add -f` on private files. Review the actual staged paths and history before publication.

See [SETUP.md](../SETUP.md) for the two dependency modes, virtual environment variables and manual FPGA-tool installation.

For the virtual smart-home workflow, see [Cirkit setup](../Documentation/cirkit_integration/README.md). The launcher supports `--check`, `--url`, `--no-browser`, `--terminal`, and `--port`. It uses the system terminal preference via XDG when available, falling back to system alternatives or installed terminals; override with `CIRKIT_TERMINAL` or `--terminal`. It never programs or activates FPGA hardware.
