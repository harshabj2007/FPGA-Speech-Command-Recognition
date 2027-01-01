# PCM History Buffer and Segment Extraction
# Purpose: Verify sample order, pre-roll, tail, merging and overwrite handling
# with synthetic 24-bit PCM and controlled VAD events.

import matplotlib.pyplot as plt
import numpy as np

FS = 100_000_000 / 2048
DEPTH = 32768
PRE_ROLL = 8192
TAIL = 2048


def pcm16(sample):
    return int(sample) >> 8


def extract(pcm, events, stall=range(0)):
    # Event positions count samples already written. Drain available data
    # between microphone samples unless the downstream reader is stalled.
    history = np.empty(DEPTH, dtype=np.int16)
    segments = []
    begin = stop = None
    for written, sample in enumerate(pcm, start=1):
        history[(written - 1) % DEPTH] = pcm16(sample)

        if events.get(written) == "start":
            if begin is None:
                begin = written - min(written, PRE_ROLL)
                cursor = begin
                output = []
            stop = None  # A new start during the tail keeps the segment open.

        if events.get(written) == "end":
            stop = written + TAIL

        if begin is None or written in stall:
            continue

        while cursor < written and cursor != stop:
            if written - cursor > DEPTH:
                raise BufferError(f"Overwritten sample {cursor}")
            output.append(history[cursor % DEPTH])
            cursor += 1

        if cursor == stop:
            segments.append((begin, stop, np.array(output, dtype=np.int16)))
            begin = stop = None

    if begin is not None:
        raise ValueError("Incomplete segment or missing tail")
    return segments


def check_segments(label, pcm, events, expected, stall=range(0)):
    segments = extract(pcm, events, stall)
    assert len(segments) == len(expected), label
    for (begin, stop, samples), bounds in zip(segments, expected):
        assert (begin, stop) == bounds, label
        # Independent reference: direct slice of the original linear array.
        reference = pcm[begin:stop] // 256
        np.testing.assert_array_equal(samples, reference)
        print(f"PASS  {label:22} [{begin}, {stop})  {len(samples)} samples")


def verify():
    limits = [-8388608, -257, -256, -1, 0, 255, 256, 8388607]
    assert [pcm16(x) for x in limits] == [-32768, -2, -1, -1, 0, 0, 1, 32767]
    print("PASS  Signed 24-bit to 16-bit conversion")

    rng = np.random.default_rng(2026)
    pcm = rng.integers(-2**23, 2**23, size=140000, dtype=np.int32)
    assert extract(pcm, {}) == []
    print("PASS  No activity produces no segments")
    check_segments("Startup", pcm, {1000: "start", 4000: "end"}, [(0, 6048)])
    check_segments("Multiple wraps", pcm, {36000: "start", 120000: "end"},
                   [(27808, 122048)])
    check_segments("Restart during tail", pcm,
                   {10000: "start", 20000: "end", 21000: "start", 30000: "end"},
                   [(1808, 32048)])
    check_segments("Separate commands", pcm,
                   {10000: "start", 20000: "end", 40000: "start", 50000: "end"},
                   [(1808, 22048), (31808, 52048)])

    events = {10000: "start", 40000: "end"}
    # The oldest required sample is 1808. It survives through write 34576.
    check_segments("Last safe read", pcm, events, [(1808, 42048)],
                   stall=range(10000, 34576))
    try:
        extract(pcm, events, stall=range(10000, 34577))
    except BufferError as error:
        assert str(error) == "Overwritten sample 1808"
        print("PASS  One write later, extraction aborts at sample 1808")
    else:
        raise AssertionError("Overwritten audio went undetected")


def demonstrate():
    time = np.arange(round(3 * FS)) / FS
    tone = np.sin(2 * np.pi * 440 * time)
    burst = (time >= 0.9) & (time < 2.0)
    pcm = np.rint(500000 * tone * burst).astype(np.int32)

    # Artificial VAD events, independent of the known tone boundaries.
    onset = round(1.0 * FS)
    release = round(2.3 * FS)
    begin, stop, samples = extract(pcm, {onset: "start", release: "end"})[0]
    np.testing.assert_array_equal(samples, pcm[begin:stop] // 256)
    print(f"Tone kept from {begin / FS:.4f} to {stop / FS:.4f} s")
    print(f"History size: {DEPTH} samples. Output: {len(samples)} samples.")

    fig, (signal, address) = plt.subplots(2, 1, figsize=(11, 6), sharex=True,
                                         layout="constrained")
    signal.plot(time, pcm, color="#64748b", linewidth=0.6)
    signal.set(title="Synthetic 440 Hz burst and selected audio", ylabel="24-bit PCM")
    indices = np.arange(begin, stop)
    address.scatter(indices / FS, indices % DEPTH, s=0.3, color="#24568c")
    address.set(title="Physical addresses read in chronological order",
                xlabel="Input time (s)", ylabel="Ring address",
                yticks=[0, 16384, DEPTH - 1], xlim=(0, 3))
    for ax in (signal, address):
        ax.axvspan(begin / FS, onset / FS, color="#408aff", alpha=0.23, label="Pre-roll")
        ax.axvspan(onset / FS, release / FS, color="#21a673", alpha=0.17, label="VAD active")
        ax.axvspan(release / FS, stop / FS, color="#ff9f30", alpha=0.35, label="Tail")
        ax.grid(alpha=0.2)
    signal.legend(loc="upper left")
    plt.show()


if __name__ == "__main__":
    verify()
    demonstrate()
