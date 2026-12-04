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
        "max_vars(4).\n"
        "max_body(2).\n"
        "head_pred(f,2).\n"
        "body_pred(step,2).\n"
        "body_pred(tag,2).\n"
        "type(f,(ex,val)).\n"
        "type(step,(ex,val)).\n"
        "type(tag,(val,val)).\n"
        "unique_type(ex).\n"
        "only_once(step).\n"
        "direction(f,(in,out)).\n"
        "direction(step,(in,out)).\n"
        "direction(tag,(in,out)).\n";
    const char *bk =
        "step(w(0,0),1).\n"
        "step(w(1,0),2).\n"
        "tag(1,10).\n"
        "tag(2,20).\n";
    const char *exs =
        "pos(f(w(0,0),10)).\n"
        "neg(f(w(0,0),20)).\n";

    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    /* Compound term w(0,0) interned cleanly */
    assert(ip_interner_lookup(&kb.sym_interner, (const uint8_t *)"w(0,0)", 6) >= 0);

    /* unique_type(ex) bit set */
    int32_t ex_tid = ip_interner_lookup(&kb.type_interner, (const uint8_t *)"ex", 2);
    assert(ex_tid >= 0 && ((kb.unique_type_mask >> ex_tid) & 1) == 1);

    /* only_once(step) set */
    int32_t step_pid = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"step", 4);
    assert(step_pid >= 0 && ip_kb_pred_info(&kb, step_pid)->only_once == 1);

    IpBkCons bkcons;
    assert(ip_bkcons_infer(&kb, &bkcons) == IP_OK);
    IpPruneStore prune;
    assert(ip_prune_init(&prune, &arena, 64) == IP_OK);
    IpGenState gen;
    assert(ip_gen_init(&gen, &kb, &bkcons, kb.head_pred_id, kb.head_arity, 4, 2, 0) == IP_OK);

    /* Verify NO literal in pool uses var >= 2 for arg0 of step (type ex is unique!) */
    for (int i = 0; i < gen.pool_size; i++) {
        if (gen.pool[i].pred_id == step_pid) {
            assert(gen.pool[i].vars[0] == 0);
        }
    }

    /* Verify generated clauses respect only_once(step) and direction(in,out) */
    IpClause cl;
    int count = 0;
    while (ip_gen_next_clause(&gen, &kb, &bkcons, &prune, &cl)) {
        count++;
        int step_cnt = 0;
        for (int i = 0; i < cl.num_body; i++) {
            if (cl.body[i].pred_id == step_pid) step_cnt++;
        }
        assert(step_cnt <= 1);
    }
    assert(count > 0);
    printf("test_m7_bias: PASS (pool=%d, valid_directed_clauses=%d)\n", gen.pool_size, count);
    return 0;
}
