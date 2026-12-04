// ============================================================================
// IronPopper — src/gpu/kernels.mlir
// Portable GPU compute kernels in target-agnostic MLIR (`gpu` + `arith` +
// `scf` + `math` + `memref` dialects).
//
// Lowers cleanly from this single source to:
//   1. SPIR-V binary (.spv)      -> Vulkan / OpenCL / WebGPU / Metal (MoltenVK)
//   2. NVIDIA PTX (.ptx, sm_80)  -> CUDA GPUs via NVVM
//   3. AMD GCN (.s, gfx1100)     -> ROCm GPUs via ROCDL
//   4. Native CPU (.o)           -> Reference verification harness
//
// Kernels:
//   - ip_gpu_bitset_score_batch:
//       Parallel combiner / joiner rule scoring across M candidate rules.
//       Computes new_tp = popcount(rule_pos & uncovered_pos),
//                fp     = popcount(rule_neg),
//                gain   = new_tp - fp - rule_size.
//   - ip_gpu_nogood_filter_batch:
//       Parallel LFF nogood signature screening across B candidate clauses
//       against K nogoods using (pred_mask, hv_sig, num_body) bitmasks.
//   - ip_gpu_batch_eval_facts:
//       Parallel ground-example evaluation across N ground examples against
//       a flat fact hash table using FNV-1a tuple hashing (matching kb.ll).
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
    // Grid: 1D over M candidate rules (tid = block_id.x * block_dim.x + thread_id.x)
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
    ) kernel attributes {
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [64, 1, 1]>
    } {
      %bx = gpu.block_id x
      %bd = gpu.block_dim x
      %tx = gpu.thread_id x
      %base = arith.muli %bx, %bd : index
      %tid = arith.addi %base, %tx : index

      %in_bounds = arith.cmpi slt, %tid, %num_rules : index
      scf.if %in_bounds {
        %c0 = arith.constant 0 : index
        %c1 = arith.constant 1 : index
        %c0_i32 = arith.constant 0 : i32
        %c1_i32 = arith.constant 1 : i32
        %c2_i32 = arith.constant 2 : i32
        %c4_i32 = arith.constant 4 : i32
        %c24_i32 = arith.constant 24 : i32
        %c32_i64 = arith.constant 32 : i64
        %m55 = arith.constant 1431655765 : i32  // 0x55555555
        %m33 = arith.constant 858993459 : i32   // 0x33333333
        %m0f = arith.constant 252645135 : i32   // 0x0f0f0f0f
        %m01 = arith.constant 16843009 : i32    // 0x01010101

        // Compute new_tp = sum_w popcount(rule_pos[tid * pos_words + w] & uncovered_pos[w])
        // Pure branchless 32-bit SWAR popcount lowers cleanly to SPIR-V, NVPTX, AMDGPU, and CPU.
        %pos_off = arith.muli %tid, %pos_words : index
        %tp = scf.for %w = %c0 to %pos_words step %c1 iter_args(%acc = %c0_i32) -> (i32) {
          %pidx = arith.addi %pos_off, %w : index
          %rw = memref.load %rule_pos[%pidx] : memref<?xi64>
          %uw = memref.load %uncovered_pos[%w] : memref<?xi64>
          %both = arith.andi %rw, %uw : i64
          %lo0 = arith.trunci %both : i64 to i32
          %lo1 = arith.shrui %lo0, %c1_i32 : i32
          %lo2 = arith.andi %lo1, %m55 : i32
          %lo3 = arith.subi %lo0, %lo2 : i32
          %lo4 = arith.andi %lo3, %m33 : i32
          %lo5 = arith.shrui %lo3, %c2_i32 : i32
          %lo6 = arith.andi %lo5, %m33 : i32
          %lo7 = arith.addi %lo4, %lo6 : i32
          %lo8 = arith.shrui %lo7, %c4_i32 : i32
          %lo9 = arith.addi %lo7, %lo8 : i32
          %lo10 = arith.andi %lo9, %m0f : i32
          %lo11 = arith.muli %lo10, %m01 : i32
          %plo = arith.shrui %lo11, %c24_i32 : i32

          %hi64 = arith.shrui %both, %c32_i64 : i64
          %hi0 = arith.trunci %hi64 : i64 to i32
          %hi1 = arith.shrui %hi0, %c1_i32 : i32
          %hi2 = arith.andi %hi1, %m55 : i32
          %hi3 = arith.subi %hi0, %hi2 : i32
          %hi4 = arith.andi %hi3, %m33 : i32
          %hi5 = arith.shrui %hi3, %c2_i32 : i32
          %hi6 = arith.andi %hi5, %m33 : i32
          %hi7 = arith.addi %hi4, %hi6 : i32
          %hi8 = arith.shrui %hi7, %c4_i32 : i32
          %hi9 = arith.addi %hi7, %hi8 : i32
          %hi10 = arith.andi %hi9, %m0f : i32
          %hi11 = arith.muli %hi10, %m01 : i32
          %phi = arith.shrui %hi11, %c24_i32 : i32

          %pop = arith.addi %plo, %phi : i32
          %acc_next = arith.addi %acc, %pop : i32
          scf.yield %acc_next : i32
        }

        // Compute fp = sum_w popcount(rule_neg[tid * neg_words + w])
        %neg_off = arith.muli %tid, %neg_words : index
        %fp = scf.for %w = %c0 to %neg_words step %c1 iter_args(%acc = %c0_i32) -> (i32) {
          %nidx = arith.addi %neg_off, %w : index
          %nw = memref.load %rule_neg[%nidx] : memref<?xi64>
          %lo0 = arith.trunci %nw : i64 to i32
          %lo1 = arith.shrui %lo0, %c1_i32 : i32
          %lo2 = arith.andi %lo1, %m55 : i32
          %lo3 = arith.subi %lo0, %lo2 : i32
          %lo4 = arith.andi %lo3, %m33 : i32
          %lo5 = arith.shrui %lo3, %c2_i32 : i32
          %lo6 = arith.andi %lo5, %m33 : i32
          %lo7 = arith.addi %lo4, %lo6 : i32
          %lo8 = arith.shrui %lo7, %c4_i32 : i32
          %lo9 = arith.addi %lo7, %lo8 : i32
          %lo10 = arith.andi %lo9, %m0f : i32
          %lo11 = arith.muli %lo10, %m01 : i32
          %plo = arith.shrui %lo11, %c24_i32 : i32

          %hi64 = arith.shrui %nw, %c32_i64 : i64
          %hi0 = arith.trunci %hi64 : i64 to i32
          %hi1 = arith.shrui %hi0, %c1_i32 : i32
          %hi2 = arith.andi %hi1, %m55 : i32
          %hi3 = arith.subi %hi0, %hi2 : i32
          %hi4 = arith.andi %hi3, %m33 : i32
          %hi5 = arith.shrui %hi3, %c2_i32 : i32
          %hi6 = arith.andi %hi5, %m33 : i32
          %hi7 = arith.addi %hi4, %hi6 : i32
          %hi8 = arith.shrui %hi7, %c4_i32 : i32
          %hi9 = arith.addi %hi7, %hi8 : i32
          %hi10 = arith.andi %hi9, %m0f : i32
          %hi11 = arith.muli %hi10, %m01 : i32
          %phi = arith.shrui %hi11, %c24_i32 : i32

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
    // Kernel 2: Parallel LFF Nogood Signature Screening
    // Grid: 1D over B candidate clauses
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
    ) kernel attributes {
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [64, 1, 1]>
    } {
      %bx = gpu.block_id x
      %bd = gpu.block_dim x
      %tx = gpu.thread_id x
      %base = arith.muli %bx, %bd : index
      %tid = arith.addi %base, %tx : index

      %in_bounds = arith.cmpi slt, %tid, %num_cands : index
      scf.if %in_bounds {
        %c0 = arith.constant 0 : index
        %c1 = arith.constant 1 : index
        %c0_i32 = arith.constant 0 : i32
        %c1_i32 = arith.constant 1 : i32
        %c0_i64 = arith.constant 0 : i64
        %neg1_i64 = arith.constant -1 : i64

        %cpm = memref.load %cand_pmask[%tid] : memref<?xi64>
        %chv = memref.load %cand_hvsig[%tid] : memref<?xi64>
        %cnb = memref.load %cand_nb[%tid] : memref<?xi32>
        %not_cpm = arith.xori %cpm, %neg1_i64 : i64
        %not_chv = arith.xori %chv, %neg1_i64 : i64

        %hit = scf.for %k = %c0 to %num_nogoods step %c1 iter_args(%found = %c0_i32) -> (i32) {
          %nnb = memref.load %ng_nb[%k] : memref<?xi32>
          %sz_ok = arith.cmpi sle, %nnb, %cnb : i32
          %npm = memref.load %ng_pmask[%k] : memref<?xi64>
          %pdiff = arith.andi %npm, %not_cpm : i64
          %pm_ok = arith.cmpi eq, %pdiff, %c0_i64 : i64
          %nhv = memref.load %ng_hvsig[%k] : memref<?xi64>
          %hdiff = arith.andi %nhv, %not_chv : i64
          %hv_ok = arith.cmpi eq, %hdiff, %c0_i64 : i64
          %ok1 = arith.andi %sz_ok, %pm_ok : i1
          %ok = arith.andi %ok1, %hv_ok : i1
          %next = arith.select %ok, %c1_i32, %found : i32
          scf.yield %next : i32
        }
        memref.store %hit, %out_hit[%tid] : memref<?xi32>
      }
      gpu.return
    }

    // ------------------------------------------------------------------------
    // Kernel 3: Parallel Ground-Example Hash-Indexed Fact Lookup
    // Grid: 1D over N ground examples (e.g. 100,000+ examples in IGGP/IMDB)
    // Uses the exact same FNV-1a 64-bit tuple hash as `src/kb/kb.ll`.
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
      spirv.entry_point_abi = #spirv.entry_point_abi<workgroup_size = [64, 1, 1]>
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
        %c0_i32 = arith.constant 0 : i32
        %c1_i32 = arith.constant 1 : i32
        %fnv_off = arith.constant -3750763034362895579 : i64 // 0xcbf29ce484222325
        %fnv_prm = arith.constant 1099511628211 : i64        // 0x100000001b3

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

        // Traverse chained hash bucket until match or -1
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

        memref.store %res#1, %out_matched[%tid] : memref<?xi32>
      }
      gpu.return
    }
  }
}
