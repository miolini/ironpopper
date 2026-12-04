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

All 11 core LLVM IR modules under `src/` pass `opt -passes=verify` and compile cleanly from the same target-agnostic `build/ironpopper_core.bc` with **zero `libc` / zero external imports**:

| Target Triple | Artifact | Size |
| :--- | :--- | :---: |
| `arm64-apple-darwin` (Native) | `build/ironpopper_core.native.o` / `build/ironpopper` | 34 KB / 70 KB |
| `x86_64-unknown-linux-gnu` | `build/ironpopper_core.x86_64.o` | 36 KB |
| `wasm32-unknown-unknown` (0 imports) | `build/ironpopper_core.wasm` | 44 KB |
| `riscv32-unknown-none-elf` | `build/ironpopper_core.riscv32.o` | 40 KB |
| `thumbv7em-none-eabi` (Cortex-M) | `build/ironpopper_core.thumbv7em.o` | 23 KB |

## Head-to-Head Parity & CPU / RAM Benchmarks vs Original Popper 5.0.0

Measured on Apple Silicon (`arm64-apple-darwin`) via `/usr/bin/time -l` (exact user+sys CPU time and Maximum Resident Set Size) using `python3 benchmarks/bench.py`:

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper Native `arm64` (Score / CPU / Peak RSS / Arena) | IronPopper WASM `wasm32` (Score / CPU / Peak RSS) | RAM Reduction |
| :--- | :--- | :--- | :--- | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 3,380 ms / 181.9 MB | TP:5/5 FP:0 Sz:7 / <10 ms / 1.7 MB / 0.40 MB | TP:5/5 FP:0 Sz:7 / 80 ms / 50.6 MB | **104.9x** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 640 ms / 148.1 MB | TP:3/3 FP:0 Sz:9 / <10 ms / 1.8 MB / 0.40 MB | TP:3/3 FP:0 Sz:9 / 70 ms / 48.3 MB | **84.6x** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 590 ms / 155.7 MB | TP:8/8 FP:0 Sz:9 / 110 ms / 1.7 MB / 0.41 MB | TP:8/8 FP:0 Sz:9 / 250 ms / 52.0 MB | **89.7x** |
| `iggp-gt-chicken-goal` | TP:1000/1000 FP:0 Sz:6 / 1,850 ms / 267.6 MB | TP:1000/1000 FP:0 Sz:6 / 27.3 s / 7.9 MB / 4.32 MB | TP:1000/1000 FP:0 Sz:6 / 36.3 s / 61.2 MB | **33.9x** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 1,840 ms / 257.8 MB | TP:1000/1000 FP:0 Sz:6 / 5.2 s / 8.2 MB / 4.48 MB | TP:1000/1000 FP:0 Sz:6 / 8.8 s / 62.2 MB | **31.5x** |
| `imdb3` (121k examples) | TP:4075/4075 FP:0 Sz:10 / 4,910 ms / 239.5 MB | TP:4075/4075 FP:0 Sz:10 / 63.4 s / 7.8 MB / 2.61 MB | Bit-for-bit identical IR | **30.6x** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45 s) | TP:482/530 FP:264 Sz:19 / 1,650 ms / 3.1 MB / 1.67 MB | TP:482/530 FP:264 Sz:19 / 2,200 ms / 53.9 MB | **>27x CPU** |

## Usage

```bash
make test cli wasm                                  # Verify IR, run unit tests, build native CLI & WASM
./build/ironpopper --stats <problem_dir>            # Run native CLI
./build/ironpopper --noisy <problem_dir>            # Noisy MDL mode
node hosts/wasm/run_wasm.mjs <problem_dir>          # Run zero-import WASM binary
python3 benchmarks/bench.py                         # Run head-to-head benchmark vs Popper
```

## Project Status & Contributing

- See [PROGRESS.md](PROGRESS.md) for the live milestone checklist and commit-by-commit task log.
- See [AGENTS.md](AGENTS.md) for LLVM IR coding conventions, `no_std` constraints, and verification rules.

## Credits & References

- Upstream Popper: [logic-and-learning-lab/Popper](https://github.com/logic-and-learning-lab/Popper) by Andrew Cropper and Rolf Morel.
- Original paper: *Learning programs by learning from failures* (Cropper & Morel, Machine Learning 2021, [arXiv:2005.02259](https://arxiv.org/abs/2005.02259)).
- Noisy Popper: *Learning programs by learning from failures with noise* (Hocquette et al., [arXiv:2308.09393](https://arxiv.org/pdf/2308.09393.pdf)).
