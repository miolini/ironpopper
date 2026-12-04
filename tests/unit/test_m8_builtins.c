#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

static void test_synthesis_alleven(void) {
    static uint8_t mem[4 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "enable_recursion.\n"
        "head_pred(f,1).\n"
        "body_pred(tail,2).\n"
        "body_pred(head,2).\n"
        "body_pred(empty,1).\n"
        "body_pred(even,1).\n";
    const char *bk = "empty([]).\n";
    const char *exs =
        "pos(f([34, 62, 10])).\n"
        "pos(f([62, 10])).\n"
        "pos(f([])).\n"
        "neg(f([34, 61, 10])).\n"
        "neg(f([7])).\n";

    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_parse_exs(&kb, (const uint8_t *)exs, strlen(exs)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    int32_t f_p = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"f", 1);
    int32_t tail_p = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"tail", 4);
    int32_t head_p = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"head", 4);
    int32_t empty_p = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"empty", 5);
    int32_t even_p = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"even", 4);

    /* f(V0) :- empty(V0).
     * f(V0) :- tail(V0, V2), head(V0, V1), even(V1), f(V2). */
    IpClause cl[2];
    memset(cl, 0, sizeof(cl));
    cl[0].head = (IpLiteral){ .pred_id = f_p, .arity = 1, .vars = {0} };
    cl[0].num_body = 1; cl[0].num_vars = 1;
    cl[0].body[0] = (IpLiteral){ .pred_id = empty_p, .arity = 1, .vars = {0} };

    cl[1].head = (IpLiteral){ .pred_id = f_p, .arity = 1, .vars = {0} };
    cl[1].num_body = 4; cl[1].num_vars = 3;
    cl[1].body[0] = (IpLiteral){ .pred_id = tail_p, .arity = 2, .vars = {0, 2} };
    cl[1].body[1] = (IpLiteral){ .pred_id = head_p, .arity = 2, .vars = {0, 1} };
    cl[1].body[2] = (IpLiteral){ .pred_id = even_p, .arity = 1, .vars = {1} };
    cl[1].body[3] = (IpLiteral){ .pred_id = f_p, .arity = 1, .vars = {2} };

    IpProgram prog = { .clauses = cl, .num_rules = 2, .total_size = 7 };
    IpTestResult res = {0};
    ip_tester_test_prog(&kb, &prog, &res, false);
    assert(res.tp == 3 && res.fn == 0 && res.tn == 2 && res.fp == 0);
}

static void test_robots_linear(void) {
    static uint8_t arena[8 * 1024 * 1024];
    uint8_t out[4096];

    const char *bias =
        "max_vars(4).\n"
        "max_body(3).\n"
        "head_pred(f,2).\n"
        "body_pred(up,2).\n"
        "body_pred(down,2).\n"
        "body_pred(left,2).\n"
        "body_pred(right,2).\n"
        "direction(f,(in,out)).\n"
        "direction(up,(in,out)).\n"
        "direction(down,(in,out)).\n"
        "direction(left,(in,out)).\n"
        "direction(right,(in,out)).\n";
    const char *bk = "size(10).\n";
    const char *exs =
        "pos(f(w(0,0),w(2,1))).\n"
        "pos(f(w(1,2),w(3,3))).\n"
        "neg(f(w(0,0),w(1,0))).\n"
        "neg(f(w(0,0),w(2,0))).\n";

    IpSettings set = {0};
    IpResult res = {0};
    int32_t rc = ip_solve(
        (const uint8_t *)exs, strlen(exs),
        (const uint8_t *)bk, strlen(bk),
        (const uint8_t *)bias, strlen(bias),
        &set, arena, sizeof(arena), out, sizeof(out), &res);

    assert(rc == IP_OK);
    assert(res.tp == 2 && res.fn == 0 && res.tn == 2 && res.fp == 0);
    printf("--- Learned robots (size=%d, progs=%d) ---\n%s", res.prog_size, res.total_programs, (char *)out);
}

int main(void) {
    test_synthesis_alleven();
    test_robots_linear();
    printf("test_m8_builtins: PASS\n");
    return 0;
}
