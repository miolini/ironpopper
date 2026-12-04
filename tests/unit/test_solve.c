#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

static void test_solve_grandparent_pi(void) {
    static uint8_t arena[8 * 1024 * 1024];
    uint8_t out[4096];

    const char *bias =
        "max_vars(4).\n"
        "max_body(3).\n"
        "max_clauses(3).\n"
        "enable_pi.\n"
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
        "neg(grandparent(amy,amelia)).\n";

    IpSettings set = {0};
    IpResult res = {0};
    int32_t rc = ip_solve(
        (const uint8_t *)exs, strlen(exs),
        (const uint8_t *)bk, strlen(bk),
        (const uint8_t *)bias, strlen(bias),
        &set, arena, sizeof(arena), out, sizeof(out), &res);

    assert(rc == IP_OK);
    assert(res.tp == 5 && res.fn == 0 && res.tn == 1 && res.fp == 0);
    assert(res.prog_size == 7 && res.num_rules == 3);
    printf("--- Learned grandparent (PI, size=%d, progs=%d, arena=%llu B) ---\n%s",
           res.prog_size, res.total_programs, (unsigned long long)res.arena_peak, (char *)out);
}

static void test_solve_ancestor_rec(void) {
    static uint8_t arena[8 * 1024 * 1024];
    uint8_t out[4096];

    const char *bias =
        "max_vars(3).\n"
        "max_body(2).\n"
        "max_clauses(4).\n"
        "enable_recursion.\n"
        "head_pred(ancestor,2).\n"
        "body_pred(father,2).\n"
        "body_pred(mother,2).\n";
    const char *bk =
        "mother(queen_victoria,edward_seventh).\n"
        "mother(queen_mother,elizabeth_second).\n"
        "mother(elizabeth_second,prince_charles).\n"
        "mother(princess_diana,prince_william).\n"
        "mother(princess_diana,prince_harry).\n"
        "father(edward_seventh,george_fifth).\n"
        "father(george_fifth,george_sixth).\n"
        "father(george_sixth,elizabeth_second).\n"
        "father(prince_philip,prince_charles).\n"
        "father(prince_charles,prince_william).\n"
        "father(prince_charles,prince_harry).\n";
    const char *exs =
        "pos(ancestor(elizabeth_second,prince_charles)).\n"
        "pos(ancestor(george_sixth,prince_harry)).\n"
        "pos(ancestor(queen_mother,prince_william)).\n"
        "pos(ancestor(queen_victoria,prince_harry)).\n"
        "neg(ancestor(prince_harry,queen_victoria)).\n"
        "neg(ancestor(prince_william,prince_charles)).\n";

    IpSettings set = {0};
    IpResult res = {0};
    int32_t rc = ip_solve(
        (const uint8_t *)exs, strlen(exs),
        (const uint8_t *)bk, strlen(bk),
        (const uint8_t *)bias, strlen(bias),
        &set, arena, sizeof(arena), out, sizeof(out), &res);

    printf("--- Learned ancestor (rc=%d, tp=%d, fn=%d, tn=%d, fp=%d, size=%d, progs=%d, arena=%llu B) ---\n%s",
           rc, res.tp, res.fn, res.tn, res.fp, res.prog_size, res.total_programs,
           (unsigned long long)res.arena_peak, (char *)out);
    assert(rc == IP_OK);
    assert(res.tp == 4 && res.fn == 0 && res.tn == 2 && res.fp == 0);
}

int main(void) {
    test_solve_grandparent_pi();
    test_solve_ancestor_rec();
    printf("test_solve: PASS\n");
    return 0;
}
