# Research roadmap (post-v1.0.0)

The released INT8 temporal CNN and fixed-point DSP are the baseline. Research experiments belong in separate branches (for example research/nanoquant), not in the release datapath until evidence supports a change. Record methods, paper citations, scripts and non-personal aggregate results; keep local training artifacts ignored.

| Direction | Question | Evidence needed |
|---|---|---|
| [NanoQuant](nanoquant/README.md) | Can more compact quantization preserve this task's accuracy and improve actual FPGA cost? | Exact-paper review, controlled Python comparison, integer/RTL parity and routed resources |
| Acoustic robustness | Can boundaries and features handle different sessions, noise and microphone placement? | Separate speakers/sessions, legal-segment rates, per-class confusions |
| Unknown speech rejection | Can a candidate reject silence, background speech and unsupported phrases while retaining supported commands? | Held-out positive/negative test sets, false acceptance and rejection trade-off |
| Hardware optimization | Can latency, BRAM, DSP and timing be improved without changing decisions? | Bit-exact vectors, synthesis, post-route timing/DRC, measured latency |
| User experience | Can enrollment and integration be made easier without hiding evidence or reducing privacy? | Fresh setup and acceptance tests |

The 95% recognition target remains open. Prior 88.33% independent single-speaker accuracy and the fresh 10/12 enrollment holdout describe different models and sets. Neither is a generalization guarantee. Do not pool them.
