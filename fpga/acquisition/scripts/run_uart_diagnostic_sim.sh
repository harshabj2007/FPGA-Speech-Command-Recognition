#!/usr/bin/env bash

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACQUISITION="$(cd "$SCRIPT_DIR/.." && pwd)"
ORIGINAL="$(cd "$ACQUISITION/../personalized" && pwd)"

SIM_DIR="$ACQUISITION/vivado_build/uart_diagnostic_sim"
REPORT_DIR="$ACQUISITION/verification/uart_diagnostic"

mkdir -p "$SIM_DIR" "$REPORT_DIR"

for tool in xvlog xelab xsim; do
    command -v "$tool" >/dev/null || {
        echo "ERROR: $tool is unavailable."
        exit 1
    }
done

cd "$SIM_DIR"

echo "========== COMPILATION =========="

xvlog --sv \
    "$ORIGINAL/rtl/uart_tx_8n1.v" \
    "$ACQUISITION/rtl/uart_diagnostic_top.sv" \
    "$ACQUISITION/verification/tb_uart_diagnostic.sv" \
    2>&1 | tee "$REPORT_DIR/compilation.log"

echo "========== ELABORATION =========="

xelab tb_uart_diagnostic \
    -s uart_diagnostic_sim \
    2>&1 | tee "$REPORT_DIR/elaboration.log"

echo "========== SIMULATION =========="

xsim uart_diagnostic_sim -runall \
    2>&1 | tee "$REPORT_DIR/simulation.log"

grep -q "PASS: UART diagnostic simulation" \
    "$REPORT_DIR/simulation.log"

if grep -Eiq 'fatal:|error:' \
    "$REPORT_DIR/simulation.log"; then
    echo "ERROR: Simulation reported a failure."
    exit 1
fi

echo "PASS: UART simulation qualification."
echo "Reports saved under: $REPORT_DIR"
