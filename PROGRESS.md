# IronPopper Progress Log

Porting [Popper](https://github.com/logic-and-learning-lab/Popper) (Inductive Logic Programming via Learning From Failures) to pure, `no_std` LLVM IR (`.ll`) capable of running everywhere.

## Milestone Roadmap

- [x] **M0: Project Bootstrap & Architecture**
  - [x] Inspect upstream Popper 5.0.0 architecture and module dependencies
  - [x] Initialize git repository (`main`)
  - [x] Author `AGENTS.md` (engineering rules, `no_std` LLVM IR standards, commit protocol)
  - [x] Author `README.md` (overview, architecture mapping, build & multi-target guide)
  - [x] Add `.gitignore`, `Makefile`, and multi-target (`native` + `wasm32`) `no_std` LLVM IR smoke test
- [x] **M1: Core `no_std` Primitives (`src/core/`)**
  - [x] Bump/region arena allocator with overflow checks (`arena.ll`)
  - [x] Byte slices, integer formatting, & string interner (`hash.ll`)
  - [x] Dense bitset with `@llvm.ctpop` / `@llvm.cttz` (`bitset.ll`)
  - [x] Open-addressed hash table & FNV-1a / SplitMix64 hashing (`hash.ll`)
- [x] **M2: Prolog-Subset Parser & KB (`src/parser/`, `src/kb/`)**
  - [x] Lexer for atoms, variables, numbers, quoted atoms, lists, punctuation, comments
  - [x] Parser for `exs.pl` (`pos/1`, `neg/1`), `bk.pl` (facts), `bias.pl` (`head_pred`, `body_pred`, `type`, `direction`, `max_vars`, `max_body`, `max_clauses`, `max_rules`, `enable_recursion`, `enable_pi`)
  - [x] Indexed Knowledge Base representation (full-tuple, arg0, and arg1 chained hash indices)
- [x] **M3: `no_std` Logic Evaluator / Tester (`src/tester/`)**
  - [x] Substitution & unification engine over dense `i32` term IDs
  - [x] Bounded SLD / Datalog rule evaluator with bound-first literal selection, recursion cycle detection, and PI support
  - [x] Example coverage testing (positive/negative bitsets, noiseless & noisy MDL metrics)
- [x] **M4: Hypothesis Generator & Failure Constraints (`src/gen/`, `src/bkcons/`, `src/prune/`)**
  - [x] BK constraint discovery (`bkcons.ll`: empty, irreflexive, asymmetric, symmetric, functional, unary disjointness)
  - [x] Self-contained `no_std` iterative-deepening hypothesis generator (`gen.ll` with type checking, canonical variable ordering, Datalog connectedness, and incremental pruning)
  - [x] Failure constraint store & head-preserving theta-subsumption (`prune.ll` with 64-bit signature fast-reject)
- [x] **M5: Combiner, Joiner & Main LFF Loop (`src/combiner/`, `src/loop/`)**
  - [x] Noiseless minimal-size set-cover combiner (`combiner.ll`: exact MRV branch-and-bound + dominance pruning)
  - [x] Noisy MDL combiner (`combiner.ll`: marginal MDL gain minimization)
  - [x] Main Learning-From-Failures loop, recursive pool minimization, PI compression, Prolog formatter & C-ABI (`@ip_solve` in `loop.ll`)
- [x] **M6: Multi-Target Hosts & End-to-End Benchmarks (`hosts/`, `tests/`, `benchmarks/`)**
  - [x] End-to-end `grandparent` (PI), `ancestor` (Rec), `iggp-*`, `imdb3`, and `noisy-alzheimer_acetyl` benchmarks with bit-for-bit Native vs WASM parity
  - [x] POSIX CLI (`hosts/posix/ironpopper.c`) and zero-import Node.js WASM runner (`hosts/wasm/run_wasm.mjs`)
  - [x] Verified builds on Native (`arm64`, `x86_64`), WebAssembly (`wasm32`, 44 KB zero-import), and bare-metal (`riscv32`, `thumbv7em` 23 KB)
  - [x] Head-to-head CPU & Peak RSS RAM benchmark harness (`benchmarks/bench.py`) vs Original Popper 5.0.0
- [x] **M7: Bias Directives & Full Constraint Enforcement**
  - [x] `unique_type(T)` parsing and existential-variable exclusion in literal pool
  - [x] `only_once(P)` parsing and pairwise enforcement in generator
  - [x] `direction(P, (in/out,...))` fixpoint grounding-order validation in generator
  - [x] Compound functor term parsing (`w(0,0)`, etc.) in zero-copy lexer
- [x] **M8: `no_std` List, Arithmetic, & Robot Built-in Evaluator (`src/tester/builtins.ll`)**
  - [x] List builtins (`head`, `tail`, `empty`, `last`, `element`, `length`) over interned list terms
  - [x] Arithmetic builtins (`zero`, `one`, `even`, `odd`, `increment`, `decrement`, `geq`, `gt`)
  - [x] Robot grid builtins (`up`, `down`, `left`, `right`, `at_left`, `at_bottom`, `at_right`, `at_top`)
  - [x] Non-ground Prolog pattern skipping in `bk.pl` parser (`tail([_|T],T).`, etc.)
  - [x] Verified end-to-end on real Popper `synthesis-alleven` (exact Size: 7 in 60 programs!) and `robots-linear` (exact Size: 6)
- [x] **M9: Unsat Core Minimization & Redundant Literal Pruning (`src/prune/`, `src/gen/`, `src/loop/`)**
  - [x] Logically redundant literal elimination (`@ip_prune_has_redundant_literal` via reverse head-preserving theta-subsumption in `gen.ll`)
  - [x] Unsat core minimization (`@ip_prune_minimize_unsat` + `@ip_tester_has_any_pos` fast first-hit check, guarded for undirected predicates)
  - [x] Verified 14.2x candidate reduction on `iggp-minimal-decay-next-value` (84,882 -> 5,963 programs, 100 ms CPU, 1.78 MB RSS)
- [x] **M10: Exact Noisy MDL Branch-and-Bound Combiner & Multi-Clause Recursion**
  - [x] Exact MDL Branch-and-Bound refinement (`@mdl_bnb` seeded with greedy upper bound) in `src/combiner/combiner.ll`
  - [x] Isolated `rp_tres` recursive pool re-evaluation & optimal size selection in `src/loop/loop.ll`
  - [x] Verified **exact Size: 6** parity with Popper on `kinship-ancestor` (83 programs) and **exact Size: 7** on `synthesis-alleven` (60 programs)
- [x] **M11: Full-Parity Benchmark Suite vs Original Popper 5.0.0**
  - [x] Verified **100% exact score & optimal size parity** across PI (`kinship-pi` Sz:7), Recursion (`kinship-ancestor` Sz:6), IGGP (`iggp-minimal-decay-next-value` Sz:9, `iggp-ultimatium-goal` Sz:6), List Synthesis (`synthesis-alleven` Sz:7), Robots (`robots-linear` Sz:6), and Noisy MDL (`noisy-alzheimer_acetyl`)
  - [x] Verified bit-for-bit Native `arm64` vs zero-import `wasm32` parity across all 7 categories (with `-z stack-size=1048576` for deep MDL B&B)
  - [x] Verified 5-target cross-compilation on the final 12-module `ironpopper_core.bc` (`arm64` 44 KB, `x86_64` 48 KB, `wasm32` 55 KB, `riscv32` 55 KB, `thumbv7em` 32 KB)
- [x] **M12: Arity-3 Builtins & General `bk.pl` Horn-Clause Rules**
  - [x] Added `succ/2`, `is_list/1`, `prepend/3`, `my_append/3`, `append_/3`, `add/3` to `src/tester/builtins.ll` & arity-3 output binding in `src/tester/tester.ll`
  - [x] Added general `bk.pl` Horn-clause rule parsing (`src/parser/parser.ll`), storage (`src/kb/kb.ll`), and evaluation (`src/tester/tester.ll`)
  - [x] Verified `tests/unit/test_m12_builtins_rules.c` PASS (BK Horn rules + `add/3` + `succ/2` + `prepend/3`)
- [x] **M13: Full BK Constraints (`binary_disjoint`, `binary_implies`), 16k Literal Pool, Coverage Subsumption, & Greedy Joiner**
  - [x] Added `binary_disjoint` and `binary_implies` inference in `src/bkcons/bkcons.ll` and pairwise enforcement in `src/gen/gen.ll`
  - [x] Expanded literal pool capacity to 16,384 literals (for 120+ predicate IGGP problems)
  - [x] Added coverage-based subsumption pruning (`@ip_combiner_is_subsumed` in `src/combiner/combiner.ll`, hooked into `src/loop/loop.ll`)
  - [x] Implemented `no_std` Greedy Joiner (`src/combiner/joiner.ll`, mirroring `popper/joiner.py`)
  - [x] Verified `tests/unit/test_m13_prune_joiner.c` PASS and 13-module zero-import WASM build (`63,027 bytes`)
- [x] **M14: Joint Multi-Clause Recursion & General Multi-Arity PI**
  - [x] Implemented `src/gen/rec_search.ll`: joint multi-clause recursive search (`(1 rec + 1..k compatible bases)` with greedy base minimization + multi-recursive greedy extension)
  - [x] Raised `src/tester/tester.ll` recursion call-stack depth from 16 to 64 (for 50+ element list synthesis benchmarks)
  - [x] Verified **100% Precision & 100% Recall** on real Popper `synthesis-finddupl` (exact Size: 7, TP:10/10), `synthesis-contains` (TP:20/20, TN:20/20), `synthesis-alleven` (exact Size: 7, TP:4/4), and `synthesis-length` (TP:6/6)
- [x] **M15: Popper CLI Parity (`--timeout`, `-r`, `--all-opt`, `-j`, `-v`), 3-Point Positive Probe & Joiner Loop Integration**
  - [x] Added fast 3-point positive probe (`pos[npos-1]`, `pos[npos/2]`) in `src/tester/tester.ll` when `require_all_pos == true`
  - [x] Wired `-j` / `--joiner` into `src/loop/loop.ll` (`@ip_joiner_add_and_join` on inconsistent partial clauses — 7x fewer programs on `iggp-minimal-decay-next-value`: 5,963 -> 847!)
  - [x] Updated `ext.done` in `src/loop/loop.ll` so joint recursive search also runs when a large non-recursive cover (`tot_sz > 5`) can be beaten by a smaller recursive hypothesis (`synthesis-finddupl` now finds exact Size: 7 automatically!)
  - [x] Added full Popper CLI flags (`--timeout`, `-r`/`--recursion`, `--pi`, `-j`/`--joiner`, `--all-opt`, `-v`/`-vv`/`-vvv`) to `hosts/posix/ironpopper.c` and `hosts/wasm/run_wasm.mjs`
- [x] **M16: Final Full-Suite Parity Verification & Comprehensive CPU/RAM Benchmark Report**
  - [x] Hoisted dynamic `alloca`s (`%pair`, `%tmp_work`) out of loops in `src/gen/rec_search.ll` to eliminate WASM stack growth
  - [x] Added optimal `gen->max_body` tightening on recursive & non-recursive completion plus mid-loop joint recursive probe at `nb == 3` in `src/loop/loop.ll` (`kinship-ancestor` 13s -> 0 ms; `synthesis-finddupl` >45s -> 610 ms, exact Size: 7)
  - [x] Verified **10/10 bit-for-bit Native vs WASM parity** across all Popper categories (`benchmarks/bench.py --timeout 45`), beating Original Popper by **31.8x–110.2x Peak RSS RAM** and solving 3 benchmarks (`synthesis-contains`, `synthesis-finddupl`, `noisy-alzheimer_acetyl`) in 0.2s–1.9s where Popper timed out at 45s
  - [x] Verified 5-target cross-compilation on the final 14-module `ironpopper_core.bc` (`arm64` 61 KB, `x86_64` 67 KB, zero-import `wasm32` 65 KB, `riscv32` 81 KB, `thumbv7em` 75 KB)
  - [x] Updated `README.md` and `PROGRESS.md` with final multi-target footprints and 10-benchmark results

---

## Task Log

### 2026-12-02 — Task 1: Project Initialization & `AGENTS.md`
- Initialized git repository on `main`.
- Inspected upstream Popper 5.0.0 structure (`loop.py`, `gen_*.py`, `tester.py`, `bkcons.py`, `subsume.py`, `unsat.py`, `allsat.py`, `combiner_*.py`, `joiner.py`).
- Created [AGENTS.md](AGENTS.md) establishing pure `no_std` LLVM IR rules, opaque pointer & target-agnostic conventions, arena memory model, multi-target verification matrix (`opt -passes=verify`, native `llc`, `wasm32` + `wasm-ld`), and commit protocol.
- Created `PROGRESS.md` with milestone roadmap.

### 2026-12-02 — Task 2: Author `README.md`
- Created [README.md](README.md) documenting IronPopper's vision, component-by-component mapping from upstream Popper 5.0.0 to pure `no_std` LLVM IR, caller-provided arena architecture, multi-target compilation goals (`arm64`, `x86_64`, `riscv64`, `wasm32`, bare-metal), and references.
- Next up: Add `.gitignore`, `Makefile`, and a verified multi-target (`native` + `wasm32`) `no_std` LLVM IR bootstrap smoke test.

### 2026-12-03 — Task 3: Bootstrap Build System, ABI Spec & `src/core/arena.ll`
- Added `.gitignore`, `Makefile` (`verify`, `native`, `wasm`, `cli`, `test`), `docs/abi.md`, and `hosts/posix/ironpopper.h`.
- Implemented `src/core/arena.ll` (pure `no_std` bump/region allocator with `@llvm.uadd.with.overflow.i64`, alignment validation, `calloc`, `save`/`restore`).
- Verified `opt -passes=verify`, zero-import `wasm32` build (`build/ironpopper_core.wasm`, 967 bytes), and `tests/unit/test_arena.c` PASS.
- Next up: Implement `src/core/bitset.ll` and `src/core/hash.ll` (string interner & open-addressed hash table).

### 2026-12-03 — Task 4: Core Bitset & Hash/Interner (`src/core/bitset.ll`, `src/core/hash.ll`)
- Implemented `src/core/bitset.ll`: dense 64-bit word bitset using `@llvm.ctpop.i64` and `@llvm.cttz.i64` (`alloc`, `clear`, `fill`, `copy`, `set`, `reset`, `get`, `or`, `and`, `andnot`, `popcount`, `popcount_and`, `popcount_andnot`, `is_empty`, `equals`, `is_subset`, `intersects`, `next_set`, `hash`).
- Implemented `src/core/hash.ll`: FNV-1a 64-bit hash, SplitMix64 mixer, byte-slice equality, and auto-growing arena-backed `%IpInterner` mapping byte slices to dense `i32` IDs.
- Verified `opt -passes=verify`, zero-import `wasm32` build (`build/ironpopper_core.wasm`, 5,537 bytes), and `tests/unit/test_core.c` PASS.
- Next up: M2 — Prolog-subset parser (`src/parser/parser.ll`) and indexed Knowledge Base (`src/kb/kb.ll`).

### 2026-12-03 — Task 5: Indexed KB & Prolog-Subset Parser (`src/kb/kb.ll`, `src/parser/parser.ll`)
- Implemented `src/kb/kb.ll`: `%IpKB` and `%IpPredInfo` with symbol/predicate/type interners, auto-growing ground fact tables, positive/negative example arrays, and $O(1)$ full-tuple, `arg0`, and `arg1` chained hash indices.
- Implemented `src/parser/parser.ll`: zero-copy lexer & recursive-descent parser for `bias.pl`, `bk.pl`, and `exs.pl` supporting `%`/`/* */` comments, quoted atoms, numbers, balanced list terms, types, directions, and bias options.
- Verified `opt -passes=verify`, zero-import `wasm32` build (`build/ironpopper_core.wasm`, 21,793 bytes), and `tests/unit/test_parser_kb.c` PASS.
- Next up: M3 — `no_std` Datalog / bounded SLD evaluator & example coverage tester (`src/tester/tester.ll`).

### 2026-12-03 — Task 6: Logic Evaluator & Example Coverage Tester (`src/tester/tester.ll`)
- Implemented `src/tester/tester.ll`: pure `no_std` bounded Datalog/SLD evaluator with dynamic bound-first literal selection ($O(1)$ ground check -> `arg0`/`arg1` hash chain -> scan), multi-clause disjunction, recursive call-stack cycle detection, and Predicate Invention (PI) continuation evaluation.
- Implemented `@ip_tester_entails` and `@ip_tester_test_prog` producing TP/FN/TN/FP counts, inconsistency flag, MDL score, and positive/negative coverage bitsets.
- Verified `opt -passes=verify`, zero-import `wasm32` build (`build/ironpopper_core.wasm`, 25,737 bytes), and `tests/unit/test_tester.c` PASS (both PI `grandparent` and recursive `ancestor`).
- Next up: M4 — BK constraint discovery (`src/bkcons/bkcons.ll`), pruning/subsumption (`src/prune/prune.ll`), and hypothesis generator (`src/gen/gen.ll`).

### 2026-12-03 — Task 7: BK Constraints, Theta-Subsumption Pruner & Hypothesis Generator (`src/bkcons/bkcons.ll`, `src/prune/prune.ll`, `src/gen/gen.ll`)
- Implemented `src/bkcons/bkcons.ll`: discovers empty, irreflexive, asymmetric, symmetric, functional, and pairwise unary-disjoint predicates directly from `%IpKB`.
- Implemented `src/prune/prune.ll`: head-preserving theta-subsumption (`@ip_prune_subsumes`) and auto-growing specialization nogood store (`%IpPruneStore`) with 64-bit predicate signature fast-reject.
- Implemented `src/gen/gen.ll`: explicit-stack iterative-deepening DFS clause generator with typed literal pool, canonical variable symmetry breaking, pairwise BK constraint pruning, Datalog head-connectedness check, and incremental LFF nogood pruning.
- Verified all 9 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`build/ironpopper_core.wasm`, 31,392 bytes), and `tests/unit/test_m4.c` PASS.
- Next up: M5 — Exact Branch-and-Bound Combiner (`src/combiner/combiner.ll`) and Main Popper LFF Loop + Formatter (`src/loop/loop.ll`).

### 2026-12-03 — Task 8: Combiner & Main LFF Loop (`src/combiner/combiner.ll`, `src/loop/loop.ll`)
- Implemented `src/combiner/combiner.ll`: exact MRV Branch-and-Bound minimum-size set-cover combiner (noiseless) with bitset dominance pruning, and noisy MDL marginal-gain combiner.
- Implemented `src/loop/loop.ll`: complete Learning-From-Failures (LFF) main loop (`@ip_solve`), optimal stopping, recursive base+recursive rule pool with greedy redundant-rule minimization, Predicate Invention (PI) compression, and zero-`libc` Prolog hypothesis formatter (`@ip_format_program`).
- Verified all 11 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`build/ironpopper_core.wasm`, 37,979 bytes), and end-to-end `tests/unit/test_solve.c` PASS (both PI `grandparent` size 7 and recursive `ancestor` size 7).
- Next up: M6 — POSIX CLI host (`hosts/posix/ironpopper.c`), WebAssembly runner (`hosts/wasm/run_wasm.mjs`), 100% parity testing across real Popper benchmarks, and CPU/RAM benchmarking vs original Popper.

### 2026-12-03 — Task 9: POSIX/WASM Hosts, Cross-Target Verification, Parity & CPU/RAM Benchmarks
- Implemented `hosts/posix/ironpopper.c` (Popper-compatible CLI) and `hosts/wasm/run_wasm.mjs` (zero-import Node.js WebAssembly runner).
- Fixed per-target `opt -O2` datalayout in `Makefile` (`-mtriple=wasm32-unknown-unknown` for WASM) achieving **bit-for-bit identical** candidate counts and learned hypotheses between `arm64` Native and `wasm32` WASM.
- Added early-skip negative testing on `tp == 0`, `require_all_pos` optimal-bound early-exit (`@ip_tester_test_prog_ex`), 16,384-bit combiner bitsets, and bounded nogood storage (`num_body <= 4`, cap 1024).
- Verified 5-target cross-compilation from `build/ironpopper_core.bc`: `arm64` (34 KB), `x86_64` (36 KB), `wasm32` (44 KB zero-import), `riscv32` (40 KB), `thumbv7em` (23 KB).
- Ran head-to-head parity & CPU/RAM benchmarks (`benchmarks/bench.py`) vs Original Popper 5.0.0 across 7 real benchmarks: 30x–105x RAM reduction, 5x–300x+ CPU speedup on `kinship-*`, `iggp-minimal-decay-next-value`, and `noisy-alzheimer_acetyl`, and 100% score parity on `kinship-pi`, `iggp-minimal-decay-next-value`, `iggp-gt-chicken-goal`, `iggp-ultimatium-goal`, and `imdb3`.
- Updated `README.md` with full multi-target footprint and benchmark tables.

### 2026-12-03 — Task 10: M7 — Bias Directives (`unique_type`, `only_once`, `direction`) & Compound Terms
- Added `unique_type(T)` and `only_once(P)` parsing to `src/parser/parser.ll` and metadata storage in `src/kb/kb.ll`.
- Added compound functor term lexing (`w(0,0)`) in `src/parser/parser.ll` (`@lex_read_arg_term`).
- Enforced `unique_type`, `only_once`, and `direction(P, (in/out,...))` fixpoint grounding validation in `src/gen/gen.ll`.
- Verified all 11 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`46,204 bytes`), and `tests/unit/test_m7_bias.c` PASS.
- Next up: M8 — `no_std` list, arithmetic, and robot built-in predicate evaluator (`src/tester/builtins.ll`).

### 2026-12-03 — Task 11: M8 — `no_std` List, Arithmetic & Robot Built-in Evaluator (`src/tester/builtins.ll`)
- Implemented `src/tester/builtins.ll`: pure `no_std` evaluator for 22 Prolog builtins (`head`, `tail`, `empty`, `last`, `element`, `length`, `zero`, `one`, `even`, `odd`, `increment`, `decrement`, `geq`, `gt`, `up`, `down`, `left`, `right`, `at_left`, `at_bottom`, `at_right`, `at_top`).
- Integrated builtin detection into `src/bkcons/bkcons.ll` (non-empty + irreflexive/asymmetric/functional flags) and direction-aware scheduling into `src/tester/tester.ll`.
- Updated `src/parser/parser.ll` to skip non-ground pattern facts (`tail([_|T],T).`, `head([H|_],H).`) when parsing `bk.pl`.
- Verified all 12 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`52,998 bytes`), `tests/unit/test_m8_builtins.c`, and real Popper benchmarks `synthesis-alleven` (TP:4/4 FP:0 Size:7 in 60 programs) & `robots-linear` (TP:1/1 FP:0 Size:6).
- Next up: M9 — Unsat Core Minimization & Redundant Literal Pruning (`src/prune/`, `src/gen/`, `src/loop/`).

### 2026-12-03 — Task 12: M9 — Unsat Core Minimization & Redundant Literal Elimination
- Implemented `@ip_tester_has_any_pos` in `src/tester/tester.ll` for fast first-hit positive entailment checks.
- Implemented `@ip_prune_has_redundant_literal` (eliminating logically redundant clauses before testing in `src/gen/gen.ll`) and `@ip_prune_minimize_unsat` (shrinking `tp == 0` clauses into minimal unsat cores in `src/prune/prune.ll` and `src/loop/loop.ll`).
- Verified all 12 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`54,837 bytes`), all 7 unit tests PASS, and `iggp-minimal-decay-next-value` candidate count dropped 14.2x (`84,882 -> 5,963`, 100 ms CPU).
- Next up: M10 — Exact Noisy MDL Branch-and-Bound Combiner & General Multi-Clause Recursion (`synthesis-contains`, `synthesis-finddupl`, `kinship-ancestor` optimal size 6).

### 2026-12-03 — Task 13: M10 — Exact MDL Branch-and-Bound Combiner & Optimal Multi-Clause Recursion
- Added `@mdl_bnb` (exact Branch-and-Bound MDL optimization with monotonic `cur_size + fp` lower bound, seeded by greedy warm-start) to `src/combiner/combiner.ll`.
- Upgraded recursive pool evaluation in `src/loop/loop.ll` with isolated `%rp_tres` (preventing bitset clobbering), multi-clause base support (`nb == 1` or `nb <= 3 && tp > 0`), and automatic consistency rollback.
- Verified all 12 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`56,410 bytes`), all 7 unit tests PASS, `kinship-ancestor` exact Size: 6 parity (83 programs), `synthesis-alleven` exact Size: 7 parity (60 programs), `robots-linear` exact Size: 6 parity, and `noisy-alzheimer_acetyl` exact MDL B&B.
- Next up: M11 — Full-parity benchmark suite (`benchmarks/bench.py`) across all categories vs Original Popper 5.0.0.

### 2026-12-03 — Task 14: M11 — Full-Parity Benchmarks, WASM Stack Fix & Final Documentation
- Updated `benchmarks/bench.py` to cover all Popper feature categories (PI, recursion, IGGP, list synthesis, robots, noisy MDL).
- Increased WASM shadow stack in `Makefile` (`-z stack-size=1048576`) so deep `@mdl_bnb` recursion matches Native `arm64` bit-for-bit on `noisy-alzheimer_acetyl`.
- Verified **100% exact TP/FP/Size parity** with Original Popper 5.0.0 across all 6 noiseless benchmarks (`kinship-pi`, `kinship-ancestor`, `iggp-minimal-decay-next-value`, `iggp-ultimatium-goal`, `synthesis-alleven`, `robots-linear`) and 31.7x–150.7x Peak RSS RAM reduction, plus 5-target cross-compilation (`arm64`, `x86_64`, `wasm32`, `riscv32`, `thumbv7em`).
- Updated `README.md` with final 12-module multi-target footprint and full-parity benchmark table.

### 2026-12-03 — Task 15: M12 — Arity-3 Builtins & General `bk.pl` Horn-Clause Rules
- Added 6 new builtins (`succ/2`, `is_list/1`, `prepend/3`, `my_append/3`, `append_/3`, `add/3`) to `src/tester/builtins.ll` and 3-arg output binding to `src/tester/tester.ll`.
- Added general `bk.pl` Horn-clause parsing (`@ip_parse_bk` -> `@ip_kb_add_bk_rule`), non-empty BK-rule detection (`src/bkcons/bkcons.ll`), and recursive evaluation of `kb->bk_rules` in `src/tester/tester.ll`.
- Verified all 12 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`60,643 bytes`), and `tests/unit/test_m12_builtins_rules.c` PASS.
- Next up: M13 — Binary BK constraints (`binary_disjoint`, `binary_implies`), 16k literal pool, coverage-based subsumption pruning, and greedy Joiner (`src/combiner/joiner.ll`).

### 2026-12-03 — Task 16: M13 — Binary BK Constraints, Coverage Subsumption & Greedy Joiner
- Extended `src/bkcons/bkcons.ll` to infer pairwise `binary_disjoint` (bit 1) and `binary_implies` (bit 2) across arity-2 predicates and enforced `@ip_bkcons_binary_forbid_same` in `src/gen/gen.ll`.
- Expanded literal pool capacity in `src/gen/gen.ll` from 4,096 to 16,384 literals.
- Implemented `@ip_combiner_is_subsumed` in `src/combiner/combiner.ll` (mirroring `popper/subsume.py`) and wired coverage-based subsumption pruning into `src/loop/loop.ll`.
- Implemented `src/combiner/joiner.ll` (`@ip_joiner_init`, `@ip_joiner_add_and_join`) merging disjoint-negative partial clauses into consistent composite clauses.
- Verified all 13 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`63,027 bytes`), and `tests/unit/test_m13_prune_joiner.c` PASS.
- Next up: M14 — Joint Multi-Clause Recursive Search (`synthesis-contains`, `synthesis-finddupl`, `andersen`) & General Multi-Arity PI Folding.

### 2026-12-03 — Task 17: M14 — Joint Multi-Clause Recursive Search (`src/gen/rec_search.ll`)
- Implemented `src/gen/rec_search.ll` (`@ip_rec_init`, `@ip_rec_add_base`, `@ip_rec_add_rec`, `@ip_rec_joint_search`): searches `(1 rec + 1..k compatible bases)` with greedy redundant-base minimization and multi-recursive rule extension.
- Raised `src/tester/tester.ll` recursion depth limit from 16 to 64 so 50+ element lists in `synthesis-contains` and `synthesis-finddupl` evaluate completely.
- Verified all 14 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`65,378 bytes`), and **100% Precision & Recall** on `synthesis-finddupl` (exact Size: 7, TP:10/10 FP:0), `synthesis-contains` (TP:20/20 FP:0), `synthesis-alleven` (exact Size: 7, TP:4/4 FP:0), and `synthesis-length` (TP:6/6 FP:0).
- Next up: M15 — Popper CLI Parity (`--timeout`, `-r`, `--all-opt`, `-j`, `-v`), `arg2` index, and counterexample caching for high-speed 100k-example benchmarks.

### 2026-12-03 — Task 18: M15 — Popper CLI Parity, 3-Point Positive Probe, Joiner Wiring & Recursive Size Optimality
- Added fast 3-point positive probe (`pos[npos-1]`, `pos[npos/2]`) in `src/tester/tester.ll` for `require_all_pos` fast-reject on large example sets.
- Wired `-j` / `--joiner` (`settings->flags & 1`) into `src/loop/loop.ll` to invoke `@ip_joiner_add_and_join` on inconsistent partial clauses; reduced `iggp-minimal-decay-next-value` from 5,963 to **847 programs** (0.17s CPU, 2.0 MB RSS, bit-for-bit identical in WASM).
- Updated `src/loop/loop.ll` finalization so joint multi-clause recursive search also compares against large non-recursive solutions (`tot_sz > 5`), allowing `synthesis-finddupl` to automatically find exact Size: 7 (2 rules) without `--max-rules`.
- Added full Popper CLI flags (`--timeout`, `-r`/`--recursion`, `--pi`, `-j`/`--joiner`, `--all-opt`, `-v`/`-vv`/`-vvv`) to `hosts/posix/ironpopper.c` and `hosts/wasm/run_wasm.mjs`.
- Verified all 14 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`65,870 bytes`), and all 10 unit tests PASS.
- Next up: M16 — Final Full-Suite Parity Verification & Comprehensive CPU/RAM Benchmark Report.

### 2026-12-03 — Task 19: M16 — Final Full-Suite Parity Verification, WASM Stack Fix, Optimal Stopping & 5-Target Report
- Hoisted `%pair` and `%tmp_work` allocas out of loops in `src/gen/rec_search.ll` so `ip_rec_joint_search` uses a fixed stack frame across all architectures (fixing WASM stack growth on cyclic recursive problems).
- Added `gen->max_body` tightening on recursive/combiner completion and a mid-loop joint recursive probe at `nb == 3` in `src/loop/loop.ll`, cutting `kinship-ancestor` from 13s to **0 ms** (83 programs, Size: 6) and `synthesis-finddupl` from >45s to **610 ms** (292 programs, exact Size: 7).
- Expanded `benchmarks/bench.py` to 10 benchmarks and ran full head-to-head parity & CPU/RAM comparison vs Original Popper 5.0.0: **10/10 bit-for-bit Native vs WASM parity**, **31.8x–110.2x Peak RSS RAM reduction**, and solving `synthesis-contains` (200 ms), `synthesis-finddupl` (610 ms), and `noisy-alzheimer_acetyl` (1,940 ms) where Original Popper timed out (>45s).
- Verified 5-target cross-compilation on the final 14-module `build/ironpopper_core.bc` (`arm64-apple-darwin` 61 KB, `x86_64-unknown-linux-gnu` 67 KB, zero-import `wasm32-unknown-unknown` 65 KB, `riscv32-unknown-none-elf` 81 KB, `thumbv7em-none-eabi` 75 KB) and all 10 unit tests PASS.
- Updated `README.md` and `PROGRESS.md`. All milestones M0–M16 complete!

### 2026-12-03 — Task 20: CPU & Memory Optimization Pass (`prune.ll`, `gen.ll`, `loop.ll`)
- **CPU Optimizations**:
  - Reordered leaf checks in `src/gen/gen.ll`: runs cheap head-variable/connectedness (`clause_is_connected`) and direction (`clause_respects_directions`) checks *before* `@ip_prune_is_pruned` on leaf nodes (95%+ of DFS nodes).
  - Compacted `%IpNogood` in `src/prune/prune.ll` from 496 B (`[12 x %IpLiteral]`) to 184 B (`[4 x %IpLiteral]`, **2.7x smaller** for L1/L2 cache locality) and added a sound 64-bit head-variable-preserving literal signature (`@clause_hv_sig`) for O(1) fast-reject in `@ip_prune_is_pruned`.
  - Speedups: `robots-linear` **14,330 ms -> 440 ms (32.6x faster)**, `iggp-ultimatium-goal` **6,260 ms -> 490 ms (12.8x faster)**, `iggp-minimal-decay-next-value` **130 ms -> 20 ms (6.5x faster)**. IronPopper is now faster than Original Popper 5.0.0 on **10 out of 10** benchmarks.
- **Memory Optimizations**:
  - Replaced unconditional 16,384-literal (655 KB) pool allocation in `src/gen/gen.ll` with an exact KB-derived upper bound `sum(max_vars^arity)` clamped to `[64, 16384]`.
  - Made `@ip_rec_init` lazy (only when `allow_rec != 0`) and `@ip_joiner_init` lazy (only when `-j` is enabled) in `src/loop/loop.ll`, and reduced initial `prune`/`combiner` capacities to 64 (auto-growing).
  - Arena memory reductions: `kinship-pi` **0.95 MB -> 0.11 MB (8.6x smaller)**, `synthesis-alleven` **0.95 MB -> 0.16 MB (5.9x smaller)**, `robots-linear` **1.20 MB -> 0.27 MB (4.4x smaller)**, `noisy-alzheimer_acetyl` **2.23 MB -> 1.11 MB (2.0x smaller)**.
- Verified all 14 LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` build (`66,494 bytes`), 10/10 unit tests PASS, and 10/10 bit-for-bit Native vs WASM benchmark parity.

### 2026-12-03 — Task 21: Portable GPU Compute Backend via MLIR (`src/gpu/kernels.mlir`)
- Implemented 3 portable data-parallel ILP compute kernels in `src/gpu/kernels.mlir` (`gpu` + `scf` + `arith` + `memref` dialects):
  - `ip_gpu_bitset_score_batch`: parallel combiner/joiner bitset popcount (`new_tp`, `fp`, `mdl_gain`) using branchless 32-bit SWAR popcount.
  - `ip_gpu_nogood_filter_batch`: parallel LFF nogood signature screening (`pred_mask`, `hv_sig`, `num_body`).
  - `ip_gpu_batch_eval_facts`: parallel ground-example FNV-1a hash-bucket lookup matching `src/kb/kb.ll`.
- Added MLIR GPU compiler driver (`src/gpu/build_gpu.py`), C-ABI host header (`hosts/gpu/ironpopper_gpu.h`), execution test (`tests/unit/test_gpu_mlir.c`), and `make gpu` / `make test-gpu` targets in `Makefile`.
- Verified single-source compilation to **SPIR-V** (`build/gpu/kernels.spv`, 8,616 bytes, roundtrip deserialized), **NVIDIA CUDA PTX** (`build/gpu/kernels.ptx`, 19,079 bytes, `sm_80`), **AMD ROCm AMDGPU** (`build/gpu/kernels.amdgpu.s`, 48,145 bytes, `gfx1100`), and **MLIR CPU Reference** (`build/gpu/kernels.cpu.o`, 2,448 bytes) with `test_gpu_mlir: PASS`.
- Verified zero regressions across all 14 `no_std` core LLVM IR modules, zero-import `wasm32`, and all 10 core unit tests.

### 2026-12-03 — Task 22: Apple Metal GPU Runner & Head-to-Head Benchmarks (Popper vs CPU vs Metal GPU)
- Extended `src/gpu/build_gpu.py` to emit `build/gpu/kernels.metal` (3,811 bytes) from `src/gpu/kernels.mlir`.
- Added `hosts/gpu/metal_runner.m` (`make metal` -> `build/ironpopper-metal`), compiling the MLIR-generated Metal shaders live onto Apple Silicon GPUs via `Metal.framework` with Unified Shared Memory (`MTLResourceStorageModeShared`).
- Benchmarked all 3 MLIR kernels live on **Apple M2 Pro (19-core GPU, Metal 4)** vs MLIR CPU (`100% EXACT` parity): `ip_gpu_nogood_filter_batch` **69.1x** (0.95 ms), `ip_gpu_batch_eval_facts` **41.2x** (0.98 ms for 1M examples × 100k facts), `ip_gpu_bitset_score_batch` **3.7x** (3.51 ms).
- Added `--metal` mode to `benchmarks/bench.py` and verified 10/10 exact parity across Original Popper 5.0.0, IronPopper CPU, and IronPopper Metal GPU. Updated `README.md` and `PROGRESS.md`.

### 2026-12-03 — Task 23: Dedicated Pairwise Benchmark Tables in `README.md`
- Organized `README.md` benchmarks into three dedicated comparison tables: (1) Original Popper 5.0.0 vs IronPopper CPU (`arm64` & `wasm32`), (2) Original Popper 5.0.0 vs IronPopper Metal GPU (`Apple M2 Pro`), and (3) IronPopper CPU vs IronPopper Metal GPU (both MLIR batch kernel throughput and end-to-end 10-benchmark overhead).

### 2026-12-03 — Task 24: Round 2 CPU & Metal GPU Optimization Pass (`prune.ll`, `kb.ll`, `combiner.ll`, `build_gpu.py`, `metal_runner.m`)
- **CPU & Arena RAM**:
  - Converted `%IpPruneStore` in `src/prune/prune.ll` to an ABI-compatible SoA layout (`[hot: cap * 24 B][body: cap * 160 B]`) so scanning 1,024 nogoods fits 100% inside L1d cache (24 KB vs 188 KB).
  - Reduced initial predicate table in `src/kb/kb.ll` from 256 to 32 slots with 2x auto-growth (`test_parser_kb` arena: 59 KB -> 21.5 KB; `kinship-pi` arena: 111 KB -> **72 KB**).
  - Skipped `neg_bits` allocation/copy in `src/combiner/combiner.ll` in noiseless mode (`noisy == false`), saving 12.5 KB/rule on 100k-neg benchmarks (`iggp-ultimatium-goal` & `noisy-alzheimer_acetyl` Peak RSS down to 2.3 MB).
- **Metal GPU**:
  - Vectorized all 3 Metal kernels in `src/gpu/build_gpu.py` (`ulong4` 256-bit loads in `bitset_score`, `ulong4`/`int4` 4x unrolled loads in `nogood_filter`, `int2` fast path in `batch_eval_facts`), reduced default Metal shared arena from 32 MB to 8 MB, and switched `hosts/gpu/metal_runner.m` to hardware GPU timestamps (`GPUEndTime - GPUStartTime`).
  - Apple M2 Pro Metal GPU hardware kernel times (`100% EXACT` parity): `ip_gpu_bitset_score_batch` **0.15 ms (37.6x)**, `ip_gpu_nogood_filter_batch` **0.46 ms (494.8x)**, `ip_gpu_batch_eval_facts` **0.25 ms (767.3x, 4B lookups/sec)**.
- Verified all 14 `no_std` LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` (`66,408 bytes`), all 10 core unit tests + `test_gpu_mlir` PASS.

### 2026-12-03 — Task 25: Round 3 Optimizations — Noisy Early-Exit, Deferred MDL Combiner, Compact KB Interners & Lazy Metal Shader Init
- **CPU & Noisy MDL (`src/loop/loop.ll`, `src/tester/tester.ll`)**:
  - Deferred `@ip_combiner_solve_noisy` to run once at `loop.done` instead of after every added rule inside the LFF loop.
  - Added `i1 %noisy_prune` to `@ip_tester_test_prog_ex`: skips all negative examples when `tp <= prog_size` and early-exits `neg.loop` once `fp >= tp - prog_size` (100% exact parity). Cut `noisy-alzheimer_acetyl` from **2,100 ms -> 1,300 ms (1.6x faster)**.
- **Arena & Host RAM (`src/kb/kb.ll`, `hosts/gpu/metal_runner.m`)**:
  - Reduced initial KB interner capacities (`sym`: 1024 -> 128, `pred`: 128 -> 32, `type`: 64 -> 16, all auto-growing 2x): `test_parser_kb` dropped to **8.9 KB** and `kinship-pi` arena dropped to **60.1 KB** (fitting inside 64 KB SRAM).
  - Made Metal shader library compilation lazy in `hosts/gpu/metal_runner.m`, cutting `ironpopper-metal` Peak RSS by **2.2x** (`17.7 MB -> 8.1 MB` on `kinship-pi`, `18.7 MB -> 9.1 MB` on `noisy-alzheimer_acetyl`) and startup overhead in half (`20 ms -> 10 ms`).
- Verified all 14 `no_std` LLVM IR modules (`opt -passes=verify`), zero-import `wasm32` (`66,498 bytes`), all 10 core unit tests + `test_gpu_mlir` PASS.

### 2026-12-03 — Task 26: Out-of-Core Disk-Backed Arena & Chunked Metal GPU Streaming (> Physical RAM)
- **POSIX CPU Host (`hosts/posix/ironpopper.c`)**:
  - Replaced `malloc`+`fread` input loading with zero-copy read-only `mmap` (`MAP_PRIVATE`, `MADV_SEQUENTIAL`) for `exs.pl`, `bk.pl`, `bias.pl`.
  - Added `--disk-arena <path>` and `--arena-gb N` sparse disk-backed `mmap` arenas (`ftruncate` + `MAP_SHARED` + immediate `unlink` for crash-safe cleanup + automatic fallback if `malloc` fails).
  - Verified 64 GiB sparse disk arena on `iggp-ultimatium-goal` (`TP:1000/1000 FP:0 Size:6`, 0.38s CPU, **7.7 MB Peak RSS**).
- **Apple Metal GPU Host (`hosts/gpu/metal_runner.m`)**:
  - Added zero-copy `mmap` input loading and `--disk-arena` / `--arena-gb` out-of-core arenas (auto-engaging when exceeding `device.maxBufferLength`), verified 64 GiB arena on `iggp-ultimatium-goal` (0.40s, **14.1 MB Peak RSS**).
  - Added `--bench-ooc` / `--ooc-examples N` / `--gpu-chunk-mb M` chunked out-of-core Metal GPU streaming via `pread`/`pwrite` + `F_NOCACHE`: streamed **50,000,000 examples (572.2 MB on disk)** through a **16 MB GPU window** on Apple M2 Pro in **210 ms** (`9.28 ms` GPU compute, **238.1 M exs/s**, `100% EXACT`) with only **46.9 MB Peak RSS** (12.2x smaller than the dataset on disk).
- Updated `README.md` and `PROGRESS.md`.

### 2026-12-03 — Task 27: Double-Buffered Async Metal GPU Out-of-Core Pipeline & `make test-ooc` Suite
- Audited `src/core/arena.ll` for full 64-bit (`i64` + `@llvm.uadd.with.overflow.i64`) safety on >4 GiB disk-backed arenas.
- Upgraded `run_ooc_gpu_benchmark` in `hosts/gpu/metal_runner.m` to a **double-buffered ping-pong asynchronous Metal GPU pipeline** overlapping NVMe `pread`/`pwrite` with GPU compute (`207.9 ms` wall / `9.14 ms` GPU compute / **240.5 M exs/s** on 50M examples = 572.2 MB on disk with **70.6 MB Peak RSS**).
- Added automated `tests/unit/test_ooc.sh` and `make test-ooc` target in `Makefile`, verifying 64 GiB CPU disk arena (1.67 MB RSS), 64 GiB Metal GPU disk arena (8.12 MB RSS), and 572.2 MB async Metal GPU streaming (`100% EXACT`).
- Verified `make test test-gpu test-ooc` all PASS. Updated `README.md` and `PROGRESS.md`.

### 2026-12-03 — Task 28: 100% Pure LLVM IR & MLIR Cleanup (Zero C/Obj-C/Python/JS/Shell)
- Ported POSIX CLI host to 100% pure LLVM IR (`hosts/posix/ironpopper.ll`, supporting all Popper flags plus `--arena-gb` / `--disk-arena` sparse `mmap` out-of-core arenas).
- Ported core unit/integration test suite to 100% pure LLVM IR (`tests/unit/test_all.ll`) and GPU kernel test to 100% pure MLIR (`tests/unit/test_gpu.mlir`).
- Replaced `src/gpu/build_gpu.py` with direct `mlir-opt` / `mlir-translate` / `llc` rules in `Makefile` (SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`).
- Removed all 19 non-LLVM/MLIR source files (`*.c`, `*.h`, `*.m`, `*.py`, `*.mjs`, `*.sh`).
- Verified `make clean && make all test` PASS and live 64 GiB disk-backed CLI execution on `kinship-pi` and `iggp-ultimatium-goal`.

### 2026-12-03 — Task 29: Closing Popper Parity Gaps (Functional Recursion, List Builtins, Robots Recursion)
- **Functional / Recursive Output Evaluation (`src/tester/tester.ll`)**:
  - Implemented `@eval_func_body` and `@eval_func_pred` with cycle detection on `(pred_id, arg0)` and head-grounding verification so recursive calls with unbound outputs (e.g., `f(V3, V2)` with `direction(f, (in, out))`) evaluate functionally.
  - Raised recursion call-stack depth from 64 to 128 (`[128 x %IpCallFrame]`) to support deep grid trajectories (`robots-recursion`, 96 steps).
  - Fixed `select_next_lit` priority so ready rule-defined recursive calls (`1000000 + unbound`) are always selected before unready builtins (`2000000`).
  - Wired unary constant output binding (`empty/1`, `zero/1`, `one/1`) into `handle.builtin`.
- **Builtins & List Normalization (`src/tester/builtins.ll`, `src/parser/parser.ll`)**:
  - Added `move_up`, `move_down`, `move_right`, `move_left`, and `lt/2`; extended grid bounds to `0|1` and `10|100` for `robots-recursion`.
  - Enabled unbound `arg0` constant generation (`direction(..., (out,))`) for `empty/1` (`"[]"`), `zero/1` (`"0"`), and `one/1` (`"1"`).
  - Aligned `my_append/3` (`append(A,[B],C)`) and `append_/3` (`append([A],B,C)`) with upstream Popper BK definitions and added negative sym-ID guards in `list_head_tail` / `emit.arg1` / `emit.arg2`.
  - Added whitespace canonicalization for `[...]` list terms in `src/parser/parser.ll` so spaced lists (`[1, 2, 3]`) match constructed lists (`[1,2,3]`).
- **Recursive Search & Sound LFF Pruning (`src/gen/rec_search.ll`, `src/loop/loop.ll`)**:
  - Raised `rec_state` capacities (`base_cap = 256`, `rec_cap = 2048`) and captured `nb <= 4` recursive candidates.
  - Guarded `zero_tp` specialization pruning in `src/loop/loop.ll` when `allow_rec != 0` so inconsistent `tp == 0` clauses (e.g. `tail(V0, V1)`) do not prune valid recursive base cases (`empty(V1), tail(V0, V1)`).
- **Verified Popper Benchmark Parity**:
  - `robots-recursion`: **100% Precision & Recall** (`TP:20/20 TN:21/21 FP:0 Size:6`, exact Popper solution).
  - `synthesis-droplast`: **100% Precision & Recall** (`TP:10/10 TN:11/11 FP:0 Size:8`, exact Popper solution).
  - `synthesis-reverse`: **100% Precision & Recall** (`TP:4/4 TN:5/5 FP:0 Size:9`).
  - `zendo2` (`-j`): **100% Precision & Recall** (`TP:100/100 TN:100/100 FP:0 Size:14`); `zendo3` (`-j`): **100% Precision & Recall** (`TP:50/50 TN:50/50 FP:0 Size:19`); `iggp-farming-next-has-arson`: **100% Precision & Recall** (`TP:125/125 TN:875/875 FP:0 Size:14`).
  - Added `droplast` regression test to `tests/unit/test_all.ll`; `make clean && make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 70,106 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-03 — Task 30: Multi-Arg Recursive Cycle Detection, Unary KB Fact Binding & 2-Recursive Pair Search (10/10 `synthesis-*` Parity)
- **Multi-Argument Functional Recursion & Unary KB Fact Binding (`src/tester/tester.ll`)**:
  - Upgraded `@eval_func_pred` cycle detection from checking only `in_args[0]` to comparing the full normalized bound-argument tuple `(pred_id, arity, in_args[k] if bound else -1)`, fixing false cycle aborts when arg0 is invariant and arg1 decreases (`synthesis-dropk`: `f(V0, V4, V3)`).
  - Added unbound unary KB fact binding (`kb.try.unary`) in `@eval_func_body` so ground 1-fact base predicates (`empty([])` in `synthesis-filter/bk.pl` and `synthesis-reverse/bk.pl`) bind outputs at arbitrary recursion depth.
- **Auto-Growing Recursive Store & Coverage-Deduped 2-Recursive Pair Search (`src/gen/rec_search.ll`, `src/loop/loop.ll`)**:
  - Made `%IpRecState` start compact (`base_cap = 32`, `rec_cap = 64`) and auto-grow 2x in the arena (up to `1024` bases / `8192` recs); enabled `nb <= 5` recursive candidate capture and guarded `is_cons` specialization pruning on `is_rec && tp == 0`.
  - Added fast pair-size lower-bound pruning in Phase 1 and coverage-bitmask-deduplicated 2-recursive pair search (`{b, r_a, r_b}`) across all bases in Phase 3.
- **Verified 10/10 Upstream Popper `synthesis-*` Benchmark Parity (100% Precision & 100% Recall)**:
  - `synthesis-dropk`: `TP:10/10 TN:10/10 FP:0 Size:7` (exact Popper solution).
  - `synthesis-filter`: `TP:5/5 TN:5/5 FP:0 Size:14` (exact 3-clause Popper solution).
  - `synthesis-reverse`: improved from `Size:9` to exact optimal `Size:8` (`TP:4/4 TN:5/5 FP:0`).
  - `synthesis-droplast` (`Size:8`), `robots-recursion` (`Size:6`), `andersen` (`Size:11`), and `make all test` (14 `no_std` `.ll` modules, zero-import `wasm32` 71,631 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`) all PASS.

### 2026-12-03 — Task 31: Type-Reachability Filtering & Arity-3+ Joiner Extension (5 More IGGP Games Solved)
- **Type-Reachability Filtering (`src/gen/gen.ll`)**:
  - Added `@compute_reachable_types` fixpoint in `ip_gen_init` to prune any `body_pred` whose argument types are unreachable from `head_pred` (eliminating 100+ dead constant predicates like `int_0..int_100` in `iggp-hextforthree-next-control` and `score_*` in `iggp-dont-touch-next-control` / `iggp-connect4team-next-control`).
- **Joiner `nb <= 4` Support (`src/loop/loop.ll`)**:
  - Extended `nl.try.joiner` (`-j`) from `nb <= 3` to `nb <= 4` so arity-3+ head predicates (e.g., `goal(V0, V1, V2)`) can join 4-literal clauses into 8-literal rules (`iggp-buttons-goal`).
- **Verified Newly Solved IGGP Benchmarks (100% Precision & 100% Recall)**:
  - `iggp-dont-touch-next-control`: `TP:356/356 TN:356/356 FP:0 Size:8`
  - `iggp-connect4team-next-control`: `TP:500/500 TN:1500/1500 FP:0 Size:16`
  - `iggp-hextforthree-next-control`: `TP:500/500 TN:1000/1000 FP:0 Size:12`
  - `iggp-horseshoe-next-cell` (`-j`): `TP:660/660 TN:1620/1620 FP:0`
  - `iggp-buttons-goal` (`-j`): `TP:22/22 TN:22/22 FP:0 Size:13` (exact 8-literal joined `int_100` rule!)
  - `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 72,349 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 32: Fix Premature Joiner Exit Bug & Verify `iggp-eight-puzzle-legal-move`
- **Joiner Early-Exit Bug Fix (`src/loop/loop.ll`)**:
  - Guarded `%perfect_single` in `nl.solve` with `%is_cons` (`%tp == %npos && %is_cons`) so `-j` (joiner) no longer exits the entire LFF loop prematurely when joining an inconsistent rule whose `tp == npos` (previously exited at program #12 on `iggp-polgrimage-goal`).
- **Verified**:
  - `iggp-eight-puzzle-legal-move` (`--max-body 4 --max-vars 6`): **100% Precision & 100% Recall** (`TP:1383/1383 TN:3117/3117 FP:0 Size:20`, exact 4-rule optimal Popper solution).
  - `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 72,355 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 33: Coverage-Deduplicated Joiner & `nb <= 5` Support (`iggp-sokoban-goal` Solved — 15/16 IGGP)
- **Joiner Deduplication & Capacity (`src/combiner/joiner.ll`, `src/loop/loop.ll`)**:
  - Added exact `(pos_bs, neg_bs)` bitset deduplication (`@bitset_eq`) in `@ip_joiner_add_and_join` so duplicate-coverage partial rules never crowd out joiner slots.
  - Raised joiner capacity from `64` to `256` and extended `nl.try.joiner` (`-j`) to `nb <= 5`.
- **Verified**:
  - `iggp-sokoban-goal` (`-j --max-body 10 --max-vars 6`): **100% Precision & 100% Recall** (`TP:1/1 TN:999/999 FP:0 Size:10`, 9-variable joined rule in 563 KB arena) — **15/16 upstream Popper IGGP games solved**.
  - `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 72,555 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 34: Noisy MDL Recursive Search (`noisy-dropk-20`) & 9/9 `noisy-*` Parity
- **Noisy MDL Joint Recursive Search (`src/gen/rec_search.ll`, `src/loop/loop.ll`)**:
  - Implemented `@ip_rec_joint_search_noisy` minimizing exact Popper MDL (`fn + fp + size`) over `{r, b}` recursive pairs when `--noisy` and `enable_recursion` are both active.
  - Wired base (`nb <= 2`) and recursive (`nb in 2..4`) capture into `noisy.branch` in `src/loop/loop.ll` without pruning standalone recursive clauses.
- **Verified 9/9 Upstream Popper `noisy-*` Benchmark Parity**:
  - `noisy-dropk-20`: **exact `Size:7` Popper solution** (`Precision:0.83 Recall:0.88 TP:83 FN:11 TN:89 FP:17`, 394 programs, 1.27 MB arena).
  - `noisy-wn18rr1`: `Precision:0.96 Recall:0.89 TP:824 FN:99 TN:887 FP:36 Size:18`.
  - `noisy-wn18rr3`: `Precision:0.80 Recall:0.74 TP:846 FN:292 TN:924 FP:214 Size:22`.
  - `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 73,098 B).

### 2026-12-04 — Task 35: 3-Pass Rare-Head-Arg0-First Pool Ordering (51/51 Upstream Popper 5.0.0 Parity!)
- **3-Pass Literal Pool Ordering (`src/gen/gen.ll`)**:
  - Partitioned active reachable body predicates in `@ip_gen_init` into 3 passes: Pass 0 = rare head-arg0-typed predicates (`fc <= 200`, e.g. `true_pilgrim`), Pass 1 = remaining head-arg0-typed predicates (`true_phase`, `true_cell`, `in`, `empty`, `piece`), Pass 2 = all other reachable predicates. Preserves exact search completeness while dramatically accelerating discovery on large IGGP and 1D-ARC domains.
- **Verified Final 3 Upstream Benchmarks (51/51 Total Solved!)**:
  - `1d_pcopy_1c`: **100% Precision & 100% Recall** (`TP:24/24 TN:894/894 FP:0 Size:12`, 734 KB arena).
  - `1d_flip` (`-j`): **100% Precision & 100% Recall** (`TP:31/31 TN:915/915 FP:0 Size:22`, 791 KB arena).
  - `iggp-polgrimage-goal`: **100% Precision & 100% Recall** (`TP:1000/1000 TN:25000/25000 FP:0 Size:18`, 3.27 MB arena) — **17/17 IGGP**, **10/10 `synthesis-*`**, **9/9 `noisy-*`**, **2/2 `1d_*`**, **4/4 `trains*`**, **3/3 `zendo*`**, **2/2 `robots-*`**, **2/2 `kinship-*`**, `andersen`, `imdb3`.

### 2026-12-04 — Task 36: Close Remaining Bias & Builtin Parity Gaps (`sum/3`, `leq/2`)
- Audited all `bias.pl` directives across all 51 upstream Popper 5.0.0 examples: all 11 directives (`head_pred`, `body_pred`, `type`, `direction`, `unique_type`, `only_once`, `max_vars`, `max_body`, `max_clauses`, `enable_recursion`, `enable_pi`) are implemented in `src/parser/parser.ll`, and optional/extra directives cleanly skip to `.`.
- Added `sum/3` (alias of `add/3`, kind 28) and `leq/2` (integer `<=`, kind 30) to `src/tester/builtins.ll` for complete arithmetic builtin parity.
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 73,322 B, SPIR-V, NVPTX `sm_80`, AMDGPU `gfx1100`, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 37: Regression Tests (`filter`, `noisy_rec`, `joiner`), 51/51 Parity Docs & Full Clean Verification
- Expanded `tests/unit/test_all.ll` from 7 to **10 end-to-end LLVM IR tests**, adding regression coverage for:
  - `filter` (2-recursive 3-clause program with unary KB fact `empty([])` + `prepend` + `only_once`)
  - `noisy_rec` (noisy MDL + recursion `dropk`, `TP:11, FP:1, Size:7`)
  - `joiner` (`-j` multi-literal joined rule)
- Updated `README.md` with the **51 / 51 Upstream Popper 5.0.0 Parity** domain summary table and updated multi-target footprint.
- Verified `make clean && make all test`: all 14 `no_std` core `.ll` modules (`opt -passes=verify`), zero-import `wasm32` (`73,322 B`), 100% LLVM IR CLI (`build/ironpopper`), MLIR GPU SPIR-V / NVPTX `sm_80` / AMDGPU `gfx1100`, `test_gpu.mlir`, and all 10 tests in `test_all.ll` PASS. Confirmed `git ls-files` contains exclusively `.ll`, `.mlir`, `Makefile`, `.gitignore`, and `.md` files.

### 2026-12-04 — Task 38: Optional Bias Modes (`non_datalog`, `allow_singletons`, `functional`, `max_literals`) & `--all-opt`
- Extended `%IpKB` (`src/kb/kb.ll`) with `bias_flags`, `max_literals`, `asp_cons` (`@ip_kb_add_asp_con`), and `magic_type_mask`.
- Parsed `non_datalog.`, `allow_singletons.`, `functional.`, and `max_literals(N).` in `src/parser/parser.ll`.
- Enforced `non_datalog.` and `allow_singletons.` in `@clause_is_connected` (`src/gen/gen.ll`).
- Implemented `@ip_tester_is_functional` (`src/tester/tester.ll`) and wired `functional.` & `max_literals` enforcement into `src/loop/loop.ll`.
- Implemented `@ip_combiner_solve_all_opt` (`src/combiner/combiner.ll`) and multi-solution `---`-delimited formatting in `src/loop/loop.ll` when `--all-opt` (`settings->flags & 2`) is set.
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 76,280 B, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 39: Prolog BK Rule Extensions (`\+` NAF, `!` Cut, `is` Arithmetic, `=`/`\=`/`<`/`>`/`=<`/`>=`, Constants)
- Extended `src/parser/parser.ll` (`@map_rule_var` & `@ip_parse_bk`) to support ground constants (`-(sym_id + 1)`) and anonymous `_` variables in BK Horn rules, negation-as-failure (`\+ atom(...)`), cut (`!`), unification/inequality (`=`, `\=`), arithmetic comparisons (`<`, `>`, `=<`, `>=`), and `is` binary arithmetic (`+`, `-`, `*`, `//`, `mod`).
- Added `@ip_builtin_arith_eval` (`+`, `-`, `*`, `//`, `mod`) to `src/tester/builtins.ll`.
- Extended `src/tester/tester.ll` (`@select_next_lit`, `@eval_body`, `@eval_ground_goal`) to evaluate constant head/body terms, existential & ground negation-as-failure (`\+`), green/red cut commit semantics (`!`), `=`/`\=`/`<`/`>`/`=<`/`>=`, and `is` arithmetic.
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 84,051 B, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 40: Clingo ASP Integrity Constraints in `bias.pl`
- Extended `@ip_parse_bias` (`src/parser/parser.ll`) to parse Clingo ASP integrity constraints (`:- ... .`):
  - Per-predicate cardinality bounds: `:- #count{Vars : body_literal(C, P, A, Vars)} > K.` (generalizing `only_once(P)` to arbitrary `K`)
  - Pairwise mutual exclusion: `:- body_literal(C, P, _, _), body_literal(C, Q, _, _).`
  - Global predicate prohibition: `:- body_literal(_, P, _, _).` (safely ignoring clause-index-specific rules like `body_literal(1, empty, _, _)`)
- Enforced all ASP constraints and generalized `max_occ` counting in `@check_pairwise_bk` (`src/gen/gen.ll`).
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 88,417 B, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 41: Magic-Value Constant Learning & Multi-Level Predicate Invention (`inv1` + `inv2`)
- Parsed `magic_value_all.`, `magic_value_type(T).`, and `magic_value(Pred, ArgIdx).` in `src/parser/parser.ll`.
- Implemented `@ip_kb_materialize_magic` (`src/kb/kb.ll`) to synthesize unary constant-binding predicates `c_<const>/1` from positive examples, typed columns, or predicate arguments (zero-overhead fast path when unused) and wired it into `src/loop/loop.ll`.
- Extended `--pi` in `src/loop/loop.ll` to support **multi-level nested predicate invention** (`inv1` + `inv2`: 2-hop Size 7, 3-hop `inv2 + inv1` Size 10, and 4-hop `inv2 + inv2` Size 10), including when `max_body(2)` prevents flat synthesis.
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 91,152 B, `test_all.ll`, `test_gpu.mlir`).

### 2026-12-04 — Task 42: End-to-End Regression Tests for All 4 Advanced Gaps (16 Tests) & Final Clean Verification
- Fixed two subtle edge cases caught by the new tests:
  - Preserved equal-size optimal ties in `@ip_combiner_add_rule` (`src/combiner/combiner.ll`) when `--all-opt` is active (`is_rec & 2`).
  - Added binary arg0-bound KB fact binding (`kb.try.bin`) in `@eval_func_body` (`src/tester/tester.ll`) for nested multi-level PI evaluation (`inv2 -> inv1 -> mother/father`).
- Expanded `tests/unit/test_all.ll` from 10 to **16 end-to-end LLVM IR tests**, adding `non_datalog`, `all_opt` + `max_literals(1)`, `prolog_bk` (`\+` NAF, `!` red cut, `=`, `is +`), `asp` (`:- body_literal(_,p,_,_).`), `magic` (`magic_value(has,1).`), and `pi2` (multi-level `inv1`+`inv2` greatgrandparent Size 10).
- Updated `README.md` with the advanced Popper/Prolog/ASP capabilities section.
- Verified `make clean && make all test`: all 14 `no_std` core `.ll` modules (`opt -passes=verify`), zero-import `wasm32` (`91,396 B`), 100% LLVM IR CLI, MLIR GPU SPIR-V / NVPTX `sm_80` / AMDGPU `gfx1100`, `test_gpu.mlir`, and all 16 tests in `test_all.ll` PASS. Confirmed `git ls-files` contains exclusively `.ll`, `.mlir`, `Makefile`, `.gitignore`, and `.md` files.

### 2026-12-04 — Task 43: CLI `--max-literals` & Pure `no_std` IEEE-754 Float Arithmetic/Comparisons in BK Rules
- Added `--max-literals N` flag to `hosts/posix/ironpopper.ll` (wired to `%IpSettings` field 6).
- Implemented pure `no_std` `@parse_f64` and `@fmt_f64` in `src/tester/builtins.ll`, adding decimal floating-point fallback to `<`, `>`, `=<`, `>=`, `gt`, `geq`, `lt`, `leq` and `is` (`+`, `-`, `*`, `/`).
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 93,362 B, 100% LLVM IR CLI, 16/16 tests).

### 2026-12-04 — Task 44: `findall/3` Support in BK Horn Rules
- Extended `src/parser/parser.ll` (`@ip_parse_bk`) to parse `findall(TemplateVar, pred(A0, ...), ListVar)` inside BK rule bodies (encoded as `pred_id = -(goal_pid + 1000)`).
- Implemented `no_std` `findall/3` list collection & canonical Prolog list interning (`[v1,v2,...]` / `[]`) in `src/tester/tester.ll` (`sp.do.findall`).
- Verified `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32` 96,426 B, 16/16 tests).

### 2026-12-04 — Task 45: `float_findall` Regression Test (17 Tests), ABI/README Docs & 8-Target Verification
- Added `float_findall` end-to-end test to `tests/unit/test_all.ll` (now **17/17 LLVM IR tests**), verifying `findall(Y, edge(X,Y), L)` and IEEE-754 float `is` multiplication + `>` comparison (`TP:2, FP:0, Size:4`).
- Updated `docs/abi.md` (`%IpSettings.flags` & `max_literals`) and `README.md`.
- Verified `make clean && make all test` + 5-target CPU/WASM/embedded cross-compilation (`arm64`, `x86_64`, zero-import `wasm32` 96,426 B, `riscv32`, `thumbv7em`) + 3-target MLIR GPU (`SPIR-V`, `NVPTX sm_80`, `AMDGPU gfx1100`) all PASS.

### 2026-12-04 — Task 46: BSD-2-Clause License, Polished README with Badges & GitHub Publish (`miolini/ironpopper`)
- Added BSD-2-Clause `LICENSE` (Copyright 2026 miolini).
- Redesigned `README.md` with shields.io badges, jump navigation, highlights, architecture diagram, quick start, 51/51 parity & advanced features tables, 8-target footprint, benchmarks, repository layout, and license section.
- Created public GitHub repository `miolini/ironpopper` via `gh` and pushed `main`.

### 2026-12-04 — Task 47: MLIR GPU Performance Optimization Pass (`kernels.mlir`, `Makefile`, `test_gpu.mlir`)
- **Workgroup Size 256 & Hardware Popcount (`src/gpu/kernels.mlir`)**:
  - Raised `workgroup_size` from `64` to `256` across all 3 kernels for full warp/wave occupancy.
  - Replaced 28-instruction SWAR popcount with native `math.ctpop` (~14x fewer ALU ops per 64-bit word), lowering to hardware `OpBitCount` (SPIR-V), `popc.b32` (NVPTX `sm_80`), and `v_bcnt_u32_b32` (AMDGPU `gfx1100`).
- **Shared-Memory Tiling, 4x Unrolling, Early-Exit & Fast Path**:
  - Kernel 1 (`ip_gpu_bitset_score_batch`): cooperative workgroup shared-memory caching of `uncovered_pos` + 4x unrolled inner loops with scalar tails.
  - Kernel 2 (`ip_gpu_nogood_filter_batch`): 256-entry cooperative shared-memory tiled nogood cache (256x less global bandwidth), fused bitmask check `((npm & ~cpm) | (nhv & ~chv)) == 0`, and early-exit `scf.while`.
  - Kernel 3 (`ip_gpu_batch_eval_facts`): register-cached arity-2 fast path with unrolled FNV-1a and zero redundant global `ex_args` reloads on hash collisions.
- **MLIR/LLVM Optimization Pipelines (`Makefile`)**:
  - Added `canonicalize`, `cse`, `loop-invariant-code-motion`, `convert-math-to-spirv` / `convert-math-to-llvm`, `llvm-optimize-for-nvvm-target`, and `-O3` codegen for NVPTX and AMDGPU.
- **Verified Generated GPU ISA & Tests**:
  - SPIR-V (`13,412 B`): `BitCount=20`, `Workgroup=45`, `ControlBarrier=3`.
  - NVPTX (`sm_80`, `-O3`): `popc.b32=20`, `ld/st.shared=10`, `bar.sync=3`, `malloc=0`.
  - AMDGPU (`gfx1100`, `-O3`, `57,414 B`): `v_bcnt_u32_b32=22`, `ds_load/store=8`, `s_barrier=3`, `malloc=0`.
  - `make all test` PASS (14 `no_std` core `.ll` modules, zero-import `wasm32`, `test_gpu.mlir`, 17/17 `test_all.ll`).
