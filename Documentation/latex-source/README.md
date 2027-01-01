# Mathematical technical report

This source replaces the historical DTW-only technical report as the description of the personalized architecture. It separates mathematical derivations, historical experiments, independently measured accuracy, integer equivalence, routed hardware and virtual transport.

## Build

From the repository root:

    bash Documentation/latex-source/build_report.sh

This invokes latexmk or pdfLaTeX and produces Documentation/latex-source/build/main.pdf. The source requires LaTeX, Latin Modern, amsmath, TikZ, PGFPlots 1.18 or newer, booktabs and hyperref. On Debian/Ubuntu, a typical installation is texlive-latex-extra, texlive-pictures, texlive-fonts-recommended, and latexmk. The report uses the section-based article layout with modular preamble and frontmatter. The reviewed PDF is published at ../technical-report.pdf; the build command creates a new local draft in build/main.pdf.

## Source inventory

| File | Content |
|---|---|
| main.tex | Article entry point, includes and section order |
| preamble/ | Package declarations, styling, metadata and macros |
| frontmatter/ | Title block and abstract |
| references.tex | Numbered reference list |
| sections/01_system.tex | System, version boundaries and notation |
| sections/02_acquisition.tex | I2S, UART, buffer, activity detection and boundary control |
| sections/03_dsp.tex | Multirate theory, actual ROMs, windowing, FFT, power, Mel, log, DCT and normalization |
| sections/04_investigations.tex | DTW, medoids, synthetic-to-real transfer and learned model experiments |
| sections/05_cnn.tex | Temporal CNN, conditional device scores, integer arithmetic and training |
| sections/06_validation.tex | Independent test aggregate, parity, timing, resources and live evidence |
| sections/07_integration.tex | FPGA transport, diagnostic ESP32 and Cirkit workflow |
| sections/08_reproduce.tex | Reproduction, source map, limitations |
| generate_figures.py | Recompute PGFPlots CSV tables using generic ROMs and deterministic probes |
| figures/resampler_response.csv | Min/max magnitude over deployed FIR phases |
| figures/fir_taps.csv | Candidate tap sweep and mask results |
| figures/window_response.csv | Rectangular, periodic/symmetric Hann, deployed Q17 and Kaiser responses |
| figures/mel_banks.csv | Exact decoded generic bank weights |
| figures/log_error.csv | Deterministic log approximation error |
| figures/cepstral_retention.csv | Energy retention on deterministic non-speech fixtures |

## Regenerate figures

    "$PYTHON" Documentation/latex-source/generate_figures.py --root .

Requires the DSP Python environment (NumPy, SciPy and Matplotlib). The checked-in CSV data are sufficient for TeX compilation; the script does not access enrollment recordings, private model parameters or personal traces. Per-class test counts in Section 6 are aggregate historical results, embedded directly in TeX.

## Release check

Do not publish generated private model artifacts. Review the compiled PDF page-by-page for equation overflow, figure axes, citations, table layout and consistency before adding it to the public Git worktree. Publish the PDF only after this review.
