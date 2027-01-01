#!/usr/bin/env bash
set -Eeuo pipefail
A="$(cd "$(dirname "$0")/.." && pwd)"
P="$A/../personalized"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cd "$TMP"
iverilog -g2012 -s tb_peripheral_result -o sim "$P/rtl/uart_tx_8n1.v" "$P/rtl/cnn_diagnostic_uart.sv" "$A/rtl/peripheral_result_uart.sv" "$A/testbenches/tb_peripheral_result.sv"
vvp sim
PYTHONPATH="$P/python" "${PYTHON:-python3}" - <<'PY'
from read_diagnostic import Decoder
from pathlib import Path
d=Decoder()
rows=list(d.feed(Path("peripheral_wire.bin").read_bytes()))
assert d.invalid==d.discarded==0
assert [r["winner"] for r in rows[:12]]==list(range(12))
assert [r["type"] for r in rows]==["DONE"]*12+["FAULT","REJECT"]
assert all(not r["actuation_authorized"] for r in rows)
print("PASS: all 12 PCN2 class IDs, CRC16, fault/reject records; no invalid DONE forwarded.")
PY
