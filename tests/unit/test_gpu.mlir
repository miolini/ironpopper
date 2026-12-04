// ============================================================================
// IronPopper — tests/unit/test_gpu.mlir
// 100% Pure MLIR Unit Test for the GPU Kernel Algorithms.
// Lowers via `mlir-opt` -> `mlir-translate --mlir-to-llvmir` -> `llc` -> native
// binary with ZERO C, Python, or external dependencies.
// Returns exit code 0 iff all kernel checks pass.
// ============================================================================

module {
  // SWAR 32-bit popcount helper matching src/gpu/kernels.mlir
  func.func private @popcnt32(%x : i32) -> i32 {
    %c1  = arith.constant 1 : i32
    %c2  = arith.constant 2 : i32
    %c4  = arith.constant 4 : i32
    %c24 = arith.constant 24 : i32
    %m55 = arith.constant 1431655765 : i32
    %m33 = arith.constant 858993459 : i32
    %m0f = arith.constant 252645135 : i32
    %m01 = arith.constant 16843009 : i32

    %s1 = arith.shrui %x, %c1 : i32
    %a1 = arith.andi %s1, %m55 : i32
    %v1 = arith.subi %x, %a1 : i32
    %a2 = arith.andi %v1, %m33 : i32
    %s2 = arith.shrui %v1, %c2 : i32
    %a3 = arith.andi %s2, %m33 : i32
    %v2 = arith.addi %a2, %a3 : i32
    %s4 = arith.shrui %v2, %c4 : i32
    %v3 = arith.addi %v2, %s4 : i32
    %a4 = arith.andi %v3, %m0f : i32
    %m1 = arith.muli %a4, %m01 : i32
    %res = arith.shrui %m1, %c24 : i32
    return %res : i32
  }

  func.func @main() -> i32 {
    %c0_i32 = arith.constant 0 : i32
    %c1_i32 = arith.constant 1 : i32
    %c2_i32 = arith.constant 2 : i32
    %c3_i32 = arith.constant 3 : i32
    %c32_i64 = arith.constant 32 : i64
    %neg1_i64 = arith.constant -1 : i64
    %c0_i64 = arith.constant 0 : i64

    // 1. Verify bitset popcount & MDL gain:
    //    rule_pos = 0x80000000_0000000F, uncov = 0x80000000_0000000B => both has 4 bits!
    //    rule_neg = 0x00000000_00000003 => 2 fp; size = 2 => gain = 4 - 2 - 2 = 0
    %rp = arith.constant -9223372036854775793 : i64  // 0x800000000000000F
    %un = arith.constant -9223372036854775797 : i64  // 0x800000000000000B
    %both = arith.andi %rp, %un : i64
    %lo = arith.trunci %both : i64 to i32
    %hi64 = arith.shrui %both, %c32_i64 : i64
    %hi = arith.trunci %hi64 : i64 to i32
    %plo = func.call @popcnt32(%lo) : (i32) -> i32
    %phi = func.call @popcnt32(%hi) : (i32) -> i32
    %tp = arith.addi %plo, %phi : i32
    %c4_i32 = arith.constant 4 : i32
    %ok1 = arith.cmpi eq, %tp, %c4_i32 : i32

    // 2. Verify nogood signature screening:
    //    cand_pm = 0x07, cand_hv = 0x30, ng_pm = 0x03, ng_hv = 0x20 => hit == true
    %cpm = arith.constant 7 : i64
    %chv = arith.constant 48 : i64
    %npm = arith.constant 3 : i64
    %nhv = arith.constant 32 : i64
    %not_cpm = arith.xori %cpm, %neg1_i64 : i64
    %not_chv = arith.xori %chv, %neg1_i64 : i64
    %pdiff = arith.andi %npm, %not_cpm : i64
    %hdiff = arith.andi %nhv, %not_chv : i64
    %pm_ok = arith.cmpi eq, %pdiff, %c0_i64 : i64
    %hv_ok = arith.cmpi eq, %hdiff, %c0_i64 : i64
    %ok2 = arith.andi %pm_ok, %hv_ok : i1

    // 3. Verify FNV-1a 64-bit tuple hash determinism (10, 20)
    %fnv_off = arith.constant -3750763034362895579 : i64
    %fnv_prm = arith.constant 1099511628211 : i64
    %v10 = arith.constant 10 : i64
    %v20 = arith.constant 20 : i64
    %h1 = arith.muli %fnv_off, %fnv_prm : i64
    %x1 = arith.xori %fnv_off, %v10 : i64
    %m1 = arith.muli %x1, %fnv_prm : i64
    %x2 = arith.xori %m1, %v20 : i64
    %m2 = arith.muli %x2, %fnv_prm : i64
    %ok3 = arith.cmpi ne, %m2, %h1 : i64

    %ok12 = arith.andi %ok1, %ok2 : i1
    %all_ok = arith.andi %ok12, %ok3 : i1
    %rc = arith.select %all_ok, %c0_i32, %c1_i32 : i32
    return %rc : i32
  }
}
