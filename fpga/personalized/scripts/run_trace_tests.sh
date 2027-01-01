#!/usr/bin/env bash
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p verification
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
verilator --binary --timing -Wno-fatal --top-module tb_trace --Mdir "$tmp/obj" -j 4 rtl/trace_observer.sv rtl/trace_packet_encoder.sv rtl/pcm_fifo.sv rtl/uart_tx_8n1.v testbenches/tb_trace.sv > verification/test_build.log 2>&1
"$tmp/obj/Vtb_trace" | tee verification/trace_simulation.log
PYTHONPATH=python python3 - <<'PY' | tee verification/decoder_test.log
from trace_protocol import Decoder
from pathlib import Path
import zlib
b=Path("verification/trace_test.bin").read_bytes(); d=Decoder(); packets=[]
for i in range(0,len(b),137): packets.extend(d.packets_from(b[i:i+137]))
assert len(packets)==6 and d.invalid==d.gaps==d.dropped==d.discarded==0
raw=b''.join(p[1] for p in packets)
assert [int.from_bytes(raw[i:i+3],"little",signed=True) for i in range(0,len(raw),3)]==list(range(-768,768))
events=[p[2] for p in packets if p[2]]
assert len(events)==1
e=events[0]
assert (e["begin"],e["end"],e["segment_id"],e["winner"])==(12,300,5,4)
assert e["feature_count"]==768 and not e["feature_index_error"]
assert e["feature_crc32"]==zlib.crc32(bytes(i%256 for i in range(768)))
assert e["action_logits"]==[1,-2] and e["device_scores"]==[-3,2,3,4,5,6]
c=bytearray(b);c[150]^=1;d=Decoder()
assert len(list(d.packets_from(c)))==5 and d.invalid==1
print("PASS: exact PCM24, feature CRC, event alignment, signed scores, packet CRC recovery.")
PY
verilator --lint-only -Wno-fatal --top-module personalized_trace_top rtl/*.sv rtl/*.v > verification/lint.log 2>&1
