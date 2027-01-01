# Signal processing references and investigations

These numerical scripts support the FPGA DSP design. Some are standalone historical design investigations; the rational-resampler and MFCC integer functions are also live dependencies of the current offline feature extractor. None of these scripts generates a trained voice model. All examples run from the project root with NumPy, SciPy and Matplotlib installed. Plots are shown interactively; no graphics are required to build a bitstream.

Set the speaker-independent coefficient directory explicitly; several older CLI defaults point to the active local ROM folder, which is absent in a source-only checkout.

```bash
DSP=fpga/personalized/dsp_roms
```

### `verify_framing_and_buffering.py`

Models fixed-length overlapping audio frames in circular storage. Checks frame ordering, sample continuity and wraparound; compares buffer sizes, frame lengths and overlap coverage using synthetic bursts. Prints memory/timing trade-offs and displays plots. The sample-domain framing study is not an end-to-end MFCC or RTL timing test.

```bash
python python/signal_processing/verify_framing_and_buffering.py
```

### `verify_pcm_history_and_segments.py`

Models a PCM history ring, absolute sequence addresses, PCM24-to-PCM16 truncation and START/PCM/END extraction. Exercises wraparound, stalled reads, pre-roll and tail retention, and plots the relationship between chronological sample indices and ring addresses. It is a numerical model, not a direct RTL simulation.

```bash
python python/signal_processing/verify_pcm_history_and_segments.py
```

### `verify_voice_activity_detection.py`

Studies integer mean-absolute-deviation (MAD) activity detection on controlled synthetic signals. Includes noise and energy tracking, calibration, thresholds and state-transition tests. Displays energy, thresholds and expected/detected activity. This is a design study; use `speech_recognition/vad.py` for the current frozen adaptive segmentation and enrollment legality checks.

```bash
python python/signal_processing/verify_voice_activity_detection.py
```

### `verify_rational_resampler.py`

Converts the nominal input rate 48,828.125 Hz to 16 kHz, with exact rational ratio 1024/3125. Loads the four banks of generic Q16 coefficients. Models hardware output count, sample positions, FIR look-ahead/flush, fixed-point rounding and saturation. Compares polyphase and direct evaluation and studies phase/tap count, precision, passband/stopband behavior, boundaries, memory and operation counts. The finite phase bank approximates ideal/SciPy resampling. The integer hardware-matched implementation, `rtl_resample()`, is imported by the current feature extractor.

```bash
python python/signal_processing/verify_rational_resampler.py "$DSP"
```

Optional design-study limits: `--pb6`, `--pb7`, `--sb9`, `--sb10` (dB). Do not change deployed coefficients simply to satisfy an investigation target.

### `verify_mfcc_pipeline.py`

Studies periodic Hann windowing (400 samples, 160 hop), zero padding to 512 FFT inputs, radix-2 FFT with fixed-point scaling, one-sided power, 40 Mel filters, logarithm LUT interpolation and 16 DCT-II cepstral coefficients (excluding C0). Compares fixed-point and floating-point reference operations, window sidelobes/mainlobe width, Mel/log/DCT choices and end-to-end numerical error. Loads generic Hann, twiddle, Mel, log and DCT ROMs. Shared loaders, rounding and fixed-point operations are imported by `features.py`; its batched implementation preserves the integer arithmetic.

```bash
python python/signal_processing/verify_mfcc_pipeline.py "$DSP"
```

Optional window investigation: `--leakage-db -35 --mainlobe-hz 200`. These flags change the comparison criteria, not the deployed Hann coefficients.

## Interpretation

The mathematical reference is not a substitute for hardware verification. The fresh exported classifier was independently tested against RTL on generated holdout vectors; physical trace replay compares feature CRC and scores when the corresponding bitstream and parameters match. Changing coefficients or arithmetic requires renewed numerical and hardware qualification.
