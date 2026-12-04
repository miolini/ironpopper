#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

static void test_bk_horn_rules(void) {
    static uint8_t arena[8 * 1024 * 1024];
    uint8_t out[4096];

    const char *bias =
        "max_vars(3).\n"
        "max_body(2).\n"
        "head_pred(grandparent,2).\n"
        "body_pred(parent,2).\n";
    /* Derived BK Horn rules in bk.pl! */
    const char *bk =
        "mother(ann,amy).\n"
        "mother(amy,amelia).\n"
        "father(steve,amy).\n"
        "father(andy,spongebob).\n"
        "mother(ann,andy).\n"
        "parent(A,B) :- mother(A,B).\n"
        "parent(A,B) :- father(A,B).\n";
    const char *exs =
        "pos(grandparent(ann,amelia)).\n"
        "pos(grandparent(steve,amelia)).\n"
        "pos(grandparent(ann,spongebob)).\n"
        "neg(grandparent(amy,amelia)).\n"
        "neg(grandparent(ann,amy)).\n";

    IpSettings set = {0};
    IpResult res = {0};
    int32_t rc = ip_solve(
        (const uint8_t *)exs, strlen(exs),
        (const uint8_t *)bk, strlen(bk),
        (const uint8_t *)bias, strlen(bias),
        &set, arena, sizeof(arena), out, sizeof(out), &res);

    assert(rc == IP_OK);
    assert(res.tp == 3 && res.fn == 0 && res.tn == 2 && res.fp == 0 && res.prog_size == 3);
    printf("--- Learned with BK Horn rules (size=%d) ---\n%s", res.prog_size, (char *)out);
}

static void test_arity3_builtins(void) {
    static uint8_t arena[8 * 1024 * 1024];
    uint8_t out[4096];

    /* Learn f(A, B, C) :- add(A, B, D), succ(D, C). */
    const char *bias =
        "max_vars(4).\n"
        "max_body(2).\n"
        "head_pred(f,3).\n"
        "body_pred(add,3).\n"
        "body_pred(succ,2).\n"
        "direction(f,(in,in,out)).\n"
        "direction(add,(in,in,out)).\n"
        "direction(succ,(in,out)).\n";
    const char *bk = "";
    const char *exs =
        "pos(f(1,2,4)).\n"
        "pos(f(3,5,9)).\n"
        "pos(f(10,20,31)).\n"
        "neg(f(1,2,3)).\n"
        "neg(f(3,5,8)).\n";

    IpSettings set = {0};
    IpResult res = {0};
    int32_t rc = ip_solve(
        (const uint8_t *)exs, strlen(exs),
        (const uint8_t *)bk, strlen(bk),
        (const uint8_t *)bias, strlen(bias),
        &set, arena, sizeof(arena), out, sizeof(out), &res);

    assert(rc == IP_OK);
    assert(res.tp == 3 && res.fn == 0 && res.tn == 2 && res.fp == 0 && res.prog_size == 3);
    printf("--- Learned with add/3 + succ/2 (size=%d) ---\n%s", res.prog_size, (char *)out);
}

static void test_prepend_and_append(void) {
    static uint8_t mem[4 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "head_pred(f,3).\n"
        "body_pred(prepend,3).\n"
        "body_pred(my_append,3).\n"
        "body_pred(append_,3).\n";
    const char *exs =
        "pos(f(1,[2,3],[1,2,3])).\n"
        "pos(f(9,[],[9])).\n"
        "neg(f(1,[2,3],[2,3,1])).\n";
    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    int32_t fp = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"f", 1);
    int32_t pp = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"prepend", 7);
    IpClause cl;
    memset(&cl, 0, sizeof(cl));
    cl.head = (IpLiteral){ .pred_id = fp, .arity = 3, .vars = {0, 1, 2} };
    cl.num_body = 1; cl.num_vars = 3;
    cl.body[0] = (IpLiteral){ .pred_id = pp, .arity = 3, .vars = {0, 1, 2} };
    IpProgram prog = { .clauses = &cl, .num_rules = 1, .total_size = 2 };
    IpTestResult res = {0};
    ip_tester_test_prog(&kb, &prog, &res, false);
    assert(res.tp == 2 && res.fn == 0 && res.tn == 1 && res.fp == 0);
}

int main(void) {
    test_bk_horn_rules();
    test_arity3_builtins();
    test_prepend_and_append();
    printf("test_m12_builtins_rules: PASS\n");
    return 0;
}
