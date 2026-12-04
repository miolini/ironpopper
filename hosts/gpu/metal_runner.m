#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <stdbool.h>
#include <time.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/stat.h>
#include <sys/mman.h>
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

typedef struct {
    uint8_t *data;
    uint64_t len;
    bool     is_mmap;
} MappedFile;

static uint8_t g_empty_sentinel[1] = { 0 };

static bool map_file_readonly(const char *path, MappedFile *out) {
    out->data = NULL; out->len = 0; out->is_mmap = false;
    int fd = open(path, O_RDONLY);
    if (fd < 0) return false;
    struct stat st;
    if (fstat(fd, &st) != 0) { close(fd); return false; }
    if (st.st_size == 0) {
        close(fd);
        out->data = g_empty_sentinel; out->len = 0; out->is_mmap = false;
        return true;
    }
    void *ptr = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    if (ptr == MAP_FAILED) return false;
    (void)madvise(ptr, (size_t)st.st_size, MADV_SEQUENTIAL);
    out->data = (uint8_t *)ptr; out->len = (uint64_t)st.st_size; out->is_mmap = true;
    return true;
}

static void unmap_file(MappedFile *mf) {
    if (mf->is_mmap && mf->data && mf->len > 0) munmap(mf->data, (size_t)mf->len);
    mf->data = NULL; mf->len = 0; mf->is_mmap = false;
}

static uint8_t *alloc_disk_arena(const char *path, uint64_t cap_bytes) {
    int fd = open(path, O_CREAT | O_RDWR | O_TRUNC, 0600);
    if (fd < 0) {
        fprintf(stderr, "Error: could not create disk arena %s: %s\n", path, strerror(errno));
        return NULL;
    }
    if (ftruncate(fd, (off_t)cap_bytes) != 0) {
        fprintf(stderr, "Error: ftruncate(%llu) failed on %s: %s\n",
                (unsigned long long)cap_bytes, path, strerror(errno));
        close(fd); unlink(path);
        return NULL;
    }
    void *ptr = mmap(NULL, (size_t)cap_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    unlink(path);
    if (ptr == MAP_FAILED) {
        fprintf(stderr, "Error: mmap(%llu) failed on %s: %s\n",
                (unsigned long long)cap_bytes, path, strerror(errno));
        return NULL;
    }
    (void)madvise(ptr, (size_t)cap_bytes, MADV_RANDOM);
    return (uint8_t *)ptr;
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

/*
 * Out-of-Core Chunked Metal GPU Streaming Benchmark:
 * Places N ground examples (e.g., 16M..100M+ = 192 MB..1.2 GB+) in a disk-backed
 * mmap file, then streams fixed-size RAM-bounded chunks (--gpu-chunk-mb) through
 * the Apple Metal GPU (`ip_gpu_batch_eval_facts`), evicting completed disk pages
 * via `madvise(MADV_DONTNEED)` so Peak RSS stays bounded by the chunk size.
 */
static int run_ooc_gpu_benchmark(id<MTLDevice> device, id<MTLLibrary> lib,
                                 const char *disk_path, uint64_t total_exs,
                                 uint64_t chunk_mb) {
    id<MTLCommandQueue> queue = [device newCommandQueue];
    id<MTLComputePipelineState> pso_facts = make_pipeline(device, lib, "ip_gpu_batch_eval_facts");
    if (!pso_facts) return 1;

    const uint32_t AR = 2, NF = 100000, NB = 131072;
    uint64_t chunk_exs = (chunk_mb * 1024ULL * 1024ULL) / (AR * 4ULL);
    if (chunk_exs == 0) chunk_exs = 65536;
    if (chunk_exs > total_exs) chunk_exs = total_exs;

    uint64_t ex_disk_bytes = total_exs * (uint64_t)AR * 4ULL;
    uint64_t out_disk_bytes = total_exs * 4ULL;
    uint64_t total_disk_bytes = ex_disk_bytes + out_disk_bytes;

    char default_path[256];
    if (!disk_path) {
        snprintf(default_path, sizeof(default_path), "/tmp/ironpopper_gpu_ooc_%d.bin", (int)getpid());
        disk_path = default_path;
    }
    int fd = open(disk_path, O_CREAT | O_RDWR | O_TRUNC, 0600);
    if (fd < 0) {
        fprintf(stderr, "Error: could not create OOC disk file %s: %s\n", disk_path, strerror(errno));
        return 1;
    }
    unlink(disk_path);
#ifdef F_NOCACHE
    /* Bypass OS page cache so Peak RSS stays strictly bounded by the fixed GPU chunk window! */
    (void)fcntl(fd, F_NOCACHE, 1);
#endif
    if (ftruncate(fd, (off_t)total_disk_bytes) != 0) {
        fprintf(stderr, "Error: ftruncate failed: %s\n", strerror(errno));
        close(fd);
        return 1;
    }

    /* Indexed KB facts stay resident in a tiny ~1.7 MB Metal Shared buffer */
    id<MTLBuffer> b_fa = [device newBufferWithLength:(size_t)NF * AR * 4 options:MTLResourceStorageModeShared];
    id<MTLBuffer> b_bk = [device newBufferWithLength:(size_t)NB * 4      options:MTLResourceStorageModeShared];
    id<MTLBuffer> b_nx = [device newBufferWithLength:(size_t)NF * 4      options:MTLResourceStorageModeShared];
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

    /* Double-buffered (ping-pong) fixed-size RAM-bounded Metal staging buffers.
     * Overlaps NVMe disk pread/pwrite on CPU with asynchronous Metal GPU compute! */
    id<MTLBuffer> b_ex[2]  = {
        [device newBufferWithLength:(size_t)(chunk_exs * AR * 4ULL) options:MTLResourceStorageModeShared],
        [device newBufferWithLength:(size_t)(chunk_exs * AR * 4ULL) options:MTLResourceStorageModeShared]
    };
    id<MTLBuffer> b_out[2] = {
        [device newBufferWithLength:(size_t)(chunk_exs * 4ULL)      options:MTLResourceStorageModeShared],
        [device newBufferWithLength:(size_t)(chunk_exs * 4ULL)      options:MTLResourceStorageModeShared]
    };
    int32_t *ex_win[2]  = { (int32_t *)[b_ex[0] contents],  (int32_t *)[b_ex[1] contents]  };
    int32_t *out_win[2] = { (int32_t *)[b_out[0] contents], (int32_t *)[b_out[1] contents] };

    /* Populate disk-backed file in streaming chunks via pwrite (0 page-cache bloat) */
    uint64_t expected_hits = 0;
    for (uint64_t off = 0; off < total_exs; off += chunk_exs) {
        uint64_t cnt = (off + chunk_exs <= total_exs) ? chunk_exs : (total_exs - off);
        for (uint64_t i = 0; i < cnt; i++) {
            uint64_t g = off + i;
            if ((g & 3ULL) == 0ULL) {
                uint32_t src = (uint32_t)(g % NF);
                ex_win[0][i * 2 + 0] = fa[src * 2 + 0];
                ex_win[0][i * 2 + 1] = fa[src * 2 + 1];
                expected_hits++;
            } else {
                ex_win[0][i * 2 + 0] = -1 - (int32_t)(g & 0x7FFF);
                ex_win[0][i * 2 + 1] = -1;
            }
        }
        size_t nbytes = (size_t)(cnt * AR * 4ULL);
        if (pwrite(fd, ex_win[0], nbytes, (off_t)(off * AR * 4ULL)) != (ssize_t)nbytes) {
            fprintf(stderr, "Error: pwrite failed\n");
            close(fd);
            return 1;
        }
    }

    /* Double-buffered async stream: overlap disk pread(c+1) with GPU compute(c) */
    double wall_t0 = now_ms();
    double gpu_ms_total = 0.0;
    uint64_t actual_hits = 0;
    uint32_t num_chunks = (uint32_t)((total_exs + chunk_exs - 1ULL) / chunk_exs);

    id<MTLCommandBuffer> pending_cb[2] = { nil, nil };
    uint64_t pending_off[2] = { 0, 0 };
    uint32_t pending_cnt[2] = { 0, 0 };

    for (uint32_t c = 0; c < num_chunks; c++) {
        int slot = (int)(c & 1u);
        /* Wait for previous chunk in this slot (c - 2) and flush its output to disk */
        if (pending_cb[slot] != nil) {
            [pending_cb[slot] waitUntilCompleted];
            gpu_ms_total += ([pending_cb[slot] GPUEndTime] - [pending_cb[slot] GPUStartTime]) * 1000.0;
            uint32_t pcnt = pending_cnt[slot];
            for (uint32_t i = 0; i < pcnt; i++) actual_hits += (uint64_t)out_win[slot][i];
            size_t out_bytes = (size_t)pcnt * 4ULL;
            if (pwrite(fd, out_win[slot], out_bytes, (off_t)(ex_disk_bytes + pending_off[slot] * 4ULL)) != (ssize_t)out_bytes) {
                fprintf(stderr, "Error: pwrite out failed\n");
                close(fd);
                return 1;
            }
            pending_cb[slot] = nil;
        }

        uint64_t off = (uint64_t)c * chunk_exs;
        uint32_t cnt = (uint32_t)((off + chunk_exs <= total_exs) ? chunk_exs : (total_exs - off));
        size_t in_bytes = (size_t)cnt * AR * 4ULL;
        if (pread(fd, ex_win[slot], in_bytes, (off_t)(off * AR * 4ULL)) != (ssize_t)in_bytes) {
            fprintf(stderr, "Error: pread failed\n");
            close(fd);
            return 1;
        }

        BatchEvalParams params = { cnt, AR, NB - 1 };
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
        [enc setComputePipelineState:pso_facts];
        [enc setBuffer:b_ex[slot]  offset:0 atIndex:0];
        [enc setBuffer:b_fa        offset:0 atIndex:1];
        [enc setBuffer:b_bk        offset:0 atIndex:2];
        [enc setBuffer:b_nx        offset:0 atIndex:3];
        [enc setBuffer:b_out[slot] offset:0 atIndex:4];
        [enc setBytes:&params length:sizeof(params) atIndex:5];
        [enc dispatchThreads:MTLSizeMake(cnt, 1, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
        [enc endEncoding];
        [cb commit]; /* Async: return immediately to pread next chunk while GPU computes! */

        pending_cb[slot] = cb;
        pending_off[slot] = off;
        pending_cnt[slot] = cnt;
    }

    /* Drain remaining in-flight GPU chunks */
    for (int s = 0; s < 2; s++) {
        if (pending_cb[s] != nil) {
            [pending_cb[s] waitUntilCompleted];
            gpu_ms_total += ([pending_cb[s] GPUEndTime] - [pending_cb[s] GPUStartTime]) * 1000.0;
            uint32_t pcnt = pending_cnt[s];
            for (uint32_t i = 0; i < pcnt; i++) actual_hits += (uint64_t)out_win[s][i];
            size_t out_bytes = (size_t)pcnt * 4ULL;
            if (pwrite(fd, out_win[s], out_bytes, (off_t)(ex_disk_bytes + pending_off[s] * 4ULL)) != (ssize_t)out_bytes) {
                fprintf(stderr, "Error: pwrite out failed\n");
                close(fd);
                return 1;
            }
            pending_cb[s] = nil;
        }
    }
    double wall_ms = now_ms() - wall_t0;
    close(fd);

    printf("Out-of-Core Metal GPU Streaming (%s):\n", [[device name] UTF8String]);
    printf("  Dataset on disk: %llu examples (%.1f MB) streamed in %u chunks (%llu MB GPU window)\n",
           (unsigned long long)total_exs, (double)total_disk_bytes / (1024.0 * 1024.0),
           num_chunks, (unsigned long long)chunk_mb);
    printf("  GPU Compute Time: %.2f ms | Total OOC Wall Time (disk+GPU): %.2f ms | Throughput: %.1f M exs/s\n",
           gpu_ms_total, wall_ms, ((double)total_exs / 1e6) / (wall_ms / 1000.0));
    printf("  Verification: hits=%llu expected=%llu (%s)\n",
           (unsigned long long)actual_hits, (unsigned long long)expected_hits,
           (actual_hits == expected_hits) ? "100% EXACT" : "MISMATCH");
    return (actual_hits == expected_hits) ? 0 : 1;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if (!device) {
            fprintf(stderr, "Error: no Metal GPU device available.\n");
            return 1;
        }
        const char *metal_path = "build/gpu/kernels.metal";
        const char *disk_arena_path = NULL;
        char auto_disk_path[256];
        bool bench_kernels = false;
        bool bench_ooc = false;
        uint64_t ooc_examples = 16000000ULL;
        uint64_t gpu_chunk_mb = 16ULL;
        IpSettings set;
        memset(&set, 0, sizeof(set));
        uint64_t arena_cap = 8ULL * 1024ULL * 1024ULL;
        bool show_stats = false;
        const char *dir = NULL;

        for (int i = 1; i < argc; i++) {
            if (strcmp(argv[i], "--bench-kernels") == 0) {
                bench_kernels = true;
            } else if (strcmp(argv[i], "--bench-ooc") == 0) {
                bench_ooc = true;
            } else if (strcmp(argv[i], "--ooc-examples") == 0 && i + 1 < argc) {
                ooc_examples = (uint64_t)strtoull(argv[++i], NULL, 10);
            } else if (strcmp(argv[i], "--gpu-chunk-mb") == 0 && i + 1 < argc) {
                gpu_chunk_mb = (uint64_t)strtoull(argv[++i], NULL, 10);
            } else if (strcmp(argv[i], "--noisy") == 0 || strcmp(argv[i], "-n") == 0) {
                set.noisy = 1;
            } else if (strcmp(argv[i], "--timeout-steps") == 0 && i + 1 < argc) {
                set.timeout_steps = atoi(argv[++i]);
            } else if (strcmp(argv[i], "--arena-mb") == 0 && i + 1 < argc) {
                arena_cap = (uint64_t)strtoull(argv[++i], NULL, 10) * 1024ULL * 1024ULL;
            } else if (strcmp(argv[i], "--arena-gb") == 0 && i + 1 < argc) {
                arena_cap = (uint64_t)strtoull(argv[++i], NULL, 10) * 1024ULL * 1024ULL * 1024ULL;
                if (!disk_arena_path) {
                    snprintf(auto_disk_path, sizeof(auto_disk_path),
                             "/tmp/ironpopper_metal_arena_%d.bin", (int)getpid());
                    disk_arena_path = auto_disk_path;
                }
            } else if (strcmp(argv[i], "--disk-arena") == 0 && i + 1 < argc) {
                disk_arena_path = argv[++i];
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
        if (bench_ooc) {
            id<MTLLibrary> lib = load_metal_library(device, metal_path);
            if (!lib) return 1;
            return run_ooc_gpu_benchmark(device, lib, disk_arena_path, ooc_examples, gpu_chunk_mb);
        }

        if (!dir) {
            fprintf(stderr, "Usage: %s [--bench-kernels | --bench-ooc [--ooc-examples N] [--gpu-chunk-mb M] | [options] <problem_dir>]\n", argv[0]);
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

        /* Allocate solver arena: sparse disk-backed mmap (out-of-core) OR Apple Silicon Unified Shared Memory */
        bool arena_is_mmap = false;
        id<MTLBuffer> arena_buf = nil;
        uint8_t *arena = NULL;
        if (disk_arena_path || arena_cap > (uint64_t)[device maxBufferLength]) {
            if (!disk_arena_path) {
                snprintf(auto_disk_path, sizeof(auto_disk_path),
                         "/tmp/ironpopper_metal_arena_%d.bin", (int)getpid());
                disk_arena_path = auto_disk_path;
            }
            arena = alloc_disk_arena(disk_arena_path, arena_cap);
            arena_is_mmap = (arena != NULL);
        } else {
            arena_buf = [device newBufferWithLength:(NSUInteger)arena_cap options:MTLResourceStorageModeShared];
            arena = (uint8_t *)[arena_buf contents];
        }

        uint8_t *out = (uint8_t *)malloc(65536);
        if (!arena || !out) {
            fprintf(stderr, "Error: Metal arena allocation failed\n");
            if (arena && arena_is_mmap) munmap(arena, (size_t)arena_cap);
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
            printf("%s", (const char *)out);
            printf("******************************\n");
        } else {
            printf("NO SOLUTION\n");
        }
        if (show_stats) {
            printf("Metal Stats (%s): total_programs=%d arena_peak=%llu bytes arena_cap=%llu bytes mode=%s\n",
                   [[device name] UTF8String], res.total_programs,
                   (unsigned long long)res.arena_peak, (unsigned long long)arena_cap,
                   arena_is_mmap ? "disk-mmap" : "unified-shared");
        }
        if (arena_is_mmap) munmap(arena, (size_t)arena_cap);
        free(out);
        unmap_file(&mf_exs); unmap_file(&mf_bk); unmap_file(&mf_bias);
        return (rc == IP_OK || rc == IP_ERR_UNSAT) ? 0 : 1;
    }
}
