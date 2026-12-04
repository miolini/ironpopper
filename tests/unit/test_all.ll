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

; Test 6: 2-recursive 3-clause program with unary KB fact empty([]) + prepend (synthesis-filter)
@flt_exs  = private unnamed_addr constant [126 x i8] c"pos(f([2,3,4],[2,4])).\0Apos(f([1,6],[6])).\0Apos(f([3,5],[])).\0Aneg(f([2,3,4],[2,3,4])).\0Aneg(f([1,6],[1,6])).\0Aneg(f([2,3,4],[])).\0A"
@flt_bk   = private unnamed_addr constant [11 x i8]  c"empty([]).\0A"
@flt_bias = private unnamed_addr constant [581 x i8] c"enable_recursion.\0Amax_body(5).\0Amax_vars(5).\0Ahead_pred(f,2).\0Abody_pred(head,2).\0Abody_pred(tail,2).\0Abody_pred(empty,1).\0Abody_pred(even,1).\0Abody_pred(odd,1).\0Abody_pred(prepend,3).\0Atype(f,(list,list)).\0Atype(head,(list,element)).\0Atype(tail,(list,list)).\0Atype(empty,(list,)).\0Atype(even,(element,)).\0Atype(odd,(element,)).\0Atype(prepend,(element,list,list)).\0Adirection(f,(in,out)).\0Adirection(head,(in,out)).\0Adirection(tail,(in,out)).\0Adirection(empty,(out,)).\0Adirection(even,(in,)).\0Adirection(odd,(in,)).\0Adirection(prepend,(in,in,out)).\0Aonly_once(head).\0Aonly_once(tail).\0Aonly_once(prepend).\0A"

; Test 7: Noisy MDL + Recursion (noisy-dropk: 11 clean pos + 1 noisy pos, 5 clean neg + 1 noisy neg)
@nr_exs  = private unnamed_addr constant [450 x i8] c"pos(f([1,2,3],1,[2,3])).\0Apos(f([3,4,5],1,[4,5])).\0Apos(f([5,6,7],1,[6,7])).\0Apos(f([7,8],1,[8])).\0Apos(f([9,10],1,[10])).\0Apos(f([4,5,6],2,[6])).\0Apos(f([1,2,3,4],2,[3,4])).\0Apos(f([5,6,7,8],2,[7,8])).\0Apos(f([2,4,6,8],2,[6,8])).\0Apos(f([3,5,7,9],2,[7,9])).\0Apos(f([1,3,5,7],2,[5,7])).\0Apos(f([1,2],1,[1,2])).\0Aneg(f([1,2,3],1,[1,2,3])).\0Aneg(f([4,5,6],2,[5,6])).\0Aneg(f([5,6,7],2,[6,7])).\0Aneg(f([7,8],1,[7,8])).\0Aneg(f([9,10],1,[9,10])).\0Aneg(f([2,3,4],1,[3,4])).\0A"
@nr_bias = private unnamed_addr constant [320 x i8] c"enable_recursion.\0Amax_body(3).\0Amax_vars(5).\0Ahead_pred(f,3).\0Abody_pred(tail,2).\0Abody_pred(decrement,2).\0Abody_pred(one,1).\0Atype(f,(list,int,list)).\0Atype(tail,(list,list)).\0Atype(decrement,(int,int)).\0Atype(one,(int,)).\0Adirection(f,(in,in,out)).\0Adirection(tail,(in,out)).\0Adirection(decrement,(in,out)).\0Adirection(one,(in,)).\0A"

; Test 8: Joiner (-j)
@jn_exs  = private unnamed_addr constant [52 x i8]  c"pos(f(a,b)).\0Apos(f(c,d)).\0Aneg(f(a,d)).\0Aneg(f(c,b)).\0A"
@jn_bk   = private unnamed_addr constant [56 x i8]  c"p(a,x).\0Ap(c,y).\0Aq(x,b).\0Aq(y,d).\0Ar(a).\0Ar(c).\0As(b).\0As(d).\0A"
@jn_bias = private unnamed_addr constant [106 x i8] c"max_body(2).\0Amax_vars(3).\0Ahead_pred(f,2).\0Abody_pred(p,2).\0Abody_pred(q,2).\0Abody_pred(r,1).\0Abody_pred(s,1).\0A"

; Test 9: non_datalog.
@nd_exs  = private unnamed_addr constant [39 x i8]  c"pos(f(a,x)).\0Apos(f(a,y)).\0Aneg(f(b,x)).\0A"
@nd_bk   = private unnamed_addr constant [9 x i8]   c"good(a).\0A"
@nd_bias = private unnamed_addr constant [48 x i8]  c"non_datalog.\0Ahead_pred(f,2).\0Abody_pred(good,1).\0A"

; Test 10: --all-opt & max_literals(1).
@ao_exs  = private unnamed_addr constant [26 x i8]  c"pos(f(a,b)).\0Aneg(f(b,a)).\0A"
@ao_bk   = private unnamed_addr constant [16 x i8]  c"p(a,b).\0Aq(a,b).\0A"
@ao_bias = private unnamed_addr constant [48 x i8]  c"head_pred(f,2).\0Abody_pred(p,2).\0Abody_pred(q,2).\0A"
@ml_bias = private unnamed_addr constant [49 x i8]  c"max_literals(1).\0Ahead_pred(f,2).\0Abody_pred(p,2).\0A"

; Test 11: Prolog BK extensions (\+ NAF, ! red cut, =, is arithmetic)
@pb_exs  = private unnamed_addr constant [68 x i8]  c"pos(f(a,m1)).\0Apos(f(b,f2)).\0Apos(f(c,2)).\0Aneg(f(a,f1)).\0Aneg(f(c,3)).\0A"
@pb_bk   = private unnamed_addr constant [192 x i8] c"person(a).\0Aperson(b).\0Amother(a,m1).\0Afather(a,f1).\0Afather(b,f2).\0Anum(c,1).\0Aonly_m(X,Y) :- mother(X,Z), !, Y = Z.\0Aonly_m(X,Y) :- \5C+ mother(X,_), father(X,Y).\0Aplus1(X,Y) :- num(X,N), Y is N + 1.\0A"
@pb_bias = private unnamed_addr constant [57 x i8]  c"head_pred(f,2).\0Abody_pred(only_m,2).\0Abody_pred(plus1,2).\0A"

; Test 12: Clingo ASP integrity constraint in bias.pl
@asp_bk   = private unnamed_addr constant [8 x i8]  c"p(a,b).\0A"
@asp_bias = private unnamed_addr constant [58 x i8] c"head_pred(f,2).\0Abody_pred(p,2).\0A:- body_literal(_,p,_,_).\0A"

; Test 13: magic_value constant learning
@mg_exs  = private unnamed_addr constant [62 x i8]  c"pos(f(a,red)).\0Apos(f(b,red)).\0Aneg(f(a,blue)).\0Aneg(f(b,blue)).\0A"
@mg_bk   = private unnamed_addr constant [50 x i8]  c"has(a,red).\0Ahas(b,red).\0Ahas(a,blue).\0Ahas(b,blue).\0A"
@mg_bias = private unnamed_addr constant [54 x i8]  c"head_pred(f,2).\0Abody_pred(has,2).\0Amagic_value(has,1).\0A"

; Test 14: Multi-level PI (inv1 + inv2, 3-hop greatgrandparent, Size: 10)
@pi2_exs  = private unnamed_addr constant [60 x i8] c"pos(ggp(a,d)).\0Apos(ggp(b,e)).\0Aneg(ggp(a,c)).\0Aneg(ggp(d,a)).\0A"
@pi2_bk   = private unnamed_addr constant [52 x i8] c"mother(a,b).\0Afather(b,c).\0Amother(c,d).\0Afather(d,e).\0A"
@pi2_bias = private unnamed_addr constant [97 x i8] c"max_vars(3).\0Amax_body(2).\0Ahead_pred(ggp,2).\0Abody_pred(mother,2).\0Abody_pred(father,2).\0Aenable_pi.\0A"

; Test 15: Float arithmetic/comparisons + findall/3 in BK rules
@ff_exs  = private unnamed_addr constant [63 x i8]  c"pos(f(a,[x,y])).\0Apos(f(b,3.75)).\0Aneg(f(a,[x])).\0Aneg(f(b,2.5)).\0A"
@ff_bk   = private unnamed_addr constant [122 x i8] c"edge(a,x).\0Aedge(a,y).\0Aval(b,2.5).\0Aall_e(X,L) :- findall(Y, edge(X,Y), L).\0Ascaled(X,Z) :- val(X,V), Z is V * 1.5, Z > 3.0.\0A"
@ff_bias = private unnamed_addr constant [57 x i8]  c"head_pred(f,2).\0Abody_pred(all_e,2).\0Abody_pred(scaled,2).\0A"

@msg_pass = private unnamed_addr constant [187 x i8] c"test_all (100%% LLVM IR): PASS (17 tests: arena, bitset, PI, rec, robots, bk_rules, droplast, filter, noisy_rec, joiner, non_datalog, all_opt, prolog_bk, asp, magic, pi2, float_findall)\0A\00"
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
  br i1 %dl_ok, label %t.filter, label %fail.7

  ; ---- 7. Test synthesis-filter (2-recursive 3-clause + empty([]) KB fact + prepend, Size: 14) ----
t.filter:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_fl = call i32 @ip_solve(ptr @flt_exs, i64 126, ptr @flt_bk, i64 11, ptr @flt_bias, i64 581,
                              ptr %set, ptr %mem, i64 16777216, ptr %out, i64 65536, ptr %res)
  %tp6 = load i32, ptr %p_tp1, align 4
  %fp6 = load i32, ptr %p_fp1, align 4
  %sz6 = load i32, ptr %p_sz1, align 4
  %fl_o1 = icmp eq i32 %rc_fl, 0
  %fl_o2 = icmp eq i32 %tp6, 3
  %fl_o3 = icmp eq i32 %fp6, 0
  %fl_o4 = icmp sle i32 %sz6, 14
  %fl_a = and i1 %fl_o1, %fl_o2
  %fl_b = and i1 %fl_o3, %fl_o4
  %fl_ok = and i1 %fl_a, %fl_b
  br i1 %fl_ok, label %t.noisy_rec, label %fail.8

  ; ---- 8. Test noisy-dropk (Noisy MDL + Recursion, TP:11, FP:1, Size:7) ----
t.noisy_rec:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %p_sn = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 3
  store i32 1, ptr %p_sn, align 4
  %rc_nr = call i32 @ip_solve(ptr @nr_exs, i64 450, ptr @rb_bk, i64 1, ptr @nr_bias, i64 320,
                              ptr %set, ptr %mem, i64 16777216, ptr %out, i64 65536, ptr %res)
  %tp7 = load i32, ptr %p_tp1, align 4
  %fp7 = load i32, ptr %p_fp1, align 4
  %sz7 = load i32, ptr %p_sz1, align 4
  %nr_o1 = icmp eq i32 %rc_nr, 0
  %nr_o2 = icmp eq i32 %tp7, 11
  %nr_o3 = icmp eq i32 %fp7, 1
  %nr_o4 = icmp eq i32 %sz7, 7
  %nr_a = and i1 %nr_o1, %nr_o2
  %nr_b = and i1 %nr_o3, %nr_o4
  %nr_ok = and i1 %nr_a, %nr_b
  br i1 %nr_ok, label %t.joiner, label %fail.9

  ; ---- 9. Test joiner (-j, TP:2, FP:0) ----
t.joiner:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %p_sf = getelementptr inbounds %IpSettings, ptr %set, i32 0, i32 9
  store i32 1, ptr %p_sf, align 4
  %rc_jn = call i32 @ip_solve(ptr @jn_exs, i64 52, ptr @jn_bk, i64 56, ptr @jn_bias, i64 106,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp8 = load i32, ptr %p_tp1, align 4
  %fp8 = load i32, ptr %p_fp1, align 4
  %jn_o1 = icmp eq i32 %rc_jn, 0
  %jn_o2 = icmp eq i32 %tp8, 2
  %jn_o3 = icmp eq i32 %fp8, 0
  %jn_a = and i1 %jn_o1, %jn_o2
  %jn_ok = and i1 %jn_a, %jn_o3
  br i1 %jn_ok, label %t.non_datalog, label %fail.10

  ; ---- 10. Test non_datalog. (TP:2, FP:0, Size:2) ----
t.non_datalog:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_nd = call i32 @ip_solve(ptr @nd_exs, i64 39, ptr @nd_bk, i64 9, ptr @nd_bias, i64 48,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp9 = load i32, ptr %p_tp1, align 4
  %fp9 = load i32, ptr %p_fp1, align 4
  %sz9 = load i32, ptr %p_sz1, align 4
  %nd_o1 = icmp eq i32 %rc_nd, 0
  %nd_o2 = icmp eq i32 %tp9, 2
  %nd_o3 = icmp eq i32 %fp9, 0
  %nd_o4 = icmp eq i32 %sz9, 2
  %nd_a = and i1 %nd_o1, %nd_o2
  %nd_b = and i1 %nd_o3, %nd_o4
  %nd_ok = and i1 %nd_a, %nd_b
  br i1 %nd_ok, label %t.allopt, label %fail.11

  ; ---- 11. Test --all-opt & max_literals(1). ----
t.allopt:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  store i32 2, ptr %p_sf, align 4 ; flags = 2 (--all-opt)
  %rc_ao = call i32 @ip_solve(ptr @ao_exs, i64 26, ptr @ao_bk, i64 16, ptr @ao_bias, i64 48,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %p_olen = getelementptr inbounds %IpResult, ptr %res, i32 0, i32 8
  %olen_ao = load i64, ptr %p_olen, align 8
  %ao_ok1 = icmp eq i32 %rc_ao, 0
  %ao_ok2 = icmp ugt i64 %olen_ao, 30 ; 2 solutions separated by "---\n"
  %ao_ok = and i1 %ao_ok1, %ao_ok2
  br i1 %ao_ok, label %t.max_lits, label %fail.12

t.max_lits:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_ml = call i32 @ip_solve(ptr @ao_exs, i64 26, ptr @ao_bk, i64 16, ptr @ml_bias, i64 49,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %ml_ok = icmp eq i32 %rc_ml, 5 ; IP_ERR_UNSAT because min size is 2 > max_literals(1)
  br i1 %ml_ok, label %t.prolog_bk, label %fail.12

  ; ---- 12. Test Prolog BK extensions (\+ NAF, ! cut, =, is arithmetic) ----
t.prolog_bk:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_pb = call i32 @ip_solve(ptr @pb_exs, i64 68, ptr @pb_bk, i64 192, ptr @pb_bias, i64 57,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp10 = load i32, ptr %p_tp1, align 4
  %fp10 = load i32, ptr %p_fp1, align 4
  %sz10 = load i32, ptr %p_sz1, align 4
  %pb_o1 = icmp eq i32 %rc_pb, 0
  %pb_o2 = icmp eq i32 %tp10, 3
  %pb_o3 = icmp eq i32 %fp10, 0
  %pb_o4 = icmp eq i32 %sz10, 4
  %pb_a = and i1 %pb_o1, %pb_o2
  %pb_b = and i1 %pb_o3, %pb_o4
  %pb_ok = and i1 %pb_a, %pb_b
  br i1 %pb_ok, label %t.asp_cons, label %fail.13

  ; ---- 13. Test Clingo ASP integrity constraints in bias.pl ----
t.asp_cons:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_asp = call i32 @ip_solve(ptr @ao_exs, i64 26, ptr @asp_bk, i64 8, ptr @asp_bias, i64 58,
                               ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %asp_ok = icmp eq i32 %rc_asp, 5 ; p is forbidden by :- body_literal(_,p,_,_).
  br i1 %asp_ok, label %t.magic_val, label %fail.14

  ; ---- 14. Test magic_value constant learning (TP:2, FP:0, Size:3) ----
t.magic_val:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_mg = call i32 @ip_solve(ptr @mg_exs, i64 62, ptr @mg_bk, i64 50, ptr @mg_bias, i64 54,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp11 = load i32, ptr %p_tp1, align 4
  %fp11 = load i32, ptr %p_fp1, align 4
  %sz11 = load i32, ptr %p_sz1, align 4
  %mg_o1 = icmp eq i32 %rc_mg, 0
  %mg_o2 = icmp eq i32 %tp11, 2
  %mg_o3 = icmp eq i32 %fp11, 0
  %mg_o4 = icmp eq i32 %sz11, 3
  %mg_a = and i1 %mg_o1, %mg_o2
  %mg_b = and i1 %mg_o3, %mg_o4
  %mg_ok = and i1 %mg_a, %mg_b
  br i1 %mg_ok, label %t.pi_lvl2, label %fail.15

  ; ---- 15. Test Multi-level PI (inv1 + inv2, greatgrandparent, TP:2, FP:0, Size:10) ----
t.pi_lvl2:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_pi2 = call i32 @ip_solve(ptr @pi2_exs, i64 60, ptr @pi2_bk, i64 52, ptr @pi2_bias, i64 97,
                               ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp12 = load i32, ptr %p_tp1, align 4
  %fp12 = load i32, ptr %p_fp1, align 4
  %sz12 = load i32, ptr %p_sz1, align 4
  %pi2_o1 = icmp eq i32 %rc_pi2, 0
  %pi2_o2 = icmp eq i32 %tp12, 2
  %pi2_o3 = icmp eq i32 %fp12, 0
  %pi2_o4 = icmp eq i32 %sz12, 10
  %pi2_a = and i1 %pi2_o1, %pi2_o2
  %pi2_b = and i1 %pi2_o3, %pi2_o4
  %pi2_ok = and i1 %pi2_a, %pi2_b
  br i1 %pi2_ok, label %t.float_findall, label %fail.16

  ; ---- 16. Test Float arithmetic/comparisons + findall/3 in BK rules (TP:2, FP:0, Size:4) ----
t.float_findall:
  call void @llvm.memset.p0.i64(ptr %set, i8 0, i64 40, i1 false)
  call void @llvm.memset.p0.i64(ptr %res, i8 0, i64 48, i1 false)
  %rc_ff = call i32 @ip_solve(ptr @ff_exs, i64 63, ptr @ff_bk, i64 122, ptr @ff_bias, i64 57,
                              ptr %set, ptr %mem, i64 4194304, ptr %out, i64 65536, ptr %res)
  %tp13 = load i32, ptr %p_tp1, align 4
  %fp13 = load i32, ptr %p_fp1, align 4
  %sz13 = load i32, ptr %p_sz1, align 4
  %ff_o1 = icmp eq i32 %rc_ff, 0
  %ff_o2 = icmp eq i32 %tp13, 2
  %ff_o3 = icmp eq i32 %fp13, 0
  %ff_o4 = icmp eq i32 %sz13, 4
  %ff_a = and i1 %ff_o1, %ff_o2
  %ff_b = and i1 %ff_o3, %ff_o4
  %ff_ok = and i1 %ff_a, %ff_b
  br i1 %ff_ok, label %pass, label %fail.17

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
fail.8:
  %pf8 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 8)
  ret i32 8
fail.9:
  %pf9 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 9)
  ret i32 9
fail.10:
  %pf10 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 10)
  ret i32 10
fail.11:
  %pf11 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 11)
  ret i32 11
fail.12:
  %pf12 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 12)
  ret i32 12
fail.13:
  %pf13 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 13)
  ret i32 13
fail.14:
  %pf14 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 14)
  ret i32 14
fail.15:
  %pf15 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 15)
  ret i32 15
fail.16:
  %pf16 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 16)
  ret i32 16
fail.17:
  %pf17 = call i32 (ptr, ...) @printf(ptr @msg_fail, i32 17)
  ret i32 17
}
