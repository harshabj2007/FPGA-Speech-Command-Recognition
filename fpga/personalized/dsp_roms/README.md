# Generic DSP coefficient memories

These tables contain deterministic numerical coefficients, not recordings, features, speaker templates or trained CNN parameters. They are reusable source inputs. The deployment pipeline verifies and copies them to the local `rom/` directory because the existing RTL uses relative ROM paths there. Keep the exact bytes (including line endings) under source control; do not edit the hex text manually.

| File | Stored coefficients | Consumer |
|---|---|---|
| `resample_coeffs_q16_bank0.mem` | First phase bank of Q16 FIR coefficients | `rational_resampler_q16.sv` |
| `resample_coeffs_q16_bank1.mem` | Second phase bank | Same |
| `resample_coeffs_q16_bank2.mem` | Third phase bank | Same |
| `resample_coeffs_q16_bank3.mem` | Fourth phase bank | Same |
| `hann_periodic_400_q17.mem` | 400 periodic Hann weights | `frame_hann_q17.sv` |
| `twiddle_q17_512.mem` | Packed fixed-point real/imaginary FFT twiddles | `fft512_q17.sv` |
| `mel_taps_q17_40x32.mem` | Sparse Mel coefficient/tap mapping for 40 filters, up to 32 entries per filter | `power_mel40_q30.sv` |
| `log_mantissa_q17_257.mem` | 257 samples of logarithm mantissa function | `log_dct16_q17.sv` |
| `dct_16x40_q17.mem` | 16 × 40 DCT-II weights for C1–C16 | `log_dct16_q17.sv` |

Python loaders in `verify_rational_resampler.py` and `verify_mfcc_pipeline.py` interpret these tables for the hardware-matched reference. The rational sample rate ratio is 1024/3125. The finite phase-bank approximation is part of the verified arithmetic, not an ideal filter.

## Use without any personal model

From project root:

```bash
python python/signal_processing/verify_rational_resampler.py fpga/personalized/dsp_roms
python python/signal_processing/verify_mfcc_pipeline.py fpga/personalized/dsp_roms
```

Model-specific files `weights.mem`, `bias.mem`, `multipliers.mem`, `logadd_lut.mem` and `layout.json` are created in a private run by training, not in this directory. Do not publish the generated bundle. Modifications to generic coefficients require new DSP/reference and RTL verification.
