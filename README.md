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
| `arm64-apple-darwin` (Native) | `build/ironpopper_core.native.o` | 61 KB |
| `x86_64-unknown-linux-gnu` | `build/ironpopper_core.x86_64.o` | 67 KB |
| `wasm32-unknown-unknown` (0 imports) | `build/ironpopper_core.wasm` | 65 KB |
| `riscv32-unknown-none-elf` | `build/ironpopper_core.riscv32.o` | 81 KB |
| `thumbv7em-none-eabi` (Cortex-M) | `build/ironpopper_core.thumbv7em.o` | 75 KB |

## Head-to-Head Parity & CPU / RAM Benchmarks vs Original Popper 5.0.0

Measured on Apple Silicon (`arm64-apple-darwin`) via `/usr/bin/time -l` (exact user+sys CPU time and Maximum Resident Set Size) using `python3 benchmarks/bench.py --timeout 45`. Every single benchmark produces **bit-for-bit identical scores and optimal sizes** across Native `arm64` and zero-import `wasm32`:

| Benchmark | Original Popper 5.0.0 (Score / CPU / Peak RSS) | IronPopper Native `arm64` (Score / CPU / Peak RSS / Arena) | IronPopper WASM `wasm32` (Score / CPU / Peak RSS) | CPU / RAM Win |
| :--- | :--- | :--- | :--- | :---: |
| `kinship-pi` (PI) | TP:5/5 FP:0 Sz:7 / 2,380 ms / 172.0 MB | TP:5/5 FP:0 Sz:7 / <10 ms / 1.8 MB / 0.95 MB | TP:5/5 FP:0 Sz:7 / 80 ms / 48.5 MB | **>230x CPU / 96.5x RAM** |
| `kinship-ancestor` (Rec) | TP:3/3 FP:0 Sz:6 / 740 ms / 148.9 MB | TP:3/3 FP:0 Sz:6 / <10 ms / 1.9 MB / 0.95 MB | TP:3/3 FP:0 Sz:6 / 80 ms / 51.4 MB | **>70x CPU / 79.4x RAM** |
| `iggp-minimal-decay-next-value` | TP:8/8 FP:0 Sz:9 / 680 ms / 156.9 MB | TP:8/8 FP:0 Sz:9 / 130 ms / 2.0 MB / 1.20 MB | TP:8/8 FP:0 Sz:9 / 270 ms / 53.0 MB | **5.2x CPU / 77.2x RAM** |
| `iggp-ultimatium-goal` | TP:1000/1000 FP:0 Sz:6 / 1,970 ms / 262.5 MB | TP:1000/1000 FP:0 Sz:6 / 6,260 ms / 8.3 MB / 5.04 MB | TP:1000/1000 FP:0 Sz:6 / 10,190 ms / 63.2 MB | **31.8x RAM** |
| `synthesis-alleven` (Lists+Rec) | TP:4/4 FP:0 Sz:7 / 1,320 ms / 203.2 MB | TP:4/4 FP:0 Sz:7 / <10 ms / 1.8 MB / 0.95 MB | TP:4/4 FP:0 Sz:7 / 90 ms / 53.8 MB | **>130x CPU / 110.2x RAM** |
| `synthesis-contains` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:20/20 FP:0 Sz:11 / 200 ms / 2.2 MB / 1.16 MB | TP:20/20 FP:0 Sz:11 / 340 ms / 53.9 MB | **>225x CPU** |
| `synthesis-finddupl` (Joint Rec) | TIMEOUT (>45,000 ms) | TP:10/10 FP:0 Sz:7 / 610 ms / 2.1 MB / 1.02 MB | TP:10/10 FP:0 Sz:7 / 840 ms / 52.8 MB | **>73x CPU** |
| `synthesis-length` (Lists+Rec) | TP:6/6 FP:0 Sz:7 / 900 ms / 158.1 MB | TP:6/6 FP:0 Sz:7 / <10 ms / 1.9 MB / 0.96 MB | TP:6/6 FP:0 Sz:7 / 100 ms / 53.3 MB | **>90x CPU / 82.9x RAM** |
| `robots-linear` (Compound+Dir) | TP:1/1 FP:0 Sz:6 / 1,020 ms / 152.2 MB | TP:1/1 FP:0 Sz:6 / 14,330 ms / 2.1 MB / 1.20 MB | TP:1/1 FP:0 Sz:6 / 20,280 ms / 51.2 MB | **73.2x RAM** |
| `noisy-alzheimer_acetyl` (`--noisy`) | TIMEOUT (>45,000 ms) | TP:460/530 FP:258 Sz:8 / 1,940 ms / 3.3 MB / 2.23 MB | TP:460/530 FP:258 Sz:8 / 2,930 ms / 54.5 MB | **>23x CPU** |

## Usage

```bash
make test cli wasm                                  # Verify 14 IR modules, run 10 unit tests, build native CLI & WASM
./build/ironpopper --stats <problem_dir>            # Run native CLI
./build/ironpopper --noisy <problem_dir>            # Noisy MDL mode
./build/ironpopper -j -r --pi --timeout 30 <dir>    # Joiner, recursion, PI, wall-clock timeout
node hosts/wasm/run_wasm.mjs <problem_dir>          # Run zero-import WASM binary
python3 benchmarks/bench.py                         # Run 10-benchmark head-to-head suite vs Popper
```

## Project Status & Contributing

- See [PROGRESS.md](PROGRESS.md) for the live milestone checklist and commit-by-commit task log.
- See [AGENTS.md](AGENTS.md) for LLVM IR coding conventions, `no_std` constraints, and verification rules.

## Credits & References

- Upstream Popper: [logic-and-learning-lab/Popper](https://github.com/logic-and-learning-lab/Popper) by Andrew Cropper and Rolf Morel.
- Original paper: *Learning programs by learning from failures* (Cropper & Morel, Machine Learning 2021, [arXiv:2005.02259](https://arxiv.org/abs/2005.02259)).
- Noisy Popper: *Learning programs by learning from failures with noise* (Hocquette et al., [arXiv:2308.09393](https://arxiv.org/pdf/2308.09393.pdf)).
