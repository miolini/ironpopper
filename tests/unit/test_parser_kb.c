#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

int main(void) {
    static uint8_t mem[2 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);

    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "%% Grandparent bias\n"
        "max_vars(4).\n"
        "max_body(3).\n"
        "max_clauses(3).\n"
        "head_pred(grandparent,2).\n"
        "body_pred(mother,2).\n"
        "body_pred(father,2).\n"
        "type(grandparent,(person,person)).\n"
        "type(mother,(person,person)).\n"
        "direction(mother,(in,out)).\n";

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

    assert(kb.max_vars == 4);
    assert(kb.max_body == 3);
    assert(kb.max_clauses == 3);
    assert(kb.head_arity == 2);
    assert(kb.num_pos == 3);
    assert(kb.num_neg == 1);

    int32_t mother_id = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"mother", 6);
    assert(mother_id >= 0);
    IpPredInfo *mp = ip_kb_pred_info(&kb, mother_id);
    assert(mp->arity == 2 && mp->is_body == 1 && mp->fact_count == 4);
    assert(mp->has_types == 1 && mp->has_dirs == 1);
    assert(mp->arg_dirs[0] == 1 && mp->arg_dirs[1] == 2);

    int32_t ann = ip_interner_lookup(&kb.sym_interner, (const uint8_t *)"ann", 3);
    int32_t amy = ip_interner_lookup(&kb.sym_interner, (const uint8_t *)"amy", 3);
    int32_t amelia = ip_interner_lookup(&kb.sym_interner, (const uint8_t *)"amelia", 6);
    assert(ann >= 0 && amy >= 0 && amelia >= 0);

    int32_t q1[2] = { ann, amy };
    int32_t q2[2] = { ann, amelia };
    assert(ip_kb_has_fact(&kb, mother_id, q1) == true);
    assert(ip_kb_has_fact(&kb, mother_id, q2) == false);

    /* Check arg0 index for mother(ann, ?) -> should find 2 facts (amy, andy) */
    int found = 0;
    for (int32_t fi = ip_kb_arg0_bucket(&kb, mother_id, ann); fi >= 0; fi = mp->arg0_next[fi]) {
        if (mp->facts[fi * 2 + 0] == ann) found++;
    }
    assert(found == 2);

    printf("test_parser_kb: PASS (preds=%d, syms=%d, arena=%llu bytes)\n",
           kb.num_preds, ip_interner_count(&kb.sym_interner),
           (unsigned long long)ip_arena_used(&arena));
    return 0;
}
