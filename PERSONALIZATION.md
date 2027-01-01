# Build your own personalized speech recognizer

The FPGA recognizes 12 supervised commands: ON/OFF for lights 1–3, fans 1–2,
and TV. A temporal action CNN and hierarchical device CNN share the
command vocabulary. The model is speaker-enrolled; it is not speaker
identification or unrestricted speech recognition.

No personal voice, pretrained personal checkpoint, speaker-derived model ROM,
or personal bitstream is supplied. The fixed, speaker-independent DSP
coefficient tables in `fpga/personalized/dsp_roms/` are generic numeric
constants, not a voice model. They are needed for hardware-matched features.
The training script generates weights.mem, bias.mem, multipliers.mem,
logadd_lut.mem and layout.json locally.

## Dependencies

Use [SETUP.md](SETUP.md) for automated Python dependency installation or checking an existing environment.

Linux, Python 3, NumPy, SciPy, Matplotlib, pyserial, CPU PyTorch, Verilator,
Vivado (target xc7s50csga324-1); ffplay is recommended for listening.
Install these in a virtual environment. If training and acquisition use
different virtual environments, set `PYTHON` and `TRAIN_PYTHON` to their
absolute interpreter paths. Both need NumPy; the acquisition interpreter also
needs Matplotlib, SciPy and pyserial; training needs PyTorch. The scripts
use `VIVADO_BIN` if specified.

## 1. Prepare the acquisition board

Connect the INMP441 as described in the acquisition hardware guide. Disconnect
ESP32 actuators. Build and program the acquisition bitstream, not the
recognition diagnostic bitstream. From project root, in a Vivado-enabled shell:

```bash
vivado -mode batch -source fpga/acquisition/scripts/create_pcm_acquisition.tcl
vivado -mode batch -source fpga/acquisition/scripts/program_pcm_acquisition.tcl
```

The acquisition build script refuses stale project/bitstream output. For a
fresh checkout it builds new output; for the existing local project use its
verified acquisition bitstream rather than overwriting it.

## 2. Record and validate

```bash
bash scripts/record_enrollment.sh my_alias --blocks 6 --port /dev/ttyUSB1
bash scripts/verify_enrollment.sh my_alias
```

Default six balanced blocks = 72 clips, five training repetitions and one
enrollment holdout per class. Minimum five blocks. Enter before each clip,
wait ~1 second, speak the prompted phrase once, remain quiet and listen.
Only explicitly accepted, unique, hash-verified PCM24 clips containing one
legal VAD segment enter the manifest. Validation checks all 12 classes,
balanced complete blocks, the saved plan, exact WAV and PCM hashes, rate,
duration, clipping and VAD. It does not independently transcribe speech;
the speaker must confirm that the prompt matches the recording.

Resume with the same alias and options. An incomplete manifest fails the
gate, including if recording was paused. Choose a new alias to start a new
session. Do not use independent final-test recordings for training.

## 3. Train, simulate, build and activate

```bash
bash scripts/personalize.sh train my_alias
# Copy the private run path printed at the end:
RUN=data/personalization/runs/my_alias/REPLACE_WITH_TIMESTAMP
bash scripts/personalize.sh simulate "$RUN"
bash scripts/personalize.sh build "$RUN"
bash scripts/personalize.sh activate "$RUN"
```

Alternatively a single command, after acquisition programming:

```bash
bash scripts/personalize.sh all my_alias
```

This records/resumes, validates, trains, creates the private ROM bundle,
checks recorded-data and ROM hashes, verifies exact new integer RTL outputs
using the enrollment holdout vectors, builds at 100 MHz and activates only
after the existing Vivado timing/DRC gate succeeds. It does not program hardware
automatically or authorize actuation. The previous active ROM/bitstream and
parameter files are backed up outside the repository. New implementation
evidence remains in the run's `fpga_build/verification/`. Previous physical
reports are historical and do not qualify the new bitstream.

Optional independently licensed **synthetic** pretraining features:

```bash
bash scripts/personalize.sh train my_alias --synthetic-cache /path/to/synthetic_features.npz
```

Without this cache the two networks start from random weights and train on
enrollment alone. With the cache they use the prior synthetic pretraining and
240-step adaptation structure. Never give this option personal or independent
test features. The cached input requires train/validation_features,
train/validation_single, and train/validation_class_id as in the research
cache. Synthetic generation/provenance and redistribution must be audited.

The reported holdout is for enrollment model selection, **not independent
recognition accuracy**. A newly trained model is not guaranteed to attain
the previous speaker's result. Collect separate physical test recordings
and evaluate rejection/false positives before any actuator integration.

## Privacy

Keep `data/personalization/`, `data/model_artifacts/`, user recordings,
model ROMs in `fpga/personalized/rom/`, bitstreams, and private verification
vectors/evidence out of Git. The generated receipt records checksums locally;
it is provenance, not identity authentication. Do not force-add ignored files.

Before staging a public release, run `bash scripts/audit_release.sh`. It checks
tracked/staged and addable paths for known private/generated artifacts, but
manual license, privacy and Git-history review is still required.

## Verified implementation status

The default user-only workflow was verified with 60 existing accepted development/enrollment recordings (48 fit, 12 model-selection holdout): 10/12 integer holdout commands correct; exact 12/12 RTL winners, 24/24 action logits and 72/72 device scores; fresh fully routed 100 MHz bitstream with +0.380 ns setup and +0.009 ns hold slack, no DRC errors and 74 reported warnings/checks. These results do not qualify a new speaker's physical performance. A new independent-test pipeline tied to each user's own frozen receipt remains future work.

After reviewing implementation evidence and warnings, explicitly program an activated diagnostic bitstream with actuators disconnected:

```bash
bash fpga/personalized/scripts/program_board.sh
python fpga/personalized/python/check_live_pcm.py --port /dev/ttyUSB1
```

Use the [manual physical pilot and trace replay guide](fpga/personalized/python/README.md) for further checks. The old PCN2 reader is not the correct decoder for TRC1. Preserve existing build/activation artifacts and use new run paths when testing. See the [source layout](README.md#repository-map) for detailed file-level guides.

The privacy audit must be run in the actual public Git worktree. It does not inspect the history or prove that the release has no personal content.


## Optional GUI project

After a training run completes, independently generate a private project-mode copy:

```bash
"$PYTHON" fpga/personalized/scripts/create_gui_project.py "$RUN"
```

Open the printed `Personalized_GUI.xpr` in Vivado. The GUI helper checks enrollment and ROM hashes before creating a project, changes only ROM path strings in staged RTL copies, and never activates or programs the board. It is for source/elaboration/synthesis exploration; use the normal gated `personalize.sh build` and `activate` workflow to deploy. Do not distribute the GUI project: it contains speaker-derived memories.
