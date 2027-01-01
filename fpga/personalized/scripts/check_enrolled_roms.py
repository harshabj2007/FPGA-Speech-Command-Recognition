#!/usr/bin/env python3
"""Fail closed before Vivado if speaker-specific ROMs/receipt are missing or stale."""
import hashlib,json
from pathlib import Path
root=Path(__file__).resolve().parents[1]
rom=root/"rom"
receipt=rom/"enrollment_receipt.json"
if not receipt.is_file():
    raise SystemExit("No enrollment receipt. Run scripts/personalize.sh all SPEAKER from repository root.")
r=json.loads(receipt.read_text())
model={"weights.mem":8944,"bias.mem":136,"multipliers.mem":12,"logadd_lut.mem":4097}
generic={"dct_16x40_q17.mem","hann_periodic_400_q17.mem","log_mantissa_q17_257.mem","mel_taps_q17_40x32.mem","twiddle_q17_512.mem",*(f"resample_coeffs_q16_bank{i}.mem" for i in range(4))}
if set(r["rom_sha256"])!=set(model)|{"layout.json"} or set(r["generic_dsp_sha256"])!=generic:
    raise SystemExit("Incomplete ROM manifest.")
if r["holdout_count"]!=12 or r["train_count"]<48 or r["per_class"]*12!=r["train_count"]+r["holdout_count"]:
    raise SystemExit("Incomplete enrollment.")
for name,digest in {**r["rom_sha256"],**r["generic_dsp_sha256"]}.items():
    f=rom/name
    if not f.is_file() or hashlib.sha256(f.read_bytes()).hexdigest()!=digest:
        raise SystemExit(f"Missing or stale ROM: {name}")
for name,n in model.items():
    if len((rom/name).read_text().splitlines())!=n:raise SystemExit(f"Wrong ROM size: {name}")
print("PASS: per-user enrollment ROM receipt and model/DSP ROMs.")
