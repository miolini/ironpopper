// ============================================================================
// IronPopper — src/gpu/kernels.mlir
// High-Performance Portable GPU Compute Kernels in Target-Agnostic MLIR
// (`gpu` + `arith` + `math` + `scf` + `memref` dialects).
//
// Lowers cleanly from this single source to:
//   1. SPIR-V binary (.spv)      -> Vulkan / OpenCL / WebGPU / Metal (MoltenVK)
//   2. NVIDIA PTX (.ptx, sm_80)  -> CUDA GPUs via NVVM (`popc.b32`, shared mem)
//   3. AMD GCN (.s, gfx1100)     -> ROCm GPUs via ROCDL (`v_bcnt_u32_b32`, LDS)
//   4. Native CPU (.o)           -> Reference verification harness
//
// Performance Optimizations:
//   - Workgroup size 256 (8 warps/block on NVIDIA, 4 wave64 / 8 wave32 on AMD)
//   - Hardware `math.ctpop` (OpBitCount / popc.b32 / v_bcnt_u32_b32) instead of
//     28-instruction SWAR popcount (~14x fewer ALU ops per 64-bit word)
//   - Cooperative workgroup shared-memory caching of `uncovered_pos` (Kernel 1)
//     and 256-entry tiled shared-memory nogood cache (Kernel 2: 256x less global BW)
//   - 4x unrolled memory-level-parallel inner loops in Kernel 1
//   - Fused bitmask check `((npm & ~cpm) | (nhv & ~chv)) == 0` + early-exit
//     `scf.while` inside each shared-memory tile in Kernel 2
//   - Specialized register-cached arity-2 fast path in Kernel 3 (unrolled FNV-1a,
//     zero redundant global `ex_args` reloads on hash collisions)
// ============================================================================

module attributes {
  gpu.container_module,
  spirv.target_env = #spirv.target_env<
    #spirv.vce<v1.3, [Shader, Int64], []>,
    #spirv.resource_limits<
      max_compute_workgroup_invocations = 1024,
      max_compute_workgroup_size = [1024, 1024, 64]
    >
  >
} {
  gpu.module @ironpopper_gpu_kernels {

    // ------------------------------------------------------------------------
    // Kernel 1: Parallel Combiner / Joiner Bitset Gain Scoring
    // Grid: 1D over M candidate rules (workgroup_size = 256)
    //   - Cooperatively caches uncovered_pos[0..min(pos_words,256)) in shared mem
    //   - 4x unrolled inner loops with hardware math.ctpop (i32 lo + hi)
    // ------------------------------------------------------------------------
    gpu.func @ip_gpu_bitset_score_batch(
      %rule_pos      : memref<?xi64>,  // [M * pos_words]
      %rule_neg      : memref<?xi64>,  // [M * neg_words]
      %uncovered_pos : memref<?xi64>,  // [pos_words]
      %rule_sizes    : memref<?xi32>,  // [M]
      %out_new_tp    : memref<?xi32>,  // [M]
      %out_fp        : memref<?xi32>,  // [M]
      %out_gain      : memref<?xi32>,  // [M]
      %num_rules     : index,
      %pos_words     : index,
      %neg_words     : index
    ) workgroup(%sm_uncov : memref<256xi64, 3>) kernel attributes {
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [256, 1, 1]>
    } {
      %bx = gpu.block_id x
      %bd = gpu.block_dim x
      %tx = gpu.thread_id x
      %base = arith.muli %bx, %bd : index
      %tid = arith.addi %base, %tx : index

      %c0 = arith.constant 0 : index
      %c1 = arith.constant 1 : index
      %c2 = arith.constant 2 : index
      %c3 = arith.constant 3 : index
      %c4 = arith.constant 4 : index
      %c256 = arith.constant 256 : index
      %c0_i32 = arith.constant 0 : i32
      %c32_i64 = arith.constant 32 : i64

      // Cooperatively cache uncovered_pos[0..min(pos_words, 256)) in workgroup shared memory
      %tx_lt_pw = arith.cmpi slt, %tx, %pos_words : index
      %tx_lt_256 = arith.cmpi slt, %tx, %c256 : index
      %do_cache = arith.andi %tx_lt_pw, %tx_lt_256 : i1
      scf.if %do_cache {
        %uw_c = memref.load %uncovered_pos[%tx] : memref<?xi64>
        memref.store %uw_c, %sm_uncov[%tx] : memref<256xi64, 3>
      }
      gpu.barrier

      %in_bounds = arith.cmpi slt, %tid, %num_rules : index
      scf.if %in_bounds {
        %pos_off = arith.muli %tid, %pos_words : index
        %pw_rem = arith.remui %pos_words, %c4 : index
        %pw_vec = arith.subi %pos_words, %pw_rem : index
        %use_sm = arith.cmpi sle, %pos_words, %c256 : index

        // 4x unrolled positive popcount loop (shared-memory path when pos_words <= 256)
        %tp4 = scf.for %w = %c0 to %pw_vec step %c4 iter_args(%acc = %c0_i32) -> (i32) {
          %w1 = arith.addi %w, %c1 : index
          %w2 = arith.addi %w, %c2 : index
          %w3 = arith.addi %w, %c3 : index

          %p0 = arith.addi %pos_off, %w : index
          %p1 = arith.addi %pos_off, %w1 : index
          %p2 = arith.addi %pos_off, %w2 : index
          %p3 = arith.addi %pos_off, %w3 : index

          %rw0 = memref.load %rule_pos[%p0] : memref<?xi64>
          %rw1 = memref.load %rule_pos[%p1] : memref<?xi64>
          %rw2 = memref.load %rule_pos[%p2] : memref<?xi64>
          %rw3 = memref.load %rule_pos[%p3] : memref<?xi64>

          %u0:4 = scf.if %use_sm -> (i64, i64, i64, i64) {
            %s0 = memref.load %sm_uncov[%w] : memref<256xi64, 3>
            %s1 = memref.load %sm_uncov[%w1] : memref<256xi64, 3>
            %s2 = memref.load %sm_uncov[%w2] : memref<256xi64, 3>
            %s3 = memref.load %sm_uncov[%w3] : memref<256xi64, 3>
            scf.yield %s0, %s1, %s2, %s3 : i64, i64, i64, i64
          } else {
            %g0 = memref.load %uncovered_pos[%w] : memref<?xi64>
            %g1 = memref.load %uncovered_pos[%w1] : memref<?xi64>
            %g2 = memref.load %uncovered_pos[%w2] : memref<?xi64>
            %g3 = memref.load %uncovered_pos[%w3] : memref<?xi64>
            scf.yield %g0, %g1, %g2, %g3 : i64, i64, i64, i64
          }

          %b0 = arith.andi %rw0, %u0#0 : i64
          %b1 = arith.andi %rw1, %u0#1 : i64
          %b2 = arith.andi %rw2, %u0#2 : i64
          %b3 = arith.andi %rw3, %u0#3 : i64

          %lo0 = arith.trunci %b0 : i64 to i32
          %b0_hi = arith.shrui %b0, %c32_i64 : i64
          %hi0 = arith.trunci %b0_hi : i64 to i32
          %c_lo0 = math.ctpop %lo0 : i32
          %c_hi0 = math.ctpop %hi0 : i32
          %pc0 = arith.addi %c_lo0, %c_hi0 : i32

          %lo1 = arith.trunci %b1 : i64 to i32
          %b1_hi = arith.shrui %b1, %c32_i64 : i64
          %hi1 = arith.trunci %b1_hi : i64 to i32
          %c_lo1 = math.ctpop %lo1 : i32
          %c_hi1 = math.ctpop %hi1 : i32
          %pc1 = arith.addi %c_lo1, %c_hi1 : i32

          %lo2 = arith.trunci %b2 : i64 to i32
          %b2_hi = arith.shrui %b2, %c32_i64 : i64
          %hi2 = arith.trunci %b2_hi : i64 to i32
          %c_lo2 = math.ctpop %lo2 : i32
          %c_hi2 = math.ctpop %hi2 : i32
          %pc2 = arith.addi %c_lo2, %c_hi2 : i32

          %lo3 = arith.trunci %b3 : i64 to i32
          %b3_hi = arith.shrui %b3, %c32_i64 : i64
          %hi3 = arith.trunci %b3_hi : i64 to i32
          %c_lo3 = math.ctpop %lo3 : i32
          %c_hi3 = math.ctpop %hi3 : i32
          %pc3 = arith.addi %c_lo3, %c_hi3 : i32

          %s01 = arith.addi %pc0, %pc1 : i32
          %s23 = arith.addi %pc2, %pc3 : i32
          %s0123 = arith.addi %s01, %s23 : i32
          %acc_next = arith.addi %acc, %s0123 : i32
          scf.yield %acc_next : i32
        }

        // Scalar tail for pos_words % 4
        %tp = scf.for %w = %pw_vec to %pos_words step %c1 iter_args(%acc = %tp4) -> (i32) {
          %pidx = arith.addi %pos_off, %w : index
          %rw = memref.load %rule_pos[%pidx] : memref<?xi64>
          %uw = scf.if %use_sm -> (i64) {
            %sv = memref.load %sm_uncov[%w] : memref<256xi64, 3>
            scf.yield %sv : i64
          } else {
            %gv = memref.load %uncovered_pos[%w] : memref<?xi64>
            scf.yield %gv : i64
          }
          %both = arith.andi %rw, %uw : i64
          %lo = arith.trunci %both : i64 to i32
          %bhi = arith.shrui %both, %c32_i64 : i64
          %hi = arith.trunci %bhi : i64 to i32
          %plo = math.ctpop %lo : i32
          %phi = math.ctpop %hi : i32
          %pop = arith.addi %plo, %phi : i32
          %acc_next = arith.addi %acc, %pop : i32
          scf.yield %acc_next : i32
        }

        // 4x unrolled negative popcount loop
        %neg_off = arith.muli %tid, %neg_words : index
        %nw_rem = arith.remui %neg_words, %c4 : index
        %nw_vec = arith.subi %neg_words, %nw_rem : index
        %fp4 = scf.for %w = %c0 to %nw_vec step %c4 iter_args(%acc = %c0_i32) -> (i32) {
          %w1 = arith.addi %w, %c1 : index
          %w2 = arith.addi %w, %c2 : index
          %w3 = arith.addi %w, %c3 : index

          %n0 = arith.addi %neg_off, %w : index
          %n1 = arith.addi %neg_off, %w1 : index
          %n2 = arith.addi %neg_off, %w2 : index
          %n3 = arith.addi %neg_off, %w3 : index

          %nw0 = memref.load %rule_neg[%n0] : memref<?xi64>
          %nw1 = memref.load %rule_neg[%n1] : memref<?xi64>
          %nw2 = memref.load %rule_neg[%n2] : memref<?xi64>
          %nw3 = memref.load %rule_neg[%n3] : memref<?xi64>

          %lo0 = arith.trunci %nw0 : i64 to i32
          %nw0_hi = arith.shrui %nw0, %c32_i64 : i64
          %hi0 = arith.trunci %nw0_hi : i64 to i32
          %cl0 = math.ctpop %lo0 : i32
          %ch0 = math.ctpop %hi0 : i32
          %pc0 = arith.addi %cl0, %ch0 : i32

          %lo1 = arith.trunci %nw1 : i64 to i32
          %nw1_hi = arith.shrui %nw1, %c32_i64 : i64
          %hi1 = arith.trunci %nw1_hi : i64 to i32
          %cl1 = math.ctpop %lo1 : i32
          %ch1 = math.ctpop %hi1 : i32
          %pc1 = arith.addi %cl1, %ch1 : i32

          %lo2 = arith.trunci %nw2 : i64 to i32
          %nw2_hi = arith.shrui %nw2, %c32_i64 : i64
          %hi2 = arith.trunci %nw2_hi : i64 to i32
          %cl2 = math.ctpop %lo2 : i32
          %ch2 = math.ctpop %hi2 : i32
          %pc2 = arith.addi %cl2, %ch2 : i32

          %lo3 = arith.trunci %nw3 : i64 to i32
          %nw3_hi = arith.shrui %nw3, %c32_i64 : i64
          %hi3 = arith.trunci %nw3_hi : i64 to i32
          %cl3 = math.ctpop %lo3 : i32
          %ch3 = math.ctpop %hi3 : i32
          %pc3 = arith.addi %cl3, %ch3 : i32

          %s01 = arith.addi %pc0, %pc1 : i32
          %s23 = arith.addi %pc2, %pc3 : i32
          %s0123 = arith.addi %s01, %s23 : i32
          %acc_next = arith.addi %acc, %s0123 : i32
          scf.yield %acc_next : i32
        }

        // Scalar tail for neg_words % 4
        %fp = scf.for %w = %nw_vec to %neg_words step %c1 iter_args(%acc = %fp4) -> (i32) {
          %nidx = arith.addi %neg_off, %w : index
          %nw = memref.load %rule_neg[%nidx] : memref<?xi64>
          %lo = arith.trunci %nw : i64 to i32
          %nhi = arith.shrui %nw, %c32_i64 : i64
          %hi = arith.trunci %nhi : i64 to i32
          %plo = math.ctpop %lo : i32
          %phi = math.ctpop %hi : i32
          %pop = arith.addi %plo, %phi : i32
          %acc_next = arith.addi %acc, %pop : i32
          scf.yield %acc_next : i32
        }

        %rsz = memref.load %rule_sizes[%tid] : memref<?xi32>
        %tp_m_fp = arith.subi %tp, %fp : i32
        %gain = arith.subi %tp_m_fp, %rsz : i32

        memref.store %tp, %out_new_tp[%tid] : memref<?xi32>
        memref.store %fp, %out_fp[%tid] : memref<?xi32>
        memref.store %gain, %out_gain[%tid] : memref<?xi32>
      }
      gpu.return
    }

    // ------------------------------------------------------------------------
    // Kernel 2: Shared-Memory Tiled Parallel LFF Nogood Signature Screening
    // Grid: 1D over B candidate clauses (workgroup_size = 256)
    //   - Tiles K nogoods in 256-entry workgroup shared memory chunks (256x less
    //     global memory traffic across the block!)
    //   - Fused bitmask check `((npm & ~cpm) | (nhv & ~chv)) == 0`
    //   - Early-exit `scf.while` inside each tile once a hit is found
    // ------------------------------------------------------------------------
    gpu.func @ip_gpu_nogood_filter_batch(
      %cand_pmask  : memref<?xi64>,  // [B]
      %cand_hvsig  : memref<?xi64>,  // [B]
      %cand_nb     : memref<?xi32>,  // [B]
      %ng_pmask    : memref<?xi64>,  // [K]
      %ng_hvsig    : memref<?xi64>,  // [K]
      %ng_nb       : memref<?xi32>,  // [K]
      %out_hit     : memref<?xi32>,  // [B] (1 if any nogood signature matches, else 0)
      %num_cands   : index,
      %num_nogoods : index
    ) workgroup(
      %sm_pm : memref<256xi64, 3>,
      %sm_hv : memref<256xi64, 3>,
      %sm_nb : memref<256xi32, 3>
    ) kernel attributes {
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [256, 1, 1]>
    } {
      %bx = gpu.block_id x
      %bd = gpu.block_dim x
      %tx = gpu.thread_id x
      %base = arith.muli %bx, %bd : index
      %tid = arith.addi %base, %tx : index

      %c0 = arith.constant 0 : index
      %c1 = arith.constant 1 : index
      %c256 = arith.constant 256 : index
      %c0_i32 = arith.constant 0 : i32
      %c1_i32 = arith.constant 1 : i32
      %c0_i64 = arith.constant 0 : i64
      %neg1_i64 = arith.constant -1 : i64

      %in_bounds = arith.cmpi slt, %tid, %num_cands : index
      %cand:3 = scf.if %in_bounds -> (i64, i64, i32) {
        %cpm = memref.load %cand_pmask[%tid] : memref<?xi64>
        %chv = memref.load %cand_hvsig[%tid] : memref<?xi64>
        %cnb = memref.load %cand_nb[%tid] : memref<?xi32>
        %not_cpm = arith.xori %cpm, %neg1_i64 : i64
        %not_chv = arith.xori %chv, %neg1_i64 : i64
        scf.yield %not_cpm, %not_chv, %cnb : i64, i64, i32
      } else {
        scf.yield %c0_i64, %c0_i64, %c0_i32 : i64, i64, i32
      }

      // Tile across num_nogoods in chunks of 256 using cooperative shared memory loads
      %hit = scf.for %tile = %c0 to %num_nogoods step %c256 iter_args(%found = %c0_i32) -> (i32) {
        %gidx = arith.addi %tile, %tx : index
        %g_valid = arith.cmpi slt, %gidx, %num_nogoods : index
        scf.if %g_valid {
          %pm_g = memref.load %ng_pmask[%gidx] : memref<?xi64>
          %hv_g = memref.load %ng_hvsig[%gidx] : memref<?xi64>
          %nb_g = memref.load %ng_nb[%gidx] : memref<?xi32>
          memref.store %pm_g, %sm_pm[%tx] : memref<256xi64, 3>
          memref.store %hv_g, %sm_hv[%tx] : memref<256xi64, 3>
          memref.store %nb_g, %sm_nb[%tx] : memref<256xi32, 3>
        }
        gpu.barrier

        %rem = arith.subi %num_nogoods, %tile : index
        %lt_tile = arith.cmpi slt, %rem, %c256 : index
        %tlen = arith.select %lt_tile, %rem, %c256 : index

        %need_scan = arith.cmpi eq, %found, %c0_i32 : i32
        %do_scan = arith.andi %in_bounds, %need_scan : i1
        %tile_found = scf.if %do_scan -> (i32) {
          %wres:2 = scf.while (%k = %c0, %hf = %c0_i32) : (index, i32) -> (index, i32) {
            %k_lt = arith.cmpi slt, %k, %tlen : index
            %not_f = arith.cmpi eq, %hf, %c0_i32 : i32
            %cont = arith.andi %k_lt, %not_f : i1
            scf.condition(%cont) %k, %hf : index, i32
          } do {
          ^bb0(%k: index, %hf: i32):
            %nnb = memref.load %sm_nb[%k] : memref<256xi32, 3>
            %sz_ok = arith.cmpi sle, %nnb, %cand#2 : i32
            %npm = memref.load %sm_pm[%k] : memref<256xi64, 3>
            %nhv = memref.load %sm_hv[%k] : memref<256xi64, 3>
            %pdiff = arith.andi %npm, %cand#0 : i64
            %hdiff = arith.andi %nhv, %cand#1 : i64
            %diff = arith.ori %pdiff, %hdiff : i64
            %sig_ok = arith.cmpi eq, %diff, %c0_i64 : i64
            %ok = arith.andi %sz_ok, %sig_ok : i1
            %hf_next = arith.select %ok, %c1_i32, %hf : i32
            %k_next = arith.addi %k, %c1 : index
            scf.yield %k_next, %hf_next : index, i32
          }
          scf.yield %wres#1 : i32
        } else {
          scf.yield %found : i32
        }

        gpu.barrier
        scf.yield %tile_found : i32
      }

      scf.if %in_bounds {
        memref.store %hit, %out_hit[%tid] : memref<?xi32>
      }
      gpu.return
    }

    // ------------------------------------------------------------------------
    // Kernel 3: Parallel Ground-Example Hash-Indexed Fact Lookup
    // Grid: 1D over N ground examples (workgroup_size = 256)
    //   - Specialized arity-2 fast path: caches ea0/ea1 in registers, fully
    //     unrolls FNV-1a hash, zero redundant global `ex_args` reloads on collision
    //   - General arbitrary-arity fallback for arity != 2
    // ------------------------------------------------------------------------
    gpu.func @ip_gpu_batch_eval_facts(
      %ex_args     : memref<?xi32>,  // [N * arity] ground example argument term IDs
      %facts       : memref<?xi32>,  // [num_facts * arity] flat KB fact table
      %buckets     : memref<?xi32>,  // [bucket_mask + 1] chained hash bucket heads (-1 = empty)
      %next_chain  : memref<?xi32>,  // [num_facts] chained hash next pointers (-1 = end)
      %out_matched : memref<?xi32>,  // [N] (1 if example matches fact table, else 0)
      %num_exs     : index,
      %arity       : index,
      %bucket_mask : i64
    ) kernel attributes {
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [256, 1, 1]>
    } {
      %bx = gpu.block_id x
      %bd = gpu.block_dim x
      %tx = gpu.thread_id x
      %base = arith.muli %bx, %bd : index
      %tid = arith.addi %base, %tx : index

      %in_bounds = arith.cmpi slt, %tid, %num_exs : index
      scf.if %in_bounds {
        %c0 = arith.constant 0 : index
        %c1 = arith.constant 1 : index
        %c2 = arith.constant 2 : index
        %c0_i32 = arith.constant 0 : i32
        %c1_i32 = arith.constant 1 : i32
        %fnv_off = arith.constant -3750763034362895579 : i64 // 0xcbf29ce484222325
        %fnv_prm = arith.constant 1099511628211 : i64        // 0x100000001b3

        %is_ar2 = arith.cmpi eq, %arity, %c2 : index
        %matched = scf.if %is_ar2 -> (i32) {
          // Fast path for binary relations (arity == 2): register-cached ea0, ea1
          %ex_off2 = arith.muli %tid, %c2 : index
          %ex_off2_1 = arith.addi %ex_off2, %c1 : index
          %ea0 = memref.load %ex_args[%ex_off2] : memref<?xi32>
          %ea1 = memref.load %ex_args[%ex_off2_1] : memref<?xi32>

          %ea0_64 = arith.extui %ea0 : i32 to i64
          %ea1_64 = arith.extui %ea1 : i32 to i64
          %x0 = arith.xori %fnv_off, %ea0_64 : i64
          %m0 = arith.muli %x0, %fnv_prm : i64
          %x1 = arith.xori %m0, %ea1_64 : i64
          %h2 = arith.muli %x1, %fnv_prm : i64

          %b2_i64 = arith.andi %h2, %bucket_mask : i64
          %b2_idx = arith.index_cast %b2_i64 : i64 to index
          %head2 = memref.load %buckets[%b2_idx] : memref<?xi32>

          %res2:2 = scf.while (%cur = %head2, %found = %c0_i32) : (i32, i32) -> (i32, i32) {
            %valid = arith.cmpi sge, %cur, %c0_i32 : i32
            %not_found = arith.cmpi eq, %found, %c0_i32 : i32
            %cont = arith.andi %valid, %not_found : i1
            scf.condition(%cont) %cur, %found : i32, i32
          } do {
          ^bb0(%cur: i32, %found: i32):
            %cur_idx = arith.index_cast %cur : i32 to index
            %f_off0 = arith.muli %cur_idx, %c2 : index
            %f_off1 = arith.addi %f_off0, %c1 : index
            %fa0 = memref.load %facts[%f_off0] : memref<?xi32>
            %fa1 = memref.load %facts[%f_off1] : memref<?xi32>
            %eq0 = arith.cmpi eq, %ea0, %fa0 : i32
            %eq1 = arith.cmpi eq, %ea1, %fa1 : i32
            %both_eq = arith.andi %eq0, %eq1 : i1
            %hit2 = arith.select %both_eq, %c1_i32, %c0_i32 : i32
            %nxt = memref.load %next_chain[%cur_idx] : memref<?xi32>
            scf.yield %nxt, %hit2 : i32, i32
          }
          scf.yield %res2#1 : i32
        } else {
          // General arbitrary-arity path
          %ex_off = arith.muli %tid, %arity : index
          %h = scf.for %a = %c0 to %arity step %c1 iter_args(%hv = %fnv_off) -> (i64) {
            %eidx = arith.addi %ex_off, %a : index
            %arg_i32 = memref.load %ex_args[%eidx] : memref<?xi32>
            %arg_i64 = arith.extui %arg_i32 : i32 to i64
            %x = arith.xori %hv, %arg_i64 : i64
            %m = arith.muli %x, %fnv_prm : i64
            scf.yield %m : i64
          }

          %b_i64 = arith.andi %h, %bucket_mask : i64
          %b_idx = arith.index_cast %b_i64 : i64 to index
          %head = memref.load %buckets[%b_idx] : memref<?xi32>

          %res:2 = scf.while (%cur = %head, %found = %c0_i32) : (i32, i32) -> (i32, i32) {
            %valid = arith.cmpi sge, %cur, %c0_i32 : i32
            %not_found = arith.cmpi eq, %found, %c0_i32 : i32
            %cont = arith.andi %valid, %not_found : i1
            scf.condition(%cont) %cur, %found : i32, i32
          } do {
          ^bb0(%cur: i32, %found: i32):
            %cur_idx = arith.index_cast %cur : i32 to index
            %f_off = arith.muli %cur_idx, %arity : index
            %all_eq = scf.for %a = %c0 to %arity step %c1 iter_args(%eq = %c1_i32) -> (i32) {
              %eidx = arith.addi %ex_off, %a : index
              %fidx = arith.addi %f_off, %a : index
              %ea = memref.load %ex_args[%eidx] : memref<?xi32>
              %fa = memref.load %facts[%fidx] : memref<?xi32>
              %same = arith.cmpi eq, %ea, %fa : i32
              %eq_next = arith.select %same, %eq, %c0_i32 : i32
              scf.yield %eq_next : i32
            }
            %nxt = memref.load %next_chain[%cur_idx] : memref<?xi32>
            scf.yield %nxt, %all_eq : i32, i32
          }
          scf.yield %res#1 : i32
        }

        memref.store %matched, %out_matched[%tid] : memref<?xi32>
      }
      gpu.return
    }
  }
}
