# Python implementation

Python is the offline development and verification environment. The deployed FPGA performs signal processing and recognition independently of Python.

| Directory | Responsibility | When to use |
|---|---|---|
| [acquisition/](acquisition/README.md) | PCM1 transport, WAV capture, metadata, enrollment helpers and diagnostics | Hardware collection and link verification |
| [signal_processing/](signal_processing/README.md) | Integer DSP references and numerical investigations | Verify and understand framing, resampling, MFCC, VAD and PCM history |
| [cirkit_bridge/](cirkit_bridge/README.md) | TRC1 event gate and encrypted command-only relay | Virtual Cirkit simulation |
| [speech_recognition/](speech_recognition/README.md) | Current VAD/features, training, model export, integer inference and deployment | Generate a new speaker-specific model |

The host-side TRC1 replay tools live in [fpga/personalized/python/](../fpga/personalized/python/README.md), not in the acquisition package. Python modules are imported from the source tree; there is no installed package requirement.

## Environment

Use [SETUP.md](../SETUP.md) for automated dependency installation/checks. The two dependency manifests are:

- `requirements-acquisition.txt`: NumPy, SciPy, Matplotlib, pyserial; installs using the normal configured Python package index.
- `requirements-training.txt`: CPU PyTorch 2.9.1; install using the CPU wheel index through the setup script.

```bash
bash scripts/setup_environment.sh --install
source .venv/bin/activate
export PYTHON="$(command -v python)"
export TRAIN_PYTHON="$PYTHON"
```

For existing environments, set `PYTHON` and `TRAIN_PYTHON` to absolute interpreter paths and use `--check` instead. Dependency ranges are not a full locked transitive environment; test on your platform.

## Workflows

- Acquisition and UART testing: [acquisition guide](acquisition/README.md).
- DSP experiments without a microphone or personal model: [signal processing guide](signal_processing/README.md).
- Enrollment and model generation: [speech recognition guide](speech_recognition/README.md) and [Personalization](../PERSONALIZATION.md).
- Physical trace diagnostics and replay: [FPGA diagnostic tools](../fpga/personalized/python/README.md).

Run examples from the project root unless stated otherwise. Do not add recordings, checkpoints, derived features or generated model ROMs to Git. Earlier DTW and model-selection experiments are not active dependencies.
