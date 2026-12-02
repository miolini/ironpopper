# AGENTS.md — IronPopper Engineering & Contribution Guide

This document defines the architecture rules, LLVM IR coding standards, `no_std` constraints, verification workflow, and commit discipline for **IronPopper**: a from-scratch port of [Popper](https://github.com/logic-and-learning-lab/Popper) (Inductive Logic Programming via Learning From Failures) to **pure, `no_std` LLVM IR (`.ll`)** capable of running everywhere.

---

## 1. Core Mandate: Pure LLVM IR, `no_std`, Run Everywhere

Every line of solver, parser, evaluator, generator, pruner, and combiner logic lives in hand-written, target-agnostic **LLVM IR (`.ll`)** under `src/`.

### Hard Constraints (`src/**/*.ll`)
1. **Zero `libc` / Zero external runtime dependencies**:
   - Do **not** declare or call `malloc`, `free`, `realloc`, `printf`, `fprintf`, `fopen`, `exit`, `abort`, `memcpy` (use `@llvm.memcpy.*` intrinsics instead), `memset` (use `@llvm.memset.*`), `memmove` (use `@llvm.memmove.*`), or any POSIX/Win32/WASI syscall.
   - No Python, SWI-Prolog, Clingo, OR-Tools, or C++ runtime linkage.
2. **Caller-provided memory only (Arena / Bump Allocator)**:
   - All core entry points receive a caller-allocated flat memory buffer (`ptr %arena_base`, `i64 %arena_cap`).
   - All dynamic data structures (symbol tables, ASTs, clause pools, bitsets, SAT trail/clauses, hash tables, solution buffers) allocate strictly out of `%Arena` structs inside that memory region.
   - Out-of-memory conditions must return an explicit error code (`i32`), never trap or invoke undefined behavior.
3. **Target-agnostic LLVM IR**:
   - **Never** hardcode `target datalayout = ...` or `target triple = ...` in core modules under `src/`.
   - Use **opaque pointers** (`ptr`, LLVM 15+ / tested on LLVM 23). Never use typed pointers (`i8*`, `%Foo*`).
   - Use explicit fixed-width integer types (`i1`, `i8`, `i16`, `i32`, `i64`). Never assume pointer width is 64-bit in struct field layouts when avoidable; prefer `i32` arena indices/offsets over raw `ptr` inside serialized/pooled structs so the same IR works identically on `wasm32`, `riscv32`, `thumbv7em`, `x86_64`, and `aarch64`.
   - Avoid `va_arg`, platform-specific ABI attributes (`inreg`, `sret` hacks, `x86_fp80`), or inline assembly in `src/`.
4. **Pure, deterministic execution**:
   - No hidden global mutable state (`@g = internal global ...` for mutable state is forbidden in core modules). All state lives in explicit structs (`%PopperCtx`, `%Arena`, `%SearchState`, `%KB`, `%GenState`, `%CombinerState`) passed by `ptr`.
   - Timeouts and step budgets are tracked via deterministic step counters or an optional host-provided clock callback (`ptr` function pointer, nullable).
5. **Thin platform shims (`hosts/`)**:
   - Host runners (POSIX CLI, WebAssembly exports, bare-metal test harness) live strictly under `hosts/` and `tests/`.
   - Host code only reads input files (`exs.pl`, `bk.pl`, `bias.pl`) into byte buffers, allocates an arena buffer, invokes the core LLVM IR C-ABI entry points, and writes the output buffer.

---

## 2. LLVM Toolchain & Portability Standards

### Local Toolchain
On macOS (Apple Silicon), Homebrew LLVM is located at `/opt/homebrew/opt/llvm/bin` (LLVM 23.x). Prefer invoking tools via configurable variables in the `Makefile` (e.g. `LLVM_BIN ?= /opt/homebrew/opt/llvm/bin`):
- `llvm-as` — syntax & type-check `.ll` to `.bc`
- `llvm-link` — link core `.bc` modules into a single `ironpopper_core.bc`
- `opt -passes=verify` — run LLVM IR Verifier (mandatory on every module and linked bitcode)
- `llc` — compile `.bc` to native object files (`arm64`, `x86_64`, `riscv64`, `wasm32`, `thumbv7em`)
- `wasm-ld` — link `wasm32` targets without libc (`--no-entry --export-all` or explicit exports)
- `clang` — link native host test harnesses against the compiled `.o`

### Portability Verification Matrix
Every milestone must verify that the linked core bitcode (`ironpopper_core.bc`):
1. Passes `opt -passes=verify -disable-output`.
2. Compiles cleanly with `llc` for the host native target (e.g., `arm64-apple-darwin` or `x86_64-unknown-linux-gnu`).
3. Compiles cleanly with `llc -mtriple=wasm32-unknown-unknown -filetype=obj` and links with `wasm-ld --no-entry --export-dynamic` (proving zero undefined external symbols / true `no_std`).
4. Passes all unit and integration tests for that milestone.

---

## 3. LLVM IR Coding Conventions

To keep hand-written `.ll` readable, auditable, and maintainable across modules:

1. **Module Header**: Every `.ll` file starts with a comment block documenting:
   - Module purpose & corresponding upstream Popper module(s)
   - Exported functions & exact calling contract
   - Struct definitions owned or referenced
2. **Naming**:
   - Types: `%Ip<PascalCase>` (e.g., `%IpArena`, `%IpBitset`, `%IpLiteral`, `%IpRule`, `%IpKB`, `%IpTestResult`).
   - Public functions: `@ip_<module>_<action>` (e.g., `@ip_arena_init`, `@ip_bitset_set`, `@ip_parser_parse_bk`, `@ip_loop_solve`).
   - Internal helpers: `define internal ... @<helper_name>`.
   - Basic blocks: descriptive snake_case labels (`entry:`, `loop.cond:`, `loop.body:`, `loop.end:`, `err.oom:`).
   - SSA registers: meaningful `%names` (`%idx`, `%cap`, `%ptr_elem`, `%is_oom`) rather than numbered `%0`, `%1` wherever practical.
3. **Structured Error Handling**:
   - Standard status codes (`i32`):
     - `0` = `IP_OK`
     - `1` = `IP_ERR_OOM` (arena exhausted)
     - `2` = `IP_ERR_SYNTAX` (malformed input)
     - `3` = `IP_ERR_INVALID_ARG`
     - `4` = `IP_ERR_LIMIT` (max vars/body/rules/depth exceeded)
     - `5` = `IP_ERR_UNSAT` (search space exhausted / no hypothesis found)
4. **Shared Type Definitions**:
   - Keep canonical struct layouts documented in `docs/abi.md` (and mirrored identically at the top of modules that use them, or linked cleanly via LLVM structural type equivalence). Prefer opaque `ptr` across module boundaries with accessor functions where possible to avoid layout drift.
5. **Intrinsics Allowed**:
   - `@llvm.memcpy.p0.p0.i64`, `@llvm.memset.p0.i64`, `@llvm.memmove.p0.p0.i64`
   - Bit manipulation: `@llvm.ctpop.i64`, `@llvm.cttz.i64`, `@llvm.ctlz.i64`, `@llvm.umin.i64`, `@llvm.umax.i64`, `@llvm.smin.i32`, `@llvm.smax.i32`
   - Overflow-checked arithmetic: `@llvm.uadd.with.overflow.i64`, `@llvm.umul.with.overflow.i64` (recommended for all arena size calculations).

---

## 4. Planned Repository Layout

```text
ironpopper/
├── AGENTS.md           # This file — rules, conventions, workflow
├── README.md           # Project overview, architecture, build & usage
├── PROGRESS.md         # Live milestone & task log (updated every task)
├── Makefile            # Multi-target build, verify, and test automation
├── src/                # Pure no_std target-agnostic LLVM IR (.ll)
│   ├── core/           # Arena, bitset, hash table, string slice, canonical hash
│   ├── parser/         # Prolog-subset lexer & parser (exs, bk, bias)
│   ├── kb/             # Ground facts, indexed relations, types, directions
│   ├── tester/         # Bounded Datalog / SLD evaluator, example coverage
│   ├── bkcons/         # Background-knowledge constraint inference
│   ├── gen/            # CDCL SAT / hypothesis generator (norec, rec, pi)
│   ├── prune/          # Unsat core, all-sat core, theta-subsumption
│   ├── combiner/       # Noiseless set-cover (size) & noisy MDL combiner, joiner
│   └── loop/           # Popper LFF loop & top-level C-ABI (@ip_solve)
├── hosts/              # Thin OS / platform shims (optional, outside core)
│   ├── posix/          # Minimal C CLI runner reading files -> @ip_solve
│   └── wasm/           # Minimal WASM export shim
├── tests/              # Unit tests & Popper benchmark fixtures (grandparent, etc.)
└── docs/               # ABI specs, IR layout notes, algorithm mappings
```

---

## 5. Agent Workflow & Git Commit Protocol

**Mandatory rule after every completed task:**
1. Verify all changes:
   - For `.ll` changes: `llvm-as` + `opt -passes=verify` + native & `wasm32` `llc` check + relevant tests.
   - For documentation/config changes: verify formatting, links, and consistency.
2. Update `PROGRESS.md` with:
   - Completed task checkbox / status
   - Brief summary of what was added/changed and verified
   - Next planned task(s)
3. Stage and commit **every completed task** as an atomic git commit with a clear conventional commit message (e.g., `docs: add AGENTS.md and initialize PROGRESS.md`, `feat(core): implement no_std bump arena in LLVM IR`).
4. Never commit build artifacts (`build/`, `*.bc`, `*.o`, `*.wasm`, test binaries). Keep `.gitignore` up to date.
