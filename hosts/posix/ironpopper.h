#ifndef IRONPOPPER_H
#define IRONPOPPER_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define IP_OK              0
#define IP_ERR_OOM         1
#define IP_ERR_SYNTAX      2
#define IP_ERR_INVALID_ARG 3
#define IP_ERR_LIMIT       4
#define IP_ERR_UNSAT       5

typedef struct {
    void    *base;
    uint64_t cap;
    uint64_t offset;
} IpArena;

int32_t  ip_version(void);
int32_t  ip_arena_init(IpArena *arena, void *base, uint64_t cap);
void    *ip_arena_alloc(IpArena *arena, uint64_t size, uint64_t align);
void    *ip_arena_calloc(IpArena *arena, uint64_t size, uint64_t align);
uint64_t ip_arena_save(IpArena *arena);
void     ip_arena_restore(IpArena *arena, uint64_t mark);
uint64_t ip_arena_used(IpArena *arena);
uint64_t ip_arena_remaining(IpArena *arena);

/* Bitset API (src/core/bitset.ll) */
int32_t  ip_bitset_words(int32_t num_bits);
uint64_t *ip_bitset_alloc(IpArena *arena, int32_t num_bits);
void     ip_bitset_clear(uint64_t *bs, int32_t nwords);
void     ip_bitset_fill(uint64_t *bs, int32_t num_bits);
void     ip_bitset_copy(uint64_t *dst, const uint64_t *src, int32_t nwords);
void     ip_bitset_set(uint64_t *bs, int32_t bit);
void     ip_bitset_reset(uint64_t *bs, int32_t bit);
bool     ip_bitset_get(const uint64_t *bs, int32_t bit);
void     ip_bitset_or(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
void     ip_bitset_and(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
void     ip_bitset_andnot(uint64_t *dst, const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_popcount(const uint64_t *bs, int32_t nwords);
int32_t  ip_bitset_popcount_and(const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_popcount_andnot(const uint64_t *a, const uint64_t *b, int32_t nwords);
bool     ip_bitset_is_empty(const uint64_t *bs, int32_t nwords);
bool     ip_bitset_equals(const uint64_t *a, const uint64_t *b, int32_t nwords);
bool     ip_bitset_is_subset(const uint64_t *sub, const uint64_t *sup, int32_t nwords);
bool     ip_bitset_intersects(const uint64_t *a, const uint64_t *b, int32_t nwords);
int32_t  ip_bitset_next_set(const uint64_t *bs, int32_t nwords, int32_t from_bit);
uint64_t ip_bitset_hash(const uint64_t *bs, int32_t nwords);

/* Hash & Interner API (src/core/hash.ll) */
typedef struct {
    const uint8_t *data;
    uint64_t       len;
} IpSlice;

typedef struct {
    IpArena *arena;
    int32_t *buckets;
    int32_t  bucket_cap;
    int32_t  count;
    IpSlice *slices;
    int32_t  slices_cap;
    int32_t  pad;
} IpInterner;

uint64_t       ip_hash_bytes(const uint8_t *data, uint64_t len);
uint64_t       ip_hash_u64(uint64_t x);
bool           ip_bytes_eq(const uint8_t *a, uint64_t alen, const uint8_t *b, uint64_t blen);
int32_t        ip_interner_init(IpInterner *interner, IpArena *arena, int32_t init_cap);
int32_t        ip_interner_lookup(const IpInterner *interner, const uint8_t *bytes, uint64_t len);
int32_t        ip_interner_intern(IpInterner *interner, const uint8_t *bytes, uint64_t len);
const uint8_t *ip_interner_str_ptr(const IpInterner *interner, int32_t id);
uint64_t       ip_interner_str_len(const IpInterner *interner, int32_t id);
int32_t        ip_interner_count(const IpInterner *interner);

#endif /* IRONPOPPER_H */
