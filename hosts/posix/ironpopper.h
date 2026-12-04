#ifndef IRONPOPPER_H
#define IRONPOPPER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define IP_OK              0
#define IP_ERR_OOM         1
#define IP_ERR_SYNTAX      2
#define IP_ERR_INVALID_ARG 3
#define IP_ERR_LIMIT       4
#define IP_ERR_UNSAT       5

typedef struct {
    void    *base;
    uint64_t cap;
    uint64_t offset;
} IpArena;

int32_t  ip_version(void);
int32_t  ip_arena_init(IpArena *arena, void *base, uint64_t cap);
void    *ip_arena_alloc(IpArena *arena, uint64_t size, uint64_t align);
void    *ip_arena_calloc(IpArena *arena, uint64_t size, uint64_t align);
uint64_t ip_arena_save(IpArena *arena);
void     ip_arena_restore(IpArena *arena, uint64_t mark);
uint64_t ip_arena_used(IpArena *arena);
uint64_t ip_arena_remaining(IpArena *arena);

/* Bitset API (src/core/bitset.ll) */
int32_t  ip_bitset_words(int32_t num_bits);
uint64_t *ip_bitset_alloc(IpArena *arena, int32_t num_bits);
void     ip_bitset_clear(uint64_t *bs, int32_t nwords);
void     ip_bitset_fill(uint64_t *bs, int32_t num_bits);
void     ip_bitset_copy(uint64_t *dst, const uint64_t *src, int32_t nwords);
void     ip_bitset_set(uint64_t *bs, int32_t bit);
void     ip_bitset_reset(uint64_t *bs, int32_t bit);
bool     ip_bitset_get(const uint64_t *bs, int32_t bit);
void     ip_bitset_or(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
void     ip_bitset_and(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
void     ip_bitset_andnot(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_popcount(const uint64_t *bs, int32_t nwords);
int32_t  ip_bitset_popcount_and(const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_popcount_andnot(const uint64_t *a, const uint64_t *b, int32_t nwords);
bool     ip_bitset_is_empty(const uint64_t *bs, int32_t nwords);
bool     ip_bitset_equals(const uint64_t *a, const uint64_t *b, int32_t nwords);
bool     ip_bitset_is_subset(const uint64_t *sub, const uint64_t *sup, int32_t nwords);
bool     ip_bitset_intersects(const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_next_set(const uint64_t *bs, int32_t nwords, int32_t from_bit);
uint64_t ip_bitset_hash(const uint64_t *bs, int32_t nwords);

/* Hash & Interner API (src/core/hash.ll) */
typedef struct {
    const uint8_t *data;
    uint64_t       len;
} IpSlice;

typedef struct {
    IpArena *arena;
    int32_t *buckets;
    int32_t  bucket_cap;
    int32_t  count;
    IpSlice *slices;
    int32_t  slices_cap;
    int32_t  pad;
} IpInterner;

uint64_t       ip_hash_bytes(const uint8_t *data, uint64_t len);
uint64_t       ip_hash_u64(uint64_t x);
bool           ip_bytes_eq(const uint8_t *a, uint64_t alen, const uint8_t *b, uint64_t blen);
int32_t        ip_interner_init(IpInterner *interner, IpArena *arena, int32_t init_cap);
int32_t        ip_interner_lookup(const IpInterner *interner, const uint8_t *bytes, uint64_t len);
int32_t        ip_interner_intern(IpInterner *interner, const uint8_t *bytes, uint64_t len);
const uint8_t *ip_interner_str_ptr(const IpInterner *interner, int32_t id);
uint64_t       ip_interner_str_len(const IpInterner *interner, int32_t id);
int32_t        ip_interner_count(const IpInterner *interner);

/* Knowledge Base & Parser API (src/kb/kb.ll, src/parser/parser.ll) */
typedef struct {
    int32_t  pred_id;
    int32_t  arity;
    int32_t  is_head;
    int32_t  is_body;
    int32_t  has_types;
    int32_t  has_dirs;
    int32_t  arg_types[8];
    int32_t  arg_dirs[8];
    int32_t  fact_count;
    int32_t  fact_cap;
    int32_t *facts;
    int32_t *full_buckets;
    int32_t *full_next;
    int32_t  full_bcap;
    int32_t  arg0_bcap;
    int32_t *arg0_buckets;
    int32_t *arg0_next;
    int32_t *arg1_buckets;
    int32_t *arg1_next;
    int32_t  arg1_bcap;
    int32_t  only_once;
} IpPredInfo;

typedef struct {
    IpArena    *arena;
    IpInterner  sym_interner;
    IpInterner  pred_interner;
    IpInterner  type_interner;
    IpPredInfo *preds;
    int32_t     num_preds;
    int32_t     preds_cap;
    int32_t     head_pred_id;
    int32_t     head_arity;
    int32_t    *pos_args;
    int32_t     num_pos;
    int32_t     pos_cap;
    int32_t    *neg_args;
    int32_t     num_neg;
    int32_t     neg_cap;
    int32_t     max_vars;
    int32_t     max_body;
    int32_t     max_clauses;
    int32_t     enable_recursion;
    int32_t     enable_pi;
    int32_t     unique_type_mask;
    void       *bk_rules;
    int32_t     num_bk_rules;
    int32_t     bk_rules_cap;
} IpKB;

int32_t     ip_kb_init(IpKB *kb, IpArena *arena);
int32_t     ip_kb_get_or_add_pred(IpKB *kb, const uint8_t *name, uint64_t len, int32_t arity);
IpPredInfo *ip_kb_pred_info(IpKB *kb, int32_t pred_id);
int32_t     ip_kb_add_fact(IpKB *kb, int32_t pred_id, const int32_t *args);
int32_t     ip_kb_add_example(IpKB *kb, bool is_pos, int32_t pred_id, const int32_t *args);
int32_t     ip_kb_build_indices(IpKB *kb);
bool        ip_kb_has_fact(IpKB *kb, int32_t pred_id, const int32_t *args);
int32_t     ip_kb_arg0_bucket(IpKB *kb, int32_t pred_id, int32_t arg0_sym);
int32_t     ip_kb_arg1_bucket(IpKB *kb, int32_t pred_id, int32_t arg1_sym);

int32_t     ip_parse_bias(IpKB *kb, const uint8_t *buf, uint64_t len);
int32_t     ip_parse_bk(IpKB *kb, const uint8_t *buf, uint64_t len);
int32_t     ip_parse_exs(IpKB *kb, const uint8_t *buf, uint64_t len);

/* Logic Evaluator / Tester API (src/tester/tester.ll) */
typedef struct {
    int32_t pred_id;
    int32_t arity;
    int32_t vars[8];
} IpLiteral;

typedef struct {
    IpLiteral head;
    int32_t   num_body;
    int32_t   num_vars;
    IpLiteral body[12];
} IpClause;

typedef struct {
    IpClause *clauses;
    int32_t   num_rules;
    int32_t   total_size;
} IpProgram;

typedef struct {
    int32_t   tp;
    int32_t   fn;
    int32_t   tn;
    int32_t   fp;
    int32_t   inconsistent;
    int32_t   mdl;
    uint64_t *pos_covered;
    uint64_t *neg_covered;
} IpTestResult;

bool ip_tester_entails(IpKB *kb, const IpProgram *prog, int32_t pred_id, int32_t arity, const int32_t *args);
void ip_tester_test_prog(IpKB *kb, const IpProgram *prog, IpTestResult *out_res, bool stop_on_neg);

/* BK Constraints API (src/bkcons/bkcons.ll) */
typedef struct {
    int32_t  num_preds;
    int32_t  pad;
    int32_t *pred_flags;
    uint8_t *disjoint_unary;
} IpBkCons;

int32_t ip_bkcons_infer(IpKB *kb, IpBkCons *bkcons);
int32_t ip_bkcons_flags(const IpBkCons *bkcons, int32_t pred_id);
bool    ip_bkcons_unary_disjoint(const IpBkCons *bkcons, int32_t p1, int32_t p2);

/* Pruning / Subsumption API (src/prune/prune.ll) */
typedef struct {
    uint64_t  pred_mask;
    int32_t   head_arity;
    int32_t   num_body;
    IpLiteral body[12];
} IpNogood;

typedef struct {
    IpArena  *arena;
    IpNogood *nogoods;
    int32_t   count;
    int32_t   cap;
} IpPruneStore;

uint64_t ip_clause_pred_mask(const IpClause *clause);
bool     ip_prune_subsumes(const IpLiteral *pat_body, int32_t pat_nb, int32_t head_arity, const IpClause *cand_clause);
int32_t  ip_prune_init(IpPruneStore *store, IpArena *arena, int32_t init_cap);
int32_t  ip_prune_add_nogood(IpPruneStore *store, const IpClause *clause);
bool     ip_prune_is_pruned(const IpPruneStore *store, const IpClause *cand_clause, uint64_t cand_mask);

/* Hypothesis Generator API (src/gen/gen.ll) */
typedef struct {
    IpLiteral *pool;
    int32_t    pool_size;
    int32_t    head_pred_id;
    int32_t    head_arity;
    int32_t    max_vars;
    int32_t    max_body;
    int32_t    allow_rec;
    int32_t    target_len;
    int32_t    depth;
    int32_t    initialized;
    int32_t    next_idx[12];
    int32_t    max_var[13];
    int32_t    used_vars[13];
    uint64_t   pred_mask[13];
    int32_t    var_types[13][16];
    IpClause   cur_clause;
} IpGenState;

int32_t ip_gen_init(IpGenState *gen, IpKB *kb, const IpBkCons *bkcons,
                    int32_t head_pid, int32_t head_ar,
                    int32_t max_vars, int32_t max_body, int32_t allow_rec);
bool    ip_gen_next_clause(IpGenState *gen, IpKB *kb, const IpBkCons *bkcons,
                           const IpPruneStore *prune, IpClause *out_clause);

/* Top-Level Solver API (src/loop/loop.ll) */
typedef struct {
    int32_t max_vars;
    int32_t max_body;
    int32_t max_rules;
    int32_t noisy;
    int32_t enable_recursion;
    int32_t enable_pi;
    int32_t max_literals;
    int32_t timeout_steps;
    int32_t verbosity;
    int32_t flags;
} IpSettings;

typedef struct {
    int32_t  status;
    int32_t  tp;
    int32_t  fn;
    int32_t  tn;
    int32_t  fp;
    int32_t  prog_size;
    int32_t  num_rules;
    int32_t  total_programs;
    uint64_t out_len;
    uint64_t arena_peak;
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

#endif /* IRONPOPPER_H */
