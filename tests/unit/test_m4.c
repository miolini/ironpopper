#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

int main(void) {
    static uint8_t mem[4 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "max_vars(3).\n"
        "max_body(2).\n"
        "head_pred(grandparent,2).\n"
        "body_pred(mother,2).\n"
        "body_pred(father,2).\n";
    const char *bk =
        "mother(ann,amy).\n"
        "mother(ann,andy).\n"
        "mother(amy,amelia).\n"
        "mother(linda,gavin).\n"
        "father(steve,amy).\n"
        "father(steve,andy).\n"
        "father(gavin,amelia).\n"
        "father(andy,spongebob).\n";
    const char *exs =
        "pos(grandparent(ann,amelia)).\n"
        "pos(grandparent(steve,amelia)).\n"
        "pos(grandparent(ann,spongebob)).\n"
        "neg(grandparent(amy,amelia)).\n";

    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    IpBkCons bkcons;
    assert(ip_bkcons_infer(&kb, &bkcons) == IP_OK);
    int32_t mo = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"mother", 6);
    int32_t fa = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"father", 6);
    /* mother & father are irreflexive (2) and asymmetric (4) */
    assert((ip_bkcons_flags(&bkcons, mo) & 6) == 6);
    assert((ip_bkcons_flags(&bkcons, fa) & 6) == 6);

    IpPruneStore prune;
    assert(ip_prune_init(&prune, &arena, 64) == IP_OK);

    IpGenState gen;
    assert(ip_gen_init(&gen, &kb, &bkcons, kb.head_pred_id, kb.head_arity, 3, 2, 0) == IP_OK);

    IpClause cl;
    int generated = 0;
    int consistent = 0;
    while (ip_gen_next_clause(&gen, &kb, &bkcons, &prune, &cl)) {
        generated++;
        IpProgram prog = { .clauses = &cl, .num_rules = 1, .total_size = 1 + cl.num_body };
        IpTestResult res = {0};
        ip_tester_test_prog(&kb, &prog, &res, true);
        if (res.tp == 0 || !res.inconsistent) {
            /* Learn specialization nogood! */
            assert(ip_prune_add_nogood(&prune, &cl) == IP_OK);
        }
        if (!res.inconsistent && res.tp > 0) {
            consistent++;
        }
    }

    /* Should find the 3 consistent grandparent rules: m-m, f-m, m-f (and f-f if covers) */
    assert(consistent >= 3);
    printf("test_m4: PASS (pool=%d, generated=%d, consistent=%d, nogoods=%d)\n",
           gen.pool_size, generated, consistent, prune.count);
    return 0;
}
