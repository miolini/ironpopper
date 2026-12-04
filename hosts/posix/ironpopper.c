#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdbool.h>
#include <signal.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include "ironpopper.h"

static void on_alarm(int sig) {
    (void)sig;
    const char msg[] = "TIMEOUT EXCEEDED\n";
    (void)write(2, msg, sizeof(msg) - 1);
    _exit(124);
}

typedef struct {
    uint8_t *data;
    uint64_t len;
    bool     is_mmap;
} MappedFile;

static uint8_t g_empty_sentinel[1] = { 0 };

/* Zero-copy read-only mmap for input files (supports multi-GB bk.pl / exs.pl with 0 heap RAM). */
static bool map_file_readonly(const char *path, MappedFile *out) {
    out->data = NULL;
    out->len = 0;
    out->is_mmap = false;

    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;

    struct stat st;
    if (fstat(fd, &st) != 0) {
        close(fd);
        return false;
    }
    if (st.st_size == 0) {
        close(fd);
        out->data = g_empty_sentinel;
        out->len = 0;
        out->is_mmap = false;
        return true;
    }

    void *ptr = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (ptr == MAP_FAILED) return false;
    (void)madvise(ptr, (size_t)st.st_size, MADV_SEQUENTIAL);

    out->data = (uint8_t *)ptr;
    out->len = (uint64_t)st.st_size;
    out->is_mmap = true;
    return true;
}

static void unmap_file(MappedFile *mf) {
    if (mf->is_mmap && mf->data && mf->len > 0) {
        munmap(mf->data, (size_t)mf->len);
    }
    mf->data = NULL;
    mf->len = 0;
    mf->is_mmap = false;
}

/* Allocate a sparse disk-backed mmap arena (supports arenas larger than physical RAM). */
static uint8_t *alloc_disk_arena(const char *path, uint64_t cap_bytes) {
    int fd = open(path, O_CREAT | O_RDWR | O_TRUNC, 0600);
    if (fd < 0) {
        fprintf(stderr, "Error: could not create disk arena %s: %s\n", path, strerror(errno));
        return NULL;
    }
    if (ftruncate(fd, (off_t)cap_bytes) != 0) {
        fprintf(stderr, "Error: ftruncate(%llu) failed on %s: %s\n",
                (unsigned long long)cap_bytes, path, strerror(errno));
        close(fd);
        unlink(path);
        return NULL;
    }
    void *ptr = mmap(NULL, (size_t)cap_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    /* Unlink immediately so the OS automatically reclaims the backing file on exit or crash. */
    unlink(path);
    if (ptr == MAP_FAILED) {
        fprintf(stderr, "Error: mmap(%llu) failed on %s: %s\n",
                (unsigned long long)cap_bytes, path, strerror(errno));
        return NULL;
    }
    (void)madvise(ptr, (size_t)cap_bytes, MADV_RANDOM);
    return (uint8_t *)ptr;
}

static void usage(const char *prog) {
    fprintf(stderr,
        "Usage: %s [options] <problem_dir>\n"
        "Options:\n"
        "  --noisy, -n           Learn from noisy data using MDL\n"
        "  --recursion, -r       Enable recursive hypotheses\n"
        "  --pi                  Enable predicate invention\n"
        "  --joiner, -j          Enable greedy joiner\n"
        "  --all-opt             Enable all-opt mode\n"
        "  --max-vars N          Maximum variables per rule\n"
        "  --max-body N          Maximum body literals per rule\n"
        "  --max-rules N         Maximum rules in hypothesis\n"
        "  --timeout N           Wall-clock timeout in seconds\n"
        "  --timeout-steps N     Deterministic candidate program limit\n"
        "  --arena-mb N          Arena size in MiB (default: 32)\n"
        "  --arena-gb N          Arena size in GiB (enables sparse disk-backed arena)\n"
        "  --disk-arena PATH     Use disk-backed mmap arena at PATH (out-of-core > RAM)\n"
        "  -v, -vv, -vvv         Increase verbosity\n"
        "  --stats               Print extra stats (programs tested, arena peak)\n",
        prog);
}

int main(int argc, char **argv) {
    IpSettings set;
    memset(&set, 0, sizeof(set));
    uint64_t arena_cap = 32ULL * 1024ULL * 1024ULL;
    const char *disk_arena_path = NULL;
    char auto_disk_path[256];
    unsigned int timeout_sec = 0;
    bool show_stats = false;
    const char *dir = NULL;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--noisy") == 0 || strcmp(argv[i], "-n") == 0) {
            set.noisy = 1;
        } else if (strcmp(argv[i], "--recursion") == 0 || strcmp(argv[i], "-r") == 0) {
            set.enable_recursion = 1;
        } else if (strcmp(argv[i], "--pi") == 0) {
            set.enable_pi = 1;
        } else if (strcmp(argv[i], "--joiner") == 0 || strcmp(argv[i], "-j") == 0) {
            set.flags |= 1;
        } else if (strcmp(argv[i], "--all-opt") == 0) {
            set.flags |= 2;
        } else if (strcmp(argv[i], "-v") == 0) {
            set.verbosity += 1;
            show_stats = true;
        } else if (strcmp(argv[i], "-vv") == 0) {
            set.verbosity += 2;
            show_stats = true;
        } else if (strcmp(argv[i], "-vvv") == 0) {
            set.verbosity += 3;
            show_stats = true;
        } else if (strcmp(argv[i], "--max-vars") == 0 && i + 1 < argc) {
            set.max_vars = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--max-body") == 0 && i + 1 < argc) {
            set.max_body = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--max-rules") == 0 && i + 1 < argc) {
            set.max_rules = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--timeout") == 0 && i + 1 < argc) {
            timeout_sec = (unsigned int)atoi(argv[++i]);
        } else if (strcmp(argv[i], "--timeout-steps") == 0 && i + 1 < argc) {
            set.timeout_steps = atoi(argv[++i]);
        } else if (strcmp(argv[i], "--arena-mb") == 0 && i + 1 < argc) {
            arena_cap = (uint64_t)strtoull(argv[++i], NULL, 10) * 1024ULL * 1024ULL;
        } else if (strcmp(argv[i], "--arena-gb") == 0 && i + 1 < argc) {
            arena_cap = (uint64_t)strtoull(argv[++i], NULL, 10) * 1024ULL * 1024ULL * 1024ULL;
            if (!disk_arena_path) {
                snprintf(auto_disk_path, sizeof(auto_disk_path),
                         "/tmp/ironpopper_arena_%d.bin", (int)getpid());
                disk_arena_path = auto_disk_path;
            }
        } else if (strcmp(argv[i], "--disk-arena") == 0 && i + 1 < argc) {
            disk_arena_path = argv[++i];
        } else if (strcmp(argv[i], "--stats") == 0) {
            show_stats = true;
        } else if (strcmp(argv[i], "-h") == 0 || strcmp(argv[i], "--help") == 0) {
            usage(argv[0]);
            return 0;
        } else if (argv[i][0] != '-') {
            dir = argv[i];
        } else {
            fprintf(stderr, "Unknown option: %s\n", argv[i]);
            usage(argv[0]);
            return 2;
        }
    }

    if (timeout_sec > 0) {
        signal(SIGALRM, on_alarm);
        alarm(timeout_sec);
    }

    if (!dir) {
        usage(argv[0]);
        return 2;
    }

    char path_exs[1024], path_bk[1024], path_bias[1024];
    snprintf(path_exs, sizeof(path_exs), "%s/exs.pl", dir);
    snprintf(path_bk, sizeof(path_bk), "%s/bk.pl", dir);
    snprintf(path_bias, sizeof(path_bias), "%s/bias.pl", dir);

    MappedFile mf_exs, mf_bk, mf_bias;
    if (!map_file_readonly(path_exs, &mf_exs) ||
        !map_file_readonly(path_bk, &mf_bk) ||
        !map_file_readonly(path_bias, &mf_bias)) {
        fprintf(stderr, "Error: could not open exs.pl, bk.pl, or bias.pl in %s\n", dir);
        unmap_file(&mf_exs); unmap_file(&mf_bk); unmap_file(&mf_bias);
        return 1;
    }

    bool arena_is_mmap = false;
    uint8_t *arena = NULL;
    if (disk_arena_path) {
        arena = alloc_disk_arena(disk_arena_path, arena_cap);
        arena_is_mmap = (arena != NULL);
    } else {
        arena = (uint8_t *)malloc((size_t)arena_cap);
        if (!arena) {
            /* Automatic out-of-core fallback to sparse disk-backed arena if RAM malloc fails */
            snprintf(auto_disk_path, sizeof(auto_disk_path),
                     "/tmp/ironpopper_arena_%d.bin", (int)getpid());
            disk_arena_path = auto_disk_path;
            arena = alloc_disk_arena(disk_arena_path, arena_cap);
            arena_is_mmap = (arena != NULL);
        }
    }

    uint8_t *out = (uint8_t *)malloc(65536);
    if (!arena || !out) {
        fprintf(stderr, "Error: arena/output allocation failed\n");
        if (arena && arena_is_mmap) munmap(arena, (size_t)arena_cap);
        else free(arena);
        free(out);
        unmap_file(&mf_exs); unmap_file(&mf_bk); unmap_file(&mf_bias);
        return 1;
    }
    out[0] = 0;

    IpResult res;
    memset(&res, 0, sizeof(res));
    int32_t rc = ip_solve(mf_exs.data, mf_exs.len, mf_bk.data, mf_bk.len,
                          mf_bias.data, mf_bias.len,
                          &set, arena, arena_cap, out, 65536, &res);

    if (rc == IP_OK) {
        double prec = (res.tp + res.fp > 0) ? (double)res.tp / (double)(res.tp + res.fp) : 1.0;
        double rec  = (res.tp + res.fn > 0) ? (double)res.tp / (double)(res.tp + res.fn) : 1.0;
        printf("********** SOLUTION **********\n");
        printf("Precision:%.2f Recall:%.2f TP:%d FN:%d TN:%d FP:%d Size:%d\n",
               prec, rec, res.tp, res.fn, res.tn, res.fp, res.prog_size);
        printf("%s", (char *)out);
        printf("******************************\n");
    } else if (rc == IP_ERR_UNSAT) {
        printf("NO SOLUTION\n");
    } else {
        fprintf(stderr, "IronPopper error code: %d\n", rc);
    }

    if (show_stats) {
        printf("Stats: total_programs=%d arena_peak=%llu bytes arena_cap=%llu bytes mode=%s\n",
               res.total_programs, (unsigned long long)res.arena_peak,
               (unsigned long long)arena_cap, arena_is_mmap ? "disk-mmap" : "ram");
    }

    free(out);
    if (arena_is_mmap) munmap(arena, (size_t)arena_cap);
    else free(arena);
    unmap_file(&mf_exs);
    unmap_file(&mf_bk);
    unmap_file(&mf_bias);
    return (rc == IP_OK || rc == IP_ERR_UNSAT) ? 0 : 1;
}
