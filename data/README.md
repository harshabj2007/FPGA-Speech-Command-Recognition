# Data and local artifact policy

The v1.0.0 public source snapshot contains no speaker recordings, speaker-specific features, trained models, generated ROM bundle or bitstreams. Generic DSP coefficient ROMs are explicitly allowed. Earlier Git revisions must be separately reviewed for legacy feature archives and template memories. This directory is created and populated privately by the user. Keep independently collected test data separate from enrollment.

## Current generated layout

| Location | Contents / lifecycle |
|---|---|
| `personalization/enrollment/<alias>/plan.json` | Fixed randomized command plan, block count and recording settings |
| `personalization/enrollment/<alias>/manifest.csv` | Accepted labels, phrases, WAV path/rate evidence, sample count and WAV/PCM hashes |
| `personalization/enrollment/<alias>/*.wav` and `*.json` | Mono PCM24 recordings and capture metadata; unaccepted attempts may remain locally but are not trained on |
| `personalization/runs/<alias>/<timestamp>/` | A new private training/build run; never overwrite old evidence |
| `.../trained_checkpoint.npz` | Local floating-point model/calibration arrays |
| `.../integer_parameters.npz` | Integer Python reference parameters |
| `.../rom/` | Model-specific memories and `layout.json` |
| `.../verification/` | Exported holdout vectors and expected outputs |
| `.../enrollment_receipt.json` | Local checksums and split counts; verifies consistency, not identity |
| `.../fpga_sim/`, `.../fpga_build/` | Isolated simulation/implementation staging, source copies, ROMs, vectors and reports |
| `.../build_receipt.json` | Bitstream/RTL/constraints/ROM provenance after successful build |
| `model_artifacts/personalized/private/` | Active local reference parameters used by physical replay after activation |
| `../fpga/personalized/rom/`, `../fpga/personalized/bitstream/` | Active local model ROMs, generic working tables and programmed image candidate |

The canonical path to create a new enrollment is [PERSONALIZATION.md](../PERSONALIZATION.md). No default model is distributed.

## Historical research folders (local only)

- `alignments/`: generated word timing/alignment estimates for synthetic data.
- `synthetic/`: prior TTS corpora, engine-specific pilot/expanded/rejection sets, raw samples and manifests. These are not part of the verified default user-only training pipeline; licenses and voice provenance must be reviewed independently.
- `splits/`: historical training/validation/test partitions and manifests.
- `features/`: derived synthetic DSP/VAD feature caches; only an independently licensed non-personal cache with matching schema may optionally be used for pretraining.
- `real_test/audio/`: prior physical development, enrollment, independent and rejection recordings.
- `real_test/analysis/`, `real_test/manifests/`, `real_test/results/`: private measurement/evaluation provenance and results.

Earlier private independent test data (120 accepted clips) must never be used for fitting or threshold selection. Historical checkpoints and derived features may reveal a speaker and stay private. The 60 existing development/enrollment clips were reused only to test the new pipeline. That fresh holdout result is not an independent accuracy evaluation. Historical data are not expected to exist in a fresh public checkout.

The root privacy audit is a known-path/suffix check, not a secret or history scanner. Publish only explicitly approved files; do not force-add ignored data. Preserve local backups before replacing the active model.
