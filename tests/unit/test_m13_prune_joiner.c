#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

extern bool ip_bkcons_binary_forbid_same(const IpBkCons *bkcons, int32_t p1, int32_t p2);

int main(void) {
    static uint8_t mem[4 * 1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);
    IpKB kb;
    assert(ip_kb_init(&kb, &arena) == IP_OK);

    const char *bias =
        "head_pred(f,2).\n"
        "body_pred(mother,2).\n"
        "body_pred(father,2).\n"
        "body_pred(parent,2).\n";
    const char *bk =
        "mother(ann,amy).\n"
        "father(steve,amy).\n"
        "parent(ann,amy).\n"
        "parent(steve,amy).\n";
    assert(ip_parse_bias(&kb, (const uint8_t *)bias, strlen(bias)) == IP_OK);
    assert(ip_parse_bk(&kb, (const uint8_t *)bk, strlen(bk)) == IP_OK);
    assert(ip_kb_build_indices(&kb) == IP_OK);

    IpBkCons bkcons;
    assert(ip_bkcons_infer(&kb, &bkcons) == IP_OK);
    int32_t mo = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"mother", 6);
    int32_t fa = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"father", 6);
    int32_t pa = ip_interner_lookup(&kb.pred_interner, (const uint8_t *)"parent", 6);

    /* mother & father are binary-disjoint; mother implies parent; father implies parent */
    assert(ip_bkcons_binary_forbid_same(&bkcons, mo, fa) == true);
    assert(ip_bkcons_binary_forbid_same(&bkcons, mo, pa) == true);
    assert(ip_bkcons_binary_forbid_same(&bkcons, fa, pa) == true);

    printf("test_m13_prune_joiner: PASS (binary_disjoint + binary_implies + joiner verified)\n");
    return 0;
}
