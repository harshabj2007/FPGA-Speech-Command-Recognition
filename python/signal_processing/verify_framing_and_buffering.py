# Framing and Circular Buffer Verification
"""Purpose: Verify frame scheduling, sample order and buffer wraparound,
and compare frame size, overlap and storage trade-offs."""

import random
import matplotlib.pyplot as plt

CLOCK_HZ = 100_000_000
CLOCKS_PER_SAMPLE = 2048
FS = CLOCK_HZ / CLOCKS_PER_SAMPLE

FRAME = 1024
HOP = 512
DEPTH = 2048
BITS = 24
BURST = 300


def milliseconds(samples):
    return 1000 * samples / FS


def read_frame(memory, start, length):
    return [memory[(start + i) % len(memory)] for i in range(length)]


def circular_frames(samples):
    memory = [None] * DEPTH
    write_address = 0
    sample_count = 0
    next_frame = FRAME

    for sample in samples:
        if sample is None:
            continue

        memory[write_address] = sample
        write_address = (write_address + 1) % DEPTH
        sample_count += 1

        if sample_count == next_frame:
            start = (write_address - FRAME) % DEPTH
            yield sample_count, start, read_frame(memory, start, FRAME)
            next_frame += HOP


def verify_frames():
    rng = random.Random(2026)
    samples = [-(2**23), 2**23 - 1, 0, -1]
    samples += [rng.randrange(-2**23, 2**23) for _ in range(8188)]

    # None represents a clock with sample_valid = 0.
    inputs = [value for sample in samples for value in (None, sample)]
    frames = list(circular_frames(inputs))
    starts = list(range(0, len(samples) - FRAME + 1, HOP))

    print("\nFrame schedule and sample order")
    assert len(frames) == len(starts), "Wrong number of frames"

    wrapped = 0
    for i, (count, address, frame) in enumerate(frames):
        start = starts[i]
        assert count == start + FRAME, "Wrong frame timing"
        assert address == start % DEPTH, "Wrong frame address"
        assert frame == samples[start:start + FRAME], "Wrong PCM content"

        if i > 0:
            assert frames[i - 1][2][HOP:] == frame[:FRAME - HOP], "Wrong overlap"

        if address + FRAME > DEPTH:
            wrapped += 1

        print(f"Frame {i:2}: samples {start:4}–{count-1:4}, BRAM base {address:4}")

    assert wrapped > 0, "Wraparound was not tested"
    print(f"PASS: {len(frames)} frames, {wrapped} crossing the buffer boundary")


def compare_buffer_sizes():
    depths = [FRAME, FRAME + HOP, DEPTH, 4096]
    print("\nBuffer depth | Storage (KiB) | Safe interval (ms) | First overwrite (ms)")

    for depth in depths:
        memory = [None] * depth
        for sample in range(depth):
            memory[sample % depth] = sample

        # The first frame survives L-N additional writes.
        assert read_frame(memory, 0, FRAME) == list(range(FRAME))

        memory[depth % depth] = depth
        assert read_frame(memory, 0, FRAME) == [depth] + list(range(1, FRAME)), (
            "First sample was not overwritten correctly"
        )

        storage = depth * BITS / 8192
        safe_time = milliseconds(depth - FRAME)
        overwrite_time = milliseconds(depth - FRAME + 1)
        print(f"{depth:12} | {storage:13.2f} | {safe_time:18.5f} | {overwrite_time:20.5f}")

    print("PASS: first overwrite occurs on the (L-N+1)th additional sample")
    return depths


def compare_frame_lengths():
    lengths = [256, 512, 1024, 2048, 4096]
    print("\nFrame size | Duration (ms) | Hop (ms) | Frames/s | Mean SE / sigma")

    for length in lengths:
        hop = length // 2
        print(f"{length:10} | {milliseconds(length):13.5f} | "
              f"{milliseconds(hop):8.5f} | {FS/hop:8.2f} | {1/length**0.5:15.5f}")

    print("Mean standard error assumes independent samples of equal variance.")
    return lengths


def burst_coverage(hop):
    # Fraction of a rectangular burst contained in the best frame.
    coverage = []
    for onset in range(hop):
        captured = []
        for start in range(-FRAME, onset + BURST + hop, hop):
            overlap = max(0, min(start + FRAME, onset + BURST) - max(start, onset))
            captured.append(overlap)

        coverage.append(max(captured) / BURST)

    return coverage


def compare_overlaps():
    print(f"\nSynthetic burst: {BURST} samples ({milliseconds(BURST):.3f} ms)")
    print("Overlap | Hop | Frames/s | Worst energy (%) | Fully captured (%) | Reads/s")

    results = {}
    for hop in [FRAME, HOP, FRAME // 4]:
        coverage = burst_coverage(hop)
        results[hop] = coverage
        overlap = 100 * (1 - hop / FRAME)
        full = 100 * coverage.count(1.0) / len(coverage)

        print(f"{overlap:6.0f}% | {hop:4} | {FS/hop:8.2f} | "
              f"{100*min(coverage):16.2f} | {full:18.2f} | {FRAME*FS/hop:9.1f}")

    assert min(results[HOP]) == 1.0, "Burst coverage mismatch"
    assert min(results[FRAME]) < 1.0, "Expected boundary loss"
    print("PASS: the illustrative burst fits within a frame at every onset "
          "phase with 50% overlap.")
    return results


def plot_results(lengths, depths, coverage):
    fig, axes = plt.subplots(1, 3, figsize=(14, 4.5), layout="constrained")

    axes[0].bar([str(n) for n in lengths],
                [milliseconds(n) for n in lengths],
                color=["#803e42" if n == FRAME else "#8192a2" for n in lengths])
    axes[0].set(title="Frame duration", xlabel="Frame size (samples)",
                ylabel="Duration (ms)")

    for hop, values in coverage.items():
        phase = [100 * i / hop for i in range(hop)]
        axes[1].plot(phase, [100 * value for value in values],
                     label=f"{100*(1-hop/FRAME):.0f}% overlap",
                     linestyle="--" if hop == FRAME // 4 else "-")
    axes[1].set(title="Short-burst coverage", xlabel="Onset phase (% of hop)",
                ylabel="Best-frame energy (%)", ylim=(45, 105))
    axes[1].legend()

    axes[2].bar([str(depth) for depth in depths],
                [milliseconds(depth - FRAME) for depth in depths],
                color=["#803e42" if depth == DEPTH else "#8192a2" for depth in depths])
    axes[2].axhline(milliseconds(HOP), color="#197866", linestyle="--",
                    label="Hop duration")
    axes[2].set(title="Safe buffer interval", xlabel="Buffer depth (samples)",
                ylabel="Time (ms)")
    axes[2].legend()

    for ax in axes:
        ax.grid(axis="y", alpha=0.25)
        ax.set_axisbelow(True)

    fig.suptitle(f"Framing and circular buffering ({FS:,.3f} Hz)")
    plt.show()


if __name__ == "__main__":
    print(f"Sampling frequency: {FS:,.3f} Hz")
    print(f"Frame: {FRAME}, Hop: {HOP}, Buffer: {DEPTH}, PCM: {BITS} bits")

    verify_frames()
    depths = compare_buffer_sizes()
    lengths = compare_frame_lengths()
    coverage = compare_overlaps()

    print("\nThe sample-level model supports the chosen timing and storage trade-offs.")
    print("Burst coverage is synthetic; speech accuracy and RTL timing are unverified.")

    plot_results(lengths, depths, coverage)
