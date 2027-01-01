#!/usr/bin/env python3
"""Operator-paced diagnostic board pilot; never issues an actuator command."""
import argparse
import hashlib
import json
import random
import select
import sys
import time
from datetime import datetime
from pathlib import Path

from read_diagnostic import CLASSES
from trace_protocol import Decoder

ROOT = Path(__file__).resolve().parents[1]
PHRASES = (
    "turn on light one", "turn off light one",
    "turn on light two", "turn off light two",
    "turn on light three", "turn off light three",
    "turn on fan one", "turn off fan one",
    "turn on fan two", "turn off fan two",
    "turn on TV", "turn off TV",
)


def classify(expected, records):
    if any(r["type"] == "FAULT" for r in records):
        return "FAULT"
    if not records:
        return "NO_EVENT"
    if len(records) != 1:
        return "MULTIPLE"
    r = records[0]
    if r["type"] != "DONE":
        return "REJECT"
    return "CORRECT" if r["command"] == expected else "WRONG"


def main():
    import serial

    p = argparse.ArgumentParser()
    p.add_argument("--port", default="/dev/ttyUSB1")
    p.add_argument("--repeats", type=int, default=1)
    p.add_argument("--window", type=float, default=6)
    p.add_argument("--seed", type=int, default=2026)
    p.add_argument("--settle", type=float, default=2, help="Quiet seconds after Enter before SPEAK")
    a = p.parse_args()
    if a.repeats < 1 or a.window < 4 or a.settle < 0:
        p.error("Use at least one repeat, a window of at least four seconds, and nonnegative settle time.")
    bit = ROOT / "bitstream/personalized_trace_diagnostic.bit"
    out = ROOT / "verification/trace_pilot" / datetime.now().strftime("%Y%m%d_%H%M%S_%f")
    out.mkdir(parents=True)
    d = Decoder()
    order = list(range(12)) * a.repeats
    random.Random(a.seed).shuffle(order)
    meta = {"bitstream_file_sha256": hashlib.sha256(bit.read_bytes()).hexdigest(),
            "port": a.port, "window": a.window, "seed": a.seed,
            "planned_trials": len(order), "diagnostic_only": True,
            "operator_paced": True, "settle_seconds": a.settle}
    (out / "metadata.json").write_text(json.dumps(meta, indent=2))
    results, gaps = [], []
    fault = False
    print("Disconnect ESP32 actuation. Confirm the fault LED is off.")
    print("Start each command only after SPEAK. Speak once, then stay silent.")
    print(f"Results: {out}")
    input("Ready? Enter to start continuous capture. Each trial waits for Enter; remain silent until SPEAK. ")
    with serial.Serial(a.port, 2000000, timeout=0.1, xonxoff=False,
                       rtscts=False, dsrdtr=False) as ser, \
            (out / "wire.bin").open("wb") as raw, \
            (out / "events.jsonl").open("w") as events, \
            (out / "trials.jsonl").open("w") as trials:
        start = time.monotonic()

        def capture(seconds, phase):
            records = []
            # A None duration means wait for Enter while draining UART.
            deadline = None if seconds is None else time.monotonic() + seconds
            while deadline is None or time.monotonic() < deadline:
                if deadline is None and select.select([sys.stdin], [], [], 0)[0]:
                    if not sys.stdin.readline():
                        raise KeyboardInterrupt
                    break
                data = ser.read(256)
                raw.write(data)
                for rec in d.feed(data):
                    rec = dict(rec, t_s=round(time.monotonic()-start, 6), phase=phase)
                    records.append(rec)
                    events.write(json.dumps(rec) + "\n")
                    events.flush()
                    print(rec["type"], rec["command"], "reason", rec["reason"], flush=True)
                if deadline is None and any(r["type"] == "FAULT" for r in records):
                    break
            raw.flush()
            return records

        try:
            print("Ten seconds of silence.", flush=True)
            baseline = capture(10, "silence")
            gaps.extend(baseline)
            fault = any(r["type"] == "FAULT" for r in baseline)
            for n, k in enumerate(order, 1):
                if fault:
                    break
                print(f"Trial {n}/{len(order)}: {PHRASES[k]} — wait for SPEAK", flush=True)
                print("Press Enter when ready. Remain silent until SPEAK.", flush=True)
                waiting = capture(None, f"wait_{n}")
                gaps.extend(waiting)
                if any(r["type"] == "FAULT" for r in waiting):
                    fault = True
                    break
                print(f"Get ready — quiet for {a.settle:g} seconds.", flush=True)
                quiet = capture(a.settle, f"pre_{n}")
                gaps.extend(quiet)
                if any(r["type"] == "FAULT" for r in quiet):
                    fault = True
                    break
                print(f"SPEAK NOW: {PHRASES[k]}", flush=True)
                records = capture(a.window, f"trial_{n}")
                status = classify(CLASSES[k], records)
                row = {"trial": n, "expected": CLASSES[k], "phrase": PHRASES[k],
                       "status": status, "records": records,
                       "pretrial_event_count": len(quiet),
                       "waiting_event_count": len(waiting)}
                results.append(row)
                trials.write(json.dumps(row) + "\n")
                trials.flush()
                print(f"Trial complete: {status} — remain silent.", flush=True)
                fault = status == "FAULT"
        except KeyboardInterrupt:
            print("\nStopped by operator; partial evidence retained.")
    counts = {s: sum(r["status"] == s for r in results)
              for s in ("CORRECT", "WRONG", "REJECT", "NO_EVENT", "MULTIPLE", "FAULT")}
    summary = dict(meta, completed=len(results), counts=counts, fault=fault,
                   outside_trial_events=len(gaps), invalid_packets=d.invalid,
                   discarded_bytes=d.discarded, trailing_bytes=len(d.buf),
                   packets=d.packets, gap_packets=d.gaps, dropped_samples=d.dropped,
                   first_index=d.first_index, next_index=d.next_index)
    summary["diagnostic_accuracy"] = counts["CORRECT"] / len(results) if results else None
    summary["clean_completed_pilot"] = (len(results) == len(order) and not fault
                                          and not gaps and not d.invalid and not d.gaps and not d.dropped)
    (out / "summary.json").write_text(json.dumps(summary, indent=2))
    print(json.dumps(summary, indent=2))
    print("Pilot only; no actuator qualification or generalized accuracy claim.")
    print(out / "summary.json")


if __name__ == "__main__":
    main()
