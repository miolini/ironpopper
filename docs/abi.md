# IronPopper ABI & Core Memory Layout Specification

All core IronPopper modules in `src/**/*.ll` are pure, target-agnostic, `no_std` LLVM IR.
They have **zero** external runtime dependencies and operate strictly on caller-provided memory.

## 1. Standard Error Codes (`i32`)

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `IP_OK` | `0` | Success |
| `IP_ERR_OOM` | `1` | Caller-provided arena exhausted |
| `IP_ERR_SYNTAX` | `2` | Malformed input (`exs.pl`, `bk.pl`, or `bias.pl`) |
| `IP_ERR_INVALID_ARG` | `3` | Null pointer or invalid argument |
| `IP_ERR_LIMIT` | `4` | Hard limit exceeded (vars, body, rules, depth, etc.) |
| `IP_ERR_UNSAT` | `5` | Search space exhausted; no valid hypothesis found |

## 2. Core Arena (`%IpArena`)

Size: 24 bytes (on 64-bit) or 16/24 bytes (ptr + two `i64` fields). Always accessed through opaque `ptr` and exported `@ip_arena_*` functions.

```llvm
%IpArena = type {
  ptr,   ; 0: base pointer of caller-provided memory buffer
  i64,   ; 1: cap (total capacity in bytes)
  i64    ; 2: offset (current bump offset in bytes)
}
```

### Exported Arena Functions (`src/core/arena.ll`)
- `i32 @ip_arena_init(ptr %arena, ptr %base, i64 %cap)`
- `ptr @ip_arena_alloc(ptr %arena, i64 %size, i64 %align)` — returns `null` on OOM or overflow; zero-initializes? No, fast uninitialized bump; use `@ip_arena_calloc` for zeroed memory.
- `ptr @ip_arena_calloc(ptr %arena, i64 %size, i64 %align)` — zero-initializes via `@llvm.memset.p0.i64`.
- `i64 @ip_arena_save(ptr %arena)` — returns current offset watermark for scoped temporary allocations.
- `void @ip_arena_restore(ptr %arena, i64 %mark)` — restores offset to watermark.
- `i64 @ip_arena_used(ptr %arena)` — returns bytes currently used.
- `i64 @ip_arena_remaining(ptr %arena)` — returns bytes remaining.

## 3. Top-Level C-ABI Entry Point (`src/loop/loop.ll`)

```c
typedef struct {
    int32_t max_vars;          // default 6
    int32_t max_body;          // default 6
    int32_t max_rules;         // default 100 (or max_clauses from bias)
    int32_t noisy;             // 0 = noiseless, 1 = noisy MDL
    int32_t enable_recursion;  // 0/1 (OR'd with bias.pl)
    int32_t enable_pi;         // 0/1 (OR'd with bias.pl)
    int32_t max_literals;      // 0 = unlimited (or max_literals(N) from bias.pl)
    int32_t timeout_steps;     // 0 = unlimited; deterministic step budget
    int32_t verbosity;         // 0 = quiet
    int32_t flags;             // bit0 = joiner (-j), bit1 = all_opt (--all-opt)
} IpSettings;

typedef struct {
    int32_t status;            // IP_OK, IP_ERR_UNSAT, etc.
    int32_t tp;                // true positives
    int32_t fn;                // false negatives
    int32_t tn;                // true negatives
    int32_t fp;                // false positives
    int32_t prog_size;         // total literals in learned hypothesis
    int32_t num_rules;         // number of rules in learned hypothesis
    int32_t total_programs;    // total candidate programs tested
    uint64_t out_len;          // bytes written to out_buf
    uint64_t arena_peak;       // peak arena bytes used
} IpResult;

int32_t ip_solve(
    const uint8_t *exs_ptr,  uint64_t exs_len,
    const uint8_t *bk_ptr,   uint64_t bk_len,
    const uint8_t *bias_ptr, uint64_t bias_len,
    const IpSettings *settings,
    uint8_t *arena_ptr,      uint64_t arena_cap,
    uint8_t *out_ptr,        uint64_t out_cap,
    IpResult *result
);
```
