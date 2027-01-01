import argparse
import hashlib
import json
import wave
from pathlib import Path

import numpy as np
import matplotlib.pyplot as plt

parser = argparse.ArgumentParser()
parser.add_argument("wav", type=Path)
parser.add_argument("--no-plot", action="store_true")
args = parser.parse_args()

with wave.open(str(args.wav), "rb") as w:
    assert w.getnchannels() == 1
    assert w.getsampwidth() == 3

    fs = w.getframerate()
    n = w.getnframes()
    raw = w.readframes(n)

meta = json.loads(args.wav.with_suffix(".json").read_text())

assert n == meta["sample_count"]
assert len(raw) == n * 3
assert hashlib.sha256(raw).hexdigest() == meta["pcm_sha256"]

# Decode signed little-endian PCM24.
b = np.frombuffer(raw, dtype=np.uint8)
b = b.reshape(-1, 3).astype(np.int32)

x = b[:, 0] | (b[:, 1] << 8) | (b[:, 2] << 16)
x = (x ^ 0x800000) - 0x800000

fs_exact = (
    meta["nominal_rate_numerator"]
    / meta["nominal_rate_denominator"]
)

y = x.astype(np.float64) / (2**23)
ac = y - np.mean(y)

def dbfs(value):
    return 20 * np.log10(max(float(value), 1e-15))

rms = np.sqrt(np.mean(ac**2))
peak = np.max(np.abs(y))

print("\n========== RECORDING ANALYSIS ==========")
print(f"File:             {args.wav}")
print(f"Samples:          {n:,}")
print(f"Nominal rate:     {fs_exact:.3f} Hz")
print(f"WAV header rate:  {fs} Hz")
print(f"Duration:         {n / fs_exact:.6f} s")
print(f"Minimum PCM:      {x.min()}")
print(f"Maximum PCM:      {x.max()}")
print(f"DC offset:        {np.mean(x):.2f}")
print(f"AC RMS:           {dbfs(rms):.2f} dBFS")
print(f"Peak:             {dbfs(peak):.2f} dBFS")
print(f"Zero samples:     {np.count_nonzero(x == 0):,}")
print(f"Clipped samples:  {np.count_nonzero((x == -8388608) | (x == 8388607)):,}")
print("PCM checksum:     PASS")

if not args.no_plot:
    t = np.arange(n) / fs_exact

    plt.figure(figsize=(12, 4))
    plt.plot(t, y, linewidth=0.6)
    plt.xlabel("Time (s)")
    plt.ylabel("Normalized PCM amplitude")
    plt.title(args.wav.name)
    plt.grid(alpha=0.25)
    plt.tight_layout()
    plt.show()
