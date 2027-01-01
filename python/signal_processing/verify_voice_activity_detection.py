# Voice Activity Detection
"""Purpose: Test the integer MAD-based VAD using controlled synthetic signals
and compare the effects of its smoothing, thresholds and confirmation rules.
"""

import numpy as np
import matplotlib.pyplot as plt

FS = 100_000_000 / 2048
FRAME = 1024
HOP = 512
CALIBRATION = 128
SMOOTH_SHIFT = 5
NOISE_SHIFT = 7
ONSET = 5
RELEASE = 25


def frame_mad(pcm):
    values = []
    for start in range(0, len(pcm) - FRAME + 1, HOP):
        frame = pcm[start:start + FRAME].astype(np.int64)
        mean = int(frame.sum()) >> 10
        values.append(int(np.abs(frame - mean).sum()) >> 10)
    return np.array(values)


def vad(mads, smooth_shift=SMOOTH_SHIFT, noise_shift=NOISE_SHIFT,
        onset=ONSET, release=RELEASE, adaptive=True, hysteresis=True,
        freeze=True):
    energy = 0
    noise = 1
    state = "CALIBRATING"
    calibration_sum = 0
    onset_count = release_count = 0
    results = {key: [] for key in
               ("energy", "noise", "on", "off", "active", "start", "end", "state")}

    for k, mad in enumerate(mads):
        mad = int(mad)
        energy = mad if k == 0 else max(0, energy + ((mad - energy) >> smooth_shift))
        threshold_on = max(3 * noise, 300)
        threshold_off = max(2 * noise, 150) if hysteresis else threshold_on
        started = ended = False

        if state == "CALIBRATING":
            calibration_sum += mad
            if k == CALIBRATION - 1:
                noise = max(1, calibration_sum // CALIBRATION)
                state = "IDLE"

        elif state == "IDLE":
            onset_count = onset_count + 1 if energy >= threshold_on else 0

            if adaptive and (onset_count == 0 or not freeze):
                noise = max(1, noise + ((energy - noise) >> noise_shift))

            if onset_count >= onset:
                state = "ACTIVE"
                onset_count = release_count = 0
                started = True

        elif state == "ACTIVE":
            release_count = release_count + 1 if energy < threshold_off else 0

            if adaptive and not freeze:
                noise = max(1, noise + ((energy - noise) >> noise_shift))

            if release_count >= release:
                state = "IDLE"
                release_count = 0
                ended = True

        # Thresholds logged from committed noise; decisions used previous noise.
        results["energy"].append(energy)
        results["noise"].append(noise)
        results["on"].append(max(3 * noise, 300))
        results["off"].append(max(2 * noise, 150) if hysteresis
                              else max(3 * noise, 300))
        results["active"].append(state == "ACTIVE")
        results["start"].append(started)
        results["end"].append(ended)
        results["state"].append(state)

    return {key: np.array(values) for key, values in results.items()}


def verify():
    test_frame = np.tile([-100, 100], FRAME // 2) + 500
    assert frame_mad(test_frame)[0] == 100
    assert frame_mad(np.full(FRAME, 500))[0] == 0
    quiet = [1000] * CALIBRATION

    r = vad(quiet)
    assert r["energy"][0] == 1000
    assert np.all(r["state"][:-1] == "CALIBRATING")
    assert r["state"][-1] == "IDLE" and r["noise"][-1] == 1000

    spike = vad(quiet + [40000] + [1000] * 100)
    assert not spike["start"].any()

    r = vad(quiet + [30000] * 100 + [1000] * 200)
    starts = np.flatnonzero(r["start"])
    ends = np.flatnonzero(r["end"])
    assert len(starts) == len(ends) == 1 and not r["active"][-1]
    start, end = starts[0], ends[0]
    assert np.all(r["active"][start:end])
    assert np.all(r["noise"][start:end + 1] == r["noise"][start - 1])
    assert np.all(r["energy"][start - ONSET + 1:start + 1]
                  >= r["on"][start - ONSET:start])
    assert np.all(r["energy"][end - RELEASE + 1:end + 1]
                  < r["off"][end - RELEASE:end])

    gap = vad(quiet + [25000] * 90 + [1000] * 10 + [25000] * 50
              + [1000] * 200)
    assert gap["start"].sum() == gap["end"].sum() == 1

    rising = vad(quiet + [1800] * 500)
    assert rising["noise"][-1] > 1000 and not rising["start"].any()
    print("PASS: MAD, initialization, calibration, spike rejection, onset,")
    print("      release, noise freezing, short pause and noise adaptation.")


def synthetic_pcm():
    rng = np.random.default_rng(2026)
    time = np.arange(round(12 * FS)) / FS
    noise_amplitude = 1200 + 1000 * np.clip((time - 7) / 3, 0, 1)
    pcm = 5000 + rng.normal(0, noise_amplitude)

    # Acoustic bursts with known boundaries, not recordings of speech.
    intervals = [(2.0, 3.0), (3.1, 4.0), (8.0, 9.2)]
    truth = np.zeros(len(time), dtype=bool)
    for start, end in intervals:
        mask = (time >= start) & (time < end)
        truth |= mask
        envelope = 22000 * (0.8 + 0.2 * np.sin(2 * np.pi * 4 * time[mask]))
        pcm[mask] += envelope * np.sin(2 * np.pi * 440 * time[mask])

    pcm[(time >= 5.5) & (time < 5.501)] += 80000
    return time, np.rint(pcm).astype(np.int32), truth


def compare(mad, time, truth):
    cases = [
        ("Implemented", {}),
        ("Faster activity EMA (1/4)", {"smooth_shift": 2}),
        ("Slower activity EMA (1/128)", {"smooth_shift": 7}),
        ("Faster noise EMA (1/16)", {"noise_shift": 4}),
        ("Fixed calibrated thresholds", {"adaptive": False}),
        ("No hysteresis", {"hysteresis": False}),
        ("Immediate confirmation", {"onset": 1, "release": 1}),
        ("No noise freezing", {"freeze": False}),
    ]
    print("\nParameter comparison (synthetic activity only)")
    print("Configuration                     Starts    Missed (ms)   Extra (ms)")
    for label, options in cases:
        result = vad(mad, **options)
        active = result["active"][CALIBRATION:]
        expected = truth[CALIBRATION:]
        missed = np.count_nonzero(expected & ~active) * HOP / FS * 1000
        extra = np.count_nonzero(~expected & active) * HOP / FS * 1000
        print(f"{label:33} {result['start'].sum():6} {missed:14.1f} {extra:12.1f}")

    result = vad(mad)
    starts = time[result["start"]]
    ends = time[result["end"]]
    print("\nImplemented VAD start times (s):", np.round(starts, 3))
    print("Implemented VAD end times (s):  ", np.round(ends, 3))
    return result


def plot_results(t, pcm, frame_time, mad, truth, result):
    fig, axes = plt.subplots(3, 1, figsize=(12, 8), sharex=True,
                             layout="constrained")
    axes[0].plot(t[::16], pcm[::16], linewidth=0.6)
    axes[0].set(ylabel="PCM counts", title="Synthetic acoustic activity")

    axes[1].plot(frame_time, mad, color="gray", alpha=0.6, label="Frame MAD")
    axes[1].plot(frame_time, result["energy"], label="Smoothed MAD")
    axes[1].plot(frame_time, result["noise"], label="Background estimate")
    axes[1].plot(frame_time, result["on"], "--", label="ON threshold")
    axes[1].plot(frame_time, result["off"], "--", label="OFF threshold")
    axes[1].set(ylabel="PCM counts")
    axes[1].legend(loc="upper right", ncol=2)

    axes[2].step(frame_time, truth.astype(int), where="post", label="Known bursts")
    axes[2].step(frame_time, result["active"].astype(int) + 1.2,
                 where="post", label="Detected activity")
    axes[2].set(xlabel="Time (s)", yticks=[0.5, 1.7],
                yticklabels=["Known", "Detected"], ylim=(-0.15, 2.4))
    axes[2].legend(loc="upper right")
    for ax in axes:
        ax.axvspan(0, frame_time[CALIBRATION - 1], color="gray", alpha=0.12)
        ax.grid(alpha=0.2)

    plt.show()


if __name__ == "__main__":
    verify()
    time, pcm, truth = synthetic_pcm()
    mad = frame_mad(pcm)
    frame_end = FRAME + np.arange(len(mad)) * HOP
    frame_time = frame_end / FS
    # Compare activity at the final sample of each completed frame.
    frame_truth = truth[frame_end - 1]
    result = compare(mad, frame_time, frame_truth)
    plot_results(time, pcm, frame_time, mad, frame_truth, result)
