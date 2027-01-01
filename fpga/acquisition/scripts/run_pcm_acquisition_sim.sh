#!/usr/bin/env bash
set -Eeuo pipefail
A=$(cd "$(dirname "$0")/.." && pwd)
ROOT=$(cd "$A/../.." && pwd)
D="$A/vivado_build/pcm_acquisition_sim"
R="$A/verification/pcm_acquisition"
mkdir -p "$D" "$R"; cd "$D"
xvlog --sv "$A/../personalized/rtl/uart_tx_8n1.v" "$A/rtl/pcm_fifo.sv" "$A/rtl/pcm_packet_encoder.sv" "$A/verification/tb_pcm_acquisition.sv" | tee "$R/compile.log"
xelab tb_pcm_acquisition -s pcm_acquisition_sim | tee "$R/elaborate.log"
xsim pcm_acquisition_sim -runall | tee "$R/simulation.log"
grep -q 'PASS: 3200 UART bytes captured' "$R/simulation.log"
python "$ROOT/python/acquisition/test_pcm_protocol.py" pcm_wire.bin | tee "$R/protocol.log"
