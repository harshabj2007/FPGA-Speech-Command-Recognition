#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
sha256sum -c bitstream/SHA256SUMS
export VIVADO_COMPAT="${VIVADO_COMPAT:-$HOME/.local/share/vivado-compat/lib/x86_64-linux-gnu}"
if [[ -d "$VIVADO_COMPAT" ]]; then export LD_LIBRARY_PATH="$VIVADO_COMPAT${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"; fi
"${VIVADO_BIN:-$HOME/AMDtools/2026.1/Vivado/bin/vivado}" -mode batch -nojournal -nolog -source scripts/program_board.tcl 2>&1 | tee verification/programming.log
grep -q 'PASS: FPGA diagnostic programming completed.' verification/programming.log
