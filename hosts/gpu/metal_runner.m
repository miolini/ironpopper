#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdbool.h>
#include <time.h>
#include "ironpopper.h"
#include "ironpopper_gpu.h"

typedef struct {
    uint32_t num_rules;
    uint32_t pos_words;
    uint32_t neg_words;
} BitsetScoreParams;

typedef struct {
    uint32_t num_cands;
    uint32_t num_nogoods;
} NogoodFilterParams;

typedef struct {
    uint32_t num_exs;
    uint32_t arity;
    uint64_t bucket_mask;
} BatchEvalParams;

static double now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec * 1000.0 + (double)ts.tv_nsec / 1e6;
}

static uint64_t splitmix64(uint64_t *state) {
    uint64_t z = (*state += 0x9e3779b97f4a7c15ULL);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

static uint64_t fnv1a_tuple(const int32_t *args, uint32_t arity) {
    uint64_t h = 0xcbf29ce484222325ULL;
    for (uint32_t i = 0; i < arity; i++) {
        h ^= (uint64_t)(uint32_t)args[i];
        h *= 0x100000001b3ULL;
    }
    return h;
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

static id<MTLLibrary> load_metal_library(id<MTLDevice> device, const char *metal_path) {
    uint64_t len = 0;
    uint8_t *src = read_file_all(metal_path, &len);
    if (!src) {
        fprintf(stderr, "Error: could not open Metal shader file: %s\n", metal_path);
        return nil;
    }
    NSString *nsSrc = [[NSString alloc] initWithBytes:src length:(NSUInteger)len encoding:NSUTF8StringEncoding];
    free(src);
    NSError *err = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:nsSrc options:nil error:&err];
    if (!lib) {
        fprintf(stderr, "Metal shader compilation failed: %s\n", [[err localizedDescription] UTF8String]);
    }
    return lib;
}

static id<MTLComputePipelineState> make_pipeline(id<MTLDevice> device, id<MTLLibrary> lib, const char *name) {
    NSString *fnName = [NSString stringWithUTF8String:name];
    id<MTLFunction> fn = [lib newFunctionWithName:fnName];
    if (!fn) {
        fprintf(stderr, "Metal function not found: %s\n", name);
        return nil;
    }
    NSError *err = nil;
    id<MTLComputePipelineState> pso = [device newComputePipelineStateWithFunction:fn error:&err];
    if (!pso) {
        fprintf(stderr, "Metal pipeline creation failed for %s: %s\n", name, [[err localizedDescription] UTF8String]);
    }
    return pso;
}

static int run_kernel_benchmarks(id<MTLDevice> device, id<MTLLibrary> lib) {
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLComputePipelineState> pso_bitset = make_pipeline(device, lib, "ip_gpu_bitset_score_batch");
    id<MTLComputePipelineState> pso_nogood = make_pipeline(device, lib, "ip_gpu_nogood_filter_batch");
    id<MTLComputePipelineState> pso_facts  = make_pipeline(device, lib, "ip_gpu_batch_eval_facts");
    if (!pso_bitset || !pso_nogood || !pso_facts) return 1;

    printf("Apple Metal GPU Device: %s (Unified Memory: %s)\n",
           [[device name] UTF8String],
           [device hasUnifiedMemory] ? "YES" : "NO");
    printf("| MLIR Kernel | Workload | MLIR CPU (ms) | Metal GPU (ms) | GPU Speedup | Parity |\n");
    printf("| :--- | :--- | :---: | :---: | :---: | :---: |\n");

    /* ---- 1. ip_gpu_bitset_score_batch: 65,536 rules x 1,024 pos/neg examples ---- */
    {
        const uint32_t M = 65536;
        const uint32_t PW = 16, NW = 16; /* 1024 pos + 1024 neg examples */
        id<MTLBuffer> b_rp   = [device newBufferWithLength:(size_t)M * PW * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_rn   = [device newBufferWithLength:(size_t)M * NW * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_un   = [device newBufferWithLength:(size_t)PW * 8     options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_sz   = [device newBufferWithLength:(size_t)M * 4      options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_tp   = [device newBufferWithLength:(size_t)M * 4      options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_fp   = [device newBufferWithLength:(size_t)M * 4      options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_gn   = [device newBufferWithLength:(size_t)M * 4      options:MTLResourceStorageModeShared];

        int64_t *rp = (int64_t *)[b_rp contents];
        int64_t *rn = (int64_t *)[b_rn contents];
        int64_t *un = (int64_t *)[b_un contents];
        int32_t *sz = (int32_t *)[b_sz contents];
        uint64_t rng = 0x123456789abcdef0ULL;
        for (size_t i = 0; i < (size_t)M * PW; i++) rp[i] = (int64_t)splitmix64(&rng);
        for (size_t i = 0; i < (size_t)M * NW; i++) rn[i] = (int64_t)splitmix64(&rng);
        for (size_t i = 0; i < PW; i++) un[i] = (int64_t)splitmix64(&rng);
        for (size_t i = 0; i < M; i++) sz[i] = (int32_t)((i % 6) + 2);

        int32_t *cpu_tp = (int32_t *)malloc(M * 4);
        int32_t *cpu_fp = (int32_t *)malloc(M * 4);
        int32_t *cpu_gn = (int32_t *)malloc(M * 4);
        IpMemRef1D_i64 m_rp = ip_memref_i64(rp, (int64_t)M * PW);
        IpMemRef1D_i64 m_rn = ip_memref_i64(rn, (int64_t)M * NW);
        IpMemRef1D_i64 m_un = ip_memref_i64(un, PW);
        IpMemRef1D_i32 m_sz = ip_memref_i32(sz, M);
        IpMemRef1D_i32 m_tp = ip_memref_i32(cpu_tp, M);
        IpMemRef1D_i32 m_fp = ip_memref_i32(cpu_fp, M);
        IpMemRef1D_i32 m_gn = ip_memref_i32(cpu_gn, M);

        double t0 = now_ms();
        for (int64_t tid = 0; tid < M; tid++) {
            _mlir_ciface_ip_gpu_bitset_score_batch_cpu(&m_rp, &m_rn, &m_un, &m_sz, &m_tp, &m_fp, &m_gn, M, PW, NW, tid);
        }
        double cpu_ms = now_ms() - t0;

        BitsetScoreParams params = { M, PW, NW };
        /* Warmup + timed GPU dispatch (average of 5 runs) */
        for (int iter = 0; iter < 1; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_bitset];
            [enc setBuffer:b_rp offset:0 atIndex:0];
            [enc setBuffer:b_rn offset:0 atIndex:1];
            [enc setBuffer:b_un offset:0 atIndex:2];
            [enc setBuffer:b_sz offset:0 atIndex:3];
            [enc setBuffer:b_tp offset:0 atIndex:4];
            [enc setBuffer:b_fp offset:0 atIndex:5];
            [enc setBuffer:b_gn offset:0 atIndex:6];
            [enc setBytes:&params length:sizeof(params) atIndex:7];
            [enc dispatchThreads:MTLSizeMake(M, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }
        double gpu_ms_sum = 0.0;
        const int REPS = 5;
        for (int iter = 0; iter < REPS; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_bitset];
            [enc setBuffer:b_rp offset:0 atIndex:0];
            [enc setBuffer:b_rn offset:0 atIndex:1];
            [enc setBuffer:b_un offset:0 atIndex:2];
            [enc setBuffer:b_sz offset:0 atIndex:3];
            [enc setBuffer:b_tp offset:0 atIndex:4];
            [enc setBuffer:b_fp offset:0 atIndex:5];
            [enc setBuffer:b_gn offset:0 atIndex:6];
            [enc setBytes:&params length:sizeof(params) atIndex:7];
            [enc dispatchThreads:MTLSizeMake(M, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            gpu_ms_sum += ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        double gpu_ms = gpu_ms_sum / REPS;

        int32_t *gpu_tp = (int32_t *)[b_tp contents];
        int32_t *gpu_fp = (int32_t *)[b_fp contents];
        int32_t *gpu_gn = (int32_t *)[b_gn contents];
        int ok = (memcmp(cpu_tp, gpu_tp, M * 4) == 0 &&
                  memcmp(cpu_fp, gpu_fp, M * 4) == 0 &&
                  memcmp(cpu_gn, gpu_gn, M * 4) == 0);
        printf("| `ip_gpu_bitset_score_batch` | 65,536 rules × 1,024 exs | %.2f | %.2f | **%.1fx** | %s |\n",
               cpu_ms, gpu_ms, cpu_ms / gpu_ms, ok ? "100% EXACT" : "MISMATCH");
        free(cpu_tp); free(cpu_fp); free(cpu_gn);
    }

    /* ---- 2. ip_gpu_nogood_filter_batch: 65,536 candidates x 1,024 nogoods ---- */
    {
        const uint32_t B = 65536, K = 1024;
        id<MTLBuffer> b_cpm = [device newBufferWithLength:(size_t)B * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_chv = [device newBufferWithLength:(size_t)B * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_cnb = [device newBufferWithLength:(size_t)B * 4 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_npm = [device newBufferWithLength:(size_t)K * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_nhv = [device newBufferWithLength:(size_t)K * 8 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_nnb = [device newBufferWithLength:(size_t)K * 4 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_hit = [device newBufferWithLength:(size_t)B * 4 options:MTLResourceStorageModeShared];

        int64_t *cpm = (int64_t *)[b_cpm contents];
        int64_t *chv = (int64_t *)[b_chv contents];
        int32_t *cnb = (int32_t *)[b_cnb contents];
        int64_t *npm = (int64_t *)[b_npm contents];
        int64_t *nhv = (int64_t *)[b_nhv contents];
        int32_t *nnb = (int32_t *)[b_nnb contents];
        uint64_t rng = 0xfeedfacecafebeefULL;
        for (uint32_t i = 0; i < B; i++) {
            cpm[i] = (int64_t)(splitmix64(&rng) & 0xFFFFULL);
            chv[i] = (int64_t)(splitmix64(&rng) & 0xFFFFFFFFULL);
            cnb[i] = (int32_t)((i % 4) + 2);
        }
        for (uint32_t k = 0; k < K; k++) {
            npm[k] = (int64_t)((1ULL << (k % 16)) | (1ULL << ((k * 7) % 16)));
            nhv[k] = (int64_t)((1ULL << (k % 32)) | (1ULL << ((k * 5) % 32)));
            nnb[k] = (int32_t)((k % 3) + 1);
        }

        int32_t *cpu_hit = (int32_t *)malloc(B * 4);
        IpMemRef1D_i64 m_cpm = ip_memref_i64(cpm, B);
        IpMemRef1D_i64 m_chv = ip_memref_i64(chv, B);
        IpMemRef1D_i32 m_cnb = ip_memref_i32(cnb, B);
        IpMemRef1D_i64 m_npm = ip_memref_i64(npm, K);
        IpMemRef1D_i64 m_nhv = ip_memref_i64(nhv, K);
        IpMemRef1D_i32 m_nnb = ip_memref_i32(nnb, K);
        IpMemRef1D_i32 m_hit = ip_memref_i32(cpu_hit, B);

        double t0 = now_ms();
        for (int64_t tid = 0; tid < B; tid++) {
            _mlir_ciface_ip_gpu_nogood_filter_batch_cpu(&m_cpm, &m_chv, &m_cnb, &m_npm, &m_nhv, &m_nnb, &m_hit, B, K, tid);
        }
        double cpu_ms = now_ms() - t0;

        NogoodFilterParams params = { B, K };
        for (int iter = 0; iter < 1; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_nogood];
            [enc setBuffer:b_cpm offset:0 atIndex:0];
            [enc setBuffer:b_chv offset:0 atIndex:1];
            [enc setBuffer:b_cnb offset:0 atIndex:2];
            [enc setBuffer:b_npm offset:0 atIndex:3];
            [enc setBuffer:b_nhv offset:0 atIndex:4];
            [enc setBuffer:b_nnb offset:0 atIndex:5];
            [enc setBuffer:b_hit offset:0 atIndex:6];
            [enc setBytes:&params length:sizeof(params) atIndex:7];
            [enc dispatchThreads:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }
        double gpu_ms_sum = 0.0;
        const int REPS = 5;
        for (int iter = 0; iter < REPS; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_nogood];
            [enc setBuffer:b_cpm offset:0 atIndex:0];
            [enc setBuffer:b_chv offset:0 atIndex:1];
            [enc setBuffer:b_cnb offset:0 atIndex:2];
            [enc setBuffer:b_npm offset:0 atIndex:3];
            [enc setBuffer:b_nhv offset:0 atIndex:4];
            [enc setBuffer:b_nnb offset:0 atIndex:5];
            [enc setBuffer:b_hit offset:0 atIndex:6];
            [enc setBytes:&params length:sizeof(params) atIndex:7];
            [enc dispatchThreads:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            gpu_ms_sum += ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        double gpu_ms = gpu_ms_sum / REPS;

        int32_t *gpu_hit = (int32_t *)[b_hit contents];
        int ok = (memcmp(cpu_hit, gpu_hit, B * 4) == 0);
        printf("| `ip_gpu_nogood_filter_batch` | 65,536 cands × 1,024 nogoods | %.2f | %.2f | **%.1fx** | %s |\n",
               cpu_ms, gpu_ms, cpu_ms / gpu_ms, ok ? "100% EXACT" : "MISMATCH");
        free(cpu_hit);
    }

    /* ---- 3. ip_gpu_batch_eval_facts: 1,000,000 examples against 100,000 facts ---- */
    {
        const uint32_t N = 1000000, NF = 100000, AR = 2, NB = 131072;
        id<MTLBuffer> b_ex  = [device newBufferWithLength:(size_t)N * AR * 4  options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_fa  = [device newBufferWithLength:(size_t)NF * AR * 4 options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_bk  = [device newBufferWithLength:(size_t)NB * 4      options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_nx  = [device newBufferWithLength:(size_t)NF * 4      options:MTLResourceStorageModeShared];
        id<MTLBuffer> b_out = [device newBufferWithLength:(size_t)N * 4       options:MTLResourceStorageModeShared];

        int32_t *ex = (int32_t *)[b_ex contents];
        int32_t *fa = (int32_t *)[b_fa contents];
        int32_t *bk = (int32_t *)[b_bk contents];
        int32_t *nx = (int32_t *)[b_nx contents];
        for (uint32_t i = 0; i < NB; i++) bk[i] = -1;
        uint64_t rng = 0xabcdef0123456789ULL;
        for (uint32_t i = 0; i < NF; i++) {
            fa[i * 2 + 0] = (int32_t)(splitmix64(&rng) % 50000);
            fa[i * 2 + 1] = (int32_t)(splitmix64(&rng) % 50000);
            uint64_t h = fnv1a_tuple(&fa[i * 2], AR);
            uint32_t b = (uint32_t)(h & (NB - 1));
            nx[i] = bk[b];
            bk[b] = (int32_t)i;
        }
        for (uint32_t i = 0; i < N; i++) {
            if ((i & 3) == 0) {
                uint32_t src = i % NF;
                ex[i * 2 + 0] = fa[src * 2 + 0];
                ex[i * 2 + 1] = fa[src * 2 + 1];
            } else {
                ex[i * 2 + 0] = (int32_t)(splitmix64(&rng) % 50000);
                ex[i * 2 + 1] = (int32_t)(splitmix64(&rng) % 50000);
            }
        }

        int32_t *cpu_out = (int32_t *)malloc(N * 4);
        IpMemRef1D_i32 m_ex = ip_memref_i32(ex, (int64_t)N * AR);
        IpMemRef1D_i32 m_fa = ip_memref_i32(fa, (int64_t)NF * AR);
        IpMemRef1D_i32 m_bk = ip_memref_i32(bk, NB);
        IpMemRef1D_i32 m_nx = ip_memref_i32(nx, NF);
        IpMemRef1D_i32 m_ou = ip_memref_i32(cpu_out, N);

        double t0 = now_ms();
        for (int64_t tid = 0; tid < N; tid++) {
            _mlir_ciface_ip_gpu_batch_eval_facts_cpu(&m_ex, &m_fa, &m_bk, &m_nx, &m_ou, N, AR, NB - 1, tid);
        }
        double cpu_ms = now_ms() - t0;

        BatchEvalParams params = { N, AR, NB - 1 };
        for (int iter = 0; iter < 1; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_facts];
            [enc setBuffer:b_ex offset:0 atIndex:0];
            [enc setBuffer:b_fa offset:0 atIndex:1];
            [enc setBuffer:b_bk offset:0 atIndex:2];
            [enc setBuffer:b_nx offset:0 atIndex:3];
            [enc setBuffer:b_out offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            [enc dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
        }
        double gpu_ms_sum = 0.0;
        const int REPS = 5;
        for (int iter = 0; iter < REPS; iter++) {
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pso_facts];
            [enc setBuffer:b_ex offset:0 atIndex:0];
            [enc setBuffer:b_fa offset:0 atIndex:1];
            [enc setBuffer:b_bk offset:0 atIndex:2];
            [enc setBuffer:b_nx offset:0 atIndex:3];
            [enc setBuffer:b_out offset:0 atIndex:4];
            [enc setBytes:&params length:sizeof(params) atIndex:5];
            [enc dispatchThreads:MTLSizeMake(N, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            gpu_ms_sum += ([cb GPUEndTime] - [cb GPUStartTime]) * 1000.0;
        }
        double gpu_ms = gpu_ms_sum / REPS;

        int32_t *gpu_out = (int32_t *)[b_out contents];
        int ok = (memcmp(cpu_out, gpu_out, N * 4) == 0);
        printf("| `ip_gpu_batch_eval_facts` | 1,000,000 exs × 100,000 facts | %.2f | %.2f | **%.1fx** | %s |\n",
               cpu_ms, gpu_ms, cpu_ms / gpu_ms, ok ? "100% EXACT" : "MISMATCH");
        free(cpu_out);
    }

    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            fprintf(stderr, "Error: no Metal GPU device available.\n");
            return 1;
        }
        const char *metal_path = "build/gpu/kernels.metal";
        bool bench_kernels = false;
        IpSettings set;
        memset(&set, 0, sizeof(set));
        uint64_t arena_mb = 8;
        bool show_stats = false;
        const char *dir = NULL;

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--bench-kernels") == 0) {
                bench_kernels = true;
            } else if (strcmp(argv[i], "--noisy") == 0 || strcmp(argv[i], "-n") == 0) {
                set.noisy = 1;
            } else if (strcmp(argv[i], "--timeout-steps") == 0 && i + 1 < argc) {
                set.timeout_steps = atoi(argv[++i]);
            } else if (strcmp(argv[i], "--arena-mb") == 0 && i + 1 < argc) {
                arena_mb = (uint64_t)strtoull(argv[++i], NULL, 10);
            } else if (strcmp(argv[i], "--stats") == 0) {
                show_stats = true;
            } else if (strcmp(argv[i], "--metal-file") == 0 && i + 1 < argc) {
                metal_path = argv[++i];
            } else if (argv[i][0] != '-') {
                dir = argv[i];
            }
        }

        if (bench_kernels) {
            id<MTLLibrary> lib = load_metal_library(device, metal_path);
            if (!lib) return 1;
            return run_kernel_benchmarks(device, lib);
        }

        if (!dir) {
            fprintf(stderr, "Usage: %s [--bench-kernels | [options] <problem_dir>]\n", argv[0]);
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

        /* Allocate solver arena in Apple Silicon Unified Shared Memory (zero-copy CPU+GPU) */
        uint64_t arena_cap = arena_mb * 1024ULL * 1024ULL;
        id<MTLBuffer> arena_buf = [device newBufferWithLength:(NSUInteger)arena_cap options:MTLResourceStorageModeShared];
        uint8_t *arena = (uint8_t *)[arena_buf contents];
        uint8_t *out = (uint8_t *)malloc(65536);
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
            printf("%s", (const char *)out);
            printf("******************************\n");
        } else {
            printf("NO SOLUTION\n");
        }
        if (show_stats) {
            printf("Metal Stats (%s): total_programs=%d arena_peak=%llu bytes\n",
                   [[device name] UTF8String], res.total_programs,
                   (unsigned long long)res.arena_peak);
        }
        free(exs); free(bk); free(bias); free(out);
        return (rc == IP_OK || rc == IP_ERR_UNSAT) ? 0 : 1;
    }
}
