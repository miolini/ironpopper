#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

static void test_bitset(IpArena *arena) {
    int32_t nbits = 130;
    int32_t nw = ip_bitset_words(nbits);
    assert(nw == 3);

    uint64_t *a = ip_bitset_alloc(arena, nbits);
    uint64_t *b = ip_bitset_alloc(arena, nbits);
    uint64_t *c = ip_bitset_alloc(arena, nbits);
    assert(a && b && c);
    assert(ip_bitset_is_empty(a, nw));

    ip_bitset_set(a, 0);
    ip_bitset_set(a, 63);
    ip_bitset_set(a, 64);
    ip_bitset_set(a, 129);
    assert(ip_bitset_popcount(a, nw) == 4);
    assert(ip_bitset_get(a, 64));
    assert(!ip_bitset_get(a, 65));

    /* Iteration via next_set */
    int32_t bits[4];
    int n = 0;
    for (int32_t bit = ip_bitset_next_set(a, nw, 0); bit >= 0; bit = ip_bitset_next_set(a, nw, bit + 1)) {
        bits[n++] = bit;
    }
    assert(n == 4 && bits[0] == 0 && bits[1] == 63 && bits[2] == 64 && bits[3] == 129);

    ip_bitset_fill(b, nbits);
    assert(ip_bitset_popcount(b, nw) == 130);
    assert(ip_bitset_is_subset(a, b, nw));
    assert(!ip_bitset_is_subset(b, a, nw));
    assert(ip_bitset_popcount_and(a, b, nw) == 4);
    assert(ip_bitset_popcount_andnot(b, a, nw) == 126);

    ip_bitset_andnot(c, b, a, nw);
    assert(ip_bitset_popcount(c, nw) == 126);
    assert(!ip_bitset_intersects(a, c, nw));

    ip_bitset_or(c, c, a, nw);
    assert(ip_bitset_equals(c, b, nw));
    assert(ip_bitset_hash(c, nw) == ip_bitset_hash(b, nw));
}

static void test_interner(IpArena *arena) {
    IpInterner interner;
    assert(ip_interner_init(&interner, arena, 16) == IP_OK);

    /* Trigger multiple table growths */
    char buf[32];
    for (int i = 0; i < 100; i++) {
        int len = snprintf(buf, sizeof(buf), "pred_%d", i);
        int32_t id = ip_interner_intern(&interner, (const uint8_t *)buf, (uint64_t)len);
        assert(id == i);
    }
    assert(ip_interner_count(&interner) == 100);

    for (int i = 0; i < 100; i++) {
        int len = snprintf(buf, sizeof(buf), "pred_%d", i);
        int32_t id = ip_interner_lookup(&interner, (const uint8_t *)buf, (uint64_t)len);
        assert(id == i);
        assert(ip_interner_intern(&interner, (const uint8_t *)buf, (uint64_t)len) == i);
        assert(ip_interner_str_len(&interner, i) == (uint64_t)len);
        assert(memcmp(ip_interner_str_ptr(&interner, i), buf, (size_t)len) == 0);
    }
    assert(ip_interner_lookup(&interner, (const uint8_t *)"missing", 7) == -1);
}

int main(void) {
    static uint8_t mem[1024 * 1024];
    IpArena arena;
    assert(ip_arena_init(&arena, mem, sizeof(mem)) == IP_OK);

    test_bitset(&arena);
    test_interner(&arena);

    printf("test_core: PASS (arena used: %llu bytes)\n", (unsigned long long)ip_arena_used(&arena));
    return 0;
}
