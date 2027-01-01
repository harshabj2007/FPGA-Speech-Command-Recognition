#!/usr/bin/env python3

import argparse
import time
import serial
import numpy as np

parser = argparse.ArgumentParser()
parser.add_argument("--port", default="/dev/ttyUSB1")
parser.add_argument("--baud", type=int, default=2_000_000)
parser.add_argument("--duration", type=float, default=60)
parser.add_argument("--warmup", type=float, default=0)
parser.add_argument("--max-error-details", type=int, default=20)
args = parser.parse_args()

if args.duration <= 0:
    parser.error("Duration must be positive.")

if args.warmup < 0:
    parser.error("Warmup must be nonnegative.")

if args.baud <= 0 or args.max_error_details < 0:
    parser.error("Invalid baud rate or error detail limit.")

ideal = args.baud / 10
minimum_rate = 0.95 * ideal

previous = None


def run_phase(ser, name, duration):
    global previous

    total = 0
    errors = 0
    details = 0

    start = time.monotonic()
    next_report = start + 5

    print(f"\n========== {name} ==========")
    print(f"Duration: {duration} seconds")

    while time.monotonic() - start < duration:

        raw = ser.read(8192)
        now = time.monotonic()
        elapsed = now - start

        if raw:
            values = np.frombuffer(
                raw, dtype=np.uint8
            ).astype(np.int16)

            # Check continuity across USB read boundaries.
            if previous is not None:
                expected = (previous + 1) & 255

                if int(values[0]) != expected:
                    errors += 1

                    if details < args.max_error_details:
                        print(
                            f"ERROR t={elapsed:.6f}s "
                            f"byte={total:,} "
                            f"expected={expected:02X} "
                            f"received={int(values[0]):02X}"
                        )
                        details += 1

            # Check continuity within the received block.
            if len(values) > 1:
                delta = np.diff(values) & 255
                bad = np.flatnonzero(delta != 1)

                errors += len(bad)

                remaining = args.max_error_details - details

                for idx in bad[:remaining]:
                    expected = (int(values[idx]) + 1) & 255
                    received = int(values[idx + 1])

                    print(
                        f"ERROR t={elapsed:.6f}s "
                        f"byte={total + int(idx) + 1:,} "
                        f"expected={expected:02X} "
                        f"received={received:02X}"
                    )

                    details += 1

            previous = int(values[-1])
            total += len(values)

        if now >= next_report:
            print(
                f"{elapsed:7.2f}s | "
                f"{total:12,d} bytes | "
                f"{total / elapsed:10.1f} B/s | "
                f"errors={errors}"
            )

            next_report = now + 5

    elapsed = time.monotonic() - start
    rate = total / elapsed

    print(f"\n{name} RESULTS")
    print(f"Elapsed:          {elapsed:.3f} s")
    print(f"Bytes received:   {total:,}")
    print(f"Sequence errors:  {errors:,}")
    print(f"Throughput:       {rate:,.2f} B/s")
    print(f"UART utilization: {100 * rate / ideal:.2f}%")

    return errors, rate


print(f"Port: {args.port}")
print(f"Baud: {args.baud:,}")
print(f"Minimum throughput: {minimum_rate:,.0f} B/s")

with serial.Serial(
    args.port,
    args.baud,
    bytesize=serial.EIGHTBITS,
    parity=serial.PARITY_NONE,
    stopbits=serial.STOPBITS_ONE,
    timeout=0.1,
    xonxoff=False,
    rtscts=False,
    dsrdtr=False,
    exclusive=True,
) as ser:

    ser.reset_input_buffer()

    startup_errors = 0

    if args.warmup > 0:
        startup_errors, _ = run_phase(
            ser, "STARTUP", args.warmup
        )

    # Preserve sequence continuity between phases.
    errors, rate = run_phase(
        ser, "MEASUREMENT", args.duration
    )

passed = errors == 0 and rate >= minimum_rate

print("\n========== FINAL RESULTS ==========")
print(f"Startup sequence errors: {startup_errors:,}")
print(f"Measurement errors:      {errors:,}")
print(f"Measurement throughput:  {rate:,.2f} B/s")
print("Measurement result:", "PASS" if passed else "FAIL")

if args.warmup > 0:
    print(
        "Full-session integrity:",
        "PASS" if startup_errors + errors == 0 else "FAIL"
    )

raise SystemExit(0 if passed else 1)
