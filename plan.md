# PhaseQwen4 HIP/ROCm Port Plan

## Source evidence and scope

Primary sources:

- [PhaseQwen4 model card](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B)
- [Model repository manifest](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B/raw/main/MANIFEST_SHA256.json)
- [v6 receipt](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B/raw/main/receipts/phaseattn_v6_biphasic_receipt.json)
- [v5 master receipt](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B/raw/main/receipts/phase_qwen4_35b_master_receipt.json)
- [v10 patch](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B/raw/main/llamacpp/phaseattn_llamacpp_vulkan_v10_1579b0254.patch)
- [v6 patch](https://huggingface.co/unifiedenergy11/PhaseQwen4-35B-A3B/raw/main/llamacpp/phaseattn_llamacpp_vulkan_v6_1579b0254.patch)

Model facts relevant to this port:

- License: Apache-2.0.
- Base model: Qwen4-35B-A3B, a 30-Gated-DeltaNet plus 10-QSA-full-attention architecture.
- GGUF distribution: three shards totaling approximately 30.663 GiB.
- Shard 1 is metadata/tokenizer, approximately 0.01 GB.
- Shard 2 contains 256 routed MoE experts and is approximately 26.07 GB; it is stated to be byte-identical to stock Qwen4.
- Shard 3 contains 60 PhaseLoRA-patched attention tensors and is approximately 4.56 GB.
- The exact V-mean file is `gguf/phase_qwen4_vmean_noleak.bin`, 20,608 bytes.
- Standalone adapters are optional: `PhaseLoRA-Qwen4-35B-E8.gguf` (13.13 MB) and `PhaseQwen4-35B-QO-Swarm-Specialist.gguf` (10.0 MB).
- The model repository advertises Engine v10, with the core port based on the v10 patch. v10 updates the v6 design and is not a drop-in replacement for the v6 patch.
- The repository's manifest was inspected as of 2026-12-31 but does not list the v10 patch; validate every downloaded artifact directly against a current manifest or independently published SHA-256 before integration.

Published operating modes:

| Mode | K/V KV types | QSA index | Frontier | Intended use |
|---|---|---|---|---|
| Flagship | `phase_q2` / `phase_e8` | compact `q8_0` | `512` plus `qwen4_l35` water-fill | Best agent, math, and code behavior |
| Extreme | `phase_e8` / `phase_e8` | compact `q4_0` | `1024` | Lowest advertised VRAM and 60K retrieval |
| Minimal | `phase_q2` / `phase_e8` | compact `q8_0` | none or `512` | v5-compatible long-context mode |
| F16 anchor | `f16` / `f16` | compact or standard `f16` | optional `512` | Numerical compatibility baseline |

The port must implement these modes independently of a preset. Do not expose only the flagship preset because it may not exercise the complete backend.

## Hardware and benchmark caveat

The repository's receipts describe an AMD Radeon 8060S with Vulkan 1.4, 64 GB unified memory, Ryzen AI MAX+ 395, and Windows 11.

The existing repository target is an RX 6800/gfx1030 with 16 GB VRAM and 128 GB system RAM. Published 8060S throughput and VRAM figures are therefore **not acceptance targets** and must be reproduced locally. The port must also determine whether gfx1030 supports or rejects required HIP features, including custom tensor copies and flash-attention instructions.

Published benchmark evidence includes:

- Stock F16 1M KV plus indexer: approximately 25 GiB.
- `phase_q2/e8` plus compact `q8_0`: approximately 2.452 GiB.
- `phase_e8/e8` plus compact `q4_0`: approximately 1.592 GiB.
- Flagship v6: approximately 2.594 GiB at 1M, with `44.5` advertised t/s.
- Extreme v6: approximately 1.612 GiB at 1M, with `44.0` advertised t/s.
- 32K WikiText-2 F16 anchor: approximately `6.6228` PPL.
- 32K Phase `q2/e8` plus compact index and V-mean: approximately `6.9466` PPL.
- 32K Flagship equalized `q2/e8` plus water-fill: approximately `6.7242` PPL.
- 32K Extreme `e8/e8`, frontier 1024, gain `1.4704`: approximately `7.1465` PPL.
- 60K needle: 10/10 in the published flagship and extreme modes.
- 16-turn 42K agent: 16/16 XML, 7/7 JSON, 16/16 exact args, and 22/22 hops for the flagship mode.

Treat these values as upstream claims requiring independent local verification. No success claim should be made solely from receipt content.

## Goal

Enable PhaseQwen4-35B-A3B to run on the repository's native HIP/ROCm build chain on AMD GPUs while preserving the existing ROCm model catalog and preset behavior.

This plan portably implements the upstream PhaseAttn functionality; it does not rely on a separate Vulkan build.

## Scope

Required port areas:

- Custom PhaseAttn GGML tensor types
- HIP kernels for quantization, copy, KV-cache, and flash attention
- Biphasic and fractal KV-cache graph support
- Compact QSA indexer support
- Qwen4 Exp model graph integration
- ROCm build, preset, environment-variable, and validation support

Existing stock llama.cpp model configurations must remain unchanged and usable.

## Implementation phases

### 1. Establish a reproducible baseline

1. Use a dedicated worktree or branch; do not modify the existing ROCm build checkout in place.
2. Pin llama.cpp exactly to commit `1579b0254`.
3. Decide whether v10 or v6 is the first implementation baseline. v10 is 216,076 bytes and advertises the diagnostic and v8-v10 additions; v6 is 144,825 bytes and is the upstream quickstart/recommended patch. The v6 receipt is the most complete reproducible reference currently available.
4. Start from v6 if it provides the smallest correctness gate, then port v10 features only after v6 parity is proven.
5. Apply the selected upstream patch to that checkout.
6. Record the exact patch SHA-256, source commit, build backend, GPU target, and build date in build output.
7. Add an explicit patch/build state check to prevent applying an incompatible patch to a newer source tree.
8. Download and verify required GGUF shards and the V-mean file before build tests.

Known SHA-256 values:

| Artifact | SHA-256 |
|---|---|
| V-mean | `0881ead4eea07ad5fff42c32b33b337ec170740a3f96f7d53d696fc69d01a76d` |
| v6 patch | `a5daadd996e98090177bf10eec5a8c0a0acac6f5e58fad8088bc60804e0a6325` |
| v10 patch, downloaded 2026-12-31 | `c16e8ea9827e403d480089b23a99095cc1bd3ea52e2d9fbe34e3981a83dd409c` |
| Shard 1 | `3541f3a49fa532033534566924d059f408365636fb0bb7e43743e3a1868e972c` |
| Shard 2 | `5adee87dac6970b651dae0221d822f8ffbe99f3dbd49b9f654c750ae091a0634` |
| Shard 3 | `1edb24d0a117c0a8ce833915d3d6cc2efbf28677024fd08220d6f46b9748a7a3` |
| v5 master receipt | `26679611156108e45c61f35585baa24f76153de8900d6629bdcd9c9a74e68424` |

Recheck all hashes against `MANIFEST_SHA256.json` rather than trusting a manually transcribed row. The v10 patch is not listed in the inspected manifest, so its hash must be recorded separately and revalidated against a current upstream artifact.

Acceptance:

- The patched source is cleanly reproducible.
- The repository can report source commit, patch hash, and build backend.
- Existing non-PhaseQwen presets remain buildable and launchable.

### 2. Separate backend-neutral and backend-specific work

Move or confirm the following backend-neutral changes:

- GGML type definitions
- Quantization block layouts
- Qwen4 Exp graph changes
- V-mean, LSE, frontier, water-fill, and compact-indexer logic
- Environment-variable parsing

Identify and isolate unsupported HIP/CUDA operations before implementing kernels.

Acceptance:

- CPU-only builds compile with all new graph types.
- No backend-specific Vulkan calls are required for the HIP build.

### 3. Implement PhaseAttn GGML types

Add and register:

- `GGML_TYPE_PHASE_Q3`
- `GGML_TYPE_PHASE_Q2`
- `GGML_TYPE_PHASE_E8`

For each type, implement or register:

- Block layout and metadata
- Quantize/dequantize reference operations
- HIP quantization kernels
- HIP copy and row operations
- `get_rows` and `set_rows`
- KV-cache serialization and validation
- Tensor backend support checks

Acceptance:

- CPU and HIP quantization/dequantization produce bit-identical or verified-tolerance-equivalent values.
- F32/F16 conversion paths are stable.
- GGML model loading and KV-cache allocation succeed.

### 4. Implement HIP flash attention

Add HIP support for:

- `ggml_flash_attn_ext_lse`
- Split-KV execution
- Per-split output and LSE generation
- Split-KV LSE reduction
- Phase Q3/Q2/E8 K/V dequantization
- F16 working-memory frontier attention
- Causal masks and sparse QSA masks

Start with a scalar or portable HIP implementation rather than an optimized ROCWMMA implementation.

Acceptance:

- F16 reference and split-KV HIP attention are numerically equivalent within a measured tolerance.
- LSE values match the required exact fusion formula.
- F32 accumulation produces stable long-context results.
- Decode and prefill graphs execute on the target GPU.

### 5. Implement HIP KV-cache operations

Port or register:

- Phase K/V cache copy paths
- Per-layer cache types
- Biphasic frontier ring storage
- Mid-tier storage
- Fractal archive/frontier split modes
- Cache checkpoints and cache-RAM interactions
- QSA indexer pooled and compact index paths

Acceptance:

- Cache allocation matches configured types.
- Frontier ring wrapping preserves token order.
- Cache reuse and graph reuse remain valid across requests.
- Existing KV-cache behavior is unchanged for non-PhaseAttn models.

### 6. Integrate Qwen4 Exp and PhaseAttn graph logic

Preserve these model behavior changes:

- Compact QSA indexer
- Deferred V-mean subtraction/restoration
- H64 rotations
- Archive/frontier split-attention
- K/V gains and LSE bias
- Three-tier and water-fill modes
- 1M-context input layout

Acceptance:

- The model loads from the split GGUF shards.
- Graph construction succeeds for standard and PhaseAttn modes.
- The 1M-context graph allocates as configured.
- KV type selection is visible in server startup logs.

### 7. Update ROCm build automation

Update [llama-rocm.ps1](C:/Users/Root/llama-ROCm/llama-rocm.ps1):

- Clone or prepare a dedicated PhaseAttn source checkout.
- Verify commit `1579b0254`.
- Verify the v10 patch can be applied exactly once.
- Build with `GGML_HIP=ON` and the existing target architecture.
- Install the PhaseAttn-specific server into a dedicated build directory or track the backend in existing build state.
- Prevent mixing existing non-PhaseAttn builds with incompatible patched sources.

Backend-specific caveat:

- The inspected v10 patch contains CPU and Vulkan modifications and adds Vulkan flash-attention, dequantization, shader, and indexer paths.
- It contains no HIP or CUDA backend implementation in the patch diff reviewed for this plan.
- Do not advertise `GGML_CUDA=ON` or `GGML_HIP=ON` as satisfying the patch until corresponding kernels are present.
- Keep stock and PhaseAttn builds separate until parity gates pass.

Recommended CMake approach:

1. Keep the existing stock ROCm build unchanged.
2. Add a separate PhaseAttn build directory.
3. Select the appropriate server executable explicitly.
4. Only add a preset/catalog entry after successful build validation.

Acceptance:

- Stock ROCm builds remain reproducible.
- Switching to PhaseAttn does not overwrite or delete an existing stock build.
- Build state clearly identifies whether it contains PhaseAttn HIP support.

### 8. Add the model preset only after backend support exists

Once validated, add PhaseQwen4 to [llama-cpp-launcher.ps1](C:/Users/Root/llama-ROCm/llama-cpp-launcher.ps1):

- Download all three GGUF shards
- Download `phase_qwen4_vmean_noleak.bin`
- Add a dedicated preset
- Configure environment variables at server startup
- Set PhaseAttn KV and compact-indexer modes
- Refuse selection if the backend or source state is missing

Preserve existing preset sections and never overwrite user-modified sections.

### 9. Validation matrix

Port-specific validation priorities derived from the upstream evidence:

- Gate 0: compare single-pass and biphasic split-KV attention at 32K. The upstream v6 receipt seals exact CPU layer-3 parity with `0.0` max absolute difference.
- Gate 1: run 32K WikiText-2 at F16, `phase_q3`, `phase_q2/e8`, and `phase_e8/e8`.
- Gate 2: test 60K needles and 42K multi-turn cache reuse before attempting 1M context.
- Gate 3: test only after the model, KV, and flash-attention paths pass Gates 0-2.

Required operating-mode tests:

| Test | `ctk` | `ctv` | Index | Frontier | Water-fill | Minimum purpose |
|---|---|---|---|---|---|---|
| F16 anchor | `f16` | `f16` | `f16` | `512` optional | none | Numerical baseline |
| Q3 compatibility | `phase_q3` | `f16` or `phase_q3` | `q8_0` | `512` | none | Custom 3-bit quantization |
| Flagship | `phase_q2` | `phase_e8` | `q8_0` | `512` | `qwen4_l35` | Agent/math/code mode |
| Extreme | `phase_e8` | `phase_e8` | `q4_0` | `1024` | none | Minimum VRAM and 60K retrieval |
| Minimal | `phase_q2` | `phase_e8` | `q8_0` | none | none | Legacy/compatibility mode |

Environment variables required by the upstream implementation:

- `PHASEATTN_COMPACT_IDX=1`
- `PHASEATTN_IDX_TYPE=q8_0|q4_0|f16`
- `PHASEATTN_V_MEAN_FILE=<path>`
- `PHASEATTN_FRONTIER=512|1024`
- `PHASEATTN_WATERFILL=qwen4_l35`
- `PHASEATTN_ARCH_K_GAIN=<override>`
- `PHASEATTN_LAYER_TYPES=<layer:type/type>`
- `PHASEATTN_ARCH_LSE_BIAS=auto|<float>`
- `PHASEATTN_V_ROT256` only in explicit A/B tests, not in the default mode

Constraints to enforce:

- Biphasic mode requires one stream, Flash Attention enabled, and ubatch size no larger than the frontier.
- The compact QSA indexer is intended for streaming, append/suffix reuse, and the latest 4,096-ring behavior. Arbitrary mid-context deletions must fall back to the uncompacted indexer.
- PhaseLoRA is optional and must not be assumed required merely to load the base PhaseQwen GGUF.
- The specialist swarm LoRA and `.phasepkt` format are follow-up validation, not required for initial model serving support.

Run all tests on the primary target, initially RX 6800/gfx1030.

Functional tests:

- HIP backend loads
- Split GGUF model loads
- F16 and conventional KV modes load
- Phase KV modes load
- Small context generate/stop
- Multi-turn prefix reuse
- Cache checkpoint save/restore
- Compact and non-compact QSA index modes
- Server preset selection
- Existing model smoke tests

Numerical tests:

- CPU/HIP quantization parity
- F16/Split-KV LSE parity
- 32K WikiText-2 perplexity
- Long-context sampling stability
- 60K needle recall
- 1M-context allocation and streaming
- Independently recompute the v5 and v6 receipt SHA-256 values; do not report upstream benchmarks as locally verified receipts

Performance tests:

- Prefill throughput
- Decode throughput
- KV and indexer VRAM usage
- Cache reuse latency
- 128GB RAM/system-MOE behavior

Acceptance gates:

- No crash or fallback to CPU for core attention operations
- Numerical parity target agreed before optimization
- 32K test completes reliably
- 1M context stays within measured VRAM and RAM limits
- Existing ROCm model suite passes unchanged

## Recommended delivery strategy

Use staged delivery:

1. Stock HIP build remains available.
2. Add CPU/graph support and PhaseAttn type registration.
3. Add a slow portable HIP implementation.
4. Verify correctness.
5. Optimize kernels after correctness passes.
6. Add launcher/download/preset integration.
7. Document hardware and context limitations.

Do not expose PhaseAttn as supported until the HIP flash-attention and KV-cache paths have passed correctness tests.

## Risks

- The upstream patch is Vulkan-specific and may contain shader assumptions unavailable to HIP.
- Custom GGML types require changes across every GGML dispatch and tensor-conversion table.
- Split-KV fusion can have subtle numerical differences.
- Runtime graph reuse may invalidate frontier or compact-index state.
- `1579b0254` may be incompatible with later repository changes.
- RX 6800/gfx1030 behavior may differ from 8060S/Vulkan benchmark hardware.
- Ported benchmark claims must not be assumed until reproduced locally.
- The repository advertises the v10 patch, while the complete published receipts inspected here primarily cover v5/v6. v10-only observability and 3-tier behavior need separate gates.
- The upstream model card's performance claims were measured on 8060S Vulkan, not RX 6800 HIP.

## Initial implementation recommendation

Start with a separate HIP/ROCm PhaseAttn build. Port correctness first; do not replace or weaken the existing stock ROCm build.
