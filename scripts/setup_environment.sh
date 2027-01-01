#!/usr/bin/env bash
# Check existing interpreters or create a fresh, repo-local Python virtual environment.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

mode="${1:---check}"
if [[ $# -gt 1 || ( "$mode" != --check && "$mode" != --install ) ]]; then
    echo "Usage: bash scripts/setup_environment.sh [--check|--install]" >&2
    exit 2
fi

if [[ "$mode" == --install ]]; then
    # PyTorch 2.9.1 CPU was previously verified with Python 3.12.
    bootstrap="${PYTHON_BOOTSTRAP:-python3.12}"
    if ! command -v "$bootstrap" >/dev/null; then
        echo "Install Python 3.12 with venv support, or set PYTHON_BOOTSTRAP to a compatible interpreter." >&2
        exit 1
    fi
    "$bootstrap" -c 'import sys; assert (3,10) <= sys.version_info[:2] <= (3,13), "Use Python 3.10–3.13; 3.12 recommended"'
    if [[ -e .venv && ! -x .venv/bin/python ]]; then
        echo "Existing .venv is not a usable Linux virtual environment; inspect it before retrying." >&2
        exit 1
    fi
    if [[ ! -e .venv ]]; then "$bootstrap" -m venv .venv; fi
    PYTHON="$PWD/.venv/bin/python"
    TRAIN_PYTHON="$PYTHON"
    "$PYTHON" -m pip install -r python/requirements-acquisition.txt
    "$PYTHON" -m pip install --index-url https://download.pytorch.org/whl/cpu -r python/requirements-training.txt
    "$PYTHON" -m pip check
else
    if [[ -x .venv/bin/python ]]; then default_python="$PWD/.venv/bin/python"; else default_python=python3; fi
    PYTHON="${PYTHON:-$default_python}"
    TRAIN_PYTHON="${TRAIN_PYTHON:-$PYTHON}"
fi

failed=0
export PYTHONDONTWRITEBYTECODE=1
if ! "$PYTHON" - <<'PY'
import sys, tempfile
from importlib.metadata import version
import numpy, scipy, serial
with tempfile.TemporaryDirectory(prefix="matplotlib-check-") as tmp:
    import os
    os.environ["MPLCONFIGDIR"] = tmp
    import matplotlib
print("PASS: acquisition/DSP Python", sys.executable)
for name in ("numpy", "scipy", "matplotlib", "pyserial"):
    print(f"  {name}: {version(name)}")
PY
then
    echo "FAIL: acquisition Python imports" >&2
    failed=1
fi
if ! "$TRAIN_PYTHON" - <<'PY'
import sys, numpy, torch
assert torch.tensor([1,2], device="cpu").sum().item() == 3
print("PASS: training Python", sys.executable)
print("  numpy:", numpy.__version__)
print("  torch:", torch.__version__, "(CPU test)")
PY
then
    echo "FAIL: training Python imports or CPU operation" >&2
    failed=1
fi

for tool in verilator make g++ sha256sum; do
    if command -v "$tool" >/dev/null; then
        printf 'PASS: %s (%s)\n' "$tool" "$(command -v "$tool")"
    else
        echo "FAIL: missing $tool" >&2
        failed=1
    fi
done

default_vivado="$HOME/AMDtools/2026.1/Vivado/bin/vivado"
if [[ -n "${VIVADO_BIN:-}" ]]; then
    vivado_bin="$VIVADO_BIN"
elif [[ -x "$default_vivado" ]]; then
    vivado_bin="$default_vivado"
else
    vivado_bin="$(command -v vivado || true)"
fi
if [[ -n "$vivado_bin" ]] && command -v "$vivado_bin" >/dev/null; then
    vivado_bin="$(command -v "$vivado_bin")"
    echo "PASS: Vivado executable located: $vivado_bin"
    for tool in xvlog xelab xsim; do
        if command -v "$tool" >/dev/null || [[ -x "$(dirname "$vivado_bin")/$tool" ]]; then
            echo "PASS: $tool located"
        else
            echo "WARN: $tool missing; acquisition simulations need Vivado simulator tools."
        fi
    done
    printf 'For this shell, use: export VIVADO_BIN=%q\n' "$vivado_bin"
    printf 'For acquisition commands, use: export PATH=%q:"$PATH"\n' "$(dirname "$vivado_bin")"
else
    echo "FAIL: Vivado not found; install it separately with Spartan-7 support or set VIVADO_BIN." >&2
    failed=1
fi
for optional in ffplay iverilog vvp; do
    if command -v "$optional" >/dev/null; then echo "PASS: optional $optional"; else echo "WARN: optional $optional missing"; fi
done
printf 'Use: export PYTHON=%q TRAIN_PYTHON=%q\n' "$PYTHON" "$TRAIN_PYTHON"
if [[ "$mode" == --install ]]; then echo "For Python commands: source .venv/bin/activate"; fi
if (( failed )); then
    echo "FAIL: required dependencies missing. No build or hardware operation performed."
    exit 1
fi
echo "PASS: environment check; no build, license, USB transport or hardware test performed."
