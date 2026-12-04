#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#include "ironpopper_gpu.h"

static uint64_t fnv1a_tuple(const int32_t *args, int arity) {
    uint64_t h = 0xcbf29ce484222325ULL;
    for (int i = 0; i < arity; i++) {
        h ^= (uint64_t)(uint32_t)args[i];
        h *= 0x100000001b3ULL;
    }
    return h;
}

static void test_bitset_score_kernel(void) {
    /* 4 rules, 2 pos words (128 pos examples), 1 neg word (64 neg examples) */
    int64_t rule_pos[8] = {
        (int64_t)0x000000000000000FULL, (int64_t)0x0000000000000003ULL, /* 6 bits total */
        (int64_t)0xFFFFFFFFFFFFFFFFULL, (int64_t)0x0000000000000000ULL, /* 64 bits in word 0 */
        (int64_t)0x0000000000000001ULL, (int64_t)0x8000000000000000ULL, /* 2 bits (low & MSB) */
        (int64_t)0x0000000000000000ULL, (int64_t)0x0000000000000000ULL  /* 0 bits */
    };
    int64_t rule_neg[4] = {
        (int64_t)0x0000000000000000ULL, /* 0 fp */
        (int64_t)0x0000000000000007ULL, /* 3 fp */
        (int64_t)0x8000000000000001ULL, /* 2 fp */
        (int64_t)0x0000000000000001ULL  /* 1 fp */
    };
    int64_t uncov[2] = {
        (int64_t)0x000000000000000BULL, /* bits 0,1,3 (3 bits) */
        (int64_t)0x8000000000000001ULL  /* bits 0,63 (2 bits) */
    };
    int32_t sizes[4] = { 2, 3, 2, 1 };
    int32_t out_tp[4] = {0}, out_fp[4] = {0}, out_gain[4] = {0};

    IpMemRef1D_i64 m_rp = ip_memref_i64(rule_pos, 8);
    IpMemRef1D_i64 m_rn = ip_memref_i64(rule_neg, 4);
    IpMemRef1D_i64 m_un = ip_memref_i64(uncov, 2);
    IpMemRef1D_i32 m_sz = ip_memref_i32(sizes, 4);
    IpMemRef1D_i32 m_tp = ip_memref_i32(out_tp, 4);
    IpMemRef1D_i32 m_fp = ip_memref_i32(out_fp, 4);
    IpMemRef1D_i32 m_gn = ip_memref_i32(out_gain, 4);

    for (int64_t tid = 0; tid < 4; tid++) {
        _mlir_ciface_ip_gpu_bitset_score_batch_cpu(
            &m_rp, &m_rn, &m_un, &m_sz, &m_tp, &m_fp, &m_gn, 4, 2, 1, tid);
    }

    /* Rule 0: (0xF & 0xB)=3 bits + (0x3 & 0x800..01)=1 bit => tp=4, fp=0, gain=4-0-2=2 */
    assert(out_tp[0] == 4 && out_fp[0] == 0 && out_gain[0] == 2);
    /* Rule 1: (0xFFF.. & 0xB)=3 bits + 0 => tp=3, fp=3, gain=3-3-3=-3 */
    assert(out_tp[1] == 3 && out_fp[1] == 3 && out_gain[1] == -3);
    /* Rule 2: (1 & 0xB)=1 + (MSB & MSB)=1 => tp=2, fp=2, gain=2-2-2=-2 */
    assert(out_tp[2] == 2 && out_fp[2] == 2 && out_gain[2] == -2);
    /* Rule 3: 0 => tp=0, fp=1, gain=0-1-1=-2 */
    assert(out_tp[3] == 0 && out_fp[3] == 1 && out_gain[3] == -2);
}

static void test_nogood_filter_kernel(void) {
    int64_t cand_pm[3] = { 0x07, 0x05, 0x0F };
    int64_t cand_hv[3] = { 0x30, 0x10, 0x30 };
    int32_t cand_nb[3] = { 3,    2,    1    };

    int64_t ng_pm[2] = { 0x03, 0x08 };
    int64_t ng_hv[2] = { 0x20, 0x10 };
    int32_t ng_nb[2] = { 2,    2    };
    int32_t out_hit[3] = {0};

    IpMemRef1D_i64 m_cpm = ip_memref_i64(cand_pm, 3);
    IpMemRef1D_i64 m_chv = ip_memref_i64(cand_hv, 3);
    IpMemRef1D_i32 m_cnb = ip_memref_i32(cand_nb, 3);
    IpMemRef1D_i64 m_npm = ip_memref_i64(ng_pm, 2);
    IpMemRef1D_i64 m_nhv = ip_memref_i64(ng_hv, 2);
    IpMemRef1D_i32 m_nnb = ip_memref_i32(ng_nb, 2);
    IpMemRef1D_i32 m_hit = ip_memref_i32(out_hit, 3);

    for (int64_t tid = 0; tid < 3; tid++) {
        _mlir_ciface_ip_gpu_nogood_filter_batch_cpu(
            &m_cpm, &m_chv, &m_cnb, &m_npm, &m_nhv, &m_nnb, &m_hit, 3, 2, tid);
    }

    assert(out_hit[0] == 1); /* matches ng 0 (nb 2<=3, pm 0x3<=0x7, hv 0x20<=0x30) */
    assert(out_hit[1] == 0); /* misses ng 0 (pm 0x3 not in 0x5) and ng 1 (pm 0x8 not in 0x5) */
    assert(out_hit[2] == 0); /* cand_nb=1 < ng_nb=2 */
}

static void test_batch_eval_facts_kernel(void) {
    /* Build a tiny chained hash table with 4 binary facts, 8 buckets (mask=7) */
    const int arity = 2;
    const int num_facts = 4;
    const int nbuckets = 8;
    int32_t facts[8] = { 10, 20,  10, 30,  20, 40,  99, 100 };
    int32_t buckets[8];
    int32_t next_chain[4];
    for (int i = 0; i < nbuckets; i++) buckets[i] = -1;
    for (int i = 0; i < num_facts; i++) {
        uint64_t h = fnv1a_tuple(&facts[i * arity], arity);
        int b = (int)(h & (nbuckets - 1));
        next_chain[i] = buckets[b];
        buckets[b] = i;
    }

    int32_t ex_args[10] = {
        10, 20,   /* match */
        10, 30,   /* match */
        10, 40,   /* miss */
        99, 100,  /* match */
        20, 10    /* miss (reversed) */
    };
    int32_t out_matched[5] = {0};

    IpMemRef1D_i32 m_ex = ip_memref_i32(ex_args, 10);
    IpMemRef1D_i32 m_fa = ip_memref_i32(facts, 8);
    IpMemRef1D_i32 m_bk = ip_memref_i32(buckets, 8);
    IpMemRef1D_i32 m_nx = ip_memref_i32(next_chain, 4);
    IpMemRef1D_i32 m_ou = ip_memref_i32(out_matched, 5);

    for (int64_t tid = 0; tid < 5; tid++) {
        _mlir_ciface_ip_gpu_batch_eval_facts_cpu(
            &m_ex, &m_fa, &m_bk, &m_nx, &m_ou, 5, arity, nbuckets - 1, tid);
    }

    assert(out_matched[0] == 1);
    assert(out_matched[1] == 1);
    assert(out_matched[2] == 0);
    assert(out_matched[3] == 1);
    assert(out_matched[4] == 0);
}

int main(void) {
    test_bitset_score_kernel();
    test_nogood_filter_kernel();
    test_batch_eval_facts_kernel();
    printf("test_gpu_mlir: PASS (all 3 MLIR GPU kernels verified: bitset_score, nogood_filter, batch_eval_facts)\n");
    return 0;
}
