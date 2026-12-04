# IronPopper

**IronPopper** is a clean-room port of [Popper](https://github.com/logic-and-learning-lab/Popper) — an Inductive Logic Programming (ILP) system based on *Learning From Failures (LFF)* — written in **pure, `no_std` LLVM IR (`.ll`)** so it can compile and run anywhere LLVM targets.

> Zero `libc`. Zero OS syscalls. Zero Python, SWI-Prolog, Clingo, or OR-Tools runtimes. Just caller-provided memory and portable LLVM assembly.

---

## Why Pure `no_std` LLVM IR?

Upstream Popper 5.x orchestrates several heavyweight runtimes (Python 3.14, Cython, SWI-Prolog via `janus_swi`, Clingo ASP, PySAT, and Google OR-Tools). **IronPopper** replaces the entire stack with self-contained, target-agnostic LLVM IR modules operating strictly over a caller-provided memory arena:

| Upstream Popper Component | External Dependency | IronPopper `no_std` LLVM IR Replacement |
| :--- | :--- | :--- |
| Bitsets & Hashing | `bitarray`, `cykhash`, Cython | `src/core/bitset.ll` (`@llvm.ctpop`/`@llvm.cttz`), `src/core/hash.ll` |
| Input Parsing (`exs`/`bk`/`bias`) | SWI-Prolog / Python | `src/parser/` (zero-copy Prolog-subset lexer & parser) |
| Hypothesis Testing (`tester.py`) | SWI-Prolog (`janus_swi`) | `src/tester/` (bounded Datalog / SLD evaluator over dense `i32` IDs) |
| BK Constraints (`bkcons.py`) | SWI-Prolog | `src/bkcons/` (relational property inference on indexed KB) |
| Generator (`gen_*.py`, `alan.pl`) | Clingo (ASP) | `src/gen/` (self-contained CDCL SAT / CSP hypothesis generator) |
| Pruning (`subsume.py`, `unsat.py`, `allsat.py`) | Python / PySAT | `src/prune/` (theta-subsumption, unsat & all-sat core extraction) |
| Combiner (`combiner_*.py`, `joiner.py`) | OR-Tools CP-SAT / NuWLS | `src/combiner/` (exact branch-and-bound set-cover & MDL combiner) |
| LFF Loop (`loop.py`) | Python | `src/loop/` (`@ip_solve` flat C-ABI entry point) |

### Run Everywhere

Because core modules under `src/` omit `target triple` and `target datalayout`, never call `libc`, and allocate strictly from a caller-passed memory arena, the linked `ironpopper_core.bc` bitcode compiles to:

- **Native desktop/server**: `aarch64` (macOS Apple Silicon, Linux ARM64), `x86_64` (Linux, macOS, Windows), `riscv64`
- **WebAssembly**: `wasm32-unknown-unknown` (browsers, Cloudflare/Edge workers, WASI) with zero runtime imports
- **Bare-metal / Embedded / Kernel**: `thumbv7em-none-eabi`, `riscv32-unknown-none`, OS kernels, enclaves
- **JIT / Interpreter**: `lli`

---

## Example Problem

IronPopper consumes Popper's standard three-file specification (passed as raw byte slices into `@ip_solve`):

**Examples (`exs.pl`)**
```prolog
pos(grandparent(ann,amelia)).
pos(grandparent(steve,amelia)).
pos(grandparent(ann,spongebob)).
neg(grandparent(amy,amelia)).
```

**Background Knowledge (`bk.pl`)**
```prolog
mother(ann,amy).
mother(ann,andy).
mother(amy,amelia).
mother(linda,gavin).
father(steve,amy).
father(steve,andy).
father(gavin,amelia).
father(andy,spongebob).
```

**Bias (`bias.pl`)**
```prolog
head_pred(grandparent,2).
body_pred(mother,2).
body_pred(father,2).
```

**Learned Hypothesis**
```prolog
grandparent(A,B):- mother(A,C),mother(C,B).
grandparent(A,B):- father(A,C),mother(C,B).
grandparent(A,B):- mother(A,C),father(C,B).
```

---

## Architecture & Memory Model

```text
  Host (POSIX CLI / Browser WASM / Bare-Metal Firmware)
    │  passes: (exs_ptr, exs_len), (bk_ptr, bk_len), (bias_ptr, bias_len),
    │          (arena_ptr, arena_cap), (out_ptr, out_cap), settings
    ▼
  ┌────────────────────────────────────────────────────────────────┐
  │                 ironpopper_core.bc (pure LLVM IR)              │
  │                                                                │
  │  Parser ──► Indexed KB ──► BK Constraints                      │
  │                                  │                             │
  │             ┌────────────────────▼────────────────────┐        │
  │             │         Learning From Failures          │        │
  │             │  Generate (CDCL) ─► Test (SLD/Datalog)  │        │
  │             │         ▲                  │            │        │
  │             │         └── Constrain ◄────┤            │        │
  │             │         (Subsume / Cores)  ▼            │        │
  │             │                    Combine (Size/MDL)   │        │
  │             └─────────────────────────────────────────┘        │
  │                                  │                             │
  │                        Format Hypothesis ──► out_buf           │
  └────────────────────────────────────────────────────────────────┘
```

- **No global mutable state**: all solver state is stored inside the caller-provided arena.
- **Deterministic & bounded**: explicit error codes (`IP_OK`, `IP_ERR_OOM`, `IP_ERR_SYNTAX`, `IP_ERR_LIMIT`, `IP_ERR_UNSAT`) with zero panics or undefined behavior on resource exhaustion.

---

## Requirements & Building

You only need an LLVM 15+ toolchain (`llvm-as`, `llvm-link`, `opt`, `llc`, `wasm-ld`, and optionally `clang` for native host tests).

On macOS with Homebrew:
```bash
brew install llvm lld
export LLVM_BIN=/opt/homebrew/opt/llvm/bin
```

## Verified Multi-Target Builds & Footprint

All 14 core LLVM IR modules under `src/` pass `opt -passes=verify` and compile cleanly from the same target-agnostic `build/ironpopper_core.bc` with **zero `libc` / zero external imports**:

| Target Triple | Artifact | Size |
| :--- | :--- | :---: |
| `arm64-apple-darwin` (Native) | `build/ironpopper_core.native.o` | ~68 KB |
| `x86_64-unknown-linux-gnu` | `build/ironpopper_core.x86_64.o` | ~74 KB |
| `wasm32-unknown-unknown` (0 imports) | `build/ironpopper_core.wasm` | 73 KB |
| `riscv32-unknown-none-elf` | `build/ironpopper_core.riscv32.o` | ~88 KB |
| `thumbv7em-none-eabi` (Cortex-M) | `build/ironpopper_core.thumbv7em.o` | ~82 KB |

### Full Upstream Popper 5.0.0 Parity (**51 / 51 Examples Solved**)

IronPopper solves **all 51 / 51** examples from the upstream [Popper 5.0.0](https://github.com/logic-and-learning-lab/Popper) benchmark suite across every domain family:

| Domain Family | Solved | Key Capabilities Exercised |
| :--- | :---: | :--- |
| **IGGP** (`iggp-*`: `polgrimage`, `sokoban`, `eight-puzzle`, `buttons`, `farming`, `horseshoe`, `hextforthree`, `connect4team`, `dont-touch`, `ultimatium`, `minimal-decay`, etc.) | **17 / 17** | Type-reachability pruning, 3-pass rare-head-arg0-first literal ordering, coverage-deduped joiner (`-j`), 1k–25k example scaling |
| **Program Synthesis** (`synthesis-*`: `alleven`, `contains`, `dropk`, `droplast`, `evens`, `filter`, `finddupl`, `last`, `length`, `reverse`) | **10 / 10** | Functional/recursive output evaluation, multi-arg normalized cycle detection, unary KB fact binding, 2-recursive 3-clause pair search, list/arithmetic builtins |
| **Noisy MDL** (`noisy-*`: `alzheimer_*`, `dropk-20`, `wn18rr1`, `wn18rr3`, `zendo`, `trains`, etc.) | **9 / 9** | Exact Popper MDL (`fn + fp + size`), noisy + recursion joint search (`@ip_rec_joint_search_noisy`), noisy early-exit pruning |
| **Trains** (`trains1`–`trains4`) | **4 / 4** | Multi-clause noiseless set-cover combiner, LFF specialization/generalization pruning |
| **Zendo** (`zendo1`–`zendo3`) | **3 / 3** | Multi-literal joiner (`-j`), relational BK rules |
| **1D-ARC** (`1d_pcopy_1c`, `1d_flip`) | **2 / 2** | 3-pass literal ordering + joiner (`-j`) |
| **Robots** (`robots-linear`, `robots-recursion`) | **2 / 2** | Compound terms (`w(X,Y)`), directions, 128-deep recursive trajectories |
| **Kinship** (`kinship-pi`, `kinship-ancestor`) | **2 / 2** | Predicate invention (`--pi`) and recursive clauses (`-r`) |
| **Other** (`andersen`, `imdb3`) | **2 / 2** | Recursive program analysis & relational learning |
| **Total Upstream Popper 5.0.0 Suite** | **51 / 51** | **100% pure `no_std` LLVM IR + MLIR** |

### Advanced Popper & Prolog/ASP Capabilities (Beyond the 51 Benchmarks)

- **Optional Bias & CLI Modes**: `non_datalog.`, `allow_singletons.`, `functional.`, `max_literals(N).`, and `--all-opt` (enumerates all tied optimal covers separated by `---`).
- **Prolog BK Rule Extensions**: Ground constants & anonymous `_` variables, negation-as-failure (`\+`), green/red cut (`!`), `findall/3`, unification/inequality (`=`, `\=`), integer & IEEE-754 float comparisons (`<`, `>`, `=<`, `>=`), and `is` integer/float arithmetic (`+`, `-`, `*`, `/`, `//`, `mod`).
- **Clingo ASP Integrity Constraints (`bias.pl`)**: Per-predicate cardinality limits (`:- #count{... : body_literal(C, P, A, Vars)} > K.`), pairwise mutual exclusion (`:- body_literal(C, P, _, _), body_literal(C, Q, _, _).`), and global predicate prohibition (`:- body_literal(_, P, _, _).`).
- **Magic-Value Constant Learning & Multi-Level PI**: `magic_value(Pred, ArgIdx).`, `magic_value_type(T).`, `magic_value_all.`, and nested multi-level predicate invention (`inv1` + `inv2`).

### GPU Compute Backends via MLIR (`src/gpu/kernels.mlir`)

Data-parallel ILP workloads — **batch bitset gain scoring** (`ip_gpu_bitset_score_batch`), **parallel LFF nogood signature screening** (`ip_gpu_nogood_filter_batch`), and **hash-indexed ground-example evaluation** (`ip_gpu_batch_eval_facts`) — are implemented in portable MLIR (`gpu` + `scf` + `arith` + `memref` dialects) and compiled via `make test-gpu` from a single source to:

| GPU Backend | Artifact | Size | Runtime Ecosystem |
| :--- | :--- | :---: | :--- |
| **SPIR-V** (`v1.3`, `GLCompute`) | `build/gpu/kernels.spv` | 8.6 KB | Vulkan, OpenCL, WebGPU, Metal (MoltenVK) |
| **NVIDIA CUDA PTX** (`sm_80`) | `build/gpu/kernels.ptx` | 19.1 KB | CUDA Driver API (Ampere / Ada / Hopper / Blackwell) |
| **AMD ROCm AMDGPU** (`gfx1100`) | `build/gpu/kernels.amdgpu.s` | 48.1 KB | ROCm / HIP (RDNA 3 / CDNA) |
| **MLIR GPU Test** | `tests/unit/test_gpu.mlir` | — | Executed directly via `mlir-opt` + `mlir-translate` + `llc` |

## Benchmarks (Apple M2 Pro: 12-Core CPU + 19-Core Metal 4 GPU)

All end-to-end timings and Peak RSS memory measurements are captured via `/usr/bin/time -l` with `--timeout 45`. Every benchmark produces **100% identical scores and optimal sizes** across Native CPU (`arm64`), Zero-Import WASM (`wasm32`), and Apple Metal GPU (`Metal 4`).

### 1. Original Popper 5.0.0 vs IronPopper CPU (`arm64` & `wasm32`)

Run via `python3 benchmarks/bench.py --timeout 45`:

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper CPU `arm64` (Score / CPU / Peak RSS / Arena) | IronPopper WASM `wasm32` (Score / CPU / Peak RSS) | CPU / RAM Win |
| :--- | :--- | :--- | :--- | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 6,340 ms / 186.7 MB | TP:5/5 FP:0 Sz:7 / <10 ms / 1.7 MB / 0.06 MB | TP:5/5 FP:0 Sz:7 / 140 ms / 48.5 MB | **>600x CPU / 107.7x RAM** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 850 ms / 127.7 MB | TP:3/3 FP:0 Sz:6 / <10 ms / 1.8 MB / 0.18 MB | TP:3/3 FP:0 Sz:6 / 100 ms / 49.1 MB | **>80x CPU / 70.4x RAM** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 860 ms / 127.7 MB | TP:8/8 FP:0 Sz:9 / 20 ms / 1.9 MB / 0.28 MB | TP:8/8 FP:0 Sz:9 / 160 ms / 52.6 MB | **43.0x CPU / 67.5x RAM** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 2,310 ms / 199.1 MB | TP:1000/1000 FP:0 Sz:6 / 490 ms / 7.7 MB / 3.84 MB | TP:1000/1000 FP:0 Sz:6 / 840 ms / 62.5 MB | **4.7x CPU / 25.8x RAM** |
| `synthesis-alleven` (Lists+Rec) | TP:4/4 FP:0 Sz:7 / 1,430 ms / 200.2 MB | TP:4/4 FP:0 Sz:7 / <10 ms / 1.8 MB / 0.16 MB | TP:4/4 FP:0 Sz:7 / 90 ms / 53.8 MB | **>140x CPU / 111.4x RAM** |
| `synthesis-contains` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:20/20 FP:0 Sz:11 / 230 ms / 2.1 MB / 0.36 MB | TP:20/20 FP:0 Sz:11 / 390 ms / 52.7 MB | **>195x CPU** |
| `synthesis-finddupl` (Joint Rec) | TP:10/10 FP:0 Sz:7 / 19,560 ms / 668.1 MB | TP:10/10 FP:0 Sz:7 / 620 ms / 2.0 MB / 0.29 MB | TP:10/10 FP:0 Sz:7 / 750 ms / 51.7 MB | **31.5x CPU / 328.9x RAM** |
| `synthesis-length` (Lists+Rec) | TP:6/6 FP:0 Sz:7 / 940 ms / 156.6 MB | TP:6/6 FP:0 Sz:7 / <10 ms / 1.9 MB / 0.16 MB | TP:6/6 FP:0 Sz:7 / 110 ms / 53.6 MB | **>90x CPU / 84.2x RAM** |
| `robots-linear` (Compound+Dir) | TP:1/1 FP:0 Sz:6 / 1,280 ms / 151.1 MB | TP:1/1 FP:0 Sz:6 / 440 ms / 1.9 MB / 0.23 MB | TP:1/1 FP:0 Sz:6 / 690 ms / 52.3 MB | **2.9x CPU / 79.2x RAM** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45,000 ms) | TP:460/530 FP:258 Sz:8 / 1,300 ms / 2.3 MB / 1.07 MB | TP:460/530 FP:258 Sz:8 / 2,010 ms / 53.5 MB | **>34x CPU** |

### 2. Original Popper 5.0.0 vs IronPopper Metal GPU (`Apple M2 Pro`)

Run via `python3 benchmarks/bench.py --metal --timeout 45` (includes `Metal.framework` device init, Unified Shared Memory arena, and runtime MSL shader compilation):

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper Metal GPU (Score / Time / Peak RSS) | Speedup vs Popper | RAM Reduction vs Popper |
| :--- | :--- | :--- | :---: | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 3,470 ms / 156.5 MB | TP:5/5 FP:0 Sz:7 / 10 ms / 8.1 MB | **347.0x** | **19.3x** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 920 ms / 114.6 MB | TP:3/3 FP:0 Sz:6 / 30 ms / 18.0 MB | **30.7x** | **6.4x** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 870 ms / 143.9 MB | TP:8/8 FP:0 Sz:9 / 50 ms / 18.1 MB | **17.4x** | **8.0x** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 2,330 ms / 204.1 MB | TP:1000/1000 FP:0 Sz:6 / 520 ms / 23.6 MB | **4.5x** | **8.6x** |
| `synthesis-alleven` (Lists+Rec) | TP:4/4 FP:0 Sz:7 / 1,430 ms / 186.5 MB | TP:4/4 FP:0 Sz:7 / 30 ms / 17.9 MB | **47.7x** | **10.4x** |
| `synthesis-contains` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:20/20 FP:0 Sz:11 / 260 ms / 18.1 MB | **>173x** | — |
| `synthesis-finddupl` (Joint Rec) | TP:10/10 FP:0 Sz:7 / 13,250 ms / 533.3 MB | TP:10/10 FP:0 Sz:7 / 650 ms / 17.8 MB | **20.4x** | **30.0x** |
| `synthesis-length` (Lists+Rec) | TP:6/6 FP:0 Sz:7 / 1,040 ms / 125.9 MB | TP:6/6 FP:0 Sz:7 / 30 ms / 18.1 MB | **34.7x** | **7.0x** |
| `robots-linear` (Compound+Dir) | TP:1/1 FP:0 Sz:6 / 1,250 ms / 116.7 MB | TP:1/1 FP:0 Sz:6 / 460 ms / 18.0 MB | **2.7x** | **6.5x** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45,000 ms) | TP:460/530 FP:258 Sz:8 / 1,410 ms / 9.1 MB | **>31x** | — |

### 3. IronPopper CPU (`arm64`) vs IronPopper Metal GPU (`Apple M2 Pro`)

**A. Data-Parallel MLIR Compute Kernels (`./build/ironpopper-metal --bench-kernels`)** — large-scale batch workloads (65k–1M items) executed in Apple Silicon Unified Shared Memory (hardware `GPUEndTime - GPUStartTime` timestamps, vectorized `ulong4`/`int4`/`int2` Metal shaders):

| MLIR Kernel | Workload | IronPopper MLIR CPU | IronPopper Metal GPU | GPU Speedup | Parity |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `ip_gpu_batch_eval_facts` | 1,000,000 exs × 100,000 facts | 195.34 ms | **0.25 ms** | **767.3x** | 100% EXACT |
| `ip_gpu_nogood_filter_batch` | 65,536 cands × 1,024 nogoods | 227.58 ms | **0.46 ms** | **494.8x** | 100% EXACT |
| `ip_gpu_bitset_score_batch` | 65,536 rules × 1,024 exs | 5.50 ms | **0.15 ms** | **37.6x** | 100% EXACT |

**B. End-to-End Small/Medium ILP Benchmarks (`python3 benchmarks/bench.py --metal --timeout 45`)** — shows the ~20–30 ms / ~16 MB `Metal.framework` + shader JIT initialization overhead vs the bare `no_std` CPU binary:

| Benchmark | IronPopper CPU (Time / Peak RSS) | IronPopper Metal GPU Host (Time / Peak RSS) | Delta (Metal Init Overhead) | Parity |
| :--- | :---: | :---: | :---: | :---: |
| `kinship-pi` | **0 ms** / **1.7 MB** | 10 ms / 8.1 MB | +10 ms / +6.4 MB | 100% EXACT |
| `kinship-ancestor` | **0 ms** / **1.8 MB** | 30 ms / 18.0 MB | +30 ms / +16.2 MB | 100% EXACT |
| `iggp-minimal-decay-next-value` | **20 ms** / **1.9 MB** | 50 ms / 18.1 MB | +30 ms / +16.2 MB | 100% EXACT |
| `iggp-ultimatium-goal` | **480 ms** / **7.6 MB** | 520 ms / 23.6 MB | +40 ms / +16.0 MB | 100% EXACT |
| `synthesis-alleven` | **0 ms** / **1.8 MB** | 30 ms / 17.9 MB | +30 ms / +16.1 MB | 100% EXACT |
| `synthesis-contains` | **220 ms** / **2.1 MB** | 260 ms / 18.1 MB | +40 ms / +16.0 MB | 100% EXACT |
| `synthesis-finddupl` | **630 ms** / **1.9 MB** | 650 ms / 17.8 MB | +20 ms / +15.9 MB | 100% EXACT |
| `synthesis-length` | **0 ms** / **1.8 MB** | 30 ms / 18.1 MB | +30 ms / +16.3 MB | 100% EXACT |
| `robots-linear` | **410 ms** / **1.9 MB** | 460 ms / 18.0 MB | +50 ms / +16.1 MB | 100% EXACT |
| `noisy-alzheimer_acetyl` | **1,300 ms** / **2.3 MB** | 1,410 ms / 9.1 MB | +110 ms / +6.8 MB | 100% EXACT |

## Usage

100% of IronPopper's codebase (core solver, POSIX CLI host, GPU compute kernels, and unit tests) is written exclusively in **LLVM IR (`.ll`)** and **MLIR (`.mlir`)** — zero C, Objective-C, Python, JavaScript, or shell scripts.

```bash
make all test                                       # Verify 14 core .ll modules, WASM, CLI (.ll), GPU (.mlir), and tests (.ll/.mlir)
./build/ironpopper --stats <problem_dir>            # Run 100% LLVM IR native CLI
./build/ironpopper --noisy <problem_dir>            # Noisy MDL mode
./build/ironpopper -j -r --pi <dir>                 # Joiner, recursion, predicate invention
./build/ironpopper --arena-gb 64 --disk-arena /tmp/ip.bin <dir>  # Out-of-core 64 GiB sparse disk-backed mmap arena
```

### Out-of-Core Disk-Backed Mode (Problems Larger Than RAM)

Because IronPopper's `no_std` core allocates 100% of its solver state inside a single caller-provided flat arena, the pure LLVM IR POSIX host ([hosts/posix/ironpopper.ll](hosts/posix/ironpopper.ll)) supports problems exceeding physical RAM via `--disk-arena <path>` / `--arena-gb N` (creating an auto-unlinked sparse `mmap` backing file on SSD/NVMe so arenas of **64 GiB+** transparently page to disk).

## Project Status & Contributing

- See [PROGRESS.md](PROGRESS.md) for the live milestone checklist and commit-by-commit task log.
- See [AGENTS.md](AGENTS.md) for LLVM IR coding conventions, `no_std` constraints, and verification rules.

## Credits & References

- Upstream Popper: [logic-and-learning-lab/Popper](https://github.com/logic-and-learning-lab/Popper) by Andrew Cropper and Rolf Morel.
- Original paper: *Learning programs by learning from failures* (Cropper & Morel, Machine Learning 2021, [arXiv:2005.02259](https://arxiv.org/abs/2005.02259)).
- Noisy Popper: *Learning programs by learning from failures with noise* (Hocquette et al., [arXiv:2308.09393](https://arxiv.org/pdf/2308.09393.pdf)).
