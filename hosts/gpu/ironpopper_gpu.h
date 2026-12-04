#ifndef IRONPOPPER_GPU_H
#define IRONPOPPER_GPU_H

#include <stdint.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * MLIR 1D MemRef descriptor matching `llvm.emit_c_interface` ABI.
 * Used when invoking MLIR-lowered kernels directly (CPU reference or unified-memory GPU).
 */
typedef struct {
    int64_t *allocated;
    int64_t *aligned;
    int64_t  offset;
    int64_t  size;
    int64_t  stride;
} IpMemRef1D_i64;

typedef struct {
    int32_t *allocated;
    int32_t *aligned;
    int64_t  offset;
    int64_t  size;
    int64_t  stride;
} IpMemRef1D_i32;

static inline IpMemRef1D_i64 ip_memref_i64(int64_t *ptr, int64_t len) {
    IpMemRef1D_i64 m = { ptr, ptr, 0, len, 1 };
    return m;
}

static inline IpMemRef1D_i32 ip_memref_i32(int32_t *ptr, int64_t len) {
    IpMemRef1D_i32 m = { ptr, ptr, 0, len, 1 };
    return m;
}

/* MLIR-compiled CPU reference entry points (generated from src/gpu/kernels.mlir). */
void _mlir_ciface_ip_gpu_bitset_score_batch_cpu(
    IpMemRef1D_i64 *rule_pos,
    IpMemRef1D_i64 *rule_neg,
    IpMemRef1D_i64 *uncovered_pos,
    IpMemRef1D_i32 *rule_sizes,
    IpMemRef1D_i32 *out_new_tp,
    IpMemRef1D_i32 *out_fp,
    IpMemRef1D_i32 *out_gain,
    int64_t num_rules,
    int64_t pos_words,
    int64_t neg_words,
    int64_t tid
);

void _mlir_ciface_ip_gpu_nogood_filter_batch_cpu(
    IpMemRef1D_i64 *cand_pmask,
    IpMemRef1D_i64 *cand_hvsig,
    IpMemRef1D_i32 *cand_nb,
    IpMemRef1D_i64 *ng_pmask,
    IpMemRef1D_i64 *ng_hvsig,
    IpMemRef1D_i32 *ng_nb,
    IpMemRef1D_i32 *out_hit,
    int64_t num_cands,
    int64_t num_nogoods,
    int64_t tid
);

void _mlir_ciface_ip_gpu_batch_eval_facts_cpu(
    IpMemRef1D_i32 *ex_args,
    IpMemRef1D_i32 *facts,
    IpMemRef1D_i32 *buckets,
    IpMemRef1D_i32 *next_chain,
    IpMemRef1D_i32 *out_matched,
    int64_t num_exs,
    int64_t arity,
    int64_t bucket_mask,
    int64_t tid
);

#ifdef __cplusplus
}
#endif

#endif /* IRONPOPPER_GPU_H */
