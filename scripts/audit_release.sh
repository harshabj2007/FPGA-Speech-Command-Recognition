#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
python3 - "$@" <<'PY'
import subprocess,sys,re
from pathlib import Path,PurePosixPath
args=sys.argv[1:]
if args not in ([],["--history"]):
    raise SystemExit("Usage: bash scripts/audit_release.sh [--history]")
generic={f"fpga/personalized/dsp_roms/{name}.mem" for name in (
    "dct_16x40_q17","hann_periodic_400_q17","log_mantissa_q17_257","mel_taps_q17_40x32",
    "resample_coeffs_q16_bank0","resample_coeffs_q16_bank1","resample_coeffs_q16_bank2",
    "resample_coeffs_q16_bank3","twiddle_q17_512")}
def names(*cmd):
    return {s.decode(errors="surrogateescape") for s in subprocess.check_output(cmd).split(b"\0") if s}
def bad(s):
    p=PurePosixPath(s)
    if s in generic:return False
    if s.startswith("data/") and s!="data/README.md":return True
    if any(x in p.parts for x in ("__pycache__",".Xil","vivado_build","bitstream","rom","regressions")):return True
    if "/verification/" in s and not (s.startswith("fpga/acquisition/verification/tb") and p.suffix==".sv"):return True
    if s.startswith(("python/model_development/","python/provenance/","Documentation/latex-source/build/")):return True
    if p.name=="ACTIVE_RUN.txt" or p.name.endswith("SHA256SUMS"):return True
    if p.name==".env" or p.name.startswith(".env."):return True
    if p.suffix.lower() in {".wav",".flac",".mp3",".npz",".pt",".pth",".bit",".dcp",".bin",".pyc",".log",".jou",".zip",".mem",".key",".pem",".xpr",".wdb"}: return True
    return False
paths=names("git","ls-files","-z","--cached")|names("git","ls-files","-z","--others","--exclude-standard")
issues=sorted(s for s in paths if bad(s))
symlinks=sorted(s for s in paths if Path(s).is_symlink())
if issues or symlinks:
    print("FAIL: private/generated or symlink paths tracked or addable:");print("\n".join(issues+symlinks));raise SystemExit(1)
print(f"PASS: known-path/suffix audit, {len(paths)} tracked/addable paths; only approved generic DSP .mem files allowed.")
if args==["--history"]:
    hist=names("git","log","--all","--format=","--name-only","-z")
    legacy=sorted(s for s in hist if bad(s))
    if legacy:
        print("FAIL: legacy/private/generated paths in reachable Git history (path audit only):")
        print("\n".join(legacy))
        print("Deleting files from the current tree does not erase history. Review before pushing.");raise SystemExit(1)
    print("PASS: no known blocked paths in reachable history.")
print("Not a content, secret, consent or license scanner; manually review staged bytes and history.")
PY
