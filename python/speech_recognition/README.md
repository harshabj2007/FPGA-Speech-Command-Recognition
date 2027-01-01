# Personalized speech recognition

This is the current offline feature extraction, enrollment, training, integer model and deployment implementation. The FPGA, not this Python code, runs the live recognizer.

## Data flow

PCM24 accepted WAV → frozen VAD → selected utterance → PCM16-equivalent quantization and 16 kHz resampling → fixed-point MFCC → 48 × 16 INT8 features → train two temporal CNN branches → calibrate integer arithmetic → model memories → RTL equivalence → routed bitstream → explicit local activation.

## Files in detail

### `vad.py` — Frozen adaptive voice activity segmentation

Consumes raw nominal 48,828.125 Hz PCM24. Applies integer DC blocking and 1024-sample MAD frames at a 512-sample hop, tracks activity, adapts segment bounds and applies the valid length/complete-event policy. `segment()` returns legality and exclusive sample ranges; enrollment requires exactly one complete legal utterance. This is a VAD check, not a check of command semantics or speaker identity. Imported by `enrollment.py`; no standalone CLI.

### `features.py` — Hardware-matched MFCC features

`extract()` accepts a selected PCM segment, truncates the lower eight bits to match the FPGA PCM16 history/bridge, invokes the integer rational resampler, frames the 16 kHz signal, computes batched fixed-point MFCCs and calls normalization. Bounds are checked (560–51440 resampled samples); output is INT8 shape (48,16). The vectorized FFT preserves the hardware-style arithmetic. Imported by enrollment and TRC1 replay. Requires the generic ROMs and the two numerical DSP modules; no CLI.

### `normalization.py` — Fixed-point utterance normalization

`stats_fixed()` computes per-coefficient mean and integer standard deviation from Q17 cepstra, with standard-deviation floor 0.5 in Q17. `normalize_fixed()` interpolates the utterance to 48 time positions, uses signed nearest ties-to-even division, scales normalized features by 30 and clips to ±126. Accepts 2–320 frames, 16 coefficients each. Returns codes and intermediate statistics. Imported by features and replay; not a standalone CLI.

### `networks.py` — PyTorch architectures and quantization

Defines three temporal Conv1d/ReLU/MaxPool stages: 16→16 (kernel 5), 16→24 (kernel 3), 24→24 (kernel 3), with same padding and pooling by two each stage. The 48 input frames become six positions of 24 channels. `FactorCNN` uses temporal windows for the action branch; `HierCNN` decodes appliance and ordinal number jointly, excluding impossible device combinations. The deployed training selects the temporal action and split-window device variants. Training augmentation uses small edge-replicated temporal shifts and feature jitter. `quant_export()` calibrates per-layer symmetric weight/input scales using training features. Other class variants are not deployed candidates. Imported by training; requires PyTorch.

### `integer_model.py` — Integer reference and export arithmetic

Exports quantized parameters and scales into integer weights, biases and multipliers compatible with the RTL. Implements ties-to-even rounding, padded convolution, saturation, pooling, integer linear heads and a log-add LUT for hierarchical device scores. The winning class is `2 * device_argmax + action_argmax` (12 classes). `infer()` accepts batched 48×16 INT8 features and parameter dict, returning winning IDs, six device scores and two action logits. For arithmetic self-test without voice data:

```bash
PYTHONPATH=python/speech_recognition python -c 'import integer_model; integer_model.selftest()'
```

### `enrollment.py` — Recording gate

Creates a deterministic shuffled plan of balanced 12-command blocks. The default is six blocks, minimum five, recording duration 5–15 s. Waits for Enter, delegates PCM acquisition, validates PCM24/rate/count/checksums, clipping and unique PCM, computes legal VAD and features, then asks the operator to listen and accept/retry. Resume with the same alias, seed, duration and block count. `verify` recomputes quality, feature legality, manifest checks and balance; missing/incomplete enrollment fails closed. Optional `--output` writes a private verified feature cache at a new path.

```bash
bash scripts/record_enrollment.sh my_voice --blocks 6 --port /dev/ttyUSB1
bash scripts/verify_enrollment.sh my_voice
# Direct equivalent for validation:
python python/speech_recognition/enrollment.py verify my_voice
```

### `train_enrolled.py` — Train, quantize and pack new model

Reads validated enrollment features, uses all but the last block for fitting and the last block for model selection. Trains fresh branches (default 160 epochs, seed 2027), calibrates quantization on training features and exports the chosen integer model. Does not use earlier private weights. Optional independently licensed non-personal synthetic feature cache enables pretraining/adaptation; this optional path is not the verified default. Enrollment holdout scores are not independent test accuracy.

```bash
bash scripts/personalize.sh train my_voice
```

Output under `data/personalization/runs/<alias>/<timestamp>/`: private `trained_checkpoint.npz`, `integer_parameters.npz`, model `rom/` (weights, biases, multipliers, logadd LUT and layout), `verification/` vectors for the holdout, and `enrollment_receipt.json` (data, parameters, vector and generic ROM hashes). The wrapper chooses a new run path. Never publish these artifacts.

### `deploy_enrolled.py` — Validate, simulate, build, activate

Revalidates the speaker's recordings and receipt hashes, validates memory lengths, copies source/ROMs to a private run-local staging directory and invokes Verilator for exact holdout results. `build` repeats simulation then runs gated Vivado synthesis/place/route/bitstream. On success it creates a build receipt. `activate` checks the staged bitstream, model, RTL and constraints against the receipt, backs up prior active ROM/bitstream/parameters outside the project, and replaces them locally. It does not program the hardware and is not a transactional filesystem installer. Each simulation/build stage must use a new path (existing stage directories are refused); preserve failed evidence before retrying.

```bash
# RUN is the run path printed after training.
bash scripts/personalize.sh simulate "$RUN"   # Optional standalone classifier test
bash scripts/personalize.sh build "$RUN"      # Includes classifier simulation
bash scripts/personalize.sh activate "$RUN"   # Explicitly replace the local active model
```

The supported end-to-end command is `bash scripts/personalize.sh all my_voice` (record/resume, verify, train, simulate, build and activate). Program the acquisition configuration first. See [Personalization](../../PERSONALIZATION.md) for the full prerequisites and [FPGA recognition](../../fpga/personalized/README.md) for separate programming/physical diagnostics.

## Verified scope

Fresh development enrollment: 60 clips, 48 fit / 12 holdout; 10/12 integer holdout correct and 12/12 RTL winners, 24/24 action logits, 72/72 device scores bit-exact. Fresh routed build generated a bitstream at 100 MHz. A fresh independent physical test, rejection qualification and speaker-generalized accuracy remain unverified. No automatic actuation.
