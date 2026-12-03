#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ironpopper.h"

int main(void) {
    assert(ip_version() == 0x0100);

    uint8_t buf[256];
    memset(buf, 0xAA, sizeof(buf));

    IpArena arena;
    assert(ip_arena_init(NULL, buf, sizeof(buf)) == IP_ERR_INVALID_ARG);
    assert(ip_arena_init(&arena, NULL, sizeof(buf)) == IP_ERR_INVALID_ARG);
    assert(ip_arena_init(&arena, buf, sizeof(buf)) == IP_OK);
    assert(ip_arena_used(&arena) == 0);
    assert(ip_arena_remaining(&arena) == 256);

    /* Unaligned + aligned allocations */
    uint8_t *p1 = ip_arena_alloc(&arena, 3, 1);
    assert(p1 == buf);
    assert(ip_arena_used(&arena) == 3);

    uint64_t *p2 = ip_arena_calloc(&arena, 16, 8);
    assert(p2 != NULL);
    assert(((uintptr_t)p2 - (uintptr_t)buf) == 8);
    assert(p2[0] == 0 && p2[1] == 0);
    assert(ip_arena_used(&arena) == 24);

    /* Save / restore */
    uint64_t mark = ip_arena_save(&arena);
    void *p3 = ip_arena_alloc(&arena, 100, 16);
    assert(p3 != NULL);
    assert(ip_arena_used(&arena) == 132);
    ip_arena_restore(&arena, mark);
    assert(ip_arena_used(&arena) == 24);

    /* OOM & overflow checks */
    assert(ip_arena_alloc(&arena, 1000, 8) == NULL);
    assert(ip_arena_alloc(&arena, UINT64_MAX, 8) == NULL);
    assert(ip_arena_alloc(&arena, 16, 3) == NULL); /* non-power-of-two */

    printf("test_arena: PASS\n");
    return 0;
}
