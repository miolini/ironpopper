#ifndef IRONPOPPER_H
#define IRONPOPPER_H

#include <stdint.h>
#include <stddef.h>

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

#endif /* IRONPOPPER_H */
