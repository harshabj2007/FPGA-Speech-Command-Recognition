#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
python3 scripts/check_enrolled_roms.py
mkdir -p verification
export VIVADO_COMPAT="${VIVADO_COMPAT:-$HOME/.local/share/vivado-compat/lib/x86_64-linux-gnu}"
if [[ -d "$VIVADO_COMPAT" ]]; then export LD_LIBRARY_PATH="$VIVADO_COMPAT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; fi
# Never confuse a stale bitstream with the outcome of this run.
if [[ -e bitstream/personalized_trace_diagnostic.bit ]]; then
  echo 'Preserve/move existing bitstream before a fresh build.' >&2; exit 1
fi
"${VIVADO_BIN:-$HOME/AMDtools/2026.1/Vivado/bin/vivado}" -mode batch -nojournal -nolog -source scripts/build_board.tcl 2>&1 | tee verification/build.log
test -s bitstream/personalized_trace_diagnostic.bit
sha256sum bitstream/personalized_trace_diagnostic.bit > bitstream/SHA256SUMS
