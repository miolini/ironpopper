; ============================================================================
; IronPopper — tests/unit/test_all.ll
; 100% Pure LLVM IR Unit & Integration Test Suite.
; Verifies:
;   1. Arena allocator (alloc, calloc, save/restore, overflow check)
;   2. Dense bitset (set, get, popcount, popcount_and, is_subset)
;   3. End-to-end @ip_solve: grandparent (PI, Size: 7)
;   4. End-to-end @ip_solve: ancestor (Recursion, Size: 7)
;   5. End-to-end @ip_solve: robots (Compound terms + directions + builtins, Size: 4)
;   6. End-to-end @ip_solve: BK Horn-clause rules (Size: 3)
; ============================================================================

%IpArena = type { ptr, i64, i64 }
%IpSettings = type { i32, i32, i32, i32, i32, i32, i32, i32, i32, i32 }
%IpResult = type { i32, i32, i32, i32, i32, i32, i32, i32, i64, i64 }

declare i32  @ip_arena_init(ptr, ptr, i64)
declare ptr  @ip_arena_alloc(ptr, i64, i64)
declare ptr  @ip_arena_calloc(ptr, i64, i64)
declare i64  @ip_arena_save(ptr)
declare void @ip_arena_restore(ptr, i64)
declare i64  @ip_arena_used(ptr)

declare ptr  @ip_bitset_alloc(ptr, i32)
declare void @ip_bitset_set(ptr, i32)
declare i1   @ip_bitset_get(ptr, i32)
declare i32  @ip_bitset_popcount(ptr, i32)
declare i32  @ip_bitset_popcount_and(ptr, ptr, i32)
declare i1   @ip_bitset_is_subset(ptr, ptr, i32)

declare i32  @ip_solve(ptr, i64, ptr, i64, ptr, i64, ptr, ptr, i64, ptr, i64, ptr)
declare ptr  @malloc(i64)
declare void @free(ptr)
declare i32  @printf(ptr, ...)
declare void @llvm.memset.p0.i64(ptr nocapture writeonly, i8, i64, i1 immarg)

; Test 1: grandparent (PI)
@gp_exs  = private unnamed_addr constant [125 x i8] c"pos(grandparent(ann,amelia)).\0Apos(grandparent(steve,amelia)).\0Apos(grandparent(ann,spongebob)).\0Aneg(grandparent(amy,amelia)).\0A"
@gp_bk   = private unnamed_addr constant [161 x i8] c"mother(ann,amy).\0Amother(ann,andy).\0Amother(amy,amelia).\0Amother(linda,gavin).\0Afather(steve,amy).\0Afather(steve,andy).\0Afather(gavin,amelia).\0Afather(andy,spongebob).\0A"
@gp_bias = private unnamed_addr constant [79 x i8]  c"head_pred(grandparent,2).\0Abody_pred(mother,2).\0Abody_pred(father,2).\0Aenable_pi.\0A"

; Test 2: ancestor (Recursion)
@an_exs  = private unnamed_addr constant [120 x i8] c"pos(ancestor(a,b)).\0Apos(ancestor(b,c)).\0Apos(ancestor(a,d)).\0Apos(ancestor(b,d)).\0Aneg(ancestor(d,a)).\0Aneg(ancestor(c,a)).\0A"
@an_bk   = private unnamed_addr constant [39 x i8]  c"father(a,b).\0Amother(b,c).\0Afather(c,d).\0A"
@an_bias = private unnamed_addr constant [109 x i8] c"max_vars(3).\0Amax_body(2).\0Ahead_pred(ancestor,2).\0Abody_pred(father,2).\0Abody_pred(mother,2).\0Aenable_recursion.\0A"

; Test 3: robots (Compound terms + directions + builtins)
@rb_exs  = private unnamed_addr constant [92 x i8]  c"pos(f(w(0,0),w(2,1))).\0Apos(f(w(1,1),w(3,2))).\0Aneg(f(w(0,0),w(1,0))).\0Aneg(f(w(0,0),w(0,1))).\0A"
@rb_bk   = private unnamed_addr constant [2 x i8]   c"\0A\00"
@rb_bias = private unnamed_addr constant [127 x i8] c"head_pred(f,2).\0Abody_pred(up,2).\0Abody_pred(right,2).\0Adirection(f,(in,out)).\0Adirection(up,(in,out)).\0Adirection(right,(in,out)).\0A"

; Test 4: BK Horn-clause rules
@bk_exs  = private unnamed_addr constant [92 x i8]  c"pos(grandparent(ann,amelia)).\0Apos(grandparent(steve,amelia)).\0Aneg(grandparent(amy,amelia)).\0A"
@bk_bk   = private unnamed_addr constant [112 x i8] c"mother(ann,amy).\0Amother(amy,amelia).\0Afather(steve,amy).\0Aparent(A,B) :- mother(A,B).\0Aparent(A,B) :- father(A,B).\0A"
@bk_bias = private unnamed_addr constant [47 x i8]  c"head_pred(grandparent,2).\0Abody_pred(parent,2).\0A"

; Test 5: Functional list recursion (synthesis-droplast: empty(out), append_, spaced list normalization)
@dl_exs  = private unnamed_addr constant [113 x i8] c"pos(f([1, 2, 3],[1, 2])).\0Apos(f([4, 5, 6, 7],[4, 5, 6])).\0Aneg(f([1, 2, 3],[1, 2, 3])).\0Aneg(f([1, 2, 3],[2, 3])).\0A"
@dl_bias = private unnamed_addr constant [400 x i8] c"enable_recursion.\0Amax_body(4).\0Amax_vars(5).\0Ahead_pred(f,2).\0Abody_pred(head,2).\0Abody_pred(tail,2).\0Abody_pred(empty,1).\0Abody_pred(append_,3).\0Atype(f,(list,list)).\0Atype(head,(list,element)).\0Atype(tail,(list,list)).\0Atype(empty,(list,)).\0Atype(append_,(element,list,list)).\0Adirection(f,(in,out)).\0Adirection(head,(in,out)).\0Adirection(tail,(in,out)).\0Adirection(empty,(out,)).\0Adirection(append_,(in,in,out)).\0A"

@msg_pass = private unnamed_addr constant [85 x i8] c"test_all (100%% LLVM IR): PASS (arena, bitset, PI, rec, robots, bk_rules, droplast)\0A\00"
@msg_fail = private unnamed_addr constant [33 x i8] c"test_all (LLVM IR): FAIL at #%d\0A\00"

define i32 @main() {
entry:
  %mem = call ptr @malloc(i64 16777216) ; 16 MiB arena
  %out = call ptr @malloc(i64 65536)
  %set = alloca %IpSettings, align 8
  %res = alloca %IpResult, align 8
  %arena = alloca %IpArena, align 8

  ; ---- 1. Test Arena & Bitset ----
  %rc_a = call i32 @ip_arena_init(ptr %arena, ptr %mem, i64 4194304)
  %ok_a = icmp eq i32 %rc_a, 0
  br i1 %ok_a, label %t.arena2, label %fail.1

t.arena2:
  %mark = call i64 @ip_arena_save(ptr %arena)
  %p1 = call ptr @ip_arena_alloc(ptr %arena, i64 64, i64 16)
  %p1_ok = icmp ne ptr %p1, null
  %ov = call ptr @ip_arena_alloc(ptr %arena, i64 -1, i64 8) ; must fail overflow check
  %ov_ok = icmp eq ptr %ov, null
  %a_ok = and i1 %p1_ok, %ov_ok
  call void @ip_arena_restore(ptr %arena, i64 %mark)
  %used0 = call i64 @ip_arena_used(ptr %arena)
  %rest_ok = icmp eq i64 %used0, %mark
  %t1_ok = and i1 %a_ok, %rest_ok
  br i1 %t1_ok, label %t.bitset, label %fail.1

t.bitset:
  %bs1 = call ptr @ip_bitset_alloc(ptr %arena, i32 128)
  %bs2 = call ptr @ip_bitset_alloc(ptr %arena, i32 128)
  call void @ip_bitset_set(ptr %bs1, i32 3)
  call void @ip_bitset_set(ptr %bs1, i32 67)
  call void @ip_bitset_set(ptr %bs2, i32 3)
  call void @ip_bitset_set(ptr %bs2, i32 67)
  call void @ip_bitset_set(ptr %bs2, i32 100)
  %pc1 = call i32 @ip_bitset_popcount(ptr %bs1, i32 2)
  %pca = call i32 @ip_bitset_popcount_and(ptr %bs1, ptr %bs2, i32 2)
  %sub = call i1 @ip_bitset_is_subset(ptr %bs1, ptr %bs2, i32 2)
  %b_ok1 = icmp eq i32 %pc1, 2
  %b_ok2 = icmp eq i32 %pca, 2
  %b_ok3 = and i1 %b_ok1, %b_ok2
  %b_ok = and i1 %b_ok3, %sub
  br i1 %b_ok, label %t.pi, label %fail.2

  ; ---- 2. Test grandparent (PI, Size: 7) ----
t.pi:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_pi = call i32 @ip_solve(ptr @gp_exs, i64 125, ptr @gp_bk, i64 161, ptr @gp_bias, i64 79,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %p_tp1 = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 1
  %p_fp1 = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 4
  %p_sz1 = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 5
  %tp1 = load i32, ptr %p_tp1, align 4
  %fp1 = load i32, ptr %p_fp1, align 4
  %sz1 = load i32, ptr %p_sz1, align 4
  %pi_o1 = icmp eq i32 %rc_pi, 0
  %pi_o2 = icmp eq i32 %tp1, 3
  %pi_o3 = icmp eq i32 %fp1, 0
  %pi_o4 = icmp eq i32 %sz1, 7
  %pi_a = and i1 %pi_o1, %pi_o2
  %pi_b = and i1 %pi_o3, %pi_o4
  %pi_ok = and i1 %pi_a, %pi_b
  br i1 %pi_ok, label %t.rec, label %fail.3

  ; ---- 3. Test ancestor (Recursion, Size: 7) ----
t.rec:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_an = call i32 @ip_solve(ptr @an_exs, i64 120, ptr @an_bk, i64 39, ptr @an_bias, i64 109,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp2 = load i32, ptr %p_tp1, align 4
  %fp2 = load i32, ptr %p_fp1, align 4
  %sz2 = load i32, ptr %p_sz1, align 4
  %an_o1 = icmp eq i32 %rc_an, 0
  %an_o2 = icmp eq i32 %tp2, 4
  %an_o3 = icmp eq i32 %fp2, 0
  %an_o4 = icmp sle i32 %sz2, 10
  %an_a = and i1 %an_o1, %an_o2
  %an_b = and i1 %an_o3, %an_o4
  %an_ok = and i1 %an_a, %an_b
  br i1 %an_ok, label %t.robots, label %fail.4

  ; ---- 4. Test robots (Builtins + Directions + Compound terms, Size: 4) ----
t.robots:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_rb = call i32 @ip_solve(ptr @rb_exs, i64 92, ptr @rb_bk, i64 1, ptr @rb_bias, i64 127,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp3 = load i32, ptr %p_tp1, align 4
  %fp3 = load i32, ptr %p_fp1, align 4
  %sz3 = load i32, ptr %p_sz1, align 4
  %rb_o1 = icmp eq i32 %rc_rb, 0
  %rb_o2 = icmp eq i32 %tp3, 2
  %rb_o3 = icmp eq i32 %fp3, 0
  %rb_o4 = icmp eq i32 %sz3, 4
  %rb_a = and i1 %rb_o1, %rb_o2
  %rb_b = and i1 %rb_o3, %rb_o4
  %rb_ok = and i1 %rb_a, %rb_b
  br i1 %rb_ok, label %t.bkrules, label %fail.5

  ; ---- 5. Test BK Horn-clause rules (Size: 3) ----
t.bkrules:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_bk = call i32 @ip_solve(ptr @bk_exs, i64 92, ptr @bk_bk, i64 112, ptr @bk_bias, i64 47,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp4 = load i32, ptr %p_tp1, align 4
  %fp4 = load i32, ptr %p_fp1, align 4
  %sz4 = load i32, ptr %p_sz1, align 4
  %bk_o1 = icmp eq i32 %rc_bk, 0
  %bk_o2 = icmp eq i32 %tp4, 2
  %bk_o3 = icmp eq i32 %fp4, 0
  %bk_o4 = icmp eq i32 %sz4, 3
  %bk_a = and i1 %bk_o1, %bk_o2
  %bk_b = and i1 %bk_o3, %bk_o4
  %bk_ok = and i1 %bk_a, %bk_b
  br i1 %bk_ok, label %t.droplast, label %fail.6

  ; ---- 6. Test synthesis-droplast (Functional recursion + append_ + empty(out), Size: 8) ----
t.droplast:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_dl = call i32 @ip_solve(ptr @dl_exs, i64 113, ptr @rb_bk, i64 1, ptr @dl_bias, i64 400,
                              ptr %set, ptr %mem, i64 16777216, ptr %out, i64 65536, ptr %res)
  %tp5 = load i32, ptr %p_tp1, align 4
  %fp5 = load i32, ptr %p_fp1, align 4
  %sz5 = load i32, ptr %p_sz1, align 4
  %dl_o1 = icmp eq i32 %rc_dl, 0
  %dl_o2 = icmp eq i32 %tp5, 2
  %dl_o3 = icmp eq i32 %fp5, 0
  %dl_o4 = icmp eq i32 %sz5, 8
  %dl_a = and i1 %dl_o1, %dl_o2
  %dl_b = and i1 %dl_o3, %dl_o4
  %dl_ok = and i1 %dl_a, %dl_b
  br i1 %dl_ok, label %pass, label %fail.7

pass:
  %pp = call i32 (ptr, ...) @printf(ptr @msg_pass)
  call void @free(ptr %out)
  call void @free(ptr %mem)
  ret i32 0

fail.1:
  %pf1 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 1)
  ret i32 1
fail.2:
  %pf2 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 2)
  ret i32 2
fail.3:
  %pf3 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 3)
  ret i32 3
fail.4:
  %pf4 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 4)
  ret i32 4
fail.5:
  %pf5 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 5)
  ret i32 5
fail.6:
  %pf6 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 6)
  ret i32 6
fail.7:
  %pf7 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 7)
  ret i32 7
}
