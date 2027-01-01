#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p verification
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
iverilog -g2012 -s tb_vad_equivalence -o "$tmp/test" rtl/adaptive_segment_bounds.sv testbenches/adaptive_segment_bounds_reference.sv testbenches/tb_vad_equivalence.sv
vvp "$tmp/test" | tee verification/equivalence.log
grep -q 'PASS: 50000 randomized cycles' verification/equivalence.log
