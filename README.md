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

Once the build harness (`Makefile`) is added in the next milestone:
```bash
make verify        # Assemble all .ll modules and run opt -passes=verify
make native        # Compile core bitcode to native object & run tests
make wasm          # Compile core bitcode to wasm32 & link with wasm-ld (--no-entry)
```

---

## Project Status & Contributing

- See [PROGRESS.md](PROGRESS.md) for the live milestone checklist and commit-by-commit task log.
- See [AGENTS.md](AGENTS.md) for LLVM IR coding conventions, `no_std` constraints, and verification rules.

## Credits & References

- Upstream Popper: [logic-and-learning-lab/Popper](https://github.com/logic-and-learning-lab/Popper) by Andrew Cropper and Rolf Morel.
- Original paper: *Learning programs by learning from failures* (Cropper & Morel, Machine Learning 2021, [arXiv:2005.02259](https://arxiv.org/abs/2005.02259)).
- Noisy Popper: *Learning programs by learning from failures with noise* (Hocquette et al., [arXiv:2308.09393](https://arxiv.org/pdf/2308.09393.pdf)).
