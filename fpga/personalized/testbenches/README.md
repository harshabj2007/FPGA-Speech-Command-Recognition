# Current enrolled-model testbench

`tb_enrolled_model.sv` declares `tb_personalized_fusion`. It reads newly generated holdout feature vectors and expected model output memories, loads 768 features per test vector, triggers `personalized_fusion_int8`, checks completion, winning class, both action logits and all six device scores bit-for-bit, and reports cycle counts. It does not simulate the microphone, VAD or MFCC frontend.

The testbench is source-only; its vectors and model ROMs are generated privately per user. It is run in a staged build by the root Python deployment wrapper with the vector count parameter.

```bash
# From project root, after training; RUN is the new private training run.
bash scripts/personalize.sh simulate "$RUN"
# Alternatively, build includes this test:
bash scripts/personalize.sh build "$RUN"
```

Fresh verification used 12 vectors and matched 12/12 winners, 24/24 action logits and 72/72 device scores. This confirms exact classifier implementation versus Python for those inputs, not perfect recognition or physical firmware qualification.


## Source-only tests

- `tb_trace.sv`: generates deterministic PCM and telemetry events, checks UART bytes and CRC recovery with the decoder.
- `tb_vad_equivalence.sv`: exercises 50,000 randomized cycles, including wraparound and integer threshold boundaries.
- `adaptive_segment_bounds_reference.sv`: reference implementation for the equivalence bench.

Run from the root:

```bash
bash fpga/personalized/scripts/run_trace_tests.sh
bash fpga/personalized/scripts/run_vad_equivalence.sh
```

Generated results go to ignored `verification/`. Private historical replay fixtures are not included. See [the script guide](../scripts/README.md).

