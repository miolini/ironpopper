#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdbool.h>
#include <signal.h>
#include <unistd.h>
#include "ironpopper.h"

static void on_alarm(int sig) {
    (void)sig;
    const char msg[] = "TIMEOUT EXCEEDED\n";
    (void)write(2, msg, sizeof(msg) - 1);
    _exit(124);
}

static uint8_t *read_file_all(const char *path, uint64_t *out_len) {
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
    long sz = ftell(f);
    if (sz < 0) { fclose(f); return NULL; }
    rewind(f);
    uint8_t *buf = (uint8_t *)malloc((size_t)sz + 1);
    if (!buf) { fclose(f); return NULL; }
    size_t n = fread(buf, 1, (size_t)sz, f);
    fclose(f);
    buf[n] = 0;
    *out_len = (uint64_t)n;
    return buf;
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
        "  -v, -vv, -vvv         Increase verbosity\n"
        "  --stats               Print extra stats (programs tested, arena peak)\n",
        prog);
}

int main(int argc, char **argv) {
    IpSettings set;
    memset(&set, 0, sizeof(set));
    uint64_t arena_mb = 32;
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
            arena_mb = (uint64_t)strtoull(argv[++i], NULL, 10);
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

    uint64_t exs_len = 0, bk_len = 0, bias_len = 0;
    uint8_t *exs = read_file_all(path_exs, &exs_len);
    uint8_t *bk = read_file_all(path_bk, &bk_len);
    uint8_t *bias = read_file_all(path_bias, &bias_len);
    if (!exs || !bk || !bias) {
        fprintf(stderr, "Error: could not open exs.pl, bk.pl, or bias.pl in %s\n", dir);
        free(exs); free(bk); free(bias);
        return 1;
    }

    uint64_t arena_cap = arena_mb * 1024ULL * 1024ULL;
    uint8_t *arena = (uint8_t *)malloc((size_t)arena_cap);
    uint8_t *out = (uint8_t *)malloc(65536);
    if (!arena || !out) {
        fprintf(stderr, "Error: host malloc failed\n");
        return 1;
    }
    out[0] = 0;

    IpResult res;
    memset(&res, 0, sizeof(res));
    int32_t rc = ip_solve(exs, exs_len, bk, bk_len, bias, bias_len,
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
        printf("Stats: total_programs=%d arena_peak=%llu bytes\n",
               res.total_programs, (unsigned long long)res.arena_peak);
    }

    free(out);
    free(arena);
    free(exs);
    free(bk);
    free(bias);
    return (rc == IP_OK || rc == IP_ERR_UNSAT) ? 0 : 1;
}
