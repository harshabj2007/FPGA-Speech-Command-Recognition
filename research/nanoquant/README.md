# NanoQuant research track

**Status: proposed investigation, not implemented or evaluated in v1.0.0.** This is a research plan, not a description of a verified paper or algorithm. Resolve the exact paper title, authors, version/DOI or arXiv identifier, published code and license before making a claim about NanoQuant. Related quantization literature may describe different methods using similar names.

## Phase 1 — literature review

For each paper, record: verified bibliographic reference and link, problem and target hardware, quantization granularity, bit widths, scaling/rounding, calibration/training procedure, memory/compute representation, benchmarks and limitations. Separate authors' measured results from proposed extensions. Do not redistribute papers or weights without authorization.

## Phase 2 — controlled software experiments

Compare the current INT8 factorized temporal classifier to paper-supported candidates. Vary one factor at a time (example hypotheses: weight precision, per-channel versus per-tensor scales, mixed precision, training-aware quantization). Preserve the frozen 48 x 16 frontend and command order for initial comparison; if a candidate requires a different frontend, document a separate ablation.

- Use identical enrollment splits and seeds where possible, train/calibrate only on training data and select on validation.
- Keep new independent speaker/session test clips sealed until final evaluation. Include out-of-vocabulary/noise testing as a separate metric.
- Report integer reference parity, overflow bounds, effective bytes including scales/metadata, accuracy and confusion matrices. Do not infer FPGA speed from bit width or parameter count alone.
- Specify the selection rule before independent testing. Negative results are acceptable; no requirement for a 95% score to report a result.

## Phase 3 — FPGA feasibility

Derive integer computation and memory layout; compare LUT/FF/BRAM/DSP, routed setup/hold slack, DRC and cycles under the same Spartan-7 constraints. Measure physical end-to-end latency and power only with a defined setup. Validate the exact exported format and RTL against Python before measuring hardware recognition. Keep changes in an experimental branch until review.

## Experiment record template

| Field | Fill in |
|---|---|
| Paper / version / license | Verified reference |
| Hypothesis and baseline | v1.0.0 commit, architecture, quantization |
| Data role and split | Non-identifying counts, collection conditions, consent |
| Training and calibration | Seeds, epochs, scales, rounding |
| Accuracy | Correct/all, correct/legal, class/factor scores; independent versus development |
| Resources | Actual bits/bytes, LUT/FF/BRAM/DSP, route WNS/WHS, DRC |
| Latency | Classifier cycles and measured full pipeline distinguished |
| Reproducibility | Commands, tool versions, code and generic fixture hashes |
| Decision | Retain / revise / reject; explain why |

Never commit private recordings, trained personal model parameters, generated ROMs or bitstreams. Start with a paper review and a small benchmark rather than replacing the proven baseline.
