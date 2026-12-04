<div align="center">

# ⚡ IronPopper

**A clean-room port of [Popper 5.0.0](https://github.com/logic-and-learning-lab/Popper) (Inductive Logic Programming via Learning From Failures) written in 100% pure, `no_std` LLVM IR (`.ll`) and MLIR (`.mlir`).**

[![100% LLVM IR & MLIR](https://img.shields.io/badge/codebase-100%25%20LLVM%20IR%20%26%20MLIR-007acc?style=flat-square&logo=llvm)](src/)
[![no_std](https://img.shields.io/badge/core-no__std%20%7C%20zero%20libc-2ea44f?style=flat-square)](docs/abi.md)
[![Popper 5.0.0 Parity](https://img.shields.io/badge/Popper%205.0.0%20parity-51%20%2F%2051%20examples-brightgreen?style=flat-square)](#full-upstream-popper-500-parity-51--51-examples-solved)
[![WASM Footprint](https://img.shields.io/badge/wasm32%20(0%20imports)-96%20KB-654ff0?style=flat-square&logo=webassembly)](#verified-multi-target-builds--footprint)
[![Targets](https://img.shields.io/badge/targets-arm64%20%7C%20x86__64%20%7C%20wasm32%20%7C%20riscv32%20%7C%20cortex--m%20%7C%20SPIR--V%20%7C%20NVPTX%20%7C%20AMDGPU-orange?style=flat-square)](#verified-multi-target-builds--footprint)
[![License: BSD-2-Clause](https://img.shields.io/badge/license-BSD--2--Clause-blue?style=flat-square)](LICENSE)

*Zero `libc`. Zero OS syscalls in core. Zero Python, SWI-Prolog, Clingo, or OR-Tools runtimes.*  
*Just caller-provided memory, portable LLVM IR, and MLIR GPU compute kernels.*

[Quick Start](#-quick-start) •
[Architecture](#-architecture--memory-model) •
[Popper Parity](#-full-upstream-popper-500-parity-51--51-examples-solved) •
[Targets & GPU](#-verified-multi-target-builds--footprint) •
[Benchmarks](#-benchmarks-apple-m2-pro) •
[Out-of-Core](#-out-of-core-disk-backed-mode-problems-larger-than-ram) •
[License](#-license)

</div>

---

## ✨ Highlights

- **100% Pure LLVM IR & MLIR**: Every line of the solver (`src/**/*.ll`), POSIX CLI host (`hosts/posix/ironpopper.ll`), GPU kernels (`src/gpu/kernels.mlir`), and test suite (`tests/unit/test_all.ll`, `tests/unit/test_gpu.mlir`) is written exclusively in LLVM IR and MLIR — zero C, Objective-C, Python, JavaScript, or shell scripts.
- **Strictly `no_std` Core**: All 14 core modules under `src/` omit `target triple` and `target datalayout`, contain zero `libc` or OS syscall imports, hold zero global mutable state, and allocate exclusively from a caller-provided flat `%IpArena`.
- **51 / 51 Upstream Popper 5.0.0 Parity**: Solves every benchmark across all 9 upstream Popper domains (`iggp-*`, `synthesis-*`, `noisy-*`, `trains*`, `zendo*`, `1d_*`, `robots-*`, `kinship-*`, `andersen`, `imdb3`), plus advanced Prolog/ASP/PI/Magic-Value extensions.
- **Orders-of-Magnitude Faster & Smaller**: Up to **600× faster CPU**, **25×–328× lower Peak RSS RAM** vs upstream Popper 5.0.0, and **96 KB** as a zero-import `wasm32` binary.
- **Run Everywhere (8 Targets)**: Compiles from a single bitcode/MLIR source to `arm64`, `x86_64`, `wasm32` (0 imports), `riscv32`, `thumbv7em` (Cortex-M), **SPIR-V**, **NVIDIA CUDA PTX (`sm_80`)**, and **AMD ROCm AMDGPU (`gfx1100`)**.
- **Larger-Than-RAM Support**: Sparse disk-backed `mmap` arenas (`--arena-gb 64 --disk-arena /tmp/ip.bin`) transparently page 64 GiB+ problems to SSD/NVMe with megabyte-scale RSS.

---

## 🔍 Why Pure `no_std` LLVM IR?

Upstream Popper 5.x orchestrates several heavyweight runtimes (Python 3.14, Cython, SWI-Prolog via `janus_swi`, Clingo ASP, PySAT, and Google OR-Tools). **IronPopper** replaces the entire stack with 14 self-contained, target-agnostic LLVM IR modules:

| Upstream Popper Component | External Dependency | IronPopper `no_std` LLVM IR Replacement |
| :--- | :--- | :--- |
| Bitsets & Hashing | `bitarray`, `cykhash`, Cython | [`src/core/bitset.ll`](src/core/bitset.ll) (`@llvm.ctpop`/`@llvm.cttz`), [`src/core/hash.ll`](src/core/hash.ll) |
| Input Parsing (`exs`/`bk`/`bias`) | SWI-Prolog / Python | [`src/parser/parser.ll`](src/parser/parser.ll) (zero-copy Prolog & ASP parser) |
| Indexed KB & Magic Constants | SWI-Prolog | [`src/kb/kb.ll`](src/kb/kb.ll) (FNV-1a indexed relations & magic constants) |
| Hypothesis Testing (`tester.py`) | SWI-Prolog (`janus_swi`) | [`src/tester/tester.ll`](src/tester/tester.ll) + [`src/tester/builtins.ll`](src/tester/builtins.ll) (SLD/Datalog + 30 builtins + NAF/cut/`is`/`findall`) |
| BK Constraints (`bkcons.py`) | SWI-Prolog | [`src/bkcons/bkcons.ll`](src/bkcons/bkcons.ll) (relational property inference) |
| Generator (`gen_*.py`, `alan.pl`) | Clingo (ASP) | [`src/gen/gen.ll`](src/gen/gen.ll) + [`src/gen/rec_search.ll`](src/gen/rec_search.ll) (type/direction-aware generator & joint recursive search) |
| Pruning (`subsume.py`, `unsat.py`) | Python / PySAT | [`src/prune/prune.ll`](src/prune/prune.ll) (SoA L1-cache nogoods, theta-subsumption, unsat cores) |
| Combiner (`combiner_*.py`, `joiner.py`) | OR-Tools CP-SAT / NuWLS | [`src/combiner/combiner.ll`](src/combiner/combiner.ll) + [`src/combiner/joiner.ll`](src/combiner/joiner.ll) (exact B&B set-cover, MDL, `--all-opt`, joiner) |
| LFF Loop (`loop.py`) | Python | [`src/loop/loop.ll`](src/loop/loop.ll) (`@ip_solve` flat C-ABI entry point & multi-level PI) |

---

## 🚀 Quick Start

### Prerequisites
An LLVM 15+ toolchain (`llvm-as`, `llvm-link`, `opt`, `llc`, `wasm-ld`, `mlir-opt`, `mlir-translate`, and `clang` for linking native hosts).

On macOS with Homebrew:
```bash
brew install llvm lld
export LLVM_BIN=/opt/homebrew/opt/llvm/bin
```

### Build & Run Tests
```bash
make all test                                              # Verify 14 core .ll modules, WASM, CLI, MLIR GPU, and 17+1 tests
./build/ironpopper --stats <problem_dir>                   # Run 100% LLVM IR native CLI
./build/ironpopper --noisy <problem_dir>                   # Noisy MDL mode
./build/ironpopper -j -r --pi <problem_dir>                # Joiner, recursion, and multi-level PI
./build/ironpopper --all-opt --max-literals 12 <dir>       # Enumerate all tied optimal solutions
./build/ironpopper --arena-gb 64 --disk-arena /tmp/ip.bin <dir>  # Out-of-core 64 GiB sparse mmap arena
```

### Example Problem

<details>
<summary><b>Grandparent with Predicate Invention (<code>exs.pl</code>, <code>bk.pl</code>, <code>bias.pl</code>)</b></summary>

**Examples (`exs.pl`)**
```prolog
pos(grandparent(ann,amelia)).
pos(grandparent(steve,amelia)).
pos(grandparent(ann,spongebob)).
neg(grandparent(amy,amelia)).
```

**Background Knowledge (`bk.pl`)**
```prolog
mother(ann,amy).     mother(ann,andy).
mother(amy,amelia).  mother(linda,gavin).
father(steve,amy).   father(steve,andy).
father(gavin,amelia). father(andy,spongebob).
```

**Bias (`bias.pl`)**
```prolog
head_pred(grandparent,2).
body_pred(mother,2).
body_pred(father,2).
enable_pi.
```

**Learned Hypothesis (`Size: 7`)**
```prolog
grandparent(V0,V1):- inv1(V0,V2), inv1(V2,V1).
inv1(V0,V1):- mother(V0,V1).
inv1(V0,V1):- father(V0,V1).
```

</details>

---

## 🏛 Architecture & Memory Model

```text
  Host (POSIX LLVM IR CLI / Browser WASM / Bare-Metal Firmware)
    │  passes: (exs_ptr, exs_len), (bk_ptr, bk_len), (bias_ptr, bias_len),
    │          (arena_ptr, arena_cap), (out_ptr, out_cap), settings
    ▼
  ┌──────────────────────────────────────────────────────────────────────┐
  │                  ironpopper_core.bc (pure no_std LLVM IR)            │
  │                                                                      │
  │  Parser ──► Indexed KB (+ Magic Constants) ──► BK Constraints        │
  │                                                      │               │
  │                ┌─────────────────────────────────────▼────────────┐  │
  │                │            Learning From Failures (LFF)          │  │
  │                │   Generate (3-pass / ASP) ─► Test (SLD/Datalog)  │  │
  │                │              ▲                        │          │  │
  │                │              └── Constrain ◄──────────┤          │  │
  │                │              (SoA Nogoods / Cores)    ▼          │  │
  │                │                 Combine (Size / MDL / Joiner)    │  │
  │                └──────────────────────────────────────────────────┘  │
  │                                                      │               │
  │                    Multi-Level PI / Format ──────────▼──► out_buf    │
  └──────────────────────────────────────────────────────────────────────┘
```

- **No global mutable state**: all solver state lives inside the caller-provided `%IpArena`.
- **Deterministic & bounded**: explicit status codes (`IP_OK`, `IP_ERR_OOM`, `IP_ERR_SYNTAX`, `IP_ERR_INVALID_ARG`, `IP_ERR_LIMIT`, `IP_ERR_UNSAT`) with zero panics or UB on resource exhaustion. See [`docs/abi.md`](docs/abi.md) for the full C-ABI contract.

---

## ✅ Full Upstream Popper 5.0.0 Parity (**51 / 51 Examples Solved**)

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

- **Optional Bias & CLI Modes**: `non_datalog.`, `allow_singletons.`, `functional.`, `max_literals(N).`, `--max-literals N`, and `--all-opt` (enumerates all tied optimal covers separated by `---`).
- **Prolog BK Rule Extensions**: Ground constants & anonymous `_` variables, negation-as-failure (`\+`), green/red cut (`!`), `findall/3`, unification/inequality (`=`, `\=`), integer & IEEE-754 float comparisons (`<`, `>`, `=<`, `>=`), and `is` integer/float arithmetic (`+`, `-`, `*`, `/`, `//`, `mod`).
- **Clingo ASP Integrity Constraints (`bias.pl`)**: Per-predicate cardinality limits (`:- #count{... : body_literal(C, P, A, Vars)} > K.`), pairwise mutual exclusion (`:- body_literal(C, P, _, _), body_literal(C, Q, _, _).`), and global predicate prohibition (`:- body_literal(_, P, _, _).`).
- **Magic-Value Constant Learning & Multi-Level PI**: `magic_value(Pred, ArgIdx).`, `magic_value_type(T).`, `magic_value_all.`, and nested multi-level predicate invention (`inv1` + `inv2`).

---

## 🌍 Verified Multi-Target Builds & Footprint

All 14 core LLVM IR modules under `src/` pass `opt -passes=verify` and compile cleanly from the same target-agnostic `build/ironpopper_core.bc` with **zero `libc` / zero external imports**:

### CPU, WebAssembly & Bare-Metal Embedded Targets

| Target Triple | Artifact | Footprint |
| :--- | :--- | :---: |
| `arm64-apple-darwin` (Native) | `build/ironpopper_core.native.o` | ~88 KB |
| `x86_64-unknown-linux-gnu` | `llc -mtriple=x86_64-unknown-linux-gnu` | Verified |
| `wasm32-unknown-unknown` (**0 imports**) | `build/ironpopper_core.wasm` | **96 KB** |
| `riscv32-unknown-none-elf` | `llc -mtriple=riscv32-unknown-none-elf` | Verified |
| `thumbv7em-none-eabi` (Cortex-M) | `llc -mtriple=thumbv7em-none-eabi` | Verified |

### Portable GPU Compute Backends via MLIR ([`src/gpu/kernels.mlir`](src/gpu/kernels.mlir))

Data-parallel ILP kernels — **batch bitset gain scoring** (`ip_gpu_bitset_score_batch`: workgroup size 256, 4x unrolled loops, hardware `math.ctpop`, shared-memory `uncovered_pos` cache), **parallel LFF nogood signature screening** (`ip_gpu_nogood_filter_batch`: 256-entry shared-memory tiled nogood cache, fused bitmask test, early-exit `scf.while`), and **hash-indexed ground-example evaluation** (`ip_gpu_batch_eval_facts`: register-cached arity-2 fast path with unrolled FNV-1a) — compile via `mlir-opt` / `mlir-translate` / `llc` (`-O3`) from a single MLIR source to:

| GPU Backend | Artifact | Verified Hardware ISA | Runtime Ecosystem |
| :--- | :--- | :--- | :--- |
| **SPIR-V** (`v1.3`, `GLCompute`) | `build/gpu/kernels.spv` (13.4 KB) | `OpBitCount`, `Workgroup` shared mem, `ControlBarrier` | Vulkan, OpenCL, WebGPU, Metal (MoltenVK) |
| **NVIDIA CUDA PTX** (`sm_80`, `-O3`) | `build/gpu/kernels.nvvm.mlir` | `popc.b32`, `ld/st.shared`, `bar.sync`, 0 `malloc` | CUDA Driver API (Ampere / Ada / Hopper / Blackwell) |
| **AMD ROCm AMDGPU** (`gfx1100`, `-O3`) | `build/gpu/kernels.amdgpu.s` (57.4 KB) | `v_bcnt_u32_b32`, `ds_load/store` LDS, `s_barrier`, 0 `malloc` | ROCm / HIP (RDNA 3 / CDNA) |
| **MLIR GPU Execution Test** | [`tests/unit/test_gpu.mlir`](tests/unit/test_gpu.mlir) | Hardware `math.ctpop` + fused nogood bitmask | Executed directly via `make test` |

---

## 📊 Benchmarks (Apple M2 Pro)

All end-to-end timings and Peak RSS memory measurements were captured via `/usr/bin/time -l` with `--timeout 45` on an Apple M2 Pro (12-Core CPU + 19-Core Metal 4 GPU). Every benchmark achieves **100% identical scores and optimal sizes** across Native CPU (`arm64`), Zero-Import WASM (`wasm32`), and Apple Metal GPU.

### 1. Original Popper 5.0.0 vs IronPopper CPU (`arm64` & `wasm32`)

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper CPU `arm64` (Score / CPU / Peak RSS / Arena) | IronPopper WASM `wasm32` (Score / CPU / Peak RSS) | CPU / RAM Win |
| :--- | :--- | :--- | :--- | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 6,340 ms / 186.7 MB | TP:5/5 FP:0 Sz:7 / <10 ms / 1.7 MB / 0.06 MB | TP:5/5 FP:0 Sz:7 / 140 ms / 48.5 MB | **>600× CPU / 107.7× RAM** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 850 ms / 127.7 MB | TP:3/3 FP:0 Sz:6 / <10 ms / 1.8 MB / 0.18 MB | TP:3/3 FP:0 Sz:6 / 100 ms / 49.1 MB | **>80× CPU / 70.4× RAM** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 860 ms / 127.7 MB | TP:8/8 FP:0 Sz:9 / 20 ms / 1.9 MB / 0.28 MB | TP:8/8 FP:0 Sz:9 / 160 ms / 52.6 MB | **43.0× CPU / 67.5× RAM** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 2,310 ms / 199.1 MB | TP:1000/1000 FP:0 Sz:6 / 490 ms / 7.7 MB / 3.84 MB | TP:1000/1000 FP:0 Sz:6 / 840 ms / 62.5 MB | **4.7× CPU / 25.8× RAM** |
| `synthesis-alleven` (Lists+Rec) | TP:4/4 FP:0 Sz:7 / 1,430 ms / 200.2 MB | TP:4/4 FP:0 Sz:7 / <10 ms / 1.8 MB / 0.16 MB | TP:4/4 FP:0 Sz:7 / 90 ms / 53.8 MB | **>140× CPU / 111.4× RAM** |
| `synthesis-contains` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:20/20 FP:0 Sz:11 / 230 ms / 2.1 MB / 0.36 MB | TP:20/20 FP:0 Sz:11 / 390 ms / 52.7 MB | **>195× CPU** |
| `synthesis-finddupl` (Joint Rec) | TP:10/10 FP:0 Sz:7 / 19,560 ms / 668.1 MB | TP:10/10 FP:0 Sz:7 / 620 ms / 2.0 MB / 0.29 MB | TP:10/10 FP:0 Sz:7 / 750 ms / 51.7 MB | **31.5× CPU / 328.9× RAM** |
| `synthesis-length` (Lists+Rec) | TP:6/6 FP:0 Sz:7 / 940 ms / 156.6 MB | TP:6/6 FP:0 Sz:7 / <10 ms / 1.9 MB / 0.16 MB | TP:6/6 FP:0 Sz:7 / 110 ms / 53.6 MB | **>90× CPU / 84.2× RAM** |
| `robots-linear` (Compound+Dir) | TP:1/1 FP:0 Sz:6 / 1,280 ms / 151.1 MB | TP:1/1 FP:0 Sz:6 / 440 ms / 1.9 MB / 0.23 MB | TP:1/1 FP:0 Sz:6 / 690 ms / 52.3 MB | **2.9× CPU / 79.2× RAM** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45,000 ms) | TP:460/530 FP:258 Sz:8 / 1,300 ms / 2.3 MB / 1.07 MB | TP:460/530 FP:258 Sz:8 / 2,010 ms / 53.5 MB | **>34× CPU** |

### 2. Original Popper 5.0.0 vs IronPopper Metal GPU (`Apple M2 Pro`)

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper Metal GPU (Score / Time / Peak RSS) | Speedup vs Popper | RAM Reduction vs Popper |
| :--- | :--- | :--- | :---: | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 3,470 ms / 156.5 MB | TP:5/5 FP:0 Sz:7 / 10 ms / 8.1 MB | **347.0×** | **19.3×** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 920 ms / 114.6 MB | TP:3/3 FP:0 Sz:6 / 30 ms / 18.0 MB | **30.7×** | **6.4×** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 870 ms / 143.9 MB | TP:8/8 FP:0 Sz:9 / 50 ms / 18.1 MB | **17.4×** | **8.0×** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 2,330 ms / 204.1 MB | TP:1000/1000 FP:0 Sz:6 / 520 ms / 23.6 MB | **4.5×** | **8.6×** |
| `synthesis-alleven` (Lists+Rec) | TP:4/4 FP:0 Sz:7 / 1,430 ms / 186.5 MB | TP:4/4 FP:0 Sz:7 / 30 ms / 17.9 MB | **47.7×** | **10.4×** |
| `synthesis-contains` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:20/20 FP:0 Sz:11 / 260 ms / 18.1 MB | **>173×** | — |
| `synthesis-finddupl` (Joint Rec) | TP:10/10 FP:0 Sz:7 / 13,250 ms / 533.3 MB | TP:10/10 FP:0 Sz:7 / 650 ms / 17.8 MB | **20.4×** | **30.0×** |
| `synthesis-length` (Lists+Rec) | TP:6/6 FP:0 Sz:7 / 1,040 ms / 125.9 MB | TP:6/6 FP:0 Sz:7 / 30 ms / 18.1 MB | **34.7×** | **7.0×** |
| `robots-linear` (Compound+Dir) | TP:1/1 FP:0 Sz:6 / 1,250 ms / 116.7 MB | TP:1/1 FP:0 Sz:6 / 460 ms / 18.0 MB | **2.7×** | **6.5×** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45,000 ms) | TP:460/530 FP:258 Sz:8 / 1,410 ms / 9.1 MB | **>31×** | — |

### 3. IronPopper CPU (`arm64`) vs IronPopper Metal GPU (`Apple M2 Pro`)

**A. Data-Parallel MLIR GPU Compute Kernels** — large-scale batch workloads (65k–1M items, hardware GPU timestamps, Apple Silicon Unified Shared Memory):

| MLIR Kernel | Workload | IronPopper MLIR CPU | IronPopper Metal GPU | GPU Speedup | Parity |
| :--- | :--- | :---: | :---: | :---: | :---: |
| `ip_gpu_batch_eval_facts` | 1,000,000 exs × 100,000 facts | 195.34 ms | **0.25 ms** | **767.3×** | 100% EXACT |
| `ip_gpu_nogood_filter_batch` | 65,536 cands × 1,024 nogoods | 227.58 ms | **0.46 ms** | **494.8×** | 100% EXACT |
| `ip_gpu_bitset_score_batch` | 65,536 rules × 1,024 exs | 5.50 ms | **0.15 ms** | **37.6×** | 100% EXACT |

**B. End-to-End Small/Medium ILP Benchmarks** — compares bare `no_std` CPU vs Metal GPU host (~20–30 ms / ~16 MB `Metal.framework` init overhead):

| Benchmark | IronPopper CPU (Time / Peak RSS) | IronPopper Metal GPU (Time / Peak RSS) | Delta (Metal Init Overhead) | Parity |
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

---

## 💾 Out-of-Core Disk-Backed Mode (Problems Larger Than RAM)

Because IronPopper's `no_std` core allocates 100% of its solver state inside a single caller-provided flat arena, the pure LLVM IR POSIX host ([`hosts/posix/ironpopper.ll`](hosts/posix/ironpopper.ll)) supports problems exceeding physical RAM via `--disk-arena <path>` / `--arena-gb N` — creating an auto-unlinked sparse `mmap` backing file on SSD/NVMe so arenas of **64 GiB+** transparently page to disk with megabyte-scale RSS.

---

## 📁 Repository Layout

```text
ironpopper/
├── src/
│   ├── core/       # arena.ll, bitset.ll, hash.ll
│   ├── parser/     # parser.ll (Prolog exs/bk/bias + Clingo ASP constraints)
│   ├── kb/         # kb.ll (FNV-1a indexed relations + magic_value constants)
│   ├── bkcons/     # bkcons.ll (relational BK constraint inference)
│   ├── tester/     # tester.ll, builtins.ll (SLD/Datalog + 30 builtins + NAF/cut/is/findall)
│   ├── gen/        # gen.ll, rec_search.ll (3-pass generator + noiseless/noisy joint rec)
│   ├── prune/      # prune.ll (SoA L1 nogoods, subsumption, unsat cores)
│   ├── combiner/   # combiner.ll, joiner.ll (exact B&B set-cover, MDL, --all-opt, joiner)
│   ├── loop/       # loop.ll (LFF loop, multi-level PI, @ip_solve C-ABI)
│   └── gpu/        # kernels.mlir (portable SPIR-V / NVPTX / AMDGPU MLIR compute)
├── hosts/posix/    # ironpopper.ll (100% LLVM IR POSIX CLI + sparse disk-mmap arenas)
├── tests/unit/     # test_all.ll (17 end-to-end tests), test_gpu.mlir (MLIR GPU test)
├── docs/           # abi.md (C-ABI & memory layout specification)
├── Makefile        # Multi-target verify, WASM, CLI, MLIR GPU, and test automation
├── PROGRESS.md     # Commit-by-commit engineering log (Tasks 1–45)
├── AGENTS.md       # no_std LLVM IR coding standards & verification rules
└── LICENSE         # BSD 2-Clause License
```

---

## 📚 Credits & References

- Upstream Popper: [logic-and-learning-lab/Popper](https://github.com/logic-and-learning-lab/Popper) by Andrew Cropper and Rolf Morel.
- Original paper: *Learning programs by learning from failures* (Cropper & Morel, Machine Learning 2021, [arXiv:2005.02259](https://arxiv.org/abs/2005.02259)).
- Noisy Popper: *Learning programs by learning from failures with noise* (Hocquette et al., [arXiv:2308.09393](https://arxiv.org/pdf/2308.09393.pdf)).

---

## 📄 License

Licensed under the [BSD 2-Clause License](LICENSE). Copyright © 2026 Artem Andreenko.
