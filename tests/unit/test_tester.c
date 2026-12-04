#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

static void test_grandparent_and_pi(void) {
    static uint8_t mem[2 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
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
        "pos(grandparent(steve,spongebob)).\n"
        "pos(grandparent(linda,amelia)).\n"
        "neg(grandparent(amy,amelia)).\n"
        "neg(grandparent(ann,amy)).\n";

    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    int32_t gp = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"grandparent", 11);
    int32_t mo = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"mother", 6);
    int32_t fa = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"father", 6);
    int32_t inv1 = ip_kb_get_or_add_pred(&kb, (const uint8_t *)"inv1", 4, 2);

    /* Test PI program:
     *   grandparent(V0, V1) :- inv1(V0, V2), inv1(V2, V1).
     *   inv1(V0, V1) :- mother(V0, V1).
     *   inv1(V0, V1) :- father(V0, V1).
     */
    IpClause clauses[3];
    memset(clauses, 0, sizeof(clauses));
    clauses[0].head = (IpLiteral){ .pred_id = gp, .arity = 2, .vars = {0, 1} };
    clauses[0].num_body = 2; clauses[0].num_vars = 3;
    clauses[0].body[0] = (IpLiteral){ .pred_id = inv1, .arity = 2, .vars = {0, 2} };
    clauses[0].body[1] = (IpLiteral){ .pred_id = inv1, .arity = 2, .vars = {2, 1} };

    clauses[1].head = (IpLiteral){ .pred_id = inv1, .arity = 2, .vars = {0, 1} };
    clauses[1].num_body = 1; clauses[1].num_vars = 2;
    clauses[1].body[0] = (IpLiteral){ .pred_id = mo, .arity = 2, .vars = {0, 1} };

    clauses[2].head = (IpLiteral){ .pred_id = inv1, .arity = 2, .vars = {0, 1} };
    clauses[2].num_body = 1; clauses[2].num_vars = 2;
    clauses[2].body[0] = (IpLiteral){ .pred_id = fa, .arity = 2, .vars = {0, 1} };

    IpProgram prog = { .clauses = clauses, .num_rules = 3, .total_size = 7 };
    IpTestResult res = {0};
    res.pos_covered = ip_bitset_alloc(&arena, kb.num_pos);
    res.neg_covered = ip_bitset_alloc(&arena, kb.num_neg);

    ip_tester_test_prog(&kb, &prog, &res, false);
    assert(res.tp == 5 && res.fn == 0 && res.tn == 2 && res.fp == 0 && res.inconsistent == 0);
}

static void test_recursive_ancestor(void) {
    static uint8_t mem[2 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "enable_recursion.\n"
        "head_pred(ancestor,2).\n"
        "body_pred(parent,2).\n";
    const char *bk =
        "parent(a,b).\n"
        "parent(b,c).\n"
        "parent(c,d).\n"
        "parent(d,e).\n";
    const char *exs =
        "pos(ancestor(a,b)).\n"
        "pos(ancestor(a,e)).\n"
        "pos(ancestor(b,d)).\n"
        "neg(ancestor(e,a)).\n"
        "neg(ancestor(c,b)).\n";

    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    int32_t anc = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"ancestor", 8);
    int32_t par = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"parent", 6);

    /* ancestor(A,B) :- parent(A,B).
     * ancestor(A,B) :- parent(A,C), ancestor(C,B). */
    IpClause clauses[2];
    memset(clauses, 0, sizeof(clauses));
    clauses[0].head = (IpLiteral){ .pred_id = anc, .arity = 2, .vars = {0, 1} };
    clauses[0].num_body = 1; clauses[0].num_vars = 2;
    clauses[0].body[0] = (IpLiteral){ .pred_id = par, .arity = 2, .vars = {0, 1} };

    clauses[1].head = (IpLiteral){ .pred_id = anc, .arity = 2, .vars = {0, 1} };
    clauses[1].num_body = 2; clauses[1].num_vars = 3;
    clauses[1].body[0] = (IpLiteral){ .pred_id = par, .arity = 2, .vars = {0, 2} };
    clauses[1].body[1] = (IpLiteral){ .pred_id = anc, .arity = 2, .vars = {2, 1} };

    IpProgram prog = { .clauses = clauses, .num_rules = 2, .total_size = 5 };
    IpTestResult res = {0};
    ip_tester_test_prog(&kb, &prog, &res, false);
    assert(res.tp == 3 && res.fn == 0 && res.tn == 2 && res.fp == 0 && res.inconsistent == 0);
}

int main(void) {
    test_grandparent_and_pi();
    test_recursive_ancestor();
    printf("test_tester: PASS (PI + recursive ancestor verified)\n");
    return 0;
}
